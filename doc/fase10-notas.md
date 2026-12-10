# Fase 10 — duas aplicações de teste: compra e saque

O plano e as decisões estão no `PLANO.md`, Fase 10. Este arquivo registra o
que foi feito e como conferir.

O código das aplicações está em `app/`. Ele usa os clientes que já existem
em `host/` (`hsmhost.Host` na porta host, `hsmtool.HsmClient` no console) e
não reimplementa nenhum comando. As chaves e as bases ficam em `app/dados/`,
que não vai para o repositório.

## Etapa 10.1 — cerimônias e inventário das chaves (atos 1 e 3)

### O inventário

Uma placa só: as três instituições dividem o HSM e a LMK ("on-us geral").
Cada instituição guarda os seus key blocks (sob a LMK) no arquivo dela:
`app/dados/adquirente.json`, `bandeira.json` e `emissor.json`. A definição
está em `app/inventario.py`.

| Chave | Quem guarda | Uso | Alg. | Modo | Exp. | Como nasce | Para quê |
|---|---|---|---|---|---|---|---|
| ZMK_AB | adquirente, bandeira | K0 | 3DES duplo | B | E | componentes | transporta a ZPK_AB |
| ZMK_BE | bandeira, emissor | K0 | 3DES duplo | B | E | componentes | transporta a ZPK_BE |
| BDK | adquirente | B0 | 3DES duplo | X | E | componentes | DUKPT: IPEK (`I0`), PIN (`P2`), MAC (`M4`/`M6`) |
| KEK_T1 | adquirente | K0 | 3DES duplo | E | E | componentes | leva a IPEK ao terminal (`I0`) |
| KEK_PERSO | emissor | K0 | 3DES duplo | E | E | componentes | leva a MK do chip ao personalizador (`A2`) |
| TMK_AG | emissor | K0 | 3DES duplo | E | E | componentes | leva a TPK_AG ao PIN pad da agência |
| ZPK_AB | adquirente, bandeira | P0 | 3DES duplo | B | E | adquirente gera, `K4`/`K6` sob ZMK_AB | PIN na zona adquirente–bandeira |
| ZPK_BE | bandeira, emissor | P0 | 3DES duplo | B | E | bandeira gera, `K4`/`K6` sob ZMK_BE | PIN na zona bandeira–emissor |
| PVK | emissor | V2 | 3DES duplo | C | N | `K0` | PVV (`V4`, `V6`) |
| CVK | emissor | C0 | 3DES duplo | C | N | `K0` | CVV, CVV2, iCVV (`W0`, `W2`) |
| IMK | emissor | E0 | 3DES duplo | X | N | `K0` | MK do cartão (`A2`), ARQC (`A0`) |
| TPK_AG | emissor | P0 | 3DES duplo | B | E | emissor gera, `K4` sob TMK_AG | PIN escolhido na agência, na emissão (`V4`) |
| IDX_BASE | emissor | M0 | AES-256 | C | N | `K0` | índice da base: CMAC do PAN (`M0`) |
| DEK_BASE | emissor | D0 | AES-256 | B | N | `K0` | PAN cifrado na base (`C0`, `C2`) |

Por que cada chave nasce como nasce:

- **Componentes**, quando duas partes precisam ter a mesma chave e ninguém
  pode ver a chave inteira: as chaves de zona entre instituições, a BDK, e as
  chaves de transporte para equipamentos fora do HSM (o terminal, o
  personalizador de cartão e o PIN pad da agência). Cada componente entra com dual control.
- **Gerada no HSM** (`K0`), quando a chave fica só com uma instituição. Ninguém
  a vê, e ela sai com exportabilidade `N`: nunca sai do HSM, nem embrulhada.
- **Enviada a um equipamento**: o emissor gera a TPK_AG e a manda ao PIN pad
  sob a TMK_AG (`K4`). O PIN pad a abre com a TMK que montou dos componentes.
- **Trocada**, quando uma instituição gera a chave e a outra precisa dela: sai
  sob a ZMK do par (`K4`, key block versão B, porque a ZMK é 3DES) e entra
  sob a cópia da outra instituição (`K6`). O KCV é o mesmo nos dois lados.

Tudo que passa por terminal, zona ou cartão é 3DES, como na maior parte do
mercado. A base do emissor é AES.

### O terminal e o personalizador

O terminal T1, o personalizador de cartão e o PIN pad da agência são
programas Python. Os custodiantes digitam neles os mesmos componentes da KEK_T1,
da KEK_PERSO e da TMK_AG. O arquivo de cada um (`app/dados/terminal.json`,
`personalizador.json`, `pinpad.json`) faz o papel da memória segura do
equipamento.

Ato 3: o adquirente pede ao HSM a IPEK do terminal (`I0`, com a BDK, a KEK_T1 e o
KSN inicial `FFFF9999990000200000`). Ela sai sob a KEK_T1. O terminal a abre com a
KEK_T1 que montou dos componentes e confere o KCV.

### Como rodar

```bash
# cerimônia de verdade: 6 chaves por componentes, 2 componentes cada,
# dual control a cada componente. Num terminal interativo (não pelo `!`).
python3 app/cerimonia.py

# laboratório: sem botões; o Python embrulha as chaves de componentes sob a
# LMK de desenvolvimento. Não é como um banco trabalha.
python3 app/cerimonia.py --laboratorio --lmk <hex>

# confere o inventário guardado (K2 em cada bloco)
python3 app/cerimonia.py --confere
```

`--refaz` gera tudo de novo. As chaves que já existem são mantidas sem ele.

⚠ **Os componentes aparecem na tela e ficam em `app/dados/envelopes.json`.**
Num banco cada custodiante tem o seu envelope lacrado. Aqui o terminal e o
personalizador são programas e precisam deles.

⚠ **Os arquivos de `app/dados/` valem só sob a LMK em que foram feitos.** O
`cerimonia.py` recusa misturar: um `ZEROIZE` ou uma LMK nova exigem apagar
`app/dados/` e refazer.

### Resultado (2026-12-04, firmware `0.9.3`)

- **Laboratório, na placa:** as chaves e a IPEK do T1. Cada bloco conferido
  pelo `K2` (uso, algoritmo, modo, exportabilidade e KCV). O KCV de cada chave
  de componentes é o previsto pelo host. As duas ZPKs têm o mesmo KCV nos dois
  lados da zona. A IPEK que o terminal abriu é igual à do `dukpt.py`. Rodar de
  novo mantém as 11 chaves.
- **O caminho do PIN, com essas chaves:** PIN block DUKPT do T1 → `P2` para a
  ZPK_AB → `P0` para a ZPK_BE → `V4`/`V6` com a PVK. O PIN certo confere, e o
  PIN errado é recusado.
- **Cerimônia de verdade, com os botões (2026-12-05):** 6 chaves, 12
  componentes, cada um com dual control. Os 12 KCVs de componente e os 6 de
  chave montada conferem com os previstos pelo host. As 14 chaves e a IPEK do
  T1 passam no `--confere`; os slots voltaram a ficar livres. O KCV da chave
  que cada equipamento monta dos componentes é o mesmo do inventário. O PIN
  pelo caminho `P2` → `P0` → `V6` confere com as chaves da cerimônia.

⚠ **Durante a cerimônia, ninguém mais usa a placa.** Na primeira tentativa,
outro programa leu o log pela serial ao mesmo tempo: a resposta de um
componente chegou misturada, o KCV lido não conferiu, e a chave montada ficou
num slot. Desde então o `cerimonia.py` apaga o slot quando o KCV não confere,
e abre uma conexão da porta host por pedido (`app/hsm.py`): o HSM atende uma
conexão por vez e fecha a que fica 60 s sem pedido.

## Etapa 10.2 — emissão e base do emissor (ato 2)

`app/emissor.py` emite o cartão e mantém a base do emissor
(`app/dados/emissor.db`, SQLite). `app/equipamentos.py` simula os
equipamentos fora do HSM: o PIN pad da agência, o personalizador e o chip.

### A emissão

1. **PAN:** prefixo inventado `999999`, 9 dígitos aleatórios e o dígito de
   Luhn. Validade de 4 anos, código de serviço `201` (internacional, com chip),
   PSN `00`.
2. **PIN:** o cliente escolhe o PIN no PIN pad da agência. O PIN pad o manda em
   PIN block formato 0 sob a TPK_AG, e o emissor calcula o PVV (`V4`, PVKI 1).
   O PIN em claro só existe no PIN pad e dentro do HSM.
3. **CVV, CVV2 e iCVV** (`W0`, com a CVK): o CVV vai para a tarja, o CVV2 para o
   plástico, o iCVV para o chip.
4. **MK do chip:** o HSM a deriva da IMK e a entrega sob a KEK_PERSO (`A2`). O
   personalizador a abre e a grava no chip.
5. **Base:** o PAN cifrado (`C0`, DEK_BASE, IV por cartão) e o índice (o CMAC
   do PAN sob a IDX_BASE, `M0`). O índice acha o cartão sem guardar o PAN em
   claro.

### O que a base guarda, e o que não guarda

| Guarda | Não guarda |
|---|---|
| PAN cifrado e índice | PAN em claro |
| PVV e PVKI | PIN |
| validade, código de serviço, PSN | CVV, CVV2, iCVV (o emissor os recalcula com a CVK, `W2`) |
| último ATC aceito | MK do chip (sai da IMK, `A2`/`A0`) |
| contador de PIN errado, bloqueio | |
| conta e saldo | |

O que o portador leva fica em `app/dados/carteira.json`: o plástico (PAN,
validade, nome, CVV2), a tarja, o chip (MK, ATC, iCVV) e o PIN. Na vida real o
PIN só o portador sabe; aqui o terminal da compra precisa digitá-lo.

### O chip

O chip de teste (`Chip` em `app/equipamentos.py`) só tem a MK. A cada
transação ele incrementa o ATC e calcula o ARQC com a chave de sessão comum
(EMV Book 2, A1.3), preenchimento 1. O emissor confere pelo `A0`, esquema 1.

### Achado: o HSM não gera PIN

Na emissão o PIN é **escolhido pelo cliente**, no PIN pad da agência. A outra
forma comum no mercado é o emissor **gerar** o PIN dentro do HSM e imprimir a
carta-senha (PIN mailer) sem que ninguém o veja. Este HSM não tem comando para
isso. *Decisão do usuário (2026-12-05):* por enquanto o cliente escolhe o PIN;
a geração do PIN no firmware fica para decidir mais tarde.

### Como rodar

```bash
python3 app/emissor.py emite --nome "Ana Teste" --pin 1234 --saldo 1500.00
python3 app/emissor.py lista       # a base; o PAN aberto pelo C2
python3 app/emissor.py confere     # cada cartão da carteira
```

`emite` confere o cartão logo depois de emitir. `confere` usa os mesmos
comandos da compra: índice e PAN (`M0`, `C2`), CVV2 (`W2`), PIN pelo PIN pad
(`V6`), ARQC pelo chip (`A0`). Para cada um, exige também a recusa do valor
errado (CVV2 errado, PIN errado, ARQC com um bit trocado).

### Resultado (2026-12-05, firmware `0.9.3`, chaves da cerimônia)

- Dois cartões emitidos na placa: Ana Teste (PIN de 4 dígitos, R$ 1500,00) e
  Bruno Teste (PIN de 6 dígitos, R$ 80,00). `confere` passa nos dois: índice,
  PAN, CVV2, PIN e ARQC conferem, e os valores errados são recusados.
- Conferência independente do HSM, com a LMK de desenvolvimento: a MK gravada
  no chip é igual à do `host/emv.py` (opção A), e o CVV2 é igual ao do
  `host/cvv.py`.

## Manual

A Parte IX do manual (`doc/manual/07c-rede.md`, seções 50 a 52) descreve a
rede, o inventário das chaves, as cerimônias, a troca de chaves de zona, a
injeção no terminal e a emissão. Os programas estão no apêndice F.8, e os
termos novos no glossário. Cada etapa da fase que muda um procedimento muda
a Parte IX junto.

## Etapa 10.3 — a compra em linha de comando (ato 4)

`app/compra.py` faz o papel do terminal T1 e chama `app/adquirente.py`,
`app/bandeira.py` e o `autoriza()` de `app/emissor.py`. `app/mensagens.py`
define o formato (MTI e campos da ISO 8583, codificação nossa) e os campos do
MAC. Cada chamada ao HSM vai para `hsm.REGISTRO` (quem, comando, código,
tempo; nunca os campos), que a página da 10.4 vai mostrar.

A teoria está no manual, seção 53.

### Achado: o MAC DUKPT aceita até 160 bytes

O `M4` e o `M6` recusam com `15` dados de mais de 160 bytes
(`ASCII_DADOS_MAX`, `fw/include/cmd_ascii.h`). A primeira versão fazia o MAC
sobre a mensagem inteira (cerca de 190 bytes) e foi recusada. O MAC passou a
cobrir uma lista de campos (`MAC_CAMPOS`), como muitas redes fazem. Fica
registrado; aumentar o limite é mudança de firmware, e a decisão volta ao
usuário.

### Resultado (2026-12-05, firmware `0.9.3`, chaves da cerimônia)

- **Compra aprovada** (Ana, R$ 25,90): 8 chamadas ao HSM (`M4`, `P2`, `P0`,
  `M0`, `A0`, `V6`, `A0`, `M6`). O terminal confere o MAC da resposta, e o
  chip confere o ARPC. O saldo cai de R$ 1500,00 para R$ 1474,10.
- **Recusas** (Bruno, saldo R$ 80,00): R$ 100,00 → `51`; PIN errado → `55`,
  `55`, `75`; PIN certo com o cartão bloqueado → `75`; depois de
  `emissor.py desbloqueia`, R$ 50,00 → `00`, saldo R$ 30,00.
- O ATC na base acompanha o chip (Ana 1, Bruno 6).

## Etapa 10.4 — a página web

`python3 app/web.py` e abrir `http://127.0.0.1:8010`. Manual, seção 53.5, e
apêndice F.8.

- **Como funciona.** O servidor (`http.server` da biblioteca padrão, sem
  dependência nova) roda o mesmo `compra.compra()` da linha de comando. A
  trilha (`app/trilha.py`) guarda cada mensagem, cada chamada ao HSM (com
  campos e resposta) e cada nota, em ordem. Cada evento vai à página no
  momento em que acontece (uma linha JSON por evento, `application/x-ndjson`,
  sem `Content-Length`), e o programa espera a pausa escolhida na página
  antes do passo seguinte (`trilha.PAUSA`; uma nota, a metade). A conexão com
  o HSM já fechou quando a pausa começa: o prazo de 60 s da porta host não
  conta. O padrão é 1 s. Com 2 s, um saque leva cerca de 65 s, e as
  chamadas ao HSM ficam cerca de 3 s uma da outra. O botão pausar/continuar
  (`/api/pausa`, `trilha.SEGUE`) segura o programa no próximo evento; uma
  chamada ao HSM em curso termina antes. Se a página fecha pausada, ela
  solta o programa (`sendBeacon`), e a transação termina sem pausa.
- **Um pedido por vez.** Uma trava (`TRAVA`) põe em fila tudo o que toca a
  placa ou as bases: dois navegadores fazem fila, como as instituições na
  placa. Só a página e o `/api/pausa` passam fora da fila; por isso o
  servidor tem threads (`ThreadingHTTPServer`).
- **Log de auditoria pelo console.** `hsmtool.audit_decodifica()` foi
  separada de `cmd_audit()`, e a página usa a mesma função. O log não sabe
  qual instituição chamou: registra o IP, e as três saem do mesmo PC.
- **Só em `127.0.0.1`.** A página mostra o PAN em claro e os campos das
  chamadas (key blocks, PIN blocks); fica só na máquina de bancada.
- **A aba do saque** está desabilitada e entra com a 10.6.

### Resultado (2026-12-05)

Testada na placa com o Chrome sem tela, controlado pelo protocolo de
depuração (o Playwright desta máquina está quebrado): compra aprovada (Ana,
R$ 12,34) e PIN errado (Bruno, `55`, com o `V6` mostrado como "01 não
confere"); o log de auditoria lido pelo console mostra os mesmos comandos.
Nenhum erro de JavaScript.

## Etapa 10.5 — recusas e ataques

`python3 app/cenarios.py` roda os nove cenários na placa e confere, em cada
um, o código de resposta e a recusa do HSM no passo esperado. A página tem o
campo "Cenário". Manual, seção 54.

- **Venda digitada** (campo 22 = `010`, CVV2 no campo 48, coberto pelo MAC):
  sem chip e sem PIN; o emissor confere o CVV2 (`W2`) com a validade que veio
  na mensagem. Entrou para dar o cenário do CVV2 errado.
- **Recusa do HSM vira `96`** em cada instituição (antes, a exceção
  derrubava o programa).
- Os ataques dentro das instituições ficam em `adquirente.py`
  (`pin_como_dados`) e `bandeira.py` (`kb_alterado`), ligados pelo atributo
  `ataque`; os do caminho, em `compra.py`.

### Resultado (2026-12-05, firmware `0.9.3`)

```
PASS compra normal                            00   M4 P2 P0 M0 A0 V6 A0 M6
PASS PIN errado                               55   V6=01
PASS ARQC forjado                             05   A0=01
PASS MAC adulterado                           63   M4=01
PASS pedido repetido                          05   tudo 00; o ATC recusa
PASS venda digitada                           00   M4 M0 W2 M6
PASS CVV2 errado                              05   W2=01
PASS key block alterado                       96   P0=10
PASS chave de PIN usada para decifrar dados   00   C2=11, a compra segue
9 de 9 cenários conferem
```

Na página, `kb_alterado` e `repeticao` repetidos com o Chrome sem tela; o
log de auditoria mostra o `erro 10` do `P0` e o `erro 11` do `C2`.

### Achados (a decisão volta ao usuário)

1. **Venda digitada repetida debita duas vezes.** Sem chip não há ATC; o MAC
   e o CVV2 do pedido reenviado conferem. Na placa, R$ 1,00 reenviado custou
   R$ 2,00. Na rede real, o adquirente recusa KSN que não cresce, e o emissor
   recusa pedido duplicado (terminal, número da transação, data).
2. **O emissor não conta CVV2 errado.** Mil tentativas acham qualquer CVV2.

Os dois são do lado das instituições (Python), não do HSM.

**Corrigidos em 2026-12-05, por decisão do usuário:**

- o adquirente guarda o último contador de KSN de cada terminal
  (`app/dados/adquirente_ksn.json`) e recusa com `94`, depois do `M4`;
- o emissor guarda os pedidos atendidos (tabela `pedidos`: terminal, campo
  11, campo 13) e recusa com `94`; o terminal passou a mandar o campo 13
  (data, MMDD), coberto pelo MAC;
- o emissor conta os CVV2 errados (coluna `cvv2_errado`, criada na base
  existente por `ALTER TABLE`); no terceiro, `62` mesmo com o CVV2 certo.

Os cenários passaram de 9 para 13: repetição no terminal e dentro da rede,
com chip e digitada, e CVV2 por tentativa. Na placa: **13 de 13 conferem**.

## Etapa 10.6 — saque no ATM, com biometria simulada (ato 5)

`app/saque.py` (o ATM e o saque), `app/biometria.py` (a simulação e o
servidor biométrico), `Emissor.saque()` e `Emissor.estorno()`,
`equipamentos.Caixa`. Manual, seção 55. Na página, a aba "Saque com
biometria".

- **Chaves** (inventário): TMK_CX1 por componentes; TPK_CX1, TAK_CX1 (uso
  `M3`) e TEK_CX1 geradas e mandadas ao ATM sob a TMK (versão B); BIO_DEK
  na base biométrica. A TEK é mandada pelo emissor e guardada pelo servidor
  biométrico (`sob_de` no inventário). `cerimonia.py --so` refaz só algumas
  chaves.
- **Conferido o que o plano deixou em aberto:** o `V6` aceita a TPK do ATM
  direto, sem tradução. Nenhum comando faltou.
- **O MAC cobre o resumo SHA-256 da captura** (campo 63): a captura cifrada
  tem 144 caracteres, e o `M2` aceita até 160 bytes de dados.
- **A captura leva o número da transação dentro**, cifrado: uma captura
  gravada não serve em outra transação.
- **O template em claro não vai para a trilha:** a resposta de todo `C2` é
  trocada pelo tamanho dela em `hsm.py`. A primeira versão da página mostrava
  o template decifrado na tabela de chamadas ao HSM.
- **Biometria por tentativa:** contador `bio_errado` no cartão; no terceiro,
  `62`. Com a lição da 10.5 (contar e lembrar são papéis das instituições),
  ele entrou junto.
- **Biometria simulada:** limiar 55; falsa rejeição 1,1% e falso aceite 0,3%
  com 2000 clientes sintéticos. Os cenários usam leitura boa (qualidade 0,8),
  para o resultado não depender da sorte.

### Resultado (2026-12-05, firmware `0.9.3`)

Com as chaves do ATM em laboratório (TMK sem botões):

```
PASS saque normal                  00   M2 M0 A0 V6 C2 C2 A0 M0
PASS biometria não confere         05   nota abaixo do limiar
PASS PIN errado no ATM           55   V6=01, sem biometria
PASS saldo insuficiente            51
PASS MAC adulterado no ATM       63   M2=01
PASS captura antiga reenviada      05   o nº da transação não confere
PASS falha na entrega das notas    00   estorno 00, saldo de volta
PASS biometria por tentativa       62
8 de 8 cenários conferem
```

Na página, o saque normal e a falha na entrega repetidos com o Chrome sem
tela.

### Cerimônia da TMK (2026-12-05)

`python3 app/cerimonia.py --refaz --so TMK_CX1 TPK_CX1 TAK_CX1 TEK_CX1`,
com os botões. TMK_CX1 com KCV `FE26F2`, igual ao previsto antes de montar
(componentes `1E65B9` e `3322CB`, conferidos no HSM); TPK_CX1 `695B9A`,
TAK_CX1 `E523FA`, TEK_CX1 `C6A2BA`. As chaves da compra, o terminal T1 e a
BIO_DEK não mudaram (o `--so` limita o `--refaz`).

Com as chaves da cerimônia: **21 de 21 cenários** na placa (13 da compra e
8 do saque). `hsmtool build` CONFERE; `regressao.py` PASS (443 s).

## Fechamento da fase 10 (2026-12-07)

As seis etapas estão feitas e validadas na placa. O fechamento usou o
firmware `0.9.4` (cortes novos do TRNG, `doc/fase2-notas.md`), que mudou
depois da última validação da fase.

- Simulação: suíte completa sem `FAIL` em 2026-12-07 (23 h 03), já com o
  RTL e o firmware de hoje. Nenhuma outra, pela regra de 2026-12-03.
- Placa: `hsmtool build` CONFERE; `regressao.py` PASS (23 passos, 540 s);
  `app/cerimonia.py --confere` com as 23 entradas do inventário e o T1
  conferidos pelo `K2` (LMK KCV `909558`); `app/cenarios.py` com **21 de 21
  cenários** (13 da compra e 8 do saque).

**Decisão do usuário (2026-12-07):** o projeto, como está, serve ao objetivo
de estudar e treinar o funcionamento de um HSM. As falhas conhecidas ficam
como estão, registradas e sem conserto:

- o teste de reinício do TRNG reprovado (`doc/fase2-notas.md`, "H medido");
- o registro de boot que faltou em um de três religamentos
  (`doc/fase4-notas.md`);
- os riscos aceitos já registrados nas fases (LMK em claro na flash, pilha
  de rede na mesma CPU das chaves).

As ideias em `doc/ideia-*.md` ficam para depois, talvez, e só entram por
decisão do usuário.

## Etapa 10.7 — o concentrador dos ATMs e a troca de zona (2026-12-09)

Pedido do usuário, depois do fechamento: ver as chaves de zona no saque,
"tanto para a biometria quanto para o PIN", com os pontos onde a informação
é aberta e cifrada de novo para a zona seguinte. A pergunta era se isso é
possível com um HSM só. É: a zona é definida pela chave, e não pela caixa.

Decisões do usuário (2026-12-09): fazer o concentrador dos ATMs, e criar
o comando de tradução de dados, "mais correto e mais próximo do real".

### O comando `C8`

O caminho sem ele seria um `C2` com a chave de origem seguido de um `C0`
com a de destino: o dado em claro passaria pelo programa do concentrador. A
categoria tem um comando de tradução de dados; o `C8` é o deste projeto
(códigos próprios, como todos).

- `keystore_dados_abre()`, `keystore_dados_fecha()` e
  `keystore_dados_apaga()`, em `keystore.c`, seguem o modelo do PIN no `P0`:
  o claro fica em `g_dclaro`, dentro do key store, entre abrir e fechar. O
  tratador (`h_c8()`) nunca o vê. `g_dclaro` entra no `keystore_init()` e na
  prova de zeroização; o despachante a apaga no fim de todo comando.
- As cifras são as de `keystore_cbc_confere()` e
  `keystore_tdes_cbc_confere()`: dupla execução, e o uso e o modo conferidos
  lá. Nenhuma checagem nova de chave.
- Uma chave por vez no slot efêmero, como no `P0`.

Checklist do comando:

- Estados: só `OPERATIONAL`.
- Dual control: não. É operação, não cerimônia.
- Em laço, com entradas escolhidas: decifra sob a origem **para** a chave
  de destino. Só entrega o claro a quem também decifra sob o destino, o que
  já era possível com um `C2` sob a origem. Destino de modo `E` recebe e não
  devolve.
- `exportability`: não se aplica; nenhuma chave sai.
- Log: entra antes, como todo comando da porta host.

### O concentrador

`app/concentrador.py`. O concentrador é do emissor e divide a LMK com ele.
Ele guarda as chaves de sessão do ATM (TPK, TAK e TEK passaram do emissor
e do servidor biométrico para ele) e as de zona com o emissor. As quatro
chaves de zona (ZPK_CE, ZAK_CE, ZEK_CE e ZEK_EB) nascem no HSM (`K0`) e o
mesmo key block fica com os dois lados: `cerimonia.py` passou a guardar a
chave gerada para todos os donos, e tira do arquivo de cada instituição as
chaves que o inventário não dá mais a ela.

A ZEK_EB é AES, e as outras são 3DES: o emissor traduz do 3DES para o AES.
Por isso o ATM completa a captura até múltiplo de 16 bytes (era 8).

A página ganhou a caixa do concentrador e as três zonas. `hsm.Host` ganhou
o campo `para`, que diz para que serve um pedido quando o comando e a chave
não bastam (o concentrador faz `M2` e `M0` com a TAK e com a ZAK_CE, as duas
`M3`).

### Resultado (2026-12-09, firmware `0.9.5`)

- Simulação: `tb_traduz` PASS (195 min), `tb_ascii` PASS (46 min) e
  `tb_zeroize` PASS (39 min), os três em paralelo. As variantes do firmware
  (`HSM_TESTE_ETH`, `HSM_TESTE_MR`, `HSM_TESTE_TRNG`) compilam.
- Bitstream: timing +0,444 ns, 0 critical warnings. Só o firmware mudou.
- Placa: `hsmtool build` CONFERE (SHA-256 `6c4d2c55…`); a LMK continuou
  (KCV `909558`, `OPERATIONAL`). `regressao.py` PASS, 24 passos em 492 s;
  `dados-confere` em 4,4 s.
- `cerimonia.py --so ...`: as sete chaves sem botões. A TPK, a TAK e a TEK
  novas foram ao ATM sob a TMK_CX1, e as antigas saíram do emissor e do
  servidor biométrico.
- `cenarios.py`: 21 de 21. No saque normal, 15 chamadas ao HSM, com os dois
  `C8`. O `C8` levou 150 ms na placa.
- A página (`/api/saque`) mostra o caminho ATM → concentrador → emissor →
  biometria e o propósito de cada `M2`/`M0` do concentrador.

