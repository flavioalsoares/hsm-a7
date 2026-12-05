#!/usr/bin/env python3
"""Fase 10, etapa 10.3: uma compra com cartão, de ponta a ponta (ato 4).

Uso:

    python3 app/compra.py --cartao 9010 --valor 25.90
    python3 app/compra.py --cartao 9010 --valor 25.90 --pin 0000   # PIN errado

`--cartao` são os 4 últimos dígitos de um cartão emitido (app/emissor.py).
Sem `--pin`, o portador digita o PIN certo.

O caminho:

    terminal T1 --0200--> adquirente --0200--> bandeira --0200--> emissor
                <-0210--             <-0210--           <-0210--

No terminal: o chip calcula o ARQC; o PIN sai em PIN block DUKPT; o pedido
leva MAC DUKPT. No adquirente: M4 e P2. Na bandeira: P0. No emissor: M0, A0,
V6, saldo e o ARPC (A0). Na volta: M6 no adquirente; o terminal confere o MAC
e o chip confere o ARPC.

Cada chamada ao HSM aparece no fim, com quem chamou e o tempo.
"""

import argparse
import datetime
import os
import sys

import hsm
import inventario as inv
from adquirente import Adquirente
from bandeira import Bandeira
from emissor import Emissor
from equipamentos import Chip, Terminal
from mensagens import RESPOSTAS, codifica, mostra

import dukpt


def bcd(n, digitos):
    return bytes.fromhex(("%0*d" % (digitos, n)))


def compra(final4, centavos, pin=None, log=print):
    """Faz uma compra. Devolve o código de resposta (campo 39)."""
    carteira = inv.le("carteira")
    pans = [p for p in carteira if p.endswith(final4)]
    if len(pans) != 1:
        raise ValueError("cartão terminado em %s: %d na carteira"
                         % (final4, len(pans)))
    pan = pans[0]
    cartao = carteira[pan]
    pin = pin if pin is not None else cartao["pin"]

    emissor = Emissor()
    bandeira = Bandeira({pan[:6]: emissor}, log=log)
    adquirente = Adquirente(bandeira, log=log)
    term = Terminal()
    chip = Chip(cartao["chip"])

    # -- no terminal --------------------------------------------------------
    log("== terminal %s, %s: R$ %.2f, cartão **** %s"
        % (term.nome, term.estab, centavos / 100, pan[-4:]))
    hoje = datetime.date.today()
    dados = (bcd(centavos, 12) + bytes.fromhex("0986")
             + bcd(int(hoje.strftime("%y%m%d")), 6) + os.urandom(4))
    atc, arqc = chip.arqc(dados)
    log("  chip: ATC %d, ARQC %s" % (int.from_bytes(atc, "big"),
                                     arqc.hex().upper()))
    ksn = term.proxima_transacao()
    pb = term.pin_block(ksn, pin, pan)
    log("  terminal: PIN digitado -> PIN block formato 0 sob a chave DUKPT "
        "da transação (KSN %s)" % ksn.hex().upper())
    msg = {"mti": "0200", "2": pan, "3": "000000", "4": "%012d" % centavos,
           "11": "%06d" % (term.d["contador"] % 1000000),
           "14": cartao["validade"], "22": "051", "23": cartao["psn"],
           "41": term.nome, "42": term.estab, "52": pb.hex().upper(),
           "53": ksn.hex().upper(),
           "55": "%s:%s:%s" % (atc.hex().upper(), dados.hex().upper(),
                               arqc.hex().upper())}
    msg["64"] = term.mac(ksn, codifica(msg),
                         dukpt.MAC_PEDIDO).hex().upper()
    mostra(msg, "terminal -> adquirente", log)

    # -- a rede -------------------------------------------------------------
    resp = adquirente.recebe(msg)
    mostra(resp, "adquirente -> terminal", log)

    # -- de volta ao terminal ---------------------------------------------
    codigo = resp["39"]
    mac_ok = (term.mac(ksn, codifica(resp), dukpt.MAC_RESPOSTA).hex().upper()
              == resp["64"])
    log("  terminal: MAC da resposta %s" % ("confere" if mac_ok
                                            else "NÃO confere"))
    if not mac_ok:
        codigo = "63"
    elif "55" in resp:
        arpc_ok = chip.confere_arpc(atc, arqc, codigo.encode(),
                                    bytes.fromhex(resp["55"]))
        log("  chip: ARPC %s" % ("confere: a resposta veio do emissor"
                                 if arpc_ok else "NÃO confere"))
        if not arpc_ok:
            codigo = "05"
    carteira = inv.le("carteira")
    carteira[pan]["chip"] = chip.d          # o chip guarda o ATC novo
    inv.grava("carteira", carteira)
    log("== %s: %s" % (codigo, RESPOSTAS.get(codigo, "?").upper()))
    return codigo


def main(argv=None):
    ap = argparse.ArgumentParser(description="uma compra (fase 10, ato 4)")
    ap.add_argument("--cartao", required=True,
                    help="os 4 últimos dígitos do cartão")
    ap.add_argument("--valor", required=True, help="em reais, ex. 25.90")
    ap.add_argument("--pin", default=None,
                    help="o PIN digitado (padrão: o do portador)")
    a = ap.parse_args(argv)
    try:
        codigo = compra(a.cartao, round(float(a.valor) * 100), a.pin)
    except ValueError as e:
        print(e)
        return 2
    print()
    print("chamadas ao HSM:")
    for r in hsm.REGISTRO:
        print("  %-11s %s  %s  %6.1f ms"
              % (r["quem"], r["comando"],
                 "ok" if r["erro"] in (0, None) else "%02d" % r["erro"],
                 r["ms"]))
    return 0 if codigo == "00" else 1


if __name__ == "__main__":
    sys.exit(main())
