#!/usr/bin/env python3
"""Fuzzing da pilha TCP/IP do firmware (fase 9, etapa 9.3).

Compila host/pilha/fuzz.c com o libFuzzer (clang), AddressSanitizer e
UndefinedBehaviorSanitizer, sobre a pilha do firmware (fw/src/rede.c,
fw/src/rede_eco.c e a uIP com os patches), gera o corpus inicial com o scapy
e roda o fuzzer.

  python3 host/fuzz_pilha.py -t 1800          30 minutos
  python3 host/fuzz_pilha.py --sem-patch -t 300
                                              a uIP original: o fuzzer TEM de
                                              achar defeito, senao ele nao
                                              serve para nada
  python3 host/fuzz_pilha.py --repro ARQUIVO  roda uma entrada achada

O corpus fica em build/fuzz_pilha/corpus (cresce de uma rodada para a
outra) e cada defeito achado em build/fuzz_pilha/achados/. O formato da
entrada e o que conta como defeito estao em host/pilha/fuzz.c.

Cada defeito achado vira patch em patches/uip/ e caso fixo em
host/test_pilha.py. O fuzzer acha; o teste fixo prova que continua corrigido.
"""
import argparse
import os
import shutil
import struct
import subprocess
import sys
import tempfile

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SAIDA = os.path.join(RAIZ, "build", "fuzz_pilha")

ISN = 0x11223344        # fixo no build do fuzzer (host/pilha/fuzz.c)


def compila(sem_patch, destino):
    uip = os.path.join(destino, "uip")
    if sem_patch:
        os.makedirs(uip, exist_ok=True)
        for f in ("uip.c", "uip.h", "uipopt.h", "uip_arch.h", "uip_arp.c",
                  "uip_arp.h", "timer.c", "timer.h", "clock.h"):
            shutil.copy(os.path.join(RAIZ, "third_party/uip/uip", f), uip)
    else:
        subprocess.run([os.path.join(RAIZ, "scripts/uip-prep.sh"), uip],
                       check=True)
    exe = os.path.join(destino, "fuzz")
    fw = os.path.join(RAIZ, "fw")
    subprocess.run(
        ["clang", "-g", "-O1", "-fsanitize=fuzzer,address,undefined",
         "-fno-sanitize-recover=undefined", "-DHSM_TESTE_ETH",
         "-Wno-everything",
         "-I", os.path.join(fw, "include"), "-I", uip,
         os.path.join(RAIZ, "host/pilha/fuzz.c"),
         os.path.join(fw, "src/rede.c"), os.path.join(fw, "src/rede_eco.c"),
         os.path.join(uip, "uip.c"), os.path.join(uip, "uip_arp.c"),
         os.path.join(uip, "timer.c"), "-o", exe],
        check=True)
    return exe


def registro(tipo, dados):
    return struct.pack(">BH", tipo, len(dados)) + dados


def corpus_inicial(d):
    from scapy.all import ARP, ICMP, IP, TCP, Raw, raw
    os.makedirs(d, exist_ok=True)
    pc, hsm = "10.10.10.1", "10.10.10.10"
    ip = lambda: IP(src=pc, dst=hsm)          # noqa: E731
    arp = raw(ARP(op=1, hwsrc="02:00:00:00:00:aa", psrc=pc, pdst=hsm))
    s = 1000
    h = ISN + 1
    sessoes = {
        "arp": [(1, arp)],
        "ping": [(1, arp), (4, raw(ip() / ICMP(type=8, id=1, seq=1) / Raw(b"x" * 32)))],
        "eco": [
            (1, arp),
            (4, raw(ip() / TCP(sport=40000, dport=1500, flags="S", seq=s,
                               options=[("MSS", 1460)]))),
            (4, raw(ip() / TCP(sport=40000, dport=1500, flags="A", seq=s + 1, ack=h))),
            (4, raw(ip() / TCP(sport=40000, dport=1500, flags="PA", seq=s + 1, ack=h) /
                    Raw(b"hello"))),
            (4, raw(ip() / TCP(sport=40000, dport=1500, flags="A", seq=s + 6, ack=h + 5))),
            (4, raw(ip() / TCP(sport=40000, dport=1500, flags="FA", seq=s + 6, ack=h + 5))),
            (3, b""),
        ],
        "retransmite": [
            (1, arp),
            (4, raw(ip() / TCP(sport=40001, dport=1500, flags="S", seq=s))),
            (4, raw(ip() / TCP(sport=40001, dport=1500, flags="A", seq=s + 1, ack=h))),
            (4, raw(ip() / TCP(sport=40001, dport=1500, flags="PA", seq=s + 1, ack=h) /
                    Raw(b"r" * 600))),
            (3, b"\x00" * 0), (3, b""), (3, b""),
        ],
        "opcoes": [
            (1, arp),
            (4, raw(ip() / TCP(sport=40002, dport=1500, flags="S", seq=s,
                               options=[("NOP", None), ("MSS", 536),
                                        ("WScale", 7), ("SAckOK", b""),
                                        ("Timestamp", (1, 0))]))),
            (4, raw(ip() / TCP(sport=40002, dport=1500, flags="A", seq=s + 1, ack=h,
                               options=[("Timestamp", (2, 0))]) / Raw(b"op"))),
        ],
        "rst": [
            (1, arp),
            (4, raw(ip() / TCP(sport=40003, dport=1500, flags="S", seq=s))),
            (4, raw(ip() / TCP(sport=40003, dport=1500, flags="A", seq=s + 1, ack=h))),
            (4, raw(ip() / TCP(sport=40003, dport=1500, flags="R", seq=s + 50))),
            (4, raw(ip() / TCP(sport=40003, dport=1500, flags="R", seq=s + 1))),
            (4, raw(ip() / TCP(sport=40004, dport=23, flags="S", seq=s))),
        ],
    }
    for nome, regs in sessoes.items():
        b = b"".join(registro(t, x) for t, x in regs)
        # (3, b"") anda o relogio: o campo n e o tempo
        b = b.replace(registro(3, b""), struct.pack(">BH", 3, 60))
        with open(os.path.join(d, nome), "wb") as f:
            f.write(b)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("-t", "--tempo", type=int, default=600,
                    help="segundos de fuzzing (padrao 600)")
    ap.add_argument("--sem-patch", action="store_true")
    ap.add_argument("--repro", help="roda uma entrada e sai")
    a = ap.parse_args()

    tmp = tempfile.mkdtemp()
    try:
        exe = compila(a.sem_patch, tmp)
        if a.repro:
            return subprocess.run([exe, a.repro]).returncode
        nome = "sem_patch" if a.sem_patch else "patch"
        corpus = os.path.join(SAIDA, "corpus" + ("_sem_patch" if a.sem_patch else ""))
        achados = os.path.join(SAIDA, "achados_" + nome)
        os.makedirs(achados, exist_ok=True)
        if not os.path.isdir(corpus) or not os.listdir(corpus):
            corpus_inicial(corpus)
        r = subprocess.run(
            ["nice", "-n", "19", exe, corpus,
             "-max_total_time=%d" % a.tempo, "-timeout=2",
             "-rss_limit_mb=768", "-max_len=8192",
             "-artifact_prefix=" + achados + "/", "-print_final_stats=1"],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        linhas = r.stdout.splitlines()
        with open(os.path.join(SAIDA, "ultima_%s.log" % nome), "w") as f:
            f.write(r.stdout)
        for ln in linhas:
            if ("DEFEITO" in ln or "ERROR:" in ln or "runtime error" in ln
                    or "Test unit written" in ln or "Done" in ln
                    or ln.startswith("stat::number_of_executed_units")
                    or ln.startswith("stat::peak_rss_mb")):
                print(ln)
        cov = [ln for ln in linhas if " cov: " in ln]
        if cov:
            print(cov[-1])
        print("achados: %d em %s" % (len(os.listdir(achados)), achados))
        return 1 if r.returncode != 0 else 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
