#!/usr/bin/env python3
"""O log de auditoria no PC (fase 9, etapa 9.4).

    python3 host/test_log.py

Compila fw/src/audit_log.c com host/log/test_log.c, uma flash de mentira com
as regras da NOR, com AddressSanitizer e UBSan, e roda. Prova o que a
simulacao nao alcanca: uma volta e meia do anel de 8 MB com boots no
caminho, a virada interrompida, a migracao do anel antigo de 64 KB e o
desgaste por subsetor. Leva alguns segundos. Precisa de gcc.

Mexeu em fw/src/audit_log.c: rode este antes de simular.
"""
import os
import subprocess
import sys
import tempfile

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    with tempfile.TemporaryDirectory() as d:
        exe = os.path.join(d, "t")
        subprocess.run(
            ["gcc", "-O1", "-g", "-Wall", "-Wextra", "-Werror",
             "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
             "-I", os.path.join(RAIZ, "fw/include"),
             os.path.join(RAIZ, "host/log/test_log.c"),
             os.path.join(RAIZ, "fw/src/audit_log.c"), "-o", exe],
            check=True)
        return subprocess.run([exe]).returncode


if __name__ == "__main__":
    sys.exit(main())
