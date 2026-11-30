#!/usr/bin/env python3
"""eth_diag.py -- lado do PC do diagnostico da Ethernet (fase 9, etapa 9.1).

Manda quadros Ethernet brutos com EtherType 0x88B5 pela placa de rede do PC e
confere o eco do bitstream de diagnostico (rtl/diag/eth_diag_top.v): destino =
MAC do PC, origem = 02:48:53:4D:00:01, carga igual.

Precisa de socket bruto (AF_PACKET), isto e, root ou CAP_NET_RAW. Na bancada:

    sudo python3 scripts/eth_diag.py enp3s0
    sudo python3 scripts/eth_diag.py enp3s0 -n 1000

Ligue a placa direto na placa de rede do PC, com cabo; nao use a rede da casa
(o diagnostico nao fala IP, e o trafego de broadcast so atrapalha).
A linha "ETH-DIAG ..." da UART mostra os contadores do lado da placa.
"""
import argparse
import os
import socket
import sys
import time

ETYPE = 0x88B5
MAC_DIAG = bytes.fromhex("02 48 53 4D 00 01".replace(" ", ""))


def mac_da_interface(ifname):
    with open("/sys/class/net/%s/address" % ifname) as f:
        return bytes.fromhex(f.read().strip().replace(":", ""))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("ifname", help="placa de rede ligada a placa (ex.: enp3s0)")
    ap.add_argument("-n", type=int, default=100, help="quadros (padrao 100)")
    ap.add_argument("--timeout", type=float, default=0.5,
                    help="espera por eco, em segundos")
    a = ap.parse_args()

    meu = mac_da_interface(a.ifname)
    s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(ETYPE))
    s.bind((a.ifname, ETYPE))
    s.settimeout(a.timeout)

    ok = perdidos = errados = 0
    t0 = time.time()
    for i in range(a.n):
        # tamanhos variados: do minimo (46 de carga) ate 1500
        tam = 46 + (i * 97) % (1500 - 46 + 1)
        carga = i.to_bytes(4, "big") + os.urandom(tam - 4)
        q = MAC_DIAG + meu + ETYPE.to_bytes(2, "big") + carga
        s.send(q)
        fim = time.time() + a.timeout
        while True:
            try:
                r = s.recv(2048)
            except socket.timeout:
                perdidos += 1
                print("quadro %d (%d bytes): sem eco" % (i, len(q)))
                break
            if r[6:12] != MAC_DIAG:
                if time.time() > fim:
                    perdidos += 1
                    break
                continue                      # o proprio quadro, ou outro
            esperado = meu + MAC_DIAG + q[12:]
            if r[:len(esperado)] == esperado:
                ok += 1
            else:
                errados += 1
                print("quadro %d: eco diferente" % i)
            break
    dt = time.time() - t0
    print("%d de %d ecos certos, %d sem eco, %d diferentes, em %.2f s"
          % (ok, a.n, perdidos, errados, dt))
    return 0 if ok == a.n else 1


if __name__ == "__main__":
    sys.exit(main())
