# Ideia: o console como o de um HSM de pagamento comercial

*Ideia registrada em 2026-12-03, a pedido do usuário. **Não implementada.** O
manual descreve o que existe; este texto descreve uma possibilidade.*

## A pergunta

> No console, consigo ter uma operação equivalente à de um HSM de pagamento
> comercial?

Em parte. O fluxo básico existe: componentes da LMK com KCV, dual control,
estados, chave de trabalho e KEK por componentes, log, autoteste, rede,
`ZEROIZE` e a autorização da tabela de decimalização. O que falta é o
controle fino de **quem** pode fazer **o quê**.

## O que falta

As descrições são da categoria, pela forma geral. Não copiar comandos,
mnemônicos nem telas de manual de fabricante (`PLANO.md`, "Limite de
fidelidade").

| # | Na categoria | Aqui | Peso na rotina |
|---|---|---|---|
| 1 | Cada officer tem uma identidade (cartão e PIN), e o log diz quem fez | os botões provam que havia duas pessoas, não quais | médio |
| 2 | Os componentes da LMK ficam em smartcards e a LMK é recarregada deles | os componentes são digitados no PC (seção 26 do manual) | médio |
| 3 | Várias LMKs ao mesmo tempo, e uma área para a LMK antiga, para traduzir key blocks da antiga para a nova | uma LMK; trocar é `ZEROIZE` e cerimônia nova, e os blocos do host ficam inúteis | **alto**: a troca periódica da LMK é rotina de banco |
| 4 | Autorização por atividade: cada categoria de função sensível é autorizada à parte, com prazo | um estado `AUTHORIZED` só, e o dual control dentro de cada comando de cerimônia | **alto** |
| 5 | Configurações de segurança: ligar e desligar comandos do host, regras de PIN, formatos de PIN block aceitos | fixo no firmware | médio |
| 6 | Console remoto pela rede, com TLS e smartcard | só a UART local | baixo aqui: ver `doc/ideia-autenticacao-rede.md` |
| 7 | Atualização de firmware assinada e licença por função | firmware em ROM no bitstream, de propósito (seção 24 do manual) | fora de escopo |

Os itens 1 e 2 já têm análise em `doc/ideia-lmk-em-cartao.md`.

## O que cada item tocaria

- **3, LMK antiga:** um segundo registro de LMK no key store e na flash, um
  comando de console para carregar a LMK nova por componentes ao lado da
  antiga, e um comando de host que recebe um key block sob a antiga e
  devolve o mesmo sob a nova. O teste: o KCV da chave igual antes e depois.
- **4, autorização por atividade:** uma tabela de atividades no firmware, e
  a checagem do dual control por atividade em vez de por comando. Os
  comandos que hoje pedem os botões continuariam pedindo.
- **5, configurações:** um registro de configuração na flash (como o da
  rede, D5 da fase 9), lido pelo despachante ASCII.

## O que este texto não decide

A ordem, o escopo e se algum item entra. Decisão do usuário.
