"""Fase 10, etapa 10.6: a biometria SIMULADA e o servidor biométrico.

Nenhum hardware e nenhum dado biométrico real. O template é um vetor
sintético de 64 características (um byte cada), gerado por uma semente para
cada cliente fictício. Uma captura do próprio cliente é o template com ruído
(a qualidade da captura muda o ruído); uma captura de outra pessoa é o
template dela, com ruído.

A comparação é uma NOTA de semelhança (0 a 100) contra um LIMIAR. Duas
capturas nunca são iguais: por isso o HSM não compara biometria. Ele compara
por igualdade (PIN, MAC), e aqui igualdade nunca acontece.

O servidor biométrico é do emissor, com base e chaves próprias:
- a base (app/dados/biometria.db) guarda o template de referência de cada
  conta cifrado sob a BIO_DEK (C0); a base de contas não tem template;
- a captura sai do caixa cifrada sob a TDK do caixa, com o número da
  transação dentro, e muda de zona duas vezes no caminho, sempre dentro do
  HSM (C8 no concentrador e no emissor, etapa 10.7). Chega aqui sob a
  ZDK_EB; o servidor a decifra (C2) e confere o número, o que recusa uma
  captura gravada de outra transação;
- o template de referência é decifrado (C2) só para a comparação, e os dois
  vetores em claro existem só na memória do servidor, durante ela. Para fora
  sai o veredito e a nota.

Este é o limite que a página mostra: o PIN nunca sai do HSM em claro; o
template sai, para dentro do servidor biométrico, porque o HSM não compara.
"""

import os
import random
import sqlite3

import hsm
import inventario as inv
from mensagens import mostra

QUEM = inv.BIOMETRIA
BASE = os.path.join(hsm.DADOS, "biometria.db")

TAM = 64             # características por template
LIMIAR = 55          # nota mínima para aceitar: ~1% de falsa rejeição,
                     # ~0,3% de falso aceite (taxas())
ESCALA = 40.0        # diferença média que leva a nota a zero


# -- a simulação ---------------------------------------------------------------

def template(semente):
    """O template de referência de um cliente fictício."""
    r = random.Random("template:" + semente)
    return bytes(max(0, min(255, round(r.gauss(128, 20)))) for _ in range(TAM))


def captura(ref, r=None, qualidade=None):
    """Uma leitura do dedo cujo template é `ref`. `qualidade` de 0 (ruim) a
    1 (boa); sem ela, sorteada."""
    r = r or random.SystemRandom()
    q = r.uniform(0.2, 1.0) if qualidade is None else qualidade
    ruido = 5 + 20 * (1 - q)
    return bytes(max(0, min(255, round(x + r.gauss(0, ruido)))) for x in ref)


def nota(a, b):
    """Semelhança de 0 a 100: 100 é idêntico."""
    dif = sum(abs(x - y) for x, y in zip(a, b)) / len(a)
    return max(0.0, round(100 * (1 - dif / ESCALA), 1))


def taxas(limiar=LIMIAR, n=2000, semente=1):
    """Falsa rejeição (o próprio cliente recusado) e falso aceite (outra
    pessoa aceita), estimadas por sorteio com clientes sintéticos."""
    r = random.Random(semente)
    fr = fa = 0
    for i in range(n):
        ref = template("pop%d" % i)
        outro = template("pop%d" % (i + n))
        if nota(ref, captura(ref, r)) < limiar:
            fr += 1
        if nota(ref, captura(outro, r)) >= limiar:
            fa += 1
    return fr / n, fa / n


# -- o servidor biométrico -----------------------------------------------------

ESQUEMA = """
CREATE TABLE IF NOT EXISTS templates (
    conta  INTEGER PRIMARY KEY,   -- o id da conta no emissor; nada mais
    iv     TEXT NOT NULL,
    cif    TEXT NOT NULL          -- o template, cifrado sob a BIO_DEK (C0)
);
"""


def _zera(b):
    """Melhor esforço: o Python copia bytes por conta própria, e um
    bytearray zerado não apaga as cópias. Num servidor de verdade, a
    comparação roda em memória protegida."""
    for i in range(len(b)):
        b[i] = 0


class ServidorBiometrico:
    def __init__(self, h=None, log=print):
        self.h = h or hsm.host(quem=QUEM)
        self.log = log
        self.db = sqlite3.connect(BASE)
        self.db.executescript(ESQUEMA)

    def chave(self, nome):
        return inv.bloco(QUEM, nome)

    def cadastra(self, conta, ref):
        """Guarda o template de referência, cifrado pelo HSM (C0)."""
        iv = os.urandom(16)
        cif = self.h.cripto(self.chave("BIO_DEK"), iv, ref, True)       # C0
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO templates VALUES "
                            "(?, ?, ?)", (conta, iv.hex().upper(),
                                          cif.hex().upper()))

    def tem(self, conta):
        return self.db.execute("SELECT 1 FROM templates WHERE conta = ?",
                               (conta,)).fetchone() is not None

    def confere(self, pedido):
        """Pedido do emissor: conta, número da transação (11) e a captura
        (63 = IV:cifra), já na zona emissor-biometria (ZDK_EB, AES). Devolve veredito e nota."""
        mostra(pedido, "emissor -> biometria", self.log)
        resp = {"mti": "BIO2", "11": pedido["11"]}

        def fim(veredito, n=None):
            resp["veredito"] = veredito
            if n is not None:
                resp["nota"] = "%.1f" % n
            mostra(resp, "biometria -> emissor", self.log)
            return resp

        linha = self.db.execute("SELECT iv, cif FROM templates WHERE "
                                "conta = ?", (pedido["conta"],)).fetchone()
        if linha is None:
            self.log("  biometria: nenhum template cadastrado para a conta")
            return fim("sem_cadastro")
        iv, cif = pedido["63"].split(":")
        claro = bytearray(self.h.cripto(self.chave("ZDK_EB"),
                                        bytes.fromhex(iv), bytes.fromhex(cif),
                                        False))                          # C2
        self.log("  biometria: C2, captura decifrada com a ZDK_EB")
        stan, cap = claro[:6].decode("ascii", "replace"), claro[6:6 + TAM]
        if stan != pedido["11"]:
            _zera(claro)
            self.log("  biometria: a captura é da transação %s, e o pedido "
                     "é da %s: captura antiga, reenviada" % (stan,
                                                              pedido["11"]))
            return fim("captura_antiga")
        ref = bytearray(self.h.cripto(self.chave("BIO_DEK"),
                                      bytes.fromhex(linha[0]),
                                      bytes.fromhex(linha[1]), False))   # C2
        self.log("  biometria: C2, template de referência decifrado; os dois "
                 "vetores em claro só na memória do servidor")
        n = nota(ref, cap)
        _zera(ref)
        _zera(claro)
        ok = n >= LIMIAR
        self.log("  biometria: nota %.1f, limiar %d: %s"
                 % (n, LIMIAR, "confere" if ok else "não confere"))
        return fim("ok" if ok else "nao_ok", n)
