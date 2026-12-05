#!/usr/bin/env python3
"""Fase 10, etapa 10.5: os cenários de recusa e de ataque da compra.

    python3 app/cenarios.py                 # roda todos e confere
    python3 app/cenarios.py arqc_forjado    # só estes

Cada cenário diz o que muda, quem recusa, com que comando do HSM e com que
código, e o código de resposta que o terminal tem de receber. O programa roda
a compra na placa e confere as duas coisas: o código de resposta e a recusa
do HSM no passo esperado. Saída 0 quando todos conferem.

Os cenários gastam pouco: R$ 1,00 por compra aprovada, no cartão da Ana.
"""

import sys

import compra
import hsm
import trilha

# nome: (título, o que acontece, onde recusa, comando e código do HSM que
#        recusa, código de resposta esperado)
CENARIOS = {
    "normal": (
        "compra normal",
        "Nada muda: o caminho da seção 53.",
        "ninguém recusa",
        None, "00"),
    "pin_errado": (
        "PIN errado",
        "O portador digita um PIN que não é o dele.",
        "o emissor, no V6: o PIN do PIN block não gera o PVV da base",
        ("V6", 1), "55"),
    "arqc_forjado": (
        "ARQC forjado",
        "Um cartão clonado (a tarja copiada num chip falso) não tem a MK e "
        "não sabe calcular o ARQC. O pedido chega com um ARQC errado.",
        "o emissor, no A0: o ARQC não confere com a MK derivada da IMK",
        ("A0", 1), "05"),
    "mac_adulterado": (
        "MAC adulterado",
        "Alguém no caminho entre o terminal e o adquirente multiplica o "
        "valor por 100 depois de o terminal fazer o MAC.",
        "o adquirente, no M4: o MAC não confere com a mensagem que chegou",
        ("M4", 1), "63"),
    "repeticao": (
        "pedido repetido",
        "Alguém grava um pedido aprovado e o reenvia igual: mesmo KSN, mesmo "
        "MAC, mesmo ARQC. O MAC e o ARQC conferem, porque são verdadeiros.",
        "o emissor, depois do A0: o ATC não é maior que o último visto",
        ("A0", 0), "05"),
    "digitada": (
        "venda digitada",
        "Sem cartão presente: o lojista digita o número, a validade e o "
        "CVV2. Sem chip e sem PIN.",
        "ninguém recusa; o emissor confere o CVV2 no W2",
        ("W2", 0), "00"),
    "cvv2_errado": (
        "CVV2 errado",
        "Venda digitada com um CVV2 errado: quem tem só o número do cartão "
        "tenta adivinhar o código do verso.",
        "o emissor, no W2: o CVV2 não confere com a CVK",
        ("W2", 1), "05"),
    "kb_alterado": (
        "key block alterado",
        "Alguém muda o cabeçalho do key block da ZPK_AB guardado na "
        "bandeira, de uso P0 (PIN) para D0 (dados), para depois decifrar "
        "PIN blocks com ela.",
        "a bandeira, no P0: o cabeçalho entra no MAC do key block, e o bloco "
        "não abre",
        ("P0", 10), "96"),
    "pin_como_dados": (
        "chave de PIN usada para decifrar dados",
        "Um funcionário do adquirente pede ao HSM para decifrar o PIN block "
        "com a ZPK_AB, pelo comando de decifrar dados (C2). A compra segue "
        "normal.",
        "o HSM, no C2: a ZPK_AB tem uso P0, e o C2 exige uso D0",
        ("C2", 11), "00"),
}

CARTAO = "9010"
VALOR = 100            # centavos


def roda(nome, log=print, cartao=CARTAO, valor=VALOR):
    """Roda um cenário. Devolve (conferiu, código, a recusa do HSM vista)."""
    titulo, _, _, recusa, esperado = CENARIOS[nome]
    trilha.limpa()
    pin = None
    if nome == "pin_errado":
        import inventario as inv
        pan = [p for p in inv.le("carteira") if p.endswith(cartao)][0]
        certo = inv.le("carteira")[pan]["pin"]
        pin = "%0*d" % (len(certo), (int(certo) + 1) % 10 ** len(certo))
    codigo = compra.compra(cartao, valor, pin, log=log,
                           cenario=None if nome == "normal" else nome)
    chamadas = [(e["comando"], e["erro"]) for e in trilha.EVENTOS
                if e["tipo"] == "hsm"]
    ok = codigo == esperado and (recusa is None or recusa in chamadas)
    return ok, codigo, chamadas


def main(argv=None):
    nomes = (argv if argv is not None else sys.argv[1:]) or list(CENARIOS)
    falhas = 0
    for nome in nomes:
        titulo, oque, onde, recusa, esperado = CENARIOS[nome]
        ok, codigo, chamadas = roda(nome, log=lambda *a: None)
        print("%-4s %-40s esperado %s, veio %s   HSM: %s"
              % ("PASS" if ok else "FAIL", titulo, esperado, codigo,
                 " ".join("%s=%02d" % (c, e if e is not None else -1)
                          for c, e in chamadas)))
        if not ok:
            falhas += 1
            print("     o HSM devia recusar em %s %02d (%s)"
                  % (recusa[0], recusa[1], onde) if recusa else "")
    print("%d de %d cenários conferem" % (len(nomes) - falhas, len(nomes)))
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
