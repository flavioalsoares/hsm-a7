#!/usr/bin/env python3
"""A pilha do firmware contra o TCP do Linux, por uma interface tap
(fase 9, etapa 9.3).

PRECISA DE ROOT, num terminal de verdade:

    sudo python3 scripts/pilha_tap.py

Cria a interface virtual hsmtap0 com 192.168.77.1/24 e liga a ela a pilha
do firmware compilada para o PC (host/pilha/pc.c, a uIP de build/uip/ com
os patches, AddressSanitizer ligado), no IP 192.168.77.10. Usa outra
sub-rede para nao colidir com a rede de bancada (10.10.10.0/24, no enp3s0).
Nenhuma placa participa.

Depois, do lado do Linux, com as ferramentas do sistema:
  1. ping: 5 ecos
  2. TCP na porta 1500: eco de 1, 100, 1460, 1461, 5000 e 65536 bytes
     aleatorios, cada um numa conexao
  3. 50 conexoes seguidas, abrir, 64 bytes, fechar
  4. porta 23: conexao recusada (RST)

host/test_pilha.py prova os casos de borda e os ataques, quadro a quadro,
contra o scapy. Este prova a outra metade: que a pilha conversa com um TCP
de verdade (retransmissao, janela, fechamento), como o do PC da bancada.
No fim, a interface some.
"""
import fcntl
import os
import random
import select
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TAP = "hsmtap0"
IP_PC = "192.168.77.1"
IP_HSM = "192.168.77.10"
PORTA = 1500

TUNSETIFF = 0x400454CA
IFF_TAP = 0x0002
IFF_NO_PI = 0x1000


def compila(d):
    uip = os.path.join(d, "uip")
    subprocess.run([os.path.join(RAIZ, "scripts/uip-prep.sh"), uip], check=True)
    exe = os.path.join(d, "pilha")
    fw = os.path.join(RAIZ, "fw")
    subprocess.run(
        ["gcc", "-g", "-O1", "-fsanitize=address,undefined",
         "-fno-sanitize-recover=all", "-DHSM_TESTE_ETH",
         "-I", os.path.join(fw, "include"), "-I", uip,
         os.path.join(RAIZ, "host/pilha/pc.c"),
         os.path.join(fw, "src/rede.c"), os.path.join(fw, "src/rede_eco.c"),
         os.path.join(uip, "uip.c"), os.path.join(uip, "uip_arp.c"),
         os.path.join(uip, "timer.c"), "-o", exe],
        check=True, stderr=subprocess.DEVNULL)
    return exe


class Ponte(threading.Thread):
    """Leva quadros da tap para a pilha e da pilha para a tap, e anda o
    relogio da pilha com o relogio de verdade."""

    def __init__(self, tap, exe):
        super().__init__(daemon=True)
        self.tap = tap
        self.p = subprocess.Popen([exe, IP_HSM], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.buf = b""
        self.t0 = time.monotonic()
        self.erro = None
        self.para = False
        self.quadros = [0, 0]

    def cmd(self, linha):
        self.p.stdin.write(linha + b"\n")
        self.p.stdin.flush()
        while True:
            while b"\n" not in self.buf:
                r, _, _ = select.select([self.p.stdout], [], [], 5)
                if not r:
                    raise RuntimeError("a pilha nao respondeu em 5 s")
                b = os.read(self.p.stdout.fileno(), 65536)
                if not b:
                    raise RuntimeError("a pilha morreu: " +
                                       self.p.stderr.read().decode()[-400:])
                self.buf += b
            ln, self.buf = self.buf.split(b"\n", 1)
            if ln == b".":
                return
            if ln.startswith(b"S "):
                os.write(self.tap, bytes.fromhex(ln[2:].decode()))
                self.quadros[1] += 1

    def run(self):
        try:
            while not self.para:
                ms = int((time.monotonic() - self.t0) * 1000)
                self.cmd(b"T %d" % ms)
                r, _, _ = select.select([self.tap], [], [], 0.005)
                if r:
                    q = os.read(self.tap, 2048)
                    if 14 <= len(q) <= 1514:
                        self.quadros[0] += 1
                        self.cmd(b"E " + q.hex().encode())
                else:
                    self.cmd(b"P")
        except Exception as e:  # noqa: BLE001
            self.erro = str(e)

    def fecha(self):
        self.para = True
        self.join(timeout=2)
        self.p.kill()
        self.p.wait()


def eco(n, rnd):
    dados = bytes(rnd.getrandbits(8) for _ in range(n))
    with socket.create_connection((IP_HSM, PORTA), timeout=10) as s:
        s.sendall(dados)
        volta = b""
        while len(volta) < n:
            b = s.recv(65536)
            if not b:
                break
            volta += b
        s.shutdown(socket.SHUT_WR)
        resto = s.recv(16)
    return volta == dados and resto == b""


def main():
    if os.geteuid() != 0:
        print("precisa de root: sudo python3 scripts/pilha_tap.py")
        return 2
    d = tempfile.mkdtemp()
    tap = None
    ponte = None
    falhas = 0
    try:
        exe = compila(d)
        tap = os.open("/dev/net/tun", os.O_RDWR)
        fcntl.ioctl(tap, TUNSETIFF,
                    struct.pack("16sH", TAP.encode(), IFF_TAP | IFF_NO_PI))
        subprocess.run(["ip", "addr", "add", IP_PC + "/24", "dev", TAP], check=True)
        subprocess.run(["ip", "link", "set", TAP, "up"], check=True)
        ponte = Ponte(tap, exe)
        ponte.start()
        time.sleep(0.5)

        r = subprocess.run(["ping", "-c", "5", "-i", "0.2", "-W", "2", "-I", TAP,
                            IP_HSM], capture_output=True, text=True)
        ok = r.returncode == 0 and " 0% packet loss" in r.stdout
        print("ping 5 ecos                 %s" % ("ok" if ok else "FALHA\n" + r.stdout))
        falhas += not ok

        rnd = random.Random(93)
        for n in (1, 100, 1460, 1461, 5000, 65536):
            t = time.monotonic()
            ok = eco(n, rnd)
            print("eco TCP de %-6d bytes      %s  (%.2f s)" %
                  (n, "ok" if ok else "FALHA", time.monotonic() - t))
            falhas += not ok

        t = time.monotonic()
        boas = sum(eco(64, rnd) for _ in range(50))
        print("50 conexoes seguidas        %s  (%d de 50, %.1f s)" %
              ("ok" if boas == 50 else "FALHA", boas, time.monotonic() - t))
        falhas += boas != 50

        try:
            socket.create_connection((IP_HSM, 23), timeout=5).close()
            print("porta 23                    FALHA: conectou")
            falhas += 1
        except ConnectionRefusedError:
            print("porta 23                    ok (recusada)")

        if ponte.erro:
            print("PONTE: " + ponte.erro)
            falhas += 1
        print("quadros: %d entraram, %d sairam" % tuple(ponte.quadros))
    finally:
        if ponte is not None:
            ponte.fecha()
        if tap is not None:
            os.close(tap)
        shutil.rmtree(d, ignore_errors=True)
    print("%s" % ("PASS" if falhas == 0 else "FAIL -- %d falha(s)" % falhas))
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
