"""A trilha de uma transação: tudo o que acontece, em ordem, para a página
web repetir passo a passo (etapa 10.4).

Três tipos de evento:
- "msg": uma mensagem num salto (caminho, campos);
- "hsm": uma chamada ao HSM (quem, comando, campos, resposta, tempo);
- "nota": o que um participante fez ou decidiu.

Os campos de uma chamada ao HSM têm key blocks e PIN blocks: material
EMBRULHADO, que pode atravessar a fronteira. Chave e PIN em claro nunca
entram aqui."""

EVENTOS = []


def limpa():
    del EVENTOS[:]


def anota(tipo, **kw):
    kw["tipo"] = tipo
    EVENTOS.append(kw)


def nota(texto):
    """`log` para a página: "  adquirente: M4, ..." -> quem e texto."""
    t = texto.strip()
    quem, sep, resto = t.partition(": ")
    if sep and quem in ("terminal", "chip", "adquirente", "bandeira",
                        "emissor", "atacante", "caixa", "biometria",
                        "concentrador"):
        anota("nota", quem=quem, texto=resto)
    else:
        anota("nota", quem="", texto=t.strip("= "))
