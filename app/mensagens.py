"""As mensagens entre o terminal, o adquirente, a bandeira e o emissor.

O formato é deste projeto, simplificado, inspirado na ISO 8583 (pública): um
tipo de mensagem (MTI) e campos numerados. Os números dos campos e os códigos
de resposta seguem a ISO 8583; a codificação (texto, `nn=valor`) é nossa.

    0200  pedido de compra        0210  resposta

Campos usados:

    2   PAN                       claro (na rede real, dentro de canal protegido)
    3   código de processamento   000000 = compra
    4   valor, em centavos
    11  número da transação no terminal (STAN)
    13  data local, MMDD
    14  validade, AAMM
    22  modo de entrada           051 = chip com PIN; 010 = venda digitada
    23  PSN
    41  terminal
    42  estabelecimento
    48  dados adicionais          aqui, só o CVV2 da venda digitada
    52  PIN block                 CIFRADO: sob a chave do salto
    53  KSN do DUKPT
    55  dados do chip             ATC, dados da transação, ARQC; na volta, ARPC
    39  código de resposta
    64  MAC                       sobre os campos de MAC_CAMPOS

Códigos de resposta (campo 39), da ISO 8583:
"""

import trilha

RESPOSTAS = {
    "00": "aprovada",
    "05": "não autorizada",
    "14": "cartão inválido",
    "51": "saldo insuficiente",
    "54": "cartão vencido",
    "55": "PIN errado",
    "62": "cartão restrito",
    "63": "violação de segurança (MAC)",
    "75": "tentativas de PIN excedidas",
    "94": "transmissão duplicada",
    "96": "falha do sistema",
}

# Os campos que viajam cifrados ou que autenticam: a página e o log os marcam.
CIFRADOS = {"52"}
AUTENTICA = {"64"}


# Os campos que o MAC cobre. Como em muitas redes, o MAC cobre uma lista de
# campos, e não a mensagem inteira: o que importa é que ninguém troque o
# cartão, o valor, o terminal, o PIN block ou a resposta no caminho. Os dados
# do chip já se protegem pelo ARQC e pelo ARPC. A lista também cabe no limite
# de 160 bytes de dados do M4 e do M6 deste HSM.
MAC_CAMPOS = {"0200": ("2", "3", "4", "11", "13", "22", "41", "48", "52",
                       "53"),
              "0210": ("11", "39", "41", "55")}


def codifica(msg):
    """Os bytes sobre os quais o MAC é calculado: o MTI e os campos de
    MAC_CAMPOS que a mensagem tem, `nn=valor`, separados por `;`."""
    partes = [msg["mti"]]
    for k in MAC_CAMPOS[msg["mti"]]:
        if k in msg:
            partes.append("%s=%s" % (k, msg[k]))
    return ";".join(partes).encode()


def mostra(msg, titulo, log=print):
    """Uma linha por campo, marcando o que viaja cifrado. A mensagem também
    vai para a trilha, com o caminho tirado do título ("a -> b -> c")."""
    trilha.anota("msg", caminho=[x.strip() for x in titulo.split("->")],
                 msg=dict(msg))
    if log is trilha.nota:          # a página desenha a tabela ela mesma
        return
    log("  %s  MTI %s" % (titulo, msg["mti"]))
    for k in sorted((k for k in msg if k != "mti"), key=int):
        marca = ("cifrado" if k in CIFRADOS else
                 "MAC" if k in AUTENTICA else "claro")
        v = msg[k]
        if k == "39":
            v = "%s (%s)" % (v, RESPOSTAS.get(v, "?"))
        log("      %-3s %-8s %s" % (k, marca, v))
