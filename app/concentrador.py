"""Fase 10, etapa 10.7: o concentrador dos caixas eletrônicos do emissor.

O concentrador é a rede que liga os caixas ao autorizador. É do emissor, e
divide a LMK com ele (uma placa, "on-us"). Ele não decide nada: confere a
mensagem do caixa, troca a zona do que vai cifrado e passa adiante.

    caixa CX1 --0200--> concentrador --0200--> emissor --BIO1--> biometria
    (TPK, TAK, TEK)     (TPK, TAK, TEK;        (ZPK_CE, ZAK_CE,   (ZEK_EB)
                         ZPK_CE, ZAK_CE,        ZEK_CE, ZEK_EB)
                         ZEK_CE)

Em cada salto o que viaja cifrado está sob a chave DAQUELE salto. Onde a
zona muda, o HSM abre e fecha numa chamada só, e o claro não sai dele:

- PIN (campo 52): P0, da TPK do caixa para a ZPK_CE. O emissor confere com
  a ZPK_CE (V6).
- captura (campo 63): C8, da TEK do caixa para a ZEK_CE. O emissor faz outro
  C8, da ZEK_CE para a ZEK_EB (AES), e só o servidor biométrico decifra.
- MAC (campo 64): o MAC vale só num salto. O concentrador confere o do caixa
  (M2, TAK) e faz um novo para o emissor (M0, ZAK_CE). Na volta, o contrário.
"""

import os

import inventario as inv
from mensagens import codifica, mostra

QUEM = inv.CONCENTRADOR
RMAC = (1, 8)            # retail MAC: preenchimento 1, 8 bytes
# Para a página: de quem é o MAC que se confere, e para quem vai o que se faz.
DE = {"TAK_CX1": "do caixa (TAK)", "ZAK_CE": "do emissor (ZAK_CE)"}
PARA = {"TAK_CX1": "para o caixa (TAK)", "ZAK_CE": "para o emissor (ZAK_CE)"}


class Concentrador:
    def __init__(self, h, log=print):
        self.h = h
        self.log = log

    def chave(self, nome):
        return inv.bloco(QUEM, nome)

    def _mac_ok(self, chave, msg):
        self.h.para = "confere o MAC %s" % DE[chave]
        return self.h.mac_verifica(self.chave(chave), bytes.fromhex(msg["64"]),
                                   codifica(msg), RMAC)          # M2

    def _mac(self, chave, msg):
        self.h.para = "MAC %s" % PARA[chave]
        msg["64"] = self.h.mac(self.chave(chave), codifica(msg),
                               RMAC).hex().upper()               # M0
        return msg

    def _ao_caixa(self, resp, codigo=None):
        """A resposta ao caixa, com MAC sob a TAK do caixa."""
        r = {k: v for k, v in resp.items() if k != "64"}
        if codigo is not None:
            r["39"] = codigo
            r.pop("55", None)
        mostra(self._mac("TAK_CX1", r), "concentrador -> caixa", self.log)
        return r

    def saque(self, msg, emissor, bio):
        """0200 do caixa -> 0200 ao emissor, com as zonas trocadas."""
        log = self.log
        base = {"mti": "0210", "11": msg["11"], "41": msg["41"]}
        if not self._mac_ok("TAK_CX1", msg):
            log("  concentrador: M2, o MAC do caixa não confere: a mensagem "
                "mudou no caminho")
            return self._ao_caixa(base, "63")
        log("  concentrador: M2, MAC do caixa confere (TAK)")

        fora = {k: v for k, v in msg.items() if k != "64"}
        self.h.para = "PIN: TPK do caixa → ZPK_CE"
        pb = self.h.pin_traduz(self.chave("TPK_CX1"), self.chave("ZPK_CE"),
                               msg["2"], bytes.fromhex(msg["52"]),
                               "00")                             # P0
        fora["52"] = pb.hex().upper()
        log("  concentrador: P0, PIN block da TPK do caixa para a ZPK_CE; o "
            "PIN em claro só existiu dentro do HSM")

        iv, cif = msg["63"].split(":")
        iv_n = os.urandom(8)
        self.h.para = "captura: TEK do caixa → ZEK_CE"
        cif_n = self.h.traduz_dados(self.chave("TEK_CX1"),
                                    self.chave("ZEK_CE"), bytes.fromhex(iv),
                                    iv_n, bytes.fromhex(cif))    # C8
        fora["63"] = "%s:%s" % (iv_n.hex().upper(), cif_n.hex().upper())
        log("  concentrador: C8, captura da TEK do caixa para a ZEK_CE, sem "
            "sair em claro")

        mostra(self._mac("ZAK_CE", fora), "concentrador -> emissor", log)
        resp = emissor.saque(fora, bio, log)
        mostra(resp, "emissor -> concentrador", log)
        if not self._mac_ok("ZAK_CE", resp):
            log("  concentrador: M2, o MAC do emissor não confere")
            return self._ao_caixa(base, "63")
        log("  concentrador: M2, MAC do emissor confere (ZAK_CE); MAC novo "
            "para o caixa (TAK)")
        return self._ao_caixa(resp)

    def estorno(self, msg, emissor):
        """0400 do caixa -> 0400 ao emissor; só o MAC muda de zona."""
        log = self.log
        base = {"mti": "0410", "11": msg["11"], "41": msg["41"]}
        if not self._mac_ok("TAK_CX1", msg):
            log("  concentrador: M2, o MAC do estorno não confere")
            return self._ao_caixa(base, "63")
        log("  concentrador: M2, MAC do estorno confere (TAK)")
        fora = {k: v for k, v in msg.items() if k != "64"}
        mostra(self._mac("ZAK_CE", fora), "concentrador -> emissor", log)
        resp = emissor.estorno(fora, log)
        mostra(resp, "emissor -> concentrador", log)
        if not self._mac_ok("ZAK_CE", resp):
            log("  concentrador: M2, o MAC do emissor não confere")
            return self._ao_caixa(base, "63")
        return self._ao_caixa(resp)
