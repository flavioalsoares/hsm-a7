"""A trilha de uma transação: tudo o que acontece, em ordem, para a página
web repetir passo a passo (etapa 10.4).

Três tipos de evento:
- "msg": uma mensagem num salto (caminho, campos);
- "hsm": uma chamada ao HSM (quem, comando, campos, resposta, tempo);
- "nota": o que um participante fez ou decidiu.

Os campos de uma chamada ao HSM têm key blocks e PIN blocks: material
EMBRULHADO, que pode atravessar a fronteira. Chave e PIN em claro nunca
entram aqui."""

import time

EVENTOS = []

# A página acompanha a transação enquanto ela acontece: `SAIDA` recebe cada
# evento no momento em que ele acontece, e `PAUSA` (em segundos) segura o
# programa depois dele, para uma pessoa conseguir ler. A próxima chamada ao
# HSM só acontece depois da pausa. Pela linha de comando, nada disso vale:
# sem SAIDA e sem pausa.
SAIDA = None
PAUSA = 0.0


def limpa():
    del EVENTOS[:]


def anota(tipo, **kw):
    kw["tipo"] = tipo
    EVENTOS.append(kw)
    if SAIDA is not None:
        SAIDA(kw)
    if PAUSA:
        # Uma nota é texto curto: metade da pausa. Mensagem e chamada ao
        # HSM: a pausa inteira.
        time.sleep(PAUSA / 2 if tipo == "nota" else PAUSA)


def nota(texto):
    """`log` para a página: "  adquirente: M4, ..." -> quem e texto."""
    t = texto.strip()
    quem, sep, resto = t.partition(": ")
    if sep and quem in ("terminal", "chip", "adquirente", "bandeira",
                        "emissor", "atacante", "ATM", "biometria",
                        "concentrador"):
        anota("nota", quem=quem, texto=resto)
    else:
        anota("nota", quem="", texto=t.strip("= "))
