#!/usr/bin/env python3
"""A porta host na Ethernet, na PLACA (fase 9, etapa 9.4).

    python3 host/porta_rede.py [--tcp 10.10.10.10:1500]

Confere, contra a placa, o que fecha a conexao da porta host
(fw/src/porta_host.c) e o prazo de 5 s, que a simulacao nao alcanca (o
relogio do firmware anda em tempo real nela, e 5 s simulados custariam cerca
de 30 h). O mesmo codigo e provado no PC por host/test_pilha.py.

  1. D0 responde, numa conexao, duas vezes
  2. opcode binario de console (GET_VERSION): a placa fecha sem responder
  3. LEN 0 e LEN maior que o limite: a placa fecha sem responder
  4. pedido comecado e nao terminado: a placa fecha entre 5 e 7 s depois
  5. depois de tudo, outra conexao abre e o D0 responde

Cada conexao entra no log de auditoria (hsmtool audit), com o motivo do
fechamento. Nao precisa da LMK, e nao mexe em chave nenhuma.
"""
import argparse
import socket
import struct
import sys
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

    s = conecta(a.tcp)
    caso("depois de tudo, outra conexao e o D0",
         (d0(s) or b"")[4:8] == b"D100")
    s.close()

    print("PASS" if falhas == 0 else "FALHOU: %d caso(s)" % falhas)
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
