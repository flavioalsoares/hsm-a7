#!/usr/bin/env python3
"""Cutoffs dos health tests da SP 800-90B, calculados.

Este arquivo existe para que os numeros em rtl/crypto/hsm_health.v e em
fw/include/hsm_cfs.h tenham PROCEDENCIA. A regra do projeto e nao escrever
vetor nem constante "de memoria" (CLAUDE.md); tabela de norma lembrada de
cabeca e a mesma coisa com outro nome, e um cutoff errado nao aparece em
teste nenhum -- ele so aparece em campo, ou desligando um HSM saudavel, ou
deixando passar entropia degradada.

Rodar:  python3 scripts/health-cutoffs.py

  RCT (secao 4.4.1)
      C = 1 + ceil(-log2(alpha) / H)

  APT (secao 4.4.2)
      W = 1024 para fonte binaria
      C = menor inteiro tal que P(X >= C) <= alpha, X ~ Binomial(W, 2^-H)
          (nota 10 da norma: C = 1 + CRITBINOM(W, 2^-H, 1 - alpha))

  O programa confere o APT contra a Tabela 2 da norma (alpha = 2^-20,
  fonte binaria) antes de imprimir: se discordar, para.

AS DUAS ENTRADAS
----------------
H     min-entropia por amostra bruta, em bits: H = -log2(p_max), onde p_max
      e a probabilidade do valor mais provavel. MEDIDA na placa em
      2026-12-05 pelo ea_non_iid do NIST sobre 1 024 000 amostras: 0,739.
      Ate essa data o projeto usava a HIPOTESE H = 0,5. Ver
      doc/fase2-notas.md, "H medido".

alpha probabilidade de alarme falso POR AMOSTRA. A SP 800-90B (secao 4.4,
      item 3) recomenda entre 2^-20 e 2^-40, aceita valores menores, e diz
      que o valor certo "pode depender da taxa" da fonte. Esta fonte da
      10^8 amostras por segundo; com 2^-20 o RCT disparava por acaso cerca
      de uma vez a cada 3 h ligada (medido e projetado abaixo). O projeto
      usa 2^-40, o extremo da faixa recomendada, desde 2026-12-06.

A ultima tabela projeta o alarme falso do RCT com a fonte MEDIDA: a
chance de uma amostra repetir a anterior foi 0,50841 nas amostras
coletadas (build/trng/seq.bin). Uma corrida de C iguais comeca numa
posicao com chance (1 - q) * q^(C-1), q = 0,50841.
"""

from decimal import Decimal, getcontext
from math import ceil, comb, log2

ALPHA_EXP = 40                      # alpha = 2^-40 (desde 2026-12-06)
W_BINARIO = 1024                    # SP 800-90B 4.4.2, fonte binaria
H_MEDIDO = 0.739                    # ea_non_iid, 2026-12-05
TAXA = 100e6                        # amostras por segundo (1 por ciclo)
Q_REPETE = 0.50841                  # P(amostra == anterior), medida

getcontext().prec = 80


def rct_cutoff(h: float, alpha_exp: int = ALPHA_EXP) -> int:
    """SP 800-90B 4.4.1."""
    return 1 + ceil(alpha_exp / h)


def apt_cutoff(h: float, w: int = W_BINARIO, alpha_exp: int = ALPHA_EXP) -> int:
    """Menor C com P(X >= C) <= alpha, X ~ Bin(w, 2^-h) (nota 10 da norma).

    Somado da cauda para baixo com Decimal: em ponto flutuante comum os
    termos extremos somem por underflow e o cutoff sai deslocado.
    """
    p = Decimal(2) ** Decimal(-h)
    q = Decimal(1) - p
    limite = Decimal(1) / Decimal(2 ** alpha_exp)

    cauda = Decimal(0)
    for k in range(w, -1, -1):
        cauda += Decimal(comb(w, k)) * (p ** k) * (q ** (w - k))
        if cauda > limite:
            return k + 1        # k ja estourou; o cutoff e o anterior
    return 0


def rct_intervalo_s(c: int, q: float = Q_REPETE, taxa: float = TAXA) -> float:
    """Segundos entre alarmes falsos do RCT, para a fonte medida."""
    por_amostra = (1.0 - q) * q ** (c - 1)
    return 1.0 / (taxa * por_amostra)


def legivel(s: float) -> str:
    if s < 3600 * 48:
        return "%.1f h" % (s / 3600)
    anos = s / (3600 * 24 * 365.25)
    return ("%.1f anos" % anos) if anos < 1e4 else ("%.1e anos" % anos)


# SP 800-90B, Tabela 2: cutoffs do APT, fonte binaria, W = 1024, alpha = 2^-20
TABELA_2 = {0.2: 941, 0.4: 840, 0.6: 748, 0.8: 664, 1.0: 589}


if __name__ == "__main__":
    for h, c in TABELA_2.items():
        if apt_cutoff(h, alpha_exp=20) != c:
            raise SystemExit("APT discorda da Tabela 2 da norma em H = %s" % h)
    print("APT confere com a Tabela 2 da SP 800-90B (5 valores, alpha = 2^-20)")
    print(f"SP 800-90B secao 4.4 -- APT W = {W_BINARIO}")
    print()
    print(f"{'alpha':>6} | {'H (bit/amostra)':>16} | {'RCT C':>6} | {'APT C':>6}")
    print("-" * 44)
    for a in (20, 40):
        for h in (0.5, H_MEDIDO, 1.0):
            marca = ""
            if a == 20 and h == 0.5:
                marca = "   <- ate 2026-12-05"
            if a == ALPHA_EXP and h == H_MEDIDO:
                marca = "   <- adotado"
            print(f"{'2^-%d' % a:>6} | {h:>16} | {rct_cutoff(h, a):>6} | "
                  f"{apt_cutoff(h, alpha_exp=a):>6}{marca}")
    print()
    print("Alarme falso do RCT com a fonte medida (q = %.5f, %.0e amostras/s):"
          % (Q_REPETE, TAXA))
    print(f"{'C':>4} | {'log2 por amostra':>17} | {'um a cada':>14}")
    print("-" * 42)
    for c in sorted({rct_cutoff(0.5, 20), rct_cutoff(H_MEDIDO),
                     rct_cutoff(0.5, 40)}):
        por = (1.0 - Q_REPETE) * Q_REPETE ** (c - 1)
        print(f"{c:>4} | {log2(por):>17.1f} | "
              f"{legivel(rct_intervalo_s(c)):>14}")
    print()
    print("Os valores adotados sao os defaults de rtl/crypto/hsm_health.v e")
    print("os de fw/include/hsm_cfs.h.")
