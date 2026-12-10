#!/usr/bin/env python3
"""Fase 10, etapa 10.6: saque no caixa eletrônico do emissor, com cartão,
PIN e biometria simulada (ato 5).

Uso:

    python3 app/saque.py cadastra                   # templates na base biométrica
    python3 app/saque.py --cartao 9010 --valor 20
    python3 app/saque.py --cartao 9010 --valor 20 --cenario bio_nao_ok

O caminho, sem adquirente nem bandeira (o caixa é do emissor), pelo
concentrador dos caixas (etapa 10.7):

    caixa CX1 --0200--> concentrador --0200--> emissor --BIO1--> biometria
              <-0210--               <-0210--          <-BIO2--

No caixa: o chip calcula o ARQC; o teclado cifra o PIN em formato 0 sob a
TPK; o leitor lê o dedo, e a captura vai cifrada sob a TEK com o número da
transação dentro; o pedido leva retail MAC sob a TAK. No concentrador: M2
(TAK), P0 (TPK -> ZPK_CE), C8 (TEK -> ZEK_CE) e M0 (ZAK_CE). No emissor: M2
(ZAK_CE), M0, A0, V6 (ZPK_CE), C8 (ZEK_CE -> ZEK_EB), a biometria, o saldo,
o ARPC (A0) e o MAC da resposta (M0, ZAK_CE). No servidor biométrico: C2 da
captura (ZEK_EB) e do template de referência (BIO_DEK), a nota e o
veredito. Na volta, o concentrador confere o MAC do emissor e faz o do
caixa. Se o dispensador falha depois da aprovação, o caixa manda o estorno
(0400), pelo mesmo caminho.
"""

import argparse
import datetime
import os
import random
import sys

import biometria
import hsm
import inventario as inv
from biometria import ServidorBiometrico
from concentrador import Concentrador
from emissor import Emissor
from equipamentos import Caixa, Chip
from mensagens import RESPOSTAS, codifica, mostra

# nome: (título, o que acontece, quem recusa, (comando, código) do HSM que
#        tem de aparecer, resposta esperada)
CENARIOS = {
    "saque_normal": (
        "saque normal",
        "Cartão, PIN e o dedo do titular.",
        "ninguém recusa; a captura muda de zona duas vezes (C8)",
        ("C8", 0), "00"),
    "saque_bio_nao_ok": (
        "biometria não confere",
        "O cartão e o PIN certos, mas o dedo é de outra pessoa: quem achou "
        "o cartão e viu o PIN.",
        "o servidor biométrico: a nota fica abaixo do limiar",
        ("C2", 0), "05"),
    "saque_pin_errado": (
        "PIN errado no caixa",
        "O dedo do titular, com o PIN errado.",
        "o emissor, no V6, com a ZPK_CE; a biometria nem é consultada",
        ("V6", 1), "55"),
    "saque_saldo": (
        "saldo insuficiente",
        "Tudo confere, mas o valor passa do saldo.",
        "o emissor, depois da biometria",
        ("C2", 0), "51"),
    "saque_mac_adulterado": (
        "MAC adulterado no caixa",
        "Alguém entre o caixa e o concentrador multiplica o valor por 10 "
        "depois do MAC.",
        "o concentrador, no M2: o retail MAC do caixa não confere",
        ("M2", 1), "63"),
    "saque_captura_antiga": (
        "captura antiga reenviada",
        "Alguém gravou a captura cifrada de um saque anterior do titular e "
        "a põe num saque novo, com o cartão e o PIN.",
        "o servidor biométrico: a captura traz o número de outra transação",
        ("C2", 0), "05"),
    "saque_falha_entrega": (
        "falha na entrega das notas",
        "O saque é aprovado, mas o dispensador falha. O caixa manda o "
        "estorno, e o emissor devolve o valor.",
        "ninguém recusa; o saldo volta ao que era",
        ("M2", 0), "00"),
    "saque_bio_tentativas": (
        "biometria por tentativa",
        "Três dedos errados seguidos, e depois o do titular.",
        "o emissor: depois de três biometrias recusadas, o saque no caixa "
        "fica bloqueado no cartão",
        ("C2", 0), "62"),
}

QUALIDADE_TESTE = 0.8     # nos cenários: leitura boa, resultado previsível


def bcd(n, digitos):
    return bytes.fromhex("%0*d" % (digitos, n))


def cadastra(log=print):
    """O template de referência de cada cliente, na base do servidor
    biométrico. Num banco, é a coleta na agência; aqui, a semente é o nome."""
    e = Emissor()
    bio = ServidorBiometrico(log=log)
    for pan, c in inv.le("carteira").items():
        cartao = e.acha(pan)
        bio.cadastra(cartao["conta"], biometria.template(c["nome"]))
        log("%-12s conta %d: template cadastrado, cifrado sob a BIO_DEK"
            % (c["nome"], cartao["conta"]))


def saque(final4, centavos, pin=None, log=print, cenario=None,
          qualidade=None, captura_63=None):
    """Um saque. Devolve {"codigo", "estorno" (ou None), "63"}."""
    cenario = cenario or ""
    carteira = inv.le("carteira")
    pans = [p for p in carteira if p.endswith(final4)]
    if len(pans) != 1:
        raise ValueError("cartão terminado em %s: %d na carteira"
                         % (final4, len(pans)))
    pan = pans[0]
    cartao = carteira[pan]
    pin = pin if pin is not None else cartao["pin"]
    cx = Caixa()
    chip = Chip(cartao["chip"])
    emissor = Emissor(hsm.host(quem="emissor"))
    conc = Concentrador(hsm.host(quem="concentrador"), log)
    bio = ServidorBiometrico(log=log)

    log("== caixa %s do emissor: saque de R$ %.2f, cartão **** %s"
        % (cx.NOME, centavos / 100, pan[-4:]))
    stan = cx.proximo_stan()
    hoje = datetime.date.today()
    dados = (bcd(centavos, 12) + bytes.fromhex("0986")
             + bcd(int(hoje.strftime("%y%m%d")), 6) + os.urandom(4))
    atc, arqc = chip.arqc(dados)
    log("  chip: ATC %d, ARQC %s" % (int.from_bytes(atc, "big"),
                                     arqc.hex().upper()))
    pb = cx.pin_block(pin, pan)
    log("  caixa: PIN digitado -> PIN block formato 0 sob a TPK")

    if cenario == "saque_bio_nao_ok":
        dono = "outra pessoa"
        cap = biometria.captura(biometria.template("Impostor " + stan),
                                qualidade=QUALIDADE_TESTE)
    else:
        dono = "o titular"
        q = QUALIDADE_TESTE if cenario else qualidade
        cap = biometria.captura(biometria.template(cartao["nome"]),
                                qualidade=q)
    iv, cif = cx.cifra_captura(stan, cap)
    log("  caixa: lê o dedo (%s) e cifra a captura sob a TEK, com o número "
        "da transação %s dentro" % (dono, stan))
    campo63 = "%s:%s" % (iv.hex().upper(), cif.hex().upper())
    if captura_63:
        log("  atacante: troca a captura pela de um saque anterior do "
            "titular, gravada")
        campo63 = captura_63

    msg = {"mti": "0200", "2": pan, "3": "010000", "4": "%012d" % centavos,
           "11": stan, "13": hoje.strftime("%m%d"), "14": cartao["validade"],
           "22": "051", "23": cartao["psn"], "41": cx.NOME,
           "52": pb.hex().upper(),
           "55": "%s:%s:%s" % (atc.hex().upper(), dados.hex().upper(),
                               arqc.hex().upper()),
           "63": campo63}
    msg["64"] = cx.mac(codifica(msg)).hex().upper()
    mostra(msg, "caixa -> concentrador", log)
    if cenario == "saque_mac_adulterado":
        msg["4"] = "%012d" % (centavos * 10)
        log("  atacante: no caminho, muda o valor de R$ %.2f para R$ %.2f"
            % (centavos / 100, centavos / 10))

    resp = conc.saque(msg, emissor, bio)

    codigo = resp["39"]
    mac_ok = cx.mac(codifica(resp)).hex().upper() == resp["64"]
    log("  caixa: MAC da resposta %s" % ("confere" if mac_ok
                                         else "NÃO confere"))
    if not mac_ok:
        codigo = "63"
    elif "55" in resp:
        arpc_ok = chip.confere_arpc(atc, arqc, codigo.encode(),
                                    bytes.fromhex(resp["55"]))
        log("  chip: ARPC %s" % ("confere: a resposta veio do emissor"
                                 if arpc_ok else "NÃO confere"))
        if not arpc_ok:
            codigo = "05"
    carteira = inv.le("carteira")
    carteira[pan]["chip"] = chip.d
    inv.grava("carteira", carteira)

    estorno = None
    if codigo == "00" and cenario == "saque_falha_entrega":
        log("  caixa: o dispensador falhou; nenhuma nota saiu. Manda o "
            "estorno")
        est = {"mti": "0400", "2": pan, "4": msg["4"],
               "11": cx.proximo_stan(), "13": msg["13"], "41": cx.NOME,
               "90": "%s:%s" % (stan, msg["13"])}
        est["64"] = cx.mac(codifica(est)).hex().upper()
        mostra(est, "caixa -> concentrador", log)
        r = conc.estorno(est, emissor)
        ok = cx.mac(codifica(r)).hex().upper() == r["64"]
        log("  caixa: MAC da resposta do estorno %s"
            % ("confere" if ok else "NÃO confere"))
        estorno = r["39"] if ok else "63"
        log("== estorno: %s: %s" % (estorno,
                                    RESPOSTAS.get(estorno, "?").upper()))
    elif codigo == "00":
        log("  caixa: entrega %d notas de R$ 10" % (centavos // 1000))
    log("== %s: %s" % (codigo, RESPOSTAS.get(codigo, "?").upper()))
    return {"codigo": codigo, "estorno": estorno, "63": msg["63"]}


def _saldo(final4):
    e = Emissor()
    return e.db.execute("SELECT t.saldo FROM cartoes c JOIN contas t ON "
                        "t.id = c.conta WHERE c.final4 = ?",
                        (final4,)).fetchone()[0]


def roda(nome, log=print, cartao="9010", valor=2000):
    """Roda um cenário do saque. Devolve (conferiu, código, chamadas)."""
    import trilha
    _, _, _, recusa, esperado = CENARIOS[nome]
    e = Emissor()
    with e.db:
        e.db.execute("UPDATE cartoes SET bloqueado = 0, pin_errado = 0, "
                     "cvv2_errado = 0, bio_errado = 0 WHERE final4 = ?",
                     (cartao,))
    trilha.limpa()
    antes = _saldo(cartao)
    extra_ok = True
    if nome == "saque_pin_errado":
        pan = [p for p in inv.le("carteira") if p.endswith(cartao)][0]
        certo = inv.le("carteira")[pan]["pin"]
        r = saque(cartao, valor, "%0*d" % (len(certo), (int(certo) + 1)
                                           % 10 ** len(certo)),
                  log=log, cenario=nome)
    elif nome == "saque_saldo":
        r = saque(cartao, (antes // 1000 + 1) * 1000, log=log, cenario=nome)
    elif nome == "saque_captura_antiga":
        velho = saque(cartao, valor, log=log, cenario="saque_normal")
        r = saque(cartao, valor, log=log, cenario=nome,
                  captura_63=velho["63"])
    elif nome == "saque_bio_tentativas":
        for _ in range(3):
            saque(cartao, valor, log=log, cenario="saque_bio_nao_ok")
        r = saque(cartao, valor, log=log, cenario=nome)
    else:
        r = saque(cartao, valor, log=log, cenario=nome)
    if nome == "saque_falha_entrega":
        extra_ok = r["estorno"] == "00" and _saldo(cartao) == antes
    chamadas = [(ev["comando"], ev["erro"]) for ev in trilha.EVENTOS
                if ev["tipo"] == "hsm"]
    ok = (r["codigo"] == esperado and extra_ok
          and (recusa is None or recusa in chamadas))
    return ok, r["codigo"], chamadas


def main(argv=None):
    ap = argparse.ArgumentParser(description="saque no caixa (fase 10, ato 5)")
    ap.add_argument("acao", nargs="?", choices=["cadastra"])
    ap.add_argument("--cartao", help="os 4 últimos dígitos do cartão")
    ap.add_argument("--valor", help="em reais, múltiplo de 10")
    ap.add_argument("--pin", default=None,
                    help="o PIN digitado (padrão: o do portador)")
    ap.add_argument("--cenario", default=None, choices=list(CENARIOS))
    a = ap.parse_args(argv)
    if a.acao == "cadastra":
        cadastra()
        return 0
    if not (a.cartao and a.valor):
        ap.error("--cartao e --valor")
    try:
        r = saque(a.cartao, round(float(a.valor) * 100), a.pin,
                  cenario=a.cenario)
    except ValueError as e:
        print(e)
        return 2
    print()
    print("chamadas ao HSM:")
    for x in hsm.REGISTRO:
        print("  %-11s %s  %s  %6.1f ms"
              % (x["quem"], x["comando"],
                 "ok" if x["erro"] in (0, None) else "%02d" % x["erro"],
                 x["ms"]))
    return 0 if r["codigo"] == "00" else 1


if __name__ == "__main__":
    sys.exit(main())
