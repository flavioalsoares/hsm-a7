"""O adquirente (fase 10, ato 4): recebe o pedido do terminal e o passa à
bandeira.

Com o HSM ele:
- confere o MAC do pedido (M4, com a BDK e o KSN do terminal);
- traduz o PIN block da chave DUKPT do terminal para a ZPK_AB (P2);
- faz o MAC da resposta para o terminal (M6).

O adquirente nunca vê o PIN, e nunca tem a chave do terminal: ela se refaz
dentro do HSM, a partir da BDK e do KSN."""

import hsm
import inventario as inv
from mensagens import codifica

QUEM = inv.ADQUIRENTE


class Adquirente:
    def __init__(self, bandeira, h=None, log=print):
        self.h = h or hsm.host(quem=QUEM)
        self.bandeira = bandeira
        self.log = log

    def chave(self, nome):
        return inv.bloco(QUEM, nome)

    def _responde(self, resp, ksn):
        resp["64"] = self.h.dukpt_mac_gera(self.chave("BDK"), ksn,
                                           codifica(resp)).hex().upper()  # M6
        return resp

    def recebe(self, msg):
        ksn = bytes.fromhex(msg["53"])
        bdk = self.chave("BDK")
        if not self.h.dukpt_mac_verifica(bdk, ksn, bytes.fromhex(msg["64"]),
                                         codifica(msg)):                  # M4
            self.log("  adquirente: MAC do terminal não confere")
            return self._responde({"mti": "0210", "11": msg["11"],
                                   "41": msg["41"], "39": "63"}, ksn)
        self.log("  adquirente: M4, MAC do terminal confere")

        bloco = self.h.dukpt_traduz(bdk, self.chave("ZPK_AB"), ksn, msg["2"],
                                    bytes.fromhex(msg["52"]), "00")       # P2
        self.log("  adquirente: P2, PIN block da chave do terminal para a "
                 "ZPK_AB")
        adiante = {k: v for k, v in msg.items() if k not in ("53", "64")}
        adiante["52"] = bloco.hex().upper()
        resp = self.bandeira.recebe(adiante)
        return self._responde(dict(resp), ksn)
