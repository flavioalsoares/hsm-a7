"""O adquirente (fase 10, ato 4): recebe o pedido do terminal e o passa à
bandeira.

Com o HSM ele:
- confere o MAC do pedido (M4, com a BDK e o KSN do terminal);
- traduz o PIN block da chave DUKPT do terminal para a ZPK_AB (P2);
- faz o MAC da resposta para o terminal (M6).

O adquirente nunca vê o PIN, e nunca tem a chave do terminal: ela se refaz
dentro do HSM, a partir da BDK e do KSN.

`ataque = "pin_como_dados"` (etapa 10.5): um funcionário do adquirente tenta
decifrar o PIN block com a ZPK_AB pelo comando de decifrar dados (C2). O HSM
recusa (11): o uso da chave está no cabeçalho do key block, autenticado."""

import os

import hsm
import inventario as inv
from hsm import hsmhost
from mensagens import codifica

QUEM = inv.ADQUIRENTE


class Adquirente:
    def __init__(self, bandeira, h=None, log=print):
        self.h = h or hsm.host(quem=QUEM)
        self.bandeira = bandeira
        self.log = log
        self.ataque = None

    def chave(self, nome):
        return inv.bloco(QUEM, nome)

    def _responde(self, resp, ksn):
        resp["64"] = self.h.dukpt_mac_gera(self.chave("BDK"), ksn,
                                           codifica(resp)).hex().upper()  # M6
        return resp

    def _recusa(self, msg, ksn, codigo):
        return self._responde({"mti": "0210", "11": msg["11"],
                               "41": msg["41"], "39": codigo}, ksn)

    def recebe(self, msg):
        ksn = bytes.fromhex(msg["53"])
        bdk = self.chave("BDK")
        if not self.h.dukpt_mac_verifica(bdk, ksn, bytes.fromhex(msg["64"]),
                                         codifica(msg)):                  # M4
            self.log("  adquirente: M4, o MAC do terminal não confere: a "
                     "mensagem mudou no caminho")
            return self._recusa(msg, ksn, "63")
        self.log("  adquirente: M4, MAC do terminal confere")

        adiante = {k: v for k, v in msg.items() if k not in ("53", "64")}
        if "52" in msg:
            try:
                bloco = self.h.dukpt_traduz(bdk, self.chave("ZPK_AB"), ksn,
                                            msg["2"], bytes.fromhex(msg["52"]),
                                            "00")                         # P2
            except hsmhost.HostErro as e:
                self.log("  adquirente: o HSM recusou: %s" % e)
                return self._recusa(msg, ksn, "96")
            self.log("  adquirente: P2, PIN block da chave do terminal para "
                     "a ZPK_AB")
            adiante["52"] = bloco.hex().upper()
            if self.ataque == "pin_como_dados":
                self._tenta_abrir_pin(bloco)
        resp = self.bandeira.recebe(adiante)
        return self._responde(dict(resp), ksn)

    def _tenta_abrir_pin(self, bloco):
        """O ataque de dentro: decifrar o PIN block como se fosse dado."""
        self.log("  atacante: um funcionário do adquirente pede C2 (decifrar "
                 "dados) com a ZPK_AB sobre o PIN block")
        try:
            claro = self.h.cripto(self.chave("ZPK_AB"), os.urandom(8), bloco,
                                  False)                                  # C2
        except hsmhost.HostErro as e:
            self.log("  adquirente: o HSM recusou: %s. A ZPK_AB tem uso P0 "
                     "no cabeçalho, e o C2 exige uso D0" % e)
            return
        self.log("  atacante: o HSM DECIFROU: %s" % claro.hex().upper())
