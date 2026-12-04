#!/usr/bin/env python3
"""A porta host na Ethernet, na PLACA (fase 9, etapas 9.4 e 9.5).

    python3 host/porta_rede.py [--tcp 10.10.10.10:1500] [--sem-ociosa]

Confere, contra a placa, o que fecha a conexao da porta host
(fw/src/porta_host.c), o prazo de 5 s e o de inatividade, de 60 s, que a
simulacao nao alcanca (o relogio do firmware anda em tempo real nela, e 5 s
simulados custariam cerca de 30 h). O mesmo codigo e provado no PC por
host/test_pilha.py.

  1. D0 responde, numa conexao, duas vezes
  2. opcode binario de console (GET_VERSION): a placa fecha sem responder
  3. LEN 0 e LEN maior que o limite: a placa fecha sem responder
  4. pedido comecado e nao terminado: a placa fecha entre 5 e 7 s depois
  5. segunda conexao com a primeira aberta: nao abre; abre quando a
     primeira fecha, e e atendida (etapa 9.5)
  6. o cliente cai no meio de um pedido (RST): a conexao seguinte e
     atendida, sem sobra do pedido anterior (9.5)
  7. rajada de 2000 broadcasts UDP com uma conexao aberta: o D0 seguinte
     responde (9.5)
  8. conexao ociosa: a placa fecha entre 60 e 62 s depois, sem resposta
     (9.5; --sem-ociosa pula este, que leva um minuto)
  9. depois de tudo, outra conexao abre e o D0 responde

Cada conexao entra no log de auditoria (hsmtool audit), com o motivo do
fechamento. Nao precisa da LMK, e nao mexe em chave nenhuma.
"""
import argparse
import socket
import struct
import sys
import threading
import time

CMD_MAX_LEN = 3073


def conecta(destino, prazo=5.0):
    host, porta = destino.rsplit(":", 1)
    return socket.create_connection((host, int(porta)), timeout=prazo)


def le_tudo(s, n):
    buf = b""
    while len(buf) < n:
        c = s.recv(n - len(buf))
        if not c:
            return None
        buf += c
    return buf


def d0(s):
    msg = b"0000D0"
    s.sendall(struct.pack(">H", len(msg)) + msg)
    cab = le_tudo(s, 2)
    if cab is None:
        return None
    return le_tudo(s, struct.unpack(">H", cab)[0])


def fechou_sem_resposta(s, prazo):
    """(fechou, segundos): espera o fim da conexao sem dado nenhum."""
    t0 = time.time()
    s.settimeout(prazo)
    try:
        r = s.recv(1)
    except socket.timeout:
        return False, time.time() - t0
    except ConnectionResetError:
        return True, time.time() - t0
    return (r == b""), time.time() - t0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--tcp", default="10.10.10.10:1500")
    ap.add_argument("--sem-ociosa", action="store_true",
                    help="pula o prazo de inatividade (60 s)")
    a = ap.parse_args(argv)
    falhas = 0

    def caso(nome, ok, detalhe=""):
        nonlocal falhas
        print("%-44s %s%s" % (nome, "ok" if ok else "FALHA",
                              ("  " + detalhe) if detalhe else ""))
        falhas += not ok

    s = conecta(a.tcp)
    r1, r2 = d0(s), d0(s)
    caso("D0 duas vezes na mesma conexao",
         r1 is not None and r1[4:8] == b"D100" and r2 == r1,
         repr(r1[:8]) if r1 else "sem resposta")
    s.close()

    s = conecta(a.tcp)
    s.sendall(struct.pack(">HB", 5, 0x02) + b"\0" * 4)
    ok, t = fechou_sem_resposta(s, 3.0)
    caso("opcode binario: fecha sem responder", ok, "%.2f s" % t)
    s.close()

    for n in (0, CMD_MAX_LEN + 1):
        s = conecta(a.tcp)
        s.sendall(struct.pack(">H", n) + b"0000D0")
        ok, t = fechou_sem_resposta(s, 3.0)
        caso("LEN %d: fecha sem responder" % n, ok, "%.2f s" % t)
        s.close()

    s = conecta(a.tcp)
    s.sendall(struct.pack(">H", 10) + b"0000")
    ok, t = fechou_sem_resposta(s, 10.0)
    caso("pedido incompleto: fecha entre 5 e 7 s", ok and 5.0 <= t <= 7.0,
         "%.2f s" % t)
    s.close()

    # 5. segunda conexao: o SYN recebe silencio enquanto a primeira esta
    # aberta; o Linux o repete, e ela abre quando a primeira fecha
    s1 = conecta(a.tcp)
    d0(s1)
    res = {}

    def segunda():
        t0 = time.time()
        try:
            s2 = conecta(a.tcp, prazo=20.0)
            res["t"] = time.time() - t0
            res["d0"] = d0(s2)
            s2.close()
        except OSError as e:
            res["erro"] = str(e)

    th = threading.Thread(target=segunda)
    th.start()
    time.sleep(2.0)
    aberta_antes = "t" in res
    s1.close()
    th.join(25.0)
    caso("segunda conexao: espera a primeira fechar",
         not aberta_antes and (res.get("d0") or b"")[4:8] == b"D100"
         and res.get("t", 0) >= 2.0,
         "abriu em %.1f s" % res["t"] if "t" in res else res.get("erro", "nao abriu"))

    # 6. RST no meio do pedido
    s = conecta(a.tcp)
    s.sendall(struct.pack(">H", 40) + b"0000K2" + b"v" * 10)
    time.sleep(0.2)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
    s.close()
    time.sleep(0.2)
    s = conecta(a.tcp)
    r = d0(s)
    caso("RST no meio do pedido: a seguinte e atendida",
         (r or b"")[4:8] == b"D100", repr((r or b"")[:8]))
    s.close()

    # 7. rajada de broadcast UDP com a conexao aberta
    s = conecta(a.tcp)
    rede = a.tcp.rsplit(":", 1)[0].rsplit(".", 1)[0] + ".255"
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    u.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    t0 = time.time()
    for k in range(2000):
        u.sendto(b"rajada %04d " % k + b"n" * 40, (rede, 137))
    u.close()
    dt = time.time() - t0
    r = d0(s)
    caso("rajada de 2000 broadcasts: o D0 responde",
         (r or b"")[4:8] == b"D100", "rajada em %.2f s" % dt)
    s.close()

    # 8. prazo de inatividade
    if not a.sem_ociosa:
        s = conecta(a.tcp)
        ok, t = fechou_sem_resposta(s, 70.0)
        caso("conexao ociosa: fecha entre 60 e 62 s", ok and 60.0 <= t <= 62.0,
             "%.2f s" % t)
        s.close()

    s = conecta(a.tcp)
    caso("depois de tudo, outra conexao e o D0",
         (d0(s) or b"")[4:8] == b"D100")
    s.close()

    print("PASS" if falhas == 0 else "FALHOU: %d caso(s)" % falhas)
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
