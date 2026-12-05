"""Acesso ao HSM (a placa) para as aplicações da fase 10.

As aplicações usam as duas portas do equipamento, como num banco:

- a porta HOST (Ethernet, ASCII), por onde as instituições pedem serviço:
  classe `Host` de host/hsmhost.py;
- o CONSOLE (UART, binário), só nas cerimônias: classe `HsmClient` de
  host/hsmtool.py.

Este módulo não reimplementa nenhum comando: importa os clientes que já
existem em host/.
"""

import os
import sys

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(RAIZ, "host"))

import hsmhost   # noqa: E402
import hsmtool   # noqa: E402

DADOS = os.path.join(RAIZ, "app", "dados")


def host(destino="10.10.10.10:1500"):
    """Conexão com a porta host. Uma por vez: o HSM atende uma conexão."""
    return hsmhost.Host(hsmhost.Tcp(destino))


def console(porta=None):
    """Conexão com o console (UART). Use com `with`."""
    porta = porta or hsmtool.default_port()
    if porta is None:
        raise RuntimeError("nenhuma porta serial encontrada")
    return hsmtool.HsmClient(porta)
