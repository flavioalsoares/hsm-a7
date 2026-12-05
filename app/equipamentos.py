"""Os equipamentos fora do HSM, simulados em Python: o PIN pad da agência,
o personalizador de cartão e o chip do cartão.

Cada equipamento tem as suas chaves EM CLARO, como um equipamento real tem
na memória segura dele. Elas chegaram por componentes (as KEKs) ou embrulhadas
sob essas KEKs. O arquivo de cada um, em app/dados/, faz o papel dessa
memória. O HSM nunca entrega chave em claro a ninguém: quem abre o bloco é o
equipamento, com a KEK que ele mesmo montou.
"""

import inventario as inv

import emv
import pinblock
import tr31


def _kek(equipamento, nome):
    comps = [bytes.fromhex(x) for x in inv.le(equipamento)[nome]["componentes"]]
    return bytes(a ^ b for a, b in zip(*comps))


class PinPad:
    """PIN pad da agência do emissor: o cliente escolhe o PIN na emissão. O
    PIN sai daqui em PIN block formato 0, cifrado sob a TPK_AG."""

    def __init__(self):
        self.tpk = bytes.fromhex(inv.le("pinpad")["TPK_AG"]["chave"])

    def digita(self, pin, pan):
        return pinblock.cifra0(self.tpk, pin, pan)


class Personalizador:
    """Grava o chip. Recebe a MK do cartão sob a KEK_PERSO (A2) e a abre."""

    def __init__(self):
        self.kek = _kek("personalizador", "KEK_PERSO")

    def abre_mk(self, bloco):
        mk, cab = tr31.desembrulha(self.kek, bloco)
        return mk


class Chip:
    """O chip do cartão: a MK dele e o contador de transações (ATC). O ARQC
    usa a chave de sessão comum (EMV Book 2, A1.3) e o preenchimento 1.

    A MK nunca sai do chip, e a IMK nunca sai do emissor: o chip de teste só
    tem a MK."""

    ESQUEMA = "1"        # chave de sessão comum, no A0
    PAD = 1

    def __init__(self, dados):
        self.d = dados   # dicionário da carteira: {"mk": hex, "atc": int}

    def arqc(self, dados_transacao):
        """Incrementa o ATC e devolve (ATC de 2 bytes, ARQC de 8)."""
        self.d["atc"] += 1
        atc = self.d["atc"].to_bytes(2, "big")
        mk = bytes.fromhex(self.d["mk"])
        chave = emv.csk(mk, emv.r_do_atc(atc))
        return atc, emv.criptograma(chave, dados_transacao, self.PAD)
