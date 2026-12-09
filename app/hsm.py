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
import time

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(RAIZ, "host"))

import hsmhost   # noqa: E402
import hsmtool   # noqa: E402
import trilha    # noqa: E402

DADOS = os.path.join(RAIZ, "app", "dados")


class Host(hsmhost.Host):
    """`hsmhost.Host` que abre a conexão a cada pedido e a fecha depois.

    O HSM atende UMA conexão por vez e fecha a que fica 60 s sem pedido. Uma
    conexão presa durante uma cerimônia (custodiantes digitando, botões)
    bloquearia todos os outros clientes e cairia pelo prazo. Abrir e fechar
    por pedido custa alguns milissegundos e entra no log (TCP_ABRE/FECHA)."""

    def __init__(self, destino, quem=""):
        super().__init__(None)
        self.destino = destino
        self.quem = quem
        # Para que serve o próximo pedido, quando o comando e a chave não
        # bastam para a página dizer (o concentrador faz M2 e M0 com a chave
        # do caixa e com a da zona, as duas M3). Vale para um pedido só.
        self.para = ""

    def pede(self, comando, campos=b"", aceita=(0,)):
        self.t = hsmhost.Tcp(self.destino)
        t0 = time.monotonic()
        erro = None
        resto = b""
        try:
            erro, resto = super().pede(comando, campos, aceita)
            return erro, resto
        except hsmhost.HostErro as e:
            erro = e.codigo
            raise
        finally:
            self.t.close()
            self.t = None
            ms = round((time.monotonic() - t0) * 1000, 1)
            REGISTRO.append({"quem": self.quem, "comando": comando,
                             "erro": erro, "ms": ms})
            resposta = resto.decode("ascii", "replace")
            if comando == "C2" and resto:
                # O C2 devolve dados EM CLARO a quem pediu (o template, ao
                # servidor biométrico; o PAN, ao emissor). Eles vão para o
                # programa que pediu, nunca para a trilha nem para a página.
                resposta = ("(%d caracteres de dados em claro, entregues "
                            "só ao %s; a trilha não os guarda)"
                            % (len(resto), self.quem))
            trilha.anota("hsm", quem=self.quem, comando=comando,
                         campos=campos.decode("ascii", "replace"),
                         resposta=resposta, erro=erro, ms=ms, para=self.para)
            self.para = ""


# Cada chamada ao HSM: quem chamou, o comando, o código devolvido e o tempo.
# Os campos e a resposta vão para a trilha (trilha.py), para a página.
REGISTRO = []


def host(destino="10.10.10.10:1500", quem=""):
    """Cliente da porta host, uma conexão por pedido."""
    return Host(destino, quem)


def console(porta=None):
    """Conexão com o console (UART). Use com `with`."""
    porta = porta or hsmtool.default_port()
    if porta is None:
        raise RuntimeError("nenhuma porta serial encontrada")
    return hsmtool.HsmClient(porta)
