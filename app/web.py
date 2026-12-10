#!/usr/bin/env python3
"""Fase 10, etapa 10.4: a página web das aplicações de teste.

    python3 app/web.py              # http://127.0.0.1:8010
    python3 app/web.py --porta 8080

O servidor só escuta em 127.0.0.1. Ele roda os mesmos programas da linha de
comando (compra.py, emissor.py). Cada passo da transação (trilha.py) vai à
página no momento em que acontece, e o programa espera a pausa escolhida na
página antes do passo seguinte: a chamada ao HSM acontece quando a página a
mostra.

Um pedido por vez: o HSM atende uma conexão por vez, e dois navegadores
fazem fila aqui, como as instituições fazem fila na placa. A fila é a trava
`TRAVA`. Com pausa, a fila inclui a pausa: durante uma transação, a página
não atualiza cartões nem log. Só a página em si e o botão pausar/continuar
(`/api/pausa`) passam fora da fila; por isso o servidor tem threads.

O log de auditoria vem pelo CONSOLE (UART). Não ler o log durante uma
cerimônia: o console é uma serial só, e as respostas se misturam.
"""

import argparse
import json
import os
import struct
import sys
import threading
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import biometria
import cenarios
import compra
import saque
import hsm
import inventario as inv
import trilha
from emissor import Emissor
from hsm import hsmtool
from mensagens import CIFRADOS, MAC_CAMPOS, RESPOSTAS

# A fila: tudo o que toca a placa ou as bases passa por aqui, um por vez.
TRAVA = threading.Lock()

PAGINA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "web")


def cartoes():
    """Os cartões da carteira, com o que o emissor sabe deles."""
    e = Emissor()
    base = {c["final4"]: c for c in e.db.execute(
        "SELECT c.final4, c.bloqueado, c.pin_errado, c.cvv2_errado, "
        "c.bio_errado, c.atc, "
        "t.titular, "
        "t.saldo FROM cartoes c JOIN contas t ON t.id = c.conta")}
    r = []
    for pan, c in inv.le("carteira").items():
        b = base.get(pan[-4:])
        if b is None:
            continue
        r.append({"final4": pan[-4:], "nome": c["nome"],
                  "validade": c["validade"], "saldo": b["saldo"],
                  "bloqueado": bool(b["bloqueado"]),
                  "pin_errado": b["pin_errado"],
                  "cvv2_errado": b["cvv2_errado"],
                  "bio_errado": b["bio_errado"],
                  "atc_chip": c["chip"]["atc"], "atc_emissor": b["atc"]})
    return r


def log_auditoria(n=40):
    """Os últimos `n` registros do log, pelo console."""
    with hsm.console() as c:
        p = c.command(hsmtool.CMD_AUDIT_READ, struct.pack(">I", 0))
        proximo = struct.unpack(">I", p[:4])[0]
        seq = max(0, proximo - n)
        linhas = []
        while seq < proximo:
            p = c.command(hsmtool.CMD_AUDIT_READ, struct.pack(">I", seq))
            proximo, continuar = struct.unpack(">II", p[:8])
            for i in range(8, len(p), 16):
                s, nome, est, det, res = hsmtool.audit_decodifica(p[i:i + 16])
                if s >= max(0, proximo - n):
                    linhas.append({"seq": s, "nome": nome, "estado": est,
                                   "detalhe": det, "resultado": res})
            if continuar <= seq:
                break
            seq = continuar
    return linhas


_TAXAS = {}


def taxas_biometria():
    """As taxas de erro do limiar em vigor; calculadas uma vez (2000
    clientes sintéticos, alguns segundos)."""
    if not _TAXAS:
        fr, fa = biometria.taxas(biometria.LIMIAR)
        _TAXAS.update(limiar=biometria.LIMIAR, fr=fr, fa=fa, n=2000)
    return _TAXAS


class Pagina(BaseHTTPRequestHandler):
    def _json(self, obj, codigo=200):
        b = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(codigo)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def _arquivo(self, nome, tipo):
        with open(os.path.join(PAGINA, nome), "rb") as f:
            b = f.read()
        self.send_response(200)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def _corpo(self):
        n = int(self.headers.get("Content-Length", 0))
        return json.loads(self.rfile.read(n) or b"{}")

    def do_GET(self):
        if self.path == "/":
            self._arquivo("index.html", "text/html; charset=utf-8")
        elif self.path == "/api/pausa":
            self._json({"pausado": not trilha.SEGUE.is_set()})
        else:
            with TRAVA:
                self._get()

    def do_POST(self):
        if self.path == "/api/pausa":
            pausado = bool(self._corpo().get("pausado"))
            trilha.pausa(pausado)
            self._json({"pausado": pausado})
        else:
            with TRAVA:
                self._post()

    def _get(self):
        try:
            if self.path == "/":
                self._arquivo("index.html", "text/html; charset=utf-8")
            elif self.path == "/api/cartoes":
                self._json(cartoes())
            elif self.path == "/api/constantes":
                self._json({"respostas": RESPOSTAS,
                            "cifrados": sorted(CIFRADOS),
                            "mac_campos": MAC_CAMPOS})
            elif self.path == "/api/cenarios":
                todos = dict(cenarios.CENARIOS)
                todos.update(saque.CENARIOS)
                self._json([{"nome": n, "titulo": c[0], "oque": c[1],
                             "onde": c[2], "esperado": c[4],
                             "recusa": c[3]}
                            for n, c in todos.items()])
            elif self.path == "/api/biometria":
                self._json(taxas_biometria())
            elif self.path.startswith("/api/log"):
                n = 150 if "conexoes=0" in self.path else 40
                self._json(log_auditoria(n))
            else:
                self.send_error(404)
        except Exception as e:
            traceback.print_exc()
            self._json({"erro": str(e)}, 500)

    def _transacao(self, roda, pausa_ms):
        """Roda a transação e manda cada evento à página no momento em que
        ele acontece: uma linha JSON por evento (NDJSON), e por último uma
        linha com o resultado ("fim") ou com o erro ("erro").

        A resposta não tem Content-Length: em HTTP/1.0 o fim da conexão
        marca o fim do corpo. O código 200 sai antes da transação; um erro
        no meio vai na última linha."""
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()

        def linha(obj):
            self.wfile.write(json.dumps(obj, ensure_ascii=False).encode()
                             + b"\n")
            self.wfile.flush()

        def evento(ev):
            # A página fechou no meio: a transação termina sem pausa, em
            # vez de parar entre duas instituições.
            try:
                linha({"evento": ev})
            except (BrokenPipeError, ConnectionResetError):
                trilha.SAIDA = None
                trilha.PAUSA = 0.0
                trilha.pausa(False)

        trilha.limpa()
        trilha.SAIDA = evento
        trilha.pausa(False)
        trilha.PAUSA = min(max(int(pausa_ms or 0), 0), 5000) / 1000
        try:
            linha({"fim": roda()})
        except (BrokenPipeError, ConnectionResetError):
            pass        # a página fechou; a transação parou no meio
        except Exception as e:
            traceback.print_exc()
            linha({"erro": "%s: %s" % (type(e).__name__, e)})
        finally:
            trilha.SAIDA = None
            trilha.PAUSA = 0.0
            trilha.pausa(False)

    def _post(self):
        try:
            d = self._corpo()
            if self.path == "/api/compra":
                centavos = int(round(float(d["valor"]) * 100))
                if centavos <= 0:
                    raise ValueError("valor tem de ser positivo")

                def roda():
                    nome = d.get("cenario") or ""
                    if nome:
                        ok, codigo, _ = cenarios.roda(nome, log=trilha.nota,
                                                      cartao=d["cartao"],
                                                      valor=centavos)
                    else:
                        ok = None
                        codigo = compra.compra(d["cartao"], centavos,
                                               d.get("pin") or None,
                                               log=trilha.nota)
                    return {"codigo": codigo,
                            "texto": RESPOSTAS.get(codigo, "?"),
                            "conferiu": ok}
                self._transacao(roda, d.get("pausa"))
            elif self.path == "/api/saque":
                centavos = int(round(float(d["valor"]) * 100))

                def roda():
                    nome = d.get("cenario") or ""
                    estorno = None
                    if nome:
                        ok, codigo, _ = saque.roda(nome, log=trilha.nota,
                                                   cartao=d["cartao"],
                                                   valor=centavos)
                    else:
                        ok = None
                        q = d.get("qualidade")
                        r = saque.saque(d["cartao"], centavos,
                                        d.get("pin") or None,
                                        log=trilha.nota,
                                        qualidade=float(q) if q else None)
                        codigo, estorno = r["codigo"], r["estorno"]
                    return {"codigo": codigo,
                            "texto": RESPOSTAS.get(codigo, "?"),
                            "conferiu": ok, "estorno": estorno}
                self._transacao(roda, d.get("pausa"))
            elif self.path == "/api/desbloqueia":
                e = Emissor()
                e.db.execute("UPDATE cartoes SET bloqueado = 0, "
                             "pin_errado = 0, cvv2_errado = 0, "
                             "bio_errado = 0 "
                             "WHERE final4 = ?",
                             (d["cartao"],))
                e.db.commit()
                self._json({"ok": True})
            else:
                self.send_error(404)
        except Exception as e:
            traceback.print_exc()
            self._json({"erro": "%s: %s" % (type(e).__name__, e)}, 500)

    def log_message(self, fmt, *args):
        sys.stderr.write("web: %s\n" % (fmt % args))


def main(argv=None):
    ap = argparse.ArgumentParser(description="página das aplicações de teste")
    ap.add_argument("--porta", type=int, default=8010)
    a = ap.parse_args(argv)
    print("http://127.0.0.1:%d  (Ctrl-C para parar)" % a.porta)
    ThreadingHTTPServer(("127.0.0.1", a.porta), Pagina).serve_forever()


if __name__ == "__main__":
    sys.exit(main())
