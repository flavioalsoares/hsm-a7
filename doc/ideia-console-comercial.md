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
| 8 | Console de texto: o operador digita os comandos num terminal serial | quadro binário com CRC; o `hsmtool` faz o papel do terminal | médio: análise abaixo, "Item 8" |
| 9 | O HSM sorteia o componente de uma chave e o entrega ao custodiante, com o KCV | **implementado em 2026-12-14**: `0x83 GEN_COMPONENT`, `hsmtool comp-gen` | — |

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

## Item 8: console de texto, operável por um humano

*Análise de 2026-12-08, a pedido do usuário. Não implementada; o usuário vai
pensar.*

| Na categoria | Aqui |
|---|---|
| o console é de texto: o operador digita os comandos num terminal serial | quadro binário `LEN \| CMD \| PAYLOAD \| CRC32` (apêndice B do manual); um terminal comum não serve, e o `hsmtool` faz o papel do terminal |

### A proposta do usuário

Cada pedido vira uma linha de texto, com o opcode e os valores em hex, sem
`0x`. Os programas em Python continuam fazendo a mesma coisa, mas passam a
"digitar" os mesmos comandos que um humano digitaria.

```
> 2C 00 02 4B30 54 42 45 0123...CDEF      pedido: opcode e payload em hex, Enter
00 A1B2C3 01 02 05                        resposta: status e payload em hex
```

### Por que é viável

- **Firmware:** `fw/src/cmd.c` recebe o quadro e chama `dispatch()`. Dali em
  diante, a tabela de comandos, o estado, o log e os cerca de 35 handlers
  trabalham sobre o payload binário. O console de texto troca só a camada de
  transporte. O hex é convertido em byte enquanto chega, direto no `g_rx`
  que já existe, e a resposta é convertida para hex durante o envio. Não
  precisa de buffer novo (a DMEM tem cerca de 4,9 KB livres). Nenhum handler
  muda.
- **Python:** tudo passa pelo `command(cmd, payload)` do `hsmtool`. Mudam esse
  método e o modelo do dispositivo em `host/test_hsmtool.py`. O
  `cerimonia.py`, a `regressao.py` e a `app/` não mudam.

### Regras do hex (combinadas com o usuário)

- Valores sem `0x`: `0x2C` vira `2C`; uma chave vira a sua sequência de dígitos.
- Número par de dígitos: o payload é feito de bytes. Uma quantidade ímpar é
  recusada, e o firmware não completa o valor sozinho, porque um dígito
  esquecido viraria outro componente e o erro só apareceria no KCV.
- Maiúscula e minúscula valem (`2c` = `2C`).
- Espaços são opcionais e só separam campos visualmente.
- Qualquer outro caractere recusa a linha inteira; nada é executado.

### Os dois níveis de legibilidade

| | Nível 1: hex por linha | Nível 2: sintaxe por comando |
|---|---|---|
| Exemplo | `2C 00 02 4B30 54 42 45 <comp>` | `2C 0 2 K0 T B E <comp>` |
| Campos | em hex; o operador consulta o apêndice B | com nome e valor em texto |
| Firmware | um leitor de linha genérico, cerca de 150 a 250 linhas | um analisador para cada um dos ~35 comandos |
| Superfície de ataque | pequena: decodificar hex | maior: um analisador por comando |
| Esforço | 2 a 3 dias com os testes | várias semanas |

### Texto ao lado do binário (A) ou no lugar dele (B)

Os dois convivem na UART sem ambiguidade: um quadro binário começa pelo byte
alto do `LEN` (`0x00` a `0x0C`), e uma linha de texto começa por um caractere
imprimível.

| | A. ao lado | B. no lugar |
|---|---|---|
| Testbenches | os 26 que montam quadros ficam iguais; entra um `tb_console_texto` | os 26 mudam; cada um tem a própria cópia de `send_cmd_pl`/`get_response`, que iriam para um `sim/tb/inc/console.vh` comum |
| Injetor de glitch | igual | muda o RTL: `rtl/soc/glitch_inj.v` reconhece o quadro binário de configuração; mudam também `glitch.py` e `tb_glitch` |
| Simulação exigida | só firmware: o testbench novo e os que cobrem o código, mais a `regressao.py` | RTL alterado: suíte completa, cerca de 23 h |
| Tempo dos testbenches | igual | os de console ficam mais lentos: o hex dobra os bytes a 115 200 baud |
| Cobertura do texto | a placa (`regressao.py`) e o testbench novo | tudo |

### Pontos a decidir no caminho

- **CRC:** a linha de texto não tem. Um erro na UART deixa de ser detectado
  pelo transporte. Para componentes, o KCV continua pegando digitação errada.
- **Eco e edição:** o firmware passaria a ecoar o que é digitado e a aceitar
  backspace e cancelar a linha (Ctrl-C ou ESC). O Python ignoraria o eco.
- **Prazo de 250 ms entre bytes:** protege hoje contra quadro truncado, e uma
  pessoa digita mais devagar. No texto, quem fecha o pedido é o Enter, e uma
  linha longa demais é recusada.
- **Prompt:** mostrar `>` depois de cada resposta, ou continuar "mudo até ser
  perguntado". Banner no boot, nenhum dos dois.
- **Leitura do log:** cerca de 2 vezes mais lenta, com o payload em hex.
- **Documentação:** o apêndice B, o F.1, a seção 7 e a 51.3 do manual dizem
  hoje que o console não é de texto.

### Os testes (com o nível 1 e a opção A)

- `tb_console_texto`: eco, backspace, hex inválido, dígitos ímpares, linha
  longa, cancelar, e comandos com dual control;
- `host/test_hsmtool.py` com o modelo do dispositivo em texto;
- a `regressao.py` na placa.

### Recomendação da análise

Nível 1 com a opção A: só firmware, sem tocar o RTL nem a bancada de ataque,
sem a suíte de 23 h. Decisões pendentes do usuário: o nível, A ou B, e o
prompt.

## Item 9: o HSM gera o componente

*Registrado em 2026-12-11, a pedido do usuário. **Implementado em
2026-12-14** (branch `gera-componente`), com as decisões do usuário: saída
pelo console (UART), dual control a cada geração, componente de LMK em
`UNINITIALIZED` e de chave de trabalho em `OPERATIONAL`. O comando é o
`0x83 GEN_COMPONENT`; teoria na seção 7 do manual, teste na 45.6. O texto
abaixo é a análise anterior à decisão.*

### A pergunta

> Existe aqui um comando equivalente ao de gerar componente de um HSM de
> pagamento comercial?

Não. A cerimônia por componentes tem duas metades, e só uma existe:

| Metade | Na categoria | Aqui |
|---|---|---|
| **Gerar** o componente | um comando de console: o HSM sorteia o componente e o entrega ao custodiante (impresso, na tela do console ou num cartão), com o KCV | não há comando. `lmk-load --random` e `comp-load --random` sorteiam no PC (`os.urandom`). O `RANDOM` (`0x14`) sorteia no HSM, mas devolve bytes sem saber que são componente |
| **Formar** a chave a partir dos componentes | outro comando, com dual control | existe: `0x20` para a LMK, `0x2C` para chave de trabalho e KEK, com o KCV de cada componente |

O que já dá para fazer hoje, sem firmware novo: `hsmtool.py random -n 32`
e, com o valor mostrado, `lmk-load N <hex>`. O sorteio passa a ser do HSM
(TRNG com os testes de saúde, mais o CTR_DRBG), mas o componente sai pela
UART, aparece na tela do PC e volta ao HSM pela mesma UART. O HSM não sabe
que aqueles bytes eram um componente, e o log não diz isso.

### O comentário do `hsmtool.py`

`cmd_lmk_load()` justifica o sorteio no PC: "um componente gerado pelo
próprio módulo que vai guardá-lo não é split knowledge nenhuma". Na
categoria, o padrão comum é o contrário: o HSM sorteia, entrega cada
componente a um custodiante e não guarda nenhum. O split knowledge vem do
procedimento (cada pessoa recebe só o seu), não de onde o número nasceu.
O comentário foi corrigido com a implementação.

### O que o item tocaria

- **Firmware:** um comando de console novo, com código e nome deste projeto
  (`PLANO.md`, "Limite de fidelidade"). Ele sorteia pelo DRBG, devolve o
  componente e o KCV, grava no log **antes** ("componente gerado", sem o
  valor) e apaga o buffer. Estados: `UNINITIALIZED` para componentes da
  LMK; `OPERATIONAL` para chave de trabalho. Checklist de comando novo do
  `CLAUDE.md`, a decidir: dual control para gerar, ou só para formar.
- **Para onde vai o componente:** é a decisão que pesa.

| Saída | Como fica | O que falta |
|---|---|---|
| Console (UART), na tela do PC | o mais simples; igual ao `random` de hoje, com registro no log | o componente continua passando pelo PC |
| Display de 7 segmentos | 64 dígitos em grupos de 3, com os botões para avançar | lento, e vai contra uma regra do `CLAUDE.md`: o display nunca mostra KCV nem handle, porque o canal ótico não aparece numa captura da UART. Um componente no display seria material de chave nesse canal |
| Cartão do custodiante | o mais aderente: o componente vai do HSM ao cartão sem passar pelo PC | depende do leitor na placa (`doc/ideia-lmk-em-cartao.md`) |

- **Testes:** testbench do comando novo (o componente devolvido, formado de
  volta pelo `0x20`, dá o KCV previsto pelo host; o log tem o registro sem
  o valor; o buffer some depois), e o passo novo na `regressao.py`.
- **Manual:** seção 26 (cerimônia) e o apêndice B.

## O que este texto não decide

A ordem, o escopo e se algum item entra. Decisão do usuário.
