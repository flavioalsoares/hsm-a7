#!/usr/bin/env python3
"""Fase 10, etapa 10.2: o emissor, a emissão do cartão e a base de cartões
(ato 2).

Uso:

    python3 app/emissor.py emite --nome "Ana Teste" --pin 1234 --saldo 1500.00
    python3 app/emissor.py lista          # a base, com o PAN aberto pelo HSM
    python3 app/emissor.py confere        # CVV2, PIN, ARQC e índice de cada cartão

A base é SQLite, em app/dados/emissor.db. Ela guarda:

- o PAN cifrado pelo HSM (C0, DEK_BASE, IV por cartão) e o índice (CMAC do
  PAN sob a IDX_BASE, M0), que acha o cartão sem guardar o PAN em claro;
- o PVV e o índice da PVK (PVKI);
- o PSN, a validade, o código de serviço, o último ATC visto e o contador de
  PIN errado;
- a conta e o saldo.

Ela NÃO guarda o PIN, o CVV, o CVV2 nem o iCVV: o emissor os recalcula com a
CVK quando precisa conferir (W2). Nem a MK do chip: ela se deriva da IMK (A2,
A0).

O que o portador recebe vai para app/dados/carteira.json: o plástico (PAN,
validade, nome, CVV2), a tarja, o chip (MK e ATC) e o PIN que ele escolheu (na
vida real só ele sabe; aqui o terminal precisa digitá-lo).

Nenhum PAN real: todos começam com 999999.
"""

import argparse
import datetime
import os
import sqlite3
import sys

import hsm
import inventario as inv
from equipamentos import Chip, Personalizador, PinPad
from hsm import hsmhost
from mensagens import RESPOSTAS, codifica

BASE = os.path.join(hsm.DADOS, "emissor.db")
EMISSOR = inv.EMISSOR
BIN = "999999"        # inventado: nenhum PAN real, nunca
SERVICO = "201"       # 2 = internacional com chip; 0 = autorização normal;
                      # 1 = sem restrição
PVKI = "1"
MAX_PIN_ERRADO = 3
MAX_CVV2_ERRADO = 3      # depois disso, venda digitada só com desbloqueio
MAX_BIO_ERRADO = 3       # depois disso, saque no caixa só com desbloqueio
CEDULA = 1000            # o caixa entrega notas de R$ 10
RMAC = (1, 8)            # retail MAC: preenchimento 1, 8 bytes

ESQUEMA = """
CREATE TABLE IF NOT EXISTS contas (
    id        INTEGER PRIMARY KEY,
    titular   TEXT NOT NULL,
    saldo     INTEGER NOT NULL             -- centavos
);
CREATE TABLE IF NOT EXISTS cartoes (
    id         INTEGER PRIMARY KEY,
    conta      INTEGER NOT NULL REFERENCES contas(id),
    idx        TEXT NOT NULL UNIQUE,       -- CMAC do PAN, IDX_BASE (M0)
    pan_cif    TEXT NOT NULL,              -- PAN cifrado, DEK_BASE (C0)
    iv         TEXT NOT NULL,
    final4     TEXT NOT NULL,              -- para mostrar: **** 1234
    validade   TEXT NOT NULL,              -- AAMM
    servico    TEXT NOT NULL,
    psn        TEXT NOT NULL,
    pvki       TEXT NOT NULL,
    pvv        TEXT NOT NULL,
    atc        INTEGER NOT NULL DEFAULT 0, -- último ATC aceito
    pin_errado INTEGER NOT NULL DEFAULT 0,
    bloqueado  INTEGER NOT NULL DEFAULT 0
);
-- Pedidos já atendidos: terminal, número da transação e data. Um pedido
-- repetido é recusado (94), com ou sem chip.
-- Saques aprovados no caixa do emissor, para o estorno (etapa 10.6).
CREATE TABLE IF NOT EXISTS saques (
    terminal   TEXT NOT NULL,
    stan       TEXT NOT NULL,
    data       TEXT NOT NULL,
    conta      INTEGER NOT NULL,
    valor      INTEGER NOT NULL,
    estornado  INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (terminal, stan, data)
);
CREATE TABLE IF NOT EXISTS pedidos (
    terminal  TEXT NOT NULL,
    stan      TEXT NOT NULL,
    data      TEXT NOT NULL,              -- MMDD, campo 13
    PRIMARY KEY (terminal, stan, data)
);
"""

# Colunas que entraram depois da base criada (etapa 10.5).
COLUNAS_NOVAS = [
    "ALTER TABLE cartoes ADD COLUMN cvv2_errado INTEGER NOT NULL DEFAULT 0",
    "ALTER TABLE cartoes ADD COLUMN bio_errado INTEGER NOT NULL DEFAULT 0",
]


def luhn(digitos):
    """O dígito verificador de Luhn para `digitos`."""
    soma = 0
    for i, c in enumerate(reversed(digitos)):
        d = int(c)
        if i % 2 == 0:
            d *= 2
            if d > 9:
                d -= 9
        soma += d
    return str((10 - soma % 10) % 10)


def novo_pan():
    corpo = BIN + "".join(str(b % 10) for b in os.urandom(9))
    return corpo + luhn(corpo)


def _pan_dados(pan):
    """O PAN em ASCII, completado com F até múltiplo de 16 (o C0 cifra em
    blocos AES)."""
    d = pan.encode()
    return d + b"F" * (-len(d) % 16)


class Emissor:
    def __init__(self, h=None):
        self.h = h or hsm.host(quem="emissor")
        self.db = sqlite3.connect(BASE)
        self.db.row_factory = sqlite3.Row
        self.db.executescript(ESQUEMA)
        for sql in COLUNAS_NOVAS:
            try:
                self.db.execute(sql)
            except sqlite3.OperationalError:
                pass                      # a coluna já existe

    def chave(self, nome):
        return inv.bloco(EMISSOR, nome)

    # -- a base -------------------------------------------------------------
    def indice(self, pan):
        return self.h.mac(self.chave("IDX_BASE"), pan.encode()).hex().upper()

    def acha(self, pan):
        """O cartão do PAN, pela busca no índice. None se não existe."""
        return self.db.execute("SELECT * FROM cartoes WHERE idx = ?",
                               (self.indice(pan),)).fetchone()

    def abre_pan(self, cartao):
        claro = self.h.cripto(self.chave("DEK_BASE"),
                              bytes.fromhex(cartao["iv"]),
                              bytes.fromhex(cartao["pan_cif"]), False)
        return claro.rstrip(b"F").decode()

    # -- a emissão (ato 2) ------------------------------------------------
    def emite(self, nome, pin, saldo_centavos, log=print):
        while True:
            pan = novo_pan()
            if self.acha(pan) is None:
                break
        hoje = datetime.date.today()
        validade = "%02d%02d" % ((hoje.year + 4) % 100, hoje.month)
        psn = "00"
        log("PAN %s, validade %s/%s, serviço %s"
            % (pan, validade[2:], validade[:2], SERVICO))

        # 1. O cliente escolhe o PIN no PIN pad da agência; o emissor calcula
        #    o PVV. O PIN nunca existe em claro fora do PIN pad e do HSM.
        bloco = PinPad().digita(pin, pan)
        pvv = self.h.pvv_gera(self.chave("TPK_AG"), self.chave("PVK"), "0",
                              pan, bloco, PVKI)
        log("V4: PIN block do PIN pad (TPK_AG) -> PVV %s (PVKI %s)"
            % (pvv, PVKI))

        # 2. Os três códigos: CVV na tarja, CVV2 no plástico, iCVV no chip.
        cvk = self.chave("CVK")
        cvv = self.h.cvv_gera(cvk, pan, validade, SERVICO)
        cvv2 = self.h.cvv_gera(cvk, pan, validade, "000")
        icvv = self.h.cvv_gera(cvk, pan, validade, "999")
        log("W0: CVV %s (tarja), CVV2 %s (plástico), iCVV %s (chip)"
            % (cvv, cvv2, icvv))

        # 3. A MK do chip sai sob a KEK_PERSO para o personalizador.
        bloco_mk, kcv_mk = self.h.emv_mk(self.chave("KEK_PERSO"),
                                         self.chave("IMK"), pan, psn)
        mk = Personalizador().abre_mk(bloco_mk)
        log("A2: MK do chip sob a KEK_PERSO (KCV %s); o personalizador a "
            "grava no chip" % kcv_mk)

        # 4. A base: o PAN cifrado e o índice; nenhum PIN, nenhum CVV.
        iv = os.urandom(16)
        pan_cif = self.h.cripto(self.chave("DEK_BASE"), iv, _pan_dados(pan),
                                True)
        idx = self.indice(pan)
        with self.db:
            conta = self.db.execute(
                "INSERT INTO contas (titular, saldo) VALUES (?, ?)",
                (nome, saldo_centavos)).lastrowid
            self.db.execute(
                "INSERT INTO cartoes (conta, idx, pan_cif, iv, final4, "
                "validade, servico, psn, pvki, pvv) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (conta, idx, pan_cif.hex().upper(), iv.hex().upper(),
                 pan[-4:], validade, SERVICO, psn, PVKI, pvv))
        log("C0/M0: PAN cifrado sob a DEK_BASE e índice sob a IDX_BASE; "
            "conta %d" % conta)

        # 5. O que o portador leva.
        tarja = "%s=%s%s%s%s%s" % (pan, validade, SERVICO, PVKI, pvv, cvv)
        carteira = inv.le("carteira")
        carteira[pan] = {
            "nome": nome, "validade": validade, "cvv2": cvv2,
            "tarja": tarja, "psn": psn, "pin": pin,
            "chip": {"mk": mk.hex().upper(), "atc": 0, "icvv": icvv},
        }
        inv.grava("carteira", carteira)
        return pan

    # -- a autorização (ato 4) ------------------------------------------------
    def autoriza(self, msg, log=print):
        """Pedido 0200 vindo da bandeira -> resposta 0210.

        Com cartão presente (chip e PIN): cartão na base, bloqueio,
        validade, ARQC e ATC (A0), PIN pelo PVV (V6), saldo; o ARPC (A0,
        método 1) leva o código de resposta, e só sai se o ARQC conferiu.

        Venda digitada (sem cartão presente, campo 22 = 010): cartão na base,
        bloqueio, validade, CVV2 (W2, com a validade que veio na mensagem),
        saldo. Sem ARPC: não há chip.

        Uma recusa do HSM (key block inválido, por exemplo) vira 96."""
        resp = {"mti": "0210", "11": msg["11"], "41": msg["41"]}

        def fim(codigo, arpc=None):
            resp["39"] = codigo
            if arpc:
                resp["55"] = arpc.hex().upper()
            log("  emissor: %s (%s)" % (codigo, RESPOSTAS[codigo]))
            return resp

        try:
            return self._autoriza(msg, log, fim)
        except hsmhost.HostErro as e:
            log("  emissor: o HSM recusou: %s" % e)
            return fim("96")

    def _autoriza(self, msg, log, fim):
        pan = msg["2"]
        c = self.acha(pan)                                       # M0
        if c is None:
            log("  emissor: nenhum cartão com este índice")
            return fim("14")
        log("  emissor: M0, cartão achado pelo índice do PAN")
        if c["bloqueado"]:
            log("  emissor: o cartão está bloqueado (PIN errado)")
            return fim("75")
        hoje = datetime.date.today()
        if c["validade"] < "%02d%02d" % (hoje.year % 100, hoje.month):
            return fim("54")
        valor = int(msg["4"])

        if "55" not in msg:                       # venda digitada
            if c["cvv2_errado"] >= MAX_CVV2_ERRADO:
                log("  emissor: %d CVV2 errados: venda digitada bloqueada "
                    "neste cartão" % c["cvv2_errado"])
                return fim("62")
            if not self.h.cvv_verifica(self.chave("CVK"), pan, msg["14"],
                                       "000", msg.get("48", "")):  # W2
                n = c["cvv2_errado"] + 1
                with self.db:
                    self.db.execute("UPDATE cartoes SET cvv2_errado = ? "
                                    "WHERE id = ?", (n, c["id"]))
                log("  emissor: W2, CVV2 não confere (%d de %d)"
                    % (n, MAX_CVV2_ERRADO))
                return fim("05")
            log("  emissor: W2, CVV2 confere")
            with self.db:
                self.db.execute("UPDATE cartoes SET cvv2_errado = 0 "
                                "WHERE id = ?", (c["id"],))
            if not self._novo_pedido(msg, log):
                return fim("94")
            return fim(self._debita(c, valor, log))

        atc_h, dados_h, arqc_h = msg["55"].split(":")
        atc, dados, arqc = (bytes.fromhex(atc_h), bytes.fromhex(dados_h),
                            bytes.fromhex(arqc_h))
        imk = self.chave("IMK")
        ok, _ = self.h.arqc(imk, Chip.ESQUEMA, str(Chip.PAD), pan, c["psn"],
                            atc, arqc, dados)                    # A0
        if not ok:
            log("  emissor: A0, ARQC não confere: o chip não tem a MK "
                "deste cartão")
            return fim("05")
        if int.from_bytes(atc, "big") <= c["atc"]:
            log("  emissor: A0, ARQC confere, mas o ATC %d já foi visto "
                "(último %d): pedido repetido"
                % (int.from_bytes(atc, "big"), c["atc"]))
            return fim("05")
        log("  emissor: A0, ARQC confere; ATC %d maior que o último (%d)"
            % (int.from_bytes(atc, "big"), c["atc"]))
        if not self._novo_pedido(msg, log):
            return fim("94")

        pin_ok = self.h.pvv_verifica(self.chave("ZPK_BE"), self.chave("PVK"),
                                     "0", pan, bytes.fromhex(msg["52"]),
                                     c["pvki"], c["pvv"])        # V6
        with self.db:
            self.db.execute("UPDATE cartoes SET atc = ? WHERE id = ?",
                            (int.from_bytes(atc, "big"), c["id"]))
        if not pin_ok:
            n = c["pin_errado"] + 1
            with self.db:
                self.db.execute("UPDATE cartoes SET pin_errado = ?, "
                                "bloqueado = ? WHERE id = ?",
                                (n, int(n >= MAX_PIN_ERRADO), c["id"]))
            codigo = "75" if n >= MAX_PIN_ERRADO else "55"
            log("  emissor: V6, PIN não confere (%d de %d)"
                % (n, MAX_PIN_ERRADO))
        else:
            with self.db:
                self.db.execute("UPDATE cartoes SET pin_errado = 0 "
                                "WHERE id = ?", (c["id"],))
            log("  emissor: V6, PIN confere")
            codigo = self._debita(c, valor, log)

        # O ARPC leva o código de resposta (ARC) e prova ao chip que a
        # resposta veio do emissor.
        _, arpc = self.h.arqc(imk, Chip.ESQUEMA, str(Chip.PAD), pan, c["psn"],
                              atc, arqc, dados, "1", codigo.encode())  # A0
        return fim(codigo, arpc)

    # -- o caixa eletrônico do emissor (ato 5, etapa 10.6) ---------------------
    def saque(self, msg, bio, log=print):
        """Pedido 0200 de saque (campo 3 = 010000) do caixa CX1, pelo
        concentrador dos caixas, sem adquirente nem bandeira: o caixa é do
        emissor ("on-us").

        A ordem: MAC do concentrador (M2, ZAK_CE), cartão (M0), bloqueios,
        validade, valor, ARQC e ATC (A0), pedido repetido, PIN pelo PVV com
        a ZPK_CE (V6), a captura para a zona do servidor biométrico (C8,
        ZEK_CE -> ZEK_EB), biometria, saldo. O ARPC (A0) leva o código; a
        resposta leva MAC (M0, ZAK_CE)."""
        resp = {"mti": "0210", "11": msg["11"], "41": msg["41"]}

        def fim(codigo, arpc=None):
            resp["39"] = codigo
            if arpc:
                resp["55"] = arpc.hex().upper()
            log("  emissor: %s (%s)" % (codigo, RESPOSTAS[codigo]))
            resp["64"] = self.h.mac(self.chave("ZAK_CE"), codifica(resp),
                                    RMAC).hex().upper()                  # M0
            return resp

        try:
            return self._saque(msg, bio, log, fim)
        except hsmhost.HostErro as e:
            log("  emissor: o HSM recusou: %s" % e)
            return fim("96")

    def _saque(self, msg, bio, log, fim):
        if not self.h.mac_verifica(self.chave("ZAK_CE"),
                                   bytes.fromhex(msg["64"]), codifica(msg),
                                   RMAC):                                # M2
            log("  emissor: M2, o MAC do concentrador não confere: a "
                "mensagem mudou no caminho")
            return fim("63")
        log("  emissor: M2, MAC do concentrador confere (ZAK_CE)")
        pan = msg["2"]
        c = self.acha(pan)                                       # M0
        if c is None:
            return fim("14")
        log("  emissor: M0, cartão achado pelo índice do PAN")
        if c["bloqueado"]:
            log("  emissor: o cartão está bloqueado (PIN errado)")
            return fim("75")
        if c["bio_errado"] >= MAX_BIO_ERRADO:
            log("  emissor: %d biometrias recusadas: saque no caixa "
                "bloqueado neste cartão" % c["bio_errado"])
            return fim("62")
        hoje = datetime.date.today()
        if c["validade"] < "%02d%02d" % (hoje.year % 100, hoje.month):
            return fim("54")
        valor = int(msg["4"])
        if valor <= 0 or valor % CEDULA:
            log("  emissor: o caixa só entrega múltiplos de R$ %d"
                % (CEDULA // 100))
            return fim("13")

        atc_h, dados_h, arqc_h = msg["55"].split(":")
        atc, dados, arqc = (bytes.fromhex(atc_h), bytes.fromhex(dados_h),
                            bytes.fromhex(arqc_h))
        imk = self.chave("IMK")
        ok, _ = self.h.arqc(imk, Chip.ESQUEMA, str(Chip.PAD), pan, c["psn"],
                            atc, arqc, dados)                    # A0
        if not ok:
            log("  emissor: A0, ARQC não confere")
            return fim("05")
        if int.from_bytes(atc, "big") <= c["atc"]:
            log("  emissor: A0, ARQC confere, mas o ATC %d já foi visto: "
                "pedido repetido" % int.from_bytes(atc, "big"))
            return fim("05")
        log("  emissor: A0, ARQC confere; ATC %d" % int.from_bytes(atc, "big"))
        with self.db:
            self.db.execute("UPDATE cartoes SET atc = ? WHERE id = ?",
                            (int.from_bytes(atc, "big"), c["id"]))
        if not self._novo_pedido(msg, log):
            return fim("94")

        def com_arpc(codigo):
            _, arpc = self.h.arqc(imk, Chip.ESQUEMA, str(Chip.PAD), pan,
                                  c["psn"], atc, arqc, dados, "1",
                                  codigo.encode())               # A0
            return fim(codigo, arpc)

        pin_ok = self.h.pvv_verifica(self.chave("ZPK_CE"), self.chave("PVK"),
                                     "0", pan, bytes.fromhex(msg["52"]),
                                     c["pvki"], c["pvv"])        # V6
        if not pin_ok:
            n = c["pin_errado"] + 1
            with self.db:
                self.db.execute("UPDATE cartoes SET pin_errado = ?, "
                                "bloqueado = ? WHERE id = ?",
                                (n, int(n >= MAX_PIN_ERRADO), c["id"]))
            log("  emissor: V6, PIN não confere (%d de %d); a biometria nem "
                "é consultada" % (n, MAX_PIN_ERRADO))
            return com_arpc("75" if n >= MAX_PIN_ERRADO else "55")
        with self.db:
            self.db.execute("UPDATE cartoes SET pin_errado = 0 WHERE id = ?",
                            (c["id"],))
        log("  emissor: V6, PIN confere, com a ZPK_CE")

        # A captura passa da zona do concentrador para a do servidor
        # biométrico (C8): o emissor não a vê em claro. Volta só o veredito.
        iv, cif = msg["63"].split(":")
        iv_n = os.urandom(16)
        self.h.para = "captura: ZEK_CE → ZEK_EB"
        cif_n = self.h.traduz_dados(self.chave("ZEK_CE"),
                                    self.chave("ZEK_EB"), bytes.fromhex(iv),
                                    iv_n, bytes.fromhex(cif))    # C8
        log("  emissor: C8, captura da ZEK_CE para a ZEK_EB (AES), sem sair "
            "em claro; vai ao servidor biométrico")
        r = bio.confere({"mti": "BIO1", "conta": str(c["conta"]),
                         "11": msg["11"],
                         "63": "%s:%s" % (iv_n.hex().upper(),
                                          cif_n.hex().upper())})
        if r["veredito"] != "ok":
            n = c["bio_errado"] + 1
            with self.db:
                self.db.execute("UPDATE cartoes SET bio_errado = ? "
                                "WHERE id = ?", (n, c["id"]))
            log("  emissor: biometria recusada (%s), %d de %d"
                % (r["veredito"], n, MAX_BIO_ERRADO))
            return com_arpc("62" if n >= MAX_BIO_ERRADO else "05")
        with self.db:
            self.db.execute("UPDATE cartoes SET bio_errado = 0 WHERE id = ?",
                            (c["id"],))
        codigo = self._debita(c, valor, log)
        if codigo == "00":
            with self.db:
                self.db.execute("INSERT INTO saques (terminal, stan, data, "
                                "conta, valor) VALUES (?, ?, ?, ?, ?)",
                                (msg["41"], msg["11"], msg["13"], c["conta"],
                                 valor))
        return com_arpc(codigo)

    def estorno(self, msg, log=print):
        """Estorno 0400 do caixa, pelo concentrador: a entrega das notas falhou depois da
        autorização. O emissor devolve o valor à conta. Um estorno repetido
        responde 00 e não devolve de novo."""
        resp = {"mti": "0410", "11": msg["11"], "41": msg["41"]}

        def fim(codigo):
            resp["39"] = codigo
            log("  emissor: estorno %s (%s)" % (codigo, RESPOSTAS[codigo]))
            resp["64"] = self.h.mac(self.chave("ZAK_CE"), codifica(resp),
                                    RMAC).hex().upper()                  # M0
            return resp

        if not self.h.mac_verifica(self.chave("ZAK_CE"),
                                   bytes.fromhex(msg["64"]), codifica(msg),
                                   RMAC):                                # M2
            log("  emissor: M2, o MAC do estorno não confere")
            return fim("63")
        log("  emissor: M2, MAC do estorno confere")
        stan, data = msg["90"].split(":")
        s = self.db.execute("SELECT * FROM saques WHERE terminal = ? AND "
                            "stan = ? AND data = ?",
                            (msg["41"], stan, data)).fetchone()
        if s is None:
            return fim("25")
        if s["valor"] != int(msg["4"]):
            log("  emissor: o valor do estorno não é o do saque")
            return fim("13")
        if s["estornado"]:
            log("  emissor: este saque já foi estornado; nada a devolver")
            return fim("00")
        with self.db:
            self.db.execute("UPDATE saques SET estornado = 1 WHERE terminal "
                            "= ? AND stan = ? AND data = ?",
                            (msg["41"], stan, data))
            self.db.execute("UPDATE contas SET saldo = saldo + ? WHERE id = ?",
                            (s["valor"], s["conta"]))
        log("  emissor: R$ %.2f devolvidos à conta" % (s["valor"] / 100))
        return fim("00")

    def _novo_pedido(self, msg, log):
        """Registra o pedido (terminal, número da transação, data). Um
        pedido já registrado é repetido: devolve False."""
        try:
            with self.db:
                self.db.execute("INSERT INTO pedidos VALUES (?, ?, ?)",
                                (msg["41"], msg["11"], msg.get("13", "")))
        except sqlite3.IntegrityError:
            log("  emissor: o pedido %s do terminal %s em %s já foi "
                "atendido: repetido" % (msg["11"], msg["41"],
                                        msg.get("13", "")))
            return False
        return True

    def _debita(self, c, valor, log):
        with self.db:
            saldo = self.db.execute("SELECT saldo FROM contas WHERE id = ?",
                                    (c["conta"],)).fetchone()[0]
            if saldo < valor:
                log("  emissor: saldo R$ %.2f menor que R$ %.2f"
                    % (saldo / 100, valor / 100))
                return "51"
            self.db.execute("UPDATE contas SET saldo = saldo - ? "
                            "WHERE id = ?", (valor, c["conta"]))
        log("  emissor: débito de R$ %.2f; saldo R$ %.2f"
            % (valor / 100, (saldo - valor) / 100))
        return "00"

    # -- conferência ----------------------------------------------------------
    def confere(self, pan, log=print):
        """Confere o cartão emitido pelos mesmos comandos que a compra vai
        usar: índice e PAN (M0, C2), CVV2 (W2), PIN (V6, pelo PIN pad) e
        ARQC (A0, pelo chip)."""
        cart = inv.le("carteira")[pan]
        c = self.acha(pan)
        assert c is not None, "índice não acha o cartão"
        assert self.abre_pan(c) == pan, "C2 não devolve o PAN"
        assert self.h.cvv_verifica(self.chave("CVK"), pan, c["validade"],
                                   "000", cart["cvv2"]), "CVV2"
        assert not self.h.cvv_verifica(self.chave("CVK"), pan, c["validade"],
                                       "000", "%03d" % ((int(cart["cvv2"]) + 1)
                                                         % 1000)), "CVV2 errado"
        bloco = PinPad().digita(cart["pin"], pan)
        assert self.h.pvv_verifica(self.chave("TPK_AG"), self.chave("PVK"),
                                   "0", pan, bloco, c["pvki"], c["pvv"]), "PIN"
        errado = "%04d" % ((int(cart["pin"]) + 1) % 10000)
        assert not self.h.pvv_verifica(self.chave("TPK_AG"), self.chave("PVK"),
                                       "0", pan, PinPad().digita(errado, pan),
                                       c["pvki"], c["pvv"]), "PIN errado"
        # O chip conta o ATC; a conferência não grava o chip de volta, para
        # não gastar ATC do portador.
        chip = Chip(dict(cart["chip"]))
        dados = os.urandom(32)
        atc, arqc = chip.arqc(dados)
        ok, _ = self.h.arqc(self.chave("IMK"), Chip.ESQUEMA, str(Chip.PAD),
                            pan, c["psn"], atc, arqc, dados)
        assert ok, "ARQC"
        falso = bytes([arqc[0] ^ 1]) + arqc[1:]
        ok, _ = self.h.arqc(self.chave("IMK"), Chip.ESQUEMA, str(Chip.PAD),
                            pan, c["psn"], atc, falso, dados)
        assert not ok, "ARQC forjado"
        log("**** %s: índice, PAN, CVV2, PIN e ARQC conferem; errados são "
            "recusados" % pan[-4:])


def main(argv=None):
    ap = argparse.ArgumentParser(description="o emissor (fase 10, ato 2)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("emite")
    p.add_argument("--nome", required=True)
    p.add_argument("--pin", required=True)
    p.add_argument("--saldo", default="1000.00", help="em reais")
    sub.add_parser("lista")
    sub.add_parser("confere")
    p = sub.add_parser("desbloqueia",
                       help="zera o contador de PIN errado (retaguarda)")
    p.add_argument("--cartao", required=True, help="os 4 últimos dígitos")
    a = ap.parse_args(argv)

    if not (a.cmd != "emite" or (a.pin.isdigit() and 4 <= len(a.pin) <= 12)):
        raise SystemExit("PIN de 4 a 12 dígitos")
    e = Emissor()
    if a.cmd == "emite":
        pan = e.emite(a.nome, a.pin, round(float(a.saldo) * 100))
        e.confere(pan)
    elif a.cmd == "lista":
        for c in e.db.execute(
                "SELECT c.*, t.titular, t.saldo FROM cartoes c "
                "JOIN contas t ON t.id = c.conta ORDER BY c.id"):
            print("%-14s **** %s  PAN cifrado %s...  PVV %s  ATC %d  "
                  "saldo R$ %.2f  -> C2: %s"
                  % (c["titular"], c["final4"], c["pan_cif"][:16], c["pvv"],
                     c["atc"], c["saldo"] / 100, e.abre_pan(c)))
    elif a.cmd == "desbloqueia":
        n = e.db.execute("UPDATE cartoes SET bloqueado = 0, pin_errado = 0, "
                         "cvv2_errado = 0, bio_errado = 0 WHERE final4 = ?",
                         (a.cartao,)).rowcount
        e.db.commit()
        print("%d cartão desbloqueado" % n)
    else:
        for pan in inv.le("carteira"):
            e.confere(pan)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except hsmhost.HostErro as e:
        print("HSM recusou: %s" % e, file=sys.stderr)
        sys.exit(1)
