"""A bandeira (fase 10, ato 4): liga o adquirente ao emissor.

Com o HSM ela só traduz o PIN block da zona adquirente-bandeira (ZPK_AB)
para a zona bandeira-emissor (ZPK_BE), pelo P0. O PIN não aparece em claro
nem aqui. O emissor é escolhido pelo prefixo do PAN (o BIN).

`ataque = "kb_alterado"` (etapa 10.5): alguém muda o cabeçalho do key block
da ZPK_AB guardado na bandeira, de uso P0 para D0, para tentar usá-la como
chave de dados. O cabeçalho entra no MAC do key block: o HSM recusa (10)."""

import hsm
import inventario as inv
from hsm import hsmhost
from mensagens import mostra

QUEM = inv.BANDEIRA


class Bandeira:
    def __init__(self, emissores, h=None, log=print):
        """`emissores`: {BIN: objeto com .autoriza(msg)}."""
        self.h = h or hsm.host(quem=QUEM)
        self.emissores = emissores
        self.log = log
        self.ataque = None

    def chave(self, nome):
        bloco = inv.bloco(QUEM, nome)
        if self.ataque == "kb_alterado" and nome == "ZPK_AB":
            # cabeçalho X9.143: versão(1) tamanho(4) uso(2) ...
            self.log("  atacante: muda o uso no cabeçalho do key block da "
                     "ZPK_AB de %s para D0" % bloco[5:7])
            bloco = bloco[:5] + "D0" + bloco[7:]
        return bloco

    def recebe(self, msg):
        mostra(msg, "adquirente -> bandeira", self.log)
        resp = {"mti": "0210", "11": msg["11"], "41": msg["41"]}
        emissor = self.emissores.get(msg["2"][:6])
        if emissor is None:
            resp["39"] = "14"
            return resp
        adiante = dict(msg)
        if "52" in msg:
            try:
                bloco = self.h.pin_traduz(self.chave("ZPK_AB"),
                                          self.chave("ZPK_BE"), msg["2"],
                                          bytes.fromhex(msg["52"]), "00")  # P0
            except hsmhost.HostErro as e:
                self.log("  bandeira: o HSM recusou: %s" % e)
                resp["39"] = "96"
                mostra(resp, "bandeira -> adquirente", self.log)
                return resp
            self.log("  bandeira: P0, PIN block da ZPK_AB para a ZPK_BE")
            adiante["52"] = bloco.hex().upper()
        mostra(adiante, "bandeira -> emissor", self.log)
        resp = emissor.autoriza(adiante, self.log)
        mostra(resp, "emissor -> bandeira -> adquirente", self.log)
        return resp
