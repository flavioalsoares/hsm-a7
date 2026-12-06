#!/usr/bin/env python3
"""Coleta as amostras BRUTAS da fonte de ruído, para a SP 800-90B.

Precisa da placa com o bitstream de TESTE (make -C fw HSM_TESTE_TRNG=1000
image, e o build). Ver fw/src/trng_coleta.c: depois do boot, o firmware
escreve N retratos de 1024 amostras consecutivas ("s") e N retratos tirados
logo depois de religar a fonte ("r").

Este programa abre a UART, reconfigura a placa pelo JTAG (openFPGALoader
--reset, que recarrega da flash; ou espera o SW1, com --sem-reset), lê as
linhas e grava, em build/trng/:

  seq.bin    N x 1024 amostras, uma por byte (0 ou 1): o formato que o
             ea_non_iid lê com 1 bit por símbolo
  rst.bin    a matriz de reinício, N linhas x 1000 amostras (as 1000
             primeiras de cada retrato "r"), uma por byte: a do ea_restart
  coleta.txt as linhas como vieram, para conferir

A ordem dos bits é a da fonte: o primeiro hexa da linha traz as quatro
amostras mais antigas, a mais antiga no bit mais alto (tb_trng_coleta).
"""

import argparse
import os
import subprocess
import sys
import time

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.dirname(AQUI)
sys.path.insert(0, os.path.join(RAIZ, "host"))

import serial              # noqa: E402
import hsmtool             # noqa: E402

REINICIO_N = 1000          # amostras por reinício (SP 800-90B, 3.1.4)


def bits(hexa):
    """256 hexas -> 1024 amostras, na ordem em que a fonte as produziu."""
    v = bytes.fromhex(hexa)
    if len(v) != 128:
        raise ValueError("retrato com %d bytes" % len(v))
    return bytes((b >> (7 - i)) & 1 for b in v for i in range(8))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--port", default=None)
    ap.add_argument("--saida", default=os.path.join(RAIZ, "build", "trng"))
    ap.add_argument("--sem-reset", action="store_true",
                    help="não reconfigura pelo JTAG: aperte o SW1")
    ap.add_argument("--prazo", type=float, default=300.0,
                    help="segundos sem linha nova até desistir")
    a = ap.parse_args()

    porta = a.port or hsmtool.default_port()
    if porta is None:
        sys.exit("nenhuma porta serial do HSM")
    os.makedirs(a.saida, exist_ok=True)
    u = serial.Serial(porta, 115200, timeout=1.0)
    u.reset_input_buffer()

    if a.sem_reset:
        print("aperte o SW1 (reset) na placa")
    else:
        cabo = os.environ.get("CABLE", "digilent_hs2")
        freq = os.environ.get("CABLE_FREQ", "1000000")
        r = subprocess.run(["openFPGALoader", "-c", cabo, "--freq", freq,
                            "--reset"], capture_output=True)
        if r.returncode != 0:
            sys.exit("openFPGALoader --reset falhou (%d)" % r.returncode)
        print("placa reconfigurada pela flash; esperando a coleta")

    seq, rst, brutas = [], [], []
    esperado = None
    status = None
    ultimo = time.monotonic()
    t0 = None
    while True:
        ln = u.readline()
        if not ln:
            if time.monotonic() - ultimo > a.prazo:
                sys.exit("sem linha há %.0f s; coletadas %d + %d"
                         % (a.prazo, len(seq), len(rst)))
            continue
        ultimo = time.monotonic()
        s = ln.decode("ascii", "replace").strip()
        if not s:
            continue
        brutas.append(s)
        if s.startswith("[trng] seq "):
            esperado = int(s.split()[-1])
            t0 = time.monotonic()
        elif s.startswith("s ") and esperado:
            seq.append(bits(s[2:]))
        elif s.startswith("r ") and esperado:
            rst.append(bits(s[2:])[:REINICIO_N])
        elif s.startswith("[trng] status "):
            status = int(s.split()[-1], 16)
        elif s == "[trng] fim":
            break
        elif "FALHA" in s:
            sys.exit("o firmware avisou: " + s)
        if esperado and (len(seq) + len(rst)) % 100 == 0 and s[:2] in ("s ", "r "):
            print("  %d de %d retratos" % (len(seq) + len(rst), 2 * esperado))

    if len(seq) != esperado or len(rst) != esperado:
        sys.exit("vieram %d + %d retratos, e o firmware anunciou %d + %d"
                 % (len(seq), len(rst), esperado, esperado))

    with open(os.path.join(a.saida, "seq.bin"), "wb") as f:
        f.write(b"".join(seq))
    with open(os.path.join(a.saida, "rst.bin"), "wb") as f:
        f.write(b"".join(rst))
    with open(os.path.join(a.saida, "coleta.txt"), "w") as f:
        f.write("\n".join(brutas) + "\n")

    n = len(seq) * 1024
    uns = sum(sum(x) for x in seq)
    print("seq.bin: %d amostras, %.4f de uns" % (n, uns / n))
    print("rst.bin: %d x %d" % (len(rst), REINICIO_N))
    print("TRNG_STATUS no fim: 0x%02X (RCT retido %s, APT retido %s)"
          % (status, "SIM" if status & 0x40 else "não",
             "SIM" if status & 0x80 else "não"))
    print("coleta em %.0f s" % (time.monotonic() - t0))
    return 0


if __name__ == "__main__":
    sys.exit(main())
