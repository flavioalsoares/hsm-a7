#!/usr/bin/env python3
"""Regressao na PLACA: todos os testes de bancada, um veredito.

    python3 host/regressao.py --lmk <LMK em hex>
    python3 host/regressao.py --lmk <LMK em hex> --rapido

Roda, pela serial, os comandos de teste que ja existem no hsmtool.py e no
hsmhost.py, e confere o resultado de cada um. A placa roda em tempo real:
o que leva horas na simulacao leva minutos aqui.

QUANDO USAR (decisao do usuario, 2026-11-14; ver CLAUDE.md):

  - mudanca so de firmware: o testbench novo e os que cobrem o codigo
    alterado passam na simulacao, a placa e gravada, e ESTE script e a
    regressao do resto;
  - mudanca de RTL, e fim de fase: a suite completa na simulacao vem
    antes, e este script roda depois.

O QUE ELE NAO COBRE, e so a simulacao cobre:

  - falhas provocadas: fonte de entropia travada, tensao fora da faixa,
    perda de lock, flash corrompida, POST reprovado;
  - sinais internos: tempo constante do multiplicador, apagamento das
    memorias do coprocessador;
  - o que pede os dois botoes: cerimonia, ZEROIZE, e a recusa "antes da
    cerimonia". O script exige a placa ja em OPERATIONAL.

⚠ PRECISA DA LMK, para o Python abrir os key blocks e conferir as contas.
E a LMK de desenvolvimento desta placa. Um host de verdade nunca a tem.

⚠ O `post` zera a BRAM e restaura da flash. O script grava registros no
log de auditoria. Nao apaga chave nenhuma.

Os comandos ASCII vao pela Ethernet, direto ao IP da placa (--tcp, padrao
10.10.10.10:1500), e o console vai pela serial. Desde a D4 da fase 9 a UART
recusa o ASCII.
"""

import argparse
import os
import subprocess
import sys
import time

AQUI = os.path.dirname(os.path.abspath(__file__))


def roda(args, prazo):
    """(codigo de saida, saida inteira) de um comando do host."""
    try:
        p = subprocess.run([sys.executable] + args, cwd=AQUI, timeout=prazo,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True)
        return p.returncode, p.stdout
    except subprocess.TimeoutExpired as e:
        return -1, (e.stdout or "") + "\n(passou do prazo de %d s)" % prazo


def main(argv=None):
    ap = argparse.ArgumentParser(description="regressao na placa")
    ap.add_argument("--lmk", required=True,
                    help="LMK em hex (a de desenvolvimento desta placa)")
    ap.add_argument("--rapido", action="store_true",
                    help="menos voltas em cada teste")
    ap.add_argument("--porta", default=None, help="porta serial")
    ap.add_argument("--tcp", default="10.10.10.10:1500", metavar="IP:PORTA",
                    help="a porta host da placa (padrao 10.10.10.10:1500)")
    a = ap.parse_args(argv)

    porta = ["--port", a.porta] if a.porta else []
    tool = ["hsmtool.py"] + porta
    host = ["hsmhost.py", "--tcp", a.tcp]
    n = (lambda cheio, curto: str(curto if a.rapido else cheio))

    # (nome, comando, prazo em s, textos que a saida TEM de conter)
    passos = [
        ("ping", tool + ["ping"], 20, ["PONG"]),
        ("estado OPERATIONAL", tool + ["version"], 20, ["OPERATIONAL"]),
        ("firmware gravado = fw/elf.bin", tool + ["build"], 30, ["CONFERE"]),
        ("POST", tool + ["post"], 60, ["POST: OK"]),
        ("sensores, antes", tool + ["env"], 20,
         ["agora       : nada", "retido      : nada"]),
        # So leitura: gravar mudaria a rede da placa a cada regressao. O
        # NET_SET e provado no tb_eth_tcp.
        ("configuracao de rede (NET_READ)", tool + ["net-show"], 20,
         ["em vigor", "MAC      : 02:48:53:4D:00:01"]),
        # GEN_COMPONENT pede os botoes: aqui so as recusas. O par invalido
        # e recusado antes do dual control; o par valido, sem os botoes,
        # e NOT_AUTHORIZED. A geracao com os botoes e o tb_gera_comp.
        ("GEN_COMPONENT: par invalido",
         tool + ["raw", "--op", "0x83", "--payload", "5420"], 20,
         ["0x11 BAD_PARAM"]),
        ("GEN_COMPONENT: sem os botoes",
         tool + ["raw", "--op", "0x83", "--payload", "4120"], 20,
         ["0x21 NOT_AUTHORIZED"]),
        ("porta host", host + ["diag"], 20, ["OPERATIONAL"]),
        ("porta host na rede: recusas, prazos de 5 s e 60 s, robustez",
         ["porta_rede.py", "--tcp", a.tcp], 150, ["PASS"]),
        ("chaves simetricas (K0 K2 K4 K6 C0 C2 M0 M2)",
         host + ["confere", "--lmk", a.lmk, "-n", n(50, 5)], 900,
         ["voltas conferidas"]),
        ("chaves 3DES, KEK 3DES e dados e MAC 3DES (K0 K2 K4 K6 C0 C2 M0 M2)",
         host + ["tdes-confere", "--lmk", a.lmk, "-n", n(10, 2)], 600,
         ["voltas conferidas"]),
        ("traducao de dados entre chaves AES e 3DES (C8)",
         host + ["dados-confere", "--lmk", a.lmk, "-n", n(3, 1)], 600,
         ["voltas conferidas"]),
        ("traducao de PIN (P0), formatos 4 e 0",
         host + ["pin-confere", "--lmk", a.lmk, "-n", n(50, 9)], 900,
         ["voltas conferidas"]),
        ("verificacao de PIN (V0 V2 V4 V6), offset e PVV",
         host + ["pinv-confere", "--lmk", a.lmk, "-n", n(24, 6)], 900,
         ["voltas conferidas"]),
        ("CVV, CVV2 e iCVV (W0 W2)",
         host + ["cvv-confere", "--lmk", a.lmk, "-n", n(16, 4)], 900,
         ["voltas conferidas"]),
        ("DUKPT TDES e AES (P2 I0 M4 M6 C4 C6), valores publicados e terminais",
         host + ["dukpt-confere", "--lmk", a.lmk, "-n", n(10, 3)], 900,
         ["anexo A.4", "voltas TDES conferidas", "voltas AES conferidas"]),
        ("ARQC e ARPC (A0 A2), valores publicados e chip de teste",
         host + ["arqc-confere", "--lmk", a.lmk, "-n", n(10, 3)], 900,
         ["valores publicados", "recusas conferidas", "voltas conferidas"]),
        ("ECDSA, vetores do CAVP (E4, E2)",
         host + ["ecdsa-cavp", "--lmk", a.lmk], 300,
         ["do CAVP conferidos", "E2 2: assinatura com a chave do CAVP confere"]),
        ("ECDSA, pares gerados (E0 E2 E4)",
         host + ["ecdsa-confere", "-n", n(10, 2)], 600,
         ["3 assinaturas conferidas"]),
        ("RSA, vetores do CAVP (R4, R2)",
         host + ["rsa-cavp", "--lmk", a.lmk], 300,
         ["10 vetores do CAVP conferidos",
          "R2 2: assinatura com a chave do CAVP confere"]),
        ("RSA, pares gerados (R0 R2 R4)",
         host + ["rsa-confere", "-n", n(3, 1)], 900,
         ["3 assinaturas conferidas"]),
        ("PKCS#8 nos dois sentidos (R0 R2 R4 E0 E2 E4)",
         host + ["pkcs8-confere", "--lmk", a.lmk, "-n", n(3, 1)], 900,
         ["voltas conferidas"]),
        ("log de auditoria", tool + ["audit"], 300, ["proximo seq"]),
        # O erro grave (dupla execucao discordou) fica retido ate o boot:
        # se algum teste acima o provocou, aparece aqui.
        ("sensores e erro grave, depois", tool + ["env"], 20,
         ["agora       : nada", "retido      : nada"]),
        ("POST, depois", tool + ["post"], 60, ["POST: OK"]),
    ]

    falhas = []
    t_total = time.time()
    for nome, cmd, prazo, exige in passos:
        t0 = time.time()
        rc, saida = roda(cmd, prazo)
        faltou = [e for e in exige if e not in saida]
        ok = (rc == 0) and not faltou
        print("  %-5s %-46s %6.1f s" % ("ok" if ok else "FALHA", nome,
                                         time.time() - t0), flush=True)
        if not ok:
            falhas.append(nome)
            print("        codigo de saida %d" % rc)
            for e in faltou:
                print("        faltou na saida: %r" % e)
            for linha in saida.strip().splitlines()[-12:]:
                print("        | " + linha)
            # Sem comunicacao ou fora de OPERATIONAL, o resto nao diz nada.
            if nome in ("ping", "estado OPERATIONAL"):
                print("        (parei aqui: sem isso o resto nao roda)")
                break

    print()
    print("tempo total: %.0f s" % (time.time() - t_total))
    if falhas:
        print("FALHOU: %d passo(s): %s" % (len(falhas), ", ".join(falhas)))
        return 1
    print("PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
