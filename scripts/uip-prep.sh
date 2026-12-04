#!/usr/bin/env bash
#
# Prepara a pilha uIP para o firmware (fase 9, etapa 9.3): copia os arquivos
# usados de third_party/uip/uip/ para build/uip/ e aplica os patches de
# patches/uip/ sobre a COPIA. Mesmo principio de scripts/apply-patches.sh:
# third_party/ fica byte a byte igual ao upstream, e a correcao fica visivel
# em patches/, versionada.
#
# A uIP 1.0 e fim de linha e tem falhas publicadas (AMNESIA:33, 2020) que
# nunca receberam correcao do autor. Os patches corrigem as que alcancam a
# configuracao deste projeto. Ver doc/fase9-notas.md, etapa 9.3.
#
# Uso: scripts/uip-prep.sh [destino]     (padrao: build/uip)
#
# Idempotente: reconstroi o destino do zero a cada execucao.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/third_party/uip/uip"
OUT="${1:-$ROOT/build/uip}"

# commit da tag uip-1-0; o submodulo nao pode estar em outro
PIN="a49def743f6e5c7d0c0f2d724f0b8e0c563a4a37"

ARQUIVOS="uip.c uip.h uipopt.h uip_arch.h uip_arp.c uip_arp.h timer.c timer.h clock.h"

if [ ! -f "$SRC/uip.c" ]; then
    echo "ERRO: submodulo ausente: third_party/uip" >&2
    echo "      rode 'git submodule update --init third_party/uip'" >&2
    exit 1
fi

atual="$(git -C "$ROOT/third_party/uip" rev-parse HEAD)"
if [ "$atual" != "$PIN" ]; then
    echo "ERRO: third_party/uip em $atual, esperado $PIN (uip-1-0)" >&2
    exit 1
fi
if [ -n "$(git -C "$ROOT/third_party/uip" status --porcelain)" ]; then
    echo "ERRO: third_party/uip esta sujo. Patches vao em patches/uip/." >&2
    exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT"
for f in $ARQUIVOS; do
    cp "$SRC/$f" "$OUT/"
done

shopt -s nullglob
for p in "$ROOT"/patches/uip/*.patch; do
    if ! patch -p1 -s --forward -d "$OUT" < "$p"; then
        echo "ERRO: falhou aplicar $(basename "$p") em build/uip" >&2
        exit 1
    fi
done
shopt -u nullglob

touch "$OUT/.pronto"
