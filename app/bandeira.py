"""A bandeira (fase 10, ato 4): liga o adquirente ao emissor.

Com o HSM ela só traduz o PIN block da zona adquirente-bandeira (ZPK_AB)
para a zona bandeira-emissor (ZPK_BE), pelo P0. O PIN não aparece em claro
nem aqui. O emissor é escolhido pelo prefixo do PAN (o BIN)."""

import hsm
import inventario as inv
from mensagens import mostra

QUEM = inv.BANDEIRA


class Bandeira:
    def __init__(self, emissores, h=None, log=print):
        """`emissores`: {BIN: objeto com .autoriza(msg)}."""
        self.h = h or hsm.host(quem=QUEM)
        self.emissores = emissores
        self.log = log

    def chave(self, nome):
        return inv.bloco(QUEM, nome)

    def recebe(self, msg):
        mostra(msg, "adquirente -> bandeira", self.log)
        emissor = self.emissores.get(msg["2"][:6])
        if emissor is None:
            return {"mti": "0210", "11": msg["11"], "41": msg["41"],
                    "39": "14"}
        bloco = self.h.pin_traduz(self.chave("ZPK_AB"), self.chave("ZPK_BE"),
                                  msg["2"], bytes.fromhex(msg["52"]), "00")  # P0
        self.log("  bandeira: P0, PIN block da ZPK_AB para a ZPK_BE")
        adiante = dict(msg)
        adiante["52"] = bloco.hex().upper()
        mostra(adiante, "bandeira -> emissor", self.log)
        resp = emissor.autoriza(adiante, self.log)
        mostra(resp, "emissor -> bandeira -> adquirente", self.log)
        return resp
