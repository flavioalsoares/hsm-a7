"""Inventário das chaves da aplicação 1 (compra), fase 10, etapa 10.1.

Cada chave tem: quem a guarda, como nasce, os atributos do key block
(X9.143) e para que serve. A tabela é a mesma que doc/fase10-notas.md
explica.

Como nasce cada chave:

- "componentes": cerimônia no console, dois custodiantes, dual control a cada
  componente (`comp-load`). É como nascem as chaves que duas partes precisam
  ter iguais sem que uma pessoa veja a chave inteira: as chaves de zona entre
  instituições (ZMK), a BDK e as chaves de transporte para equipamentos fora
  do HSM (terminal, personalizador de cartão).
- "gerada": o HSM gera (`K0`) e entrega o key block sob a LMK. Ninguém vê a
  chave.
- "trocada": uma instituição gera (`K0`), exporta sob a ZMK do par (`K4`) e a
  outra importa sob a mesma ZMK (`K6`).
- "equipamento": a instituição gera (`K0`) e manda ao equipamento sob a KEK
  dele (`K4`); o equipamento abre com a KEK que montou dos componentes.

Uma placa só ("on-us geral"): as três instituições dividem o HSM e a LMK. Na
vida real cada uma tem o seu HSM e a sua LMK. Os key blocks de cada
instituição ficam no arquivo dela, em app/dados/.
"""

import json
import os

from hsm import DADOS

ADQUIRENTE = "adquirente"
BANDEIRA = "bandeira"
EMISSOR = "emissor"
# O servidor biométrico é do emissor, com base e chaves próprias (etapa
# 10.6): dado biométrico fica separado da base de contas.
BIOMETRIA = "biometria"
INSTITUICOES = (ADQUIRENTE, BANDEIRA, EMISSOR, BIOMETRIA)

# alg: "T2" = 3DES de comprimento duplo; "" = AES-256.
# Na compra tudo que passa por terminal, zona ou cartão é 3DES, como na maior
# parte do mercado. A base do emissor é AES.
CHAVES = [
    # -- cerimônias por componentes (ato 1) -------------------------------
    dict(nome="ZMK_AB", origem="componentes", donos=(ADQUIRENTE, BANDEIRA),
         uso="K0", alg="T2", modo="B", exp="E",
         para="chave de zona adquirente-bandeira: transporta a ZPK_AB"),
    dict(nome="ZMK_BE", origem="componentes", donos=(BANDEIRA, EMISSOR),
         uso="K0", alg="T2", modo="B", exp="E",
         para="chave de zona bandeira-emissor: transporta a ZPK_BE"),
    dict(nome="BDK", origem="componentes", donos=(ADQUIRENTE,),
         uso="B0", alg="T2", modo="X", exp="E",
         para="DUKPT: deriva a IPEK de cada terminal; abre o PIN e o MAC "
              "do terminal (P2, M4, M6)"),
    dict(nome="KIK", origem="componentes", donos=(ADQUIRENTE,),
         uso="K0", alg="T2", modo="E", exp="E",
         para="transporte da IPEK até o terminal (I0); o terminal recebe "
              "os mesmos componentes"),
    dict(nome="KEK_PERSO", origem="componentes", donos=(EMISSOR,),
         uso="K0", alg="T2", modo="E", exp="E",
         para="transporte da MK do chip até o personalizador de cartão "
              "(A2); o personalizador recebe os mesmos componentes"),
    dict(nome="KEK_AG", origem="componentes", donos=(EMISSOR,),
         uso="K0", alg="T2", modo="E", exp="E",
         para="transporte da TPK_AG até o PIN pad da agência; o PIN pad "
              "recebe os mesmos componentes"),
    # -- trocadas sob a ZMK do par (ato 1) --------------------------------
    dict(nome="ZPK_AB", origem="trocada", donos=(ADQUIRENTE, BANDEIRA),
         gera=ADQUIRENTE, sob="ZMK_AB",
         uso="P0", alg="T2", modo="B", exp="E",
         para="PIN na zona adquirente-bandeira (P2 no adquirente, P0 na "
              "bandeira)"),
    dict(nome="ZPK_BE", origem="trocada", donos=(BANDEIRA, EMISSOR),
         gera=BANDEIRA, sob="ZMK_BE",
         uso="P0", alg="T2", modo="B", exp="E",
         para="PIN na zona bandeira-emissor (P0 na bandeira, V6 no emissor)"),
    # -- geradas no HSM pelo emissor (ato 1) ------------------------------
    dict(nome="PVK", origem="gerada", donos=(EMISSOR,),
         uso="V2", alg="T2", modo="C", exp="N",
         para="PVV: gera na emissão (V4) e confere na compra (V6)"),
    dict(nome="CVK", origem="gerada", donos=(EMISSOR,),
         uso="C0", alg="T2", modo="C", exp="N",
         para="CVV, CVV2 e iCVV: gera na emissão (W0) e confere (W2)"),
    dict(nome="IMK", origem="gerada", donos=(EMISSOR,),
         uso="E0", alg="T2", modo="X", exp="N",
         para="chave mestra do emissor para o chip: deriva a MK de cada "
              "cartão (A2) e confere o ARQC (A0)"),
    dict(nome="TPK_AG", origem="equipamento", donos=(EMISSOR,),
         sob="KEK_AG", equipamento="pinpad",
         uso="P0", alg="T2", modo="B", exp="E",
         para="PIN escolhido pelo cliente no PIN pad da agência, na "
              "emissão (V4)"),
    dict(nome="IDX_BASE", origem="gerada", donos=(EMISSOR,),
         uso="M0", alg="", modo="C", exp="N",
         para="índice da base: o CMAC do PAN acha o cartão sem guardar o "
              "PAN em claro (M0)"),
    dict(nome="DEK_BASE", origem="gerada", donos=(EMISSOR,),
         uso="D0", alg="", modo="B", exp="N",
         para="cifra o PAN na base de cartões do emissor (C0, C2)"),
    # -- o caixa eletrônico do emissor (ato 5, etapa 10.6) ----------------
    # Modelo mestre/sessão: a TMK chega ao caixa por componentes; as chaves
    # de sessão chegam sob a TMK (K4, key block versão B).
    dict(nome="TMK_CX1", origem="componentes", donos=(EMISSOR,),
         uso="K0", alg="T2", modo="E", exp="E",
         para="chave mestra do caixa CX1: transporta a TPK, a TAK e a TDK; "
              "o caixa recebe os mesmos componentes"),
    dict(nome="TPK_CX1", origem="equipamento", donos=(EMISSOR,),
         sob="TMK_CX1", equipamento="caixa",
         uso="P0", alg="T2", modo="B", exp="E",
         para="PIN digitado no teclado do caixa, conferido direto pelo V6"),
    dict(nome="TAK_CX1", origem="equipamento", donos=(EMISSOR,),
         sob="TMK_CX1", equipamento="caixa",
         uso="M3", alg="T2", modo="C", exp="E",
         para="retail MAC das mensagens do caixa (M2 no pedido, M0 na "
              "resposta)"),
    dict(nome="TDK_CX1", origem="equipamento", donos=(BIOMETRIA,),
         sob="TMK_CX1", sob_de=EMISSOR, equipamento="caixa",
         uso="D0", alg="T2", modo="B", exp="E",
         para="cifra a captura biométrica no caixa; só o servidor "
              "biométrico a decifra (C2)"),
    dict(nome="BIO_DEK", origem="gerada", donos=(BIOMETRIA,),
         uso="D0", alg="", modo="B", exp="N",
         para="cifra os templates de referência na base do servidor "
              "biométrico (C0, C2)"),
]

POR_NOME = {c["nome"]: c for c in CHAVES}

# Os equipamentos fora do HSM que recebem chave por componentes. O arquivo de
# cada um faz o papel da memória segura do equipamento.
EQUIPAMENTOS = {"KIK": "terminal", "KEK_PERSO": "personalizador",
                "KEK_AG": "pinpad", "TMK_CX1": "caixa"}


def caminho(nome):
    return os.path.join(DADOS, nome + ".json")


def le(nome):
    """O arquivo de uma instituição ou equipamento; {} se não existe."""
    try:
        with open(caminho(nome)) as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def grava(nome, conteudo):
    os.makedirs(DADOS, exist_ok=True)
    tmp = caminho(nome) + ".tmp"
    with open(tmp, "w") as f:
        json.dump(conteudo, f, indent=2, sort_keys=True)
        f.write("\n")
    os.replace(tmp, caminho(nome))


def bloco(instituicao, chave):
    """O key block (sob a LMK) que a instituição guarda para a chave."""
    b = le(instituicao).get("chaves", {}).get(chave)
    if b is None:
        raise KeyError("%s não tem a chave %s: rode app/cerimonia.py"
                       % (instituicao, chave))
    return b["bloco"]
