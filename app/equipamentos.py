"""Os equipamentos fora do HSM, simulados em Python: o PIN pad da agência,
o personalizador de cartão e o chip do cartão.

Cada equipamento tem as suas chaves EM CLARO, como um equipamento real tem
na memória segura dele. Elas chegaram por componentes (as KEKs) ou embrulhadas
sob essas KEKs. O arquivo de cada um, em app/dados/, faz o papel dessa
memória. O HSM nunca entrega chave em claro a ninguém: quem abre o bloco é o
equipamento, com a KEK que ele mesmo montou.
"""

import os

import inventario as inv

import dukpt
import emv
import mac_tdes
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

    def confere_arpc(self, atc, arqc, arc, arpc):
        """O chip confere a resposta do emissor (ARPC método 1). Só um ARPC
        feito com a chave do cartão confere: prova que a resposta veio do
        emissor."""
        mk = bytes.fromhex(self.d["mk"])
        chave = emv.csk(mk, emv.r_do_atc(atc))
        return emv.arpc1(chave, arqc, arc) == arpc


class Terminal:
    """O terminal da loja, com DUKPT TDES. Guarda a IPEK e o contador do KSN
    (app/dados/terminal.json). A cada transação usa uma chave nova; a BDK fica
    no HSM do adquirente.

    Um terminal real guarda as chaves futuras e apaga a IPEK; derivar da IPEK
    a cada transação dá as mesmas chaves e é mais curto de ler."""

    def __init__(self, nome="T1", estabelecimento="LOJA DE TESTE 01"):
        self.nome = nome
        self.estab = estabelecimento
        self.d = inv.le("terminal")[nome]

    def proxima_transacao(self):
        """Avança o contador até um valor válido (no máximo 10 bits 1, como
        manda a X9.24-1) e devolve o KSN."""
        ksn0 = int(self.d["ksn"], 16)
        c = self.d["contador"]
        while True:
            c += 1
            if bin(c).count("1") <= dukpt.MAX_UNS:
                break
        self.d["contador"] = c
        todos = inv.le("terminal")
        todos[self.nome] = self.d
        inv.grava("terminal", todos)
        return (ksn0 | c).to_bytes(dukpt.KSN_LEN, "big")

    def _chave(self, ksn, uso=None):
        k = dukpt.chave_transacao(bytes.fromhex(self.d["ipek"]), ksn)
        if uso is None:                                  # PIN
            return dukpt._xor(k, dukpt.VARIANTE_PIN)
        k = bytearray(k)
        for i in dukpt._VARIANTE[uso]:
            k[i] ^= 0xFF
        return bytes(k)

    def pin_block(self, ksn, pin, pan):
        """O PIN digitado sai em formato 0, sob a chave de PIN da transação."""
        return dukpt._tdes(self._chave(ksn), pinblock.claro0(pin, pan))

    def mac(self, ksn, dados, uso):
        return mac_tdes.retail_mac(self._chave(ksn, uso), dados, 1, 8)


class Caixa:
    """O caixa eletrônico CX1 do emissor: teclado de PIN cifrado, leitor
    biométrico (simulado), leitor de chip e o dispensador de notas.

    Modelo mestre/sessão: a TMK chegou por componentes; a TPK, a TAK e a TEK
    chegaram sob a TMK (K4, versão B). Todas 3DES, como a maior parte dos
    caixas do mercado. O arquivo app/dados/caixa.json faz o papel da memória
    segura do caixa."""

    NOME = "CX1"

    def __init__(self):
        self.d = inv.le("caixa")
        self.tpk = bytes.fromhex(self.d["TPK_CX1"]["chave"])
        self.tak = bytes.fromhex(self.d["TAK_CX1"]["chave"])
        self.tdk = bytes.fromhex(self.d["TEK_CX1"]["chave"])

    def proximo_stan(self):
        self.d["stan"] = self.d.get("stan", 0) % 999999 + 1
        inv.grava("caixa", self.d)
        return "%06d" % self.d["stan"]

    def pin_block(self, pin, pan):
        """O teclado cifra o PIN em formato 0 sob a TPK."""
        return pinblock.cifra0(self.tpk, pin, pan)

    def cifra_captura(self, stan, cap):
        """A captura vai cifrada sob a TEK, com o número da transação dentro:
        uma captura gravada não serve para outra transação. O enchimento vai
        a múltiplo de 16 bytes, e não de 8: a captura cruza uma zona AES
        adiante (ZEK_EB), e a tradução (C8) não muda o tamanho."""
        claro = stan.encode() + cap
        claro += b"\x00" * (-len(claro) % 16)
        iv = os.urandom(8)
        return iv, mac_tdes.cbc(self.tdk, iv, claro, True)

    def mac(self, dados):
        """Retail MAC (ISO 9797-1 algoritmo 3, preenchimento 1) sob a TAK."""
        return mac_tdes.retail_mac(self.tak, dados, 1, 8)
