# HSM educacional em FPGA — Artix-7 XC7A35T (QMTECH)

Projeto de estudo: construir, do zero, um módulo criptográfico com hierarquia de
chaves, cerimônia de carga, key blocks e API de host — reproduzindo a arquitetura
de um HSM real em escala reduzida.

**Este dispositivo não é um HSM.** Não há PUF, malha antitamper, sensores físicos,
RNG certificado nem qualquer validação FIPS/PCI. O objetivo é entender a
arquitetura de dentro para fora, não proteger material de chave real. Nenhuma
chave de produção deve jamais ser carregada nele.

---

## Alvo declarado — para onde este projeto aponta

*Decidido em 2026-08-08.*

O modelo de referência é um **HSM de pagamento comercial**, e não
um token PKCS#11 genérico. Isso não muda as fases 1 a 4; muda **duas escolhas**
que já estavam em aberto:

| Onde | Escolha |
|---|---|
| Fase 3, key blocks | **ANSI X9.143** (TR-31 versão D), que é o formato que os HSM de pagamento comerciais consomem e produzem |
| Fase 5, API de host | **Command set ASCII** de dois caracteres sobre socket, não `.so` PKCS#11 |

**O que este projeto passa a ensinar bem:** a fronteira criptográfica, a
hierarquia sob uma LMK, key blocks com *usage*, *mode of use* e
*exportability*, KCV, cerimônia com split knowledge e dual control, estado
autorizado, POST, e por que a API é a superfície de ataque de um HSM. Quem
terminar isto lê o manual de um HSM de pagamento comercial reconhecendo
decisões em vez de
decorando comandos.

**O que ele continua NÃO ensinando, e é bom deixar escrito:** o command set
real de cada fabricante e seus códigos, os esquemas de LMK proprietários,
e o negócio de pagamento propriamente dito — PIN blocks ISO 9564, PVV,
offsets IBM 3624, CVV, ARQC/EMV, DUKPT. Nada disso está em nenhuma das sete
fases. **Este projeto não substitui o equipamento nem o manual dele.**

Se algum dia o alvo mudar, esta seção muda primeiro, e as duas escolhas
acima mudam com ela.

### Aderência antes de variação — *decidido em 2026-08-31*

O objetivo é **aprender a usar um HSM comercial**. Portanto, em comandos e
em experiência de uso, este dispositivo segue o padrão da categoria; ideias
próprias vêm **depois**, e só depois de o padrão estar implementado e
entendido.

A regra prática, para quando uma decisão aparecer:

> Diante de uma escolha, a pergunta não é "o que seria melhor" — é **"o que
> um HSM comercial faz"**. Se as duas respostas coincidirem, ótimo. Se
> divergirem, segue-se o padrão e registra-se a divergência como ideia para
> depois, em vez de implementá-la.

**Por que a regra vale mais que o julgamento caso a caso:** um projeto
didático que "melhora" o modelo enquanto o ensina produz alguém que aprendeu
o projeto, não o assunto. As decisões de um HSM comercial que parecem
estranhas de fora quase sempre têm uma cicatriz atrás — e descobrir qual é o
conteúdo. Trocar a decisão antes de entender a cicatriz apaga a lição.

**O que isso já decide**, sem esperar caso a caso:

- comandos que aceitam **chave em claro no pedido** não existem na
  categoria; manter os nossos é que seria a variação
- recusa automática de "chave mestra fraca" **não** é o controle padrão — o
  controle é o KCV a cada componente, conferido pelo custodiante contra o
  registro dele. Recusa por paridade existe, mas é herança do DES
- apagar uma chave individual é padrão, e falta aqui
- **formar chave de trabalho a partir de componentes** é padrão, e falta
  aqui. Hoje uma chave só nasce gerada internamente ou importada de um key
  block; falta o caminho em que custodiantes entram com as partes e o
  equipamento devolve a chave **embrulhada sob a LMK**. É o mesmo split
  knowledge da cerimônia de LMK, um nível abaixo — e a peça difícil (o key
  block X9.143) já existe. Detalhes em `doc/fase3-notas.md`

⚠ **O desvio estrutural que ainda não foi enfrentado**, e é o maior:

| | |
|---|---|
| **console** | local, física. Carga de LMK, mudança de estado, diagnóstico |
| **host** | onde as transações entram. Nunca vê chave em claro, nunca carrega LMK |

Um HSM comercial tem **duas interfaces separadas**. Aqui há **uma só**, e a
cerimônia de LMK viaja pela mesma UART que tudo o mais. Já está registrado
como a maior distância deste projeto em relação ao modelo (§4); esta seção
acrescenta que fechá-la é **aderência**, não melhoria.

⚠ **E o defeito NÃO é a chave viajar em claro.** A porta de console de um
equipamento comercial é uma serial comum, e os componentes digitados ali
atravessam o cabo em claro do mesmo jeito. O controle nunca foi
criptográfico — é **ambiental e procedimental**: sala controlada, acesso
registrado, dois custodiantes, dual control.

**A premissa deste projeto é a mesma, e fica escrita aqui:** assume-se que a
cerimônia acontece em ambiente controlado. O dispositivo não sabe se está
numa sala cofre; quem garante isso é o procedimento.

O que falta, então, é outra coisa: **console e host compartilham a porta e
a máquina**. Num equipamento comercial o host — a máquina na rede, a que
pode ser comprometida — fica na outra porta e nunca carrega componente. Aqui
os componentes passam pelo host.

> O dual control protege contra **carregar** a chave mestra. Não protege
> contra **observá-la** sendo carregada. Quem protege contra observar é a
> separação de portas.

*Ideias registradas em 2026-11-25, a pedido do usuário; não implementadas:*

- *Porta host em Ethernet, com TCP/IP na placa. Fecharia este desvio: host
  na rede, console sozinho na UART. **Virou a fase 9** (2026-11-30), abaixo.
  Análise em `doc/ideia-ethernet.md`.*
- *Cartão EMV de teste num Java Card, com o leitor PC/SC do usuário, para o
  ARQC de ponta a ponta num chip de verdade. Depende da 8.10. Análise em
  `doc/ideia-cartao-emv.md`.*
- *A pilha TCP/IP fora da memória das chaves: um segundo processador só para
  a rede, ou a proteção de memória (PMP) da CPU. Registrada em 2026-11-30;
  neste hardware não vale a pena, por decisão do usuário (faltam de 1 a 2
  BRAM, e custa semanas). Análise em `doc/ideia-processador-rede.md`.*
- *O console com o controle fino da categoria: identidade de cada officer,
  várias LMKs e a troca da LMK com tradução dos key blocks, autorização por
  atividade com prazo, configurações de segurança. Registrada em 2026-12-03.
  Em 2026-12-08 entrou o item 8: console de texto, operável por um humano
  num terminal serial. Em 2026-12-11 entrou o item 9: o HSM gerar o
  componente e entregá-lo ao custodiante (implementado em 2026-12-14, `0x83
  GEN_COMPONENT`). Análise em
  `doc/ideia-console-comercial.md`.*
- *Autenticação na porta host da rede: lista de clientes permitidos, TLS com
  autenticação mútua, comandos liberados por cliente. Hoje qualquer máquina
  da sub-rede conecta. Registrada em 2026-12-03. Análise em
  `doc/ideia-autenticacao-rede.md`.*

⚠ **Limite de fidelidade, e ele é deliberado.** Mnemônicos, códigos de erro
e esquemas de LMK de fabricante **não** entram — nem de memória, nem de
manual proprietário (ver `THIRD-PARTY.md` e a seção acima). Onde a fidelidade
exigir um detalhe desses, a fonte é **norma pública** — X9.24, X9.143,
ISO 9564, PCI PIN Security — e a procedência é registrada, como já se faz
com os vetores de teste.

---

## 0. Restrições invioláveis do projeto

Esta seção vem primeiro por um motivo: é checklist, não introdução. Ler antes de
qualquer comando na Vivado que toque em segurança do dispositivo.

### PROIBIDO — nenhuma destas operações será executada neste projeto

| Operação | Motivo |
|---|---|
| Queimar **qualquer** eFUSE | OTP, irreversível. Inclui `FUSE_USER`. |
| `CFG_AES_ONLY` | Brick permanente se a chave for perdida ou errada. |
| Desabilitar JTAG (`W_DIS`/`R_DIS`) | Elimina a única via de recuperação. |
| `program_efuse` na Vivado / `-efuse` no bitstream | Idem. |

Regra prática: se a operação contém a palavra **eFUSE**, ela não acontece.
Qualquer tutorial que mande queimar fusível é lido, documentado e não executado.

### Permitido — risco zero, recuperável por JTAG

- Chave AES em **BBRAM** (`BITSTREAM.ENCRYPTION.ENCRYPTKEYSELECT bbram`)
- `DNA_PORT` — identificador único, read-only de fábrica
- SPI flash — sempre reprogramável por JTAG indireto
- XADC (temperatura/tensão), MMCM/DRP, ICAP
- Qualquer coisa que seja apenas bitstream

### Nota de hardware verificada no esquemático

No core board QMTECH (`Artix7-DDR3-V5.pdf`, `XC7A35T-FTG256`), o pino **F8
(`VCCBATT`) está ligado ao rail `1V8`**, o mesmo do `VCCAUX` (pino L10). Não há
bateria nem suporte para uma.

**Consequência:** a chave em BBRAM é perdida a cada power-off e precisa ser
recarregada por JTAG. Isso é desejável aqui — nada persiste no hardware — e é
exatamente o comportamento do HSM comercial cuja bateria descarregou.

---

## 1. Arquitetura alvo

```
                    ┌───────────────────── FPGA ───────────────────────┐
                    │                                                  │
  console (PC)      │                                                  │
  ┌─────────┐ UART  │  ┌──────────┐     ┌───────────────────────────┐  │
  │ hsmtool │◄─────►│  │ NEORV32  │◄───►│ CFS: AES-256, SHA-256,    │  │
  │   .py   │ 115k2 │  │ RV32IMC  │     │ TRNG, Montgomery (RSA,    │  │
  └─────────┘       │  │ IMEM ROM │     │ ECC), DNA, XADC           │  │
                    │  └─┬──────┬─┘     └───────────────────────────┘  │
                    │    │      │ XBUS                                 │
                    │    │    ┌─▼──────────┐  ┌──────────────┐         │          host (PC)
                    │    │    │ decodif.:  ├─►│ MAC Ethernet │◄────────┼── PHY ── hsmhost.py
                    │    │    │ uma janela │  │ (fase 9)     │         │          TCP 1500
                    │    │    └────────────┘  └──────────────┘         │
                    │  ┌─▼────────────────────────────────────┐        │
                    │  │ key store (BRAM, NUNCA DDR3)         │        │
                    │  │ LMK, 16 slots, slot efêmero, estado  │        │
                    │  └─┬────────────────────────────────────┘        │
                    │  ┌─▼────────────┐ ┌──────────┐ ┌────────┐        │
                    │  │ SPI flash    │ │ 2 botões │ │ 7-seg  │        │
                    │  │ ≥ 4 MB: LMK, │ │ dual     │ │ estado │        │
                    │  │ slots, rede, │ │ control  │ └────────┘        │
                    │  │ log          │ └──────────┘                   │
                    │  └──────────────┘          DDR3: sem ligação     │
                    └──────────────────────────────────────────────────┘
```

**Decisões e o porquê:**

- **NEORV32** em vez de LiteX/MicroBlaze: VHDL autocontido, sem geradores no
  caminho, e o **CFS** (Custom Functions Subsystem) é um slot de periférico feito
  para encaixar coprocessadores. Em projeto de segurança, "nada de mágica
  escondida" vale mais que conveniência.
- **Chaves só em BRAM — e na região segura da flash.** A DDR3 é externa e
  sondável; o barramento fica exposto nos conectores. Até a fase 3 a LMK não
  saía da BRAM em circunstância nenhuma. *Em 2026-10-15, por decisão do
  usuário, a região da SPI flash a partir de 4 MB passou a ser tratada como
  memória segura* — o papel da memória com bateria de um HSM comercial — e a
  LMK persiste nela. É uma premissa de projeto didático, não uma propriedade
  da placa: a flash é um chip comum, e quem tiver um gravador a lê. Ver
  `doc/fase4-notas.md`.
- **UART antes de Ethernet.** Canal simples, observável com analisador lógico —
  o que permite *provar* que material de chave em claro nunca cruza a fronteira.
  A Ethernet entrou na fase 9, pelo XBUS e só para o MAC, atrás de um
  decodificador de uma janela, sem DMA e sem busca de instrução. A DDR3
  continua sem ligação.

### Fronteira criptográfica

Dentro: LMK, chaves de trabalho em claro, estado do DRBG — e, desde a
fase 4, a região da SPI flash a partir de 4 MB, tratada como memória segura.
Fora: key blocks wrapped, KCVs, criptogramas, handles, log de auditoria.
Nada da primeira lista atravessa para a segunda. Todo comando novo é avaliado
contra essa regra antes de ser implementado.

---

## 2. Fase 1 — SoC base

**Objetivo:** infraestrutura confiável antes de qualquer cripto.

### Entregáveis

1. `hsm_top.v` — toplevel, MMCM 50 MHz → 100 MHz, reset síncrono
2. XDC com clock, UART, botões, LEDs, 7-seg
3. NEORV32 instanciado: RV32IMC, IMEM/DMEM em BRAM, UART0, GPIO
4. Firmware C: `main.c` + parser de comandos
5. `host/hsmtool.py` — CLI do host

### Protocolo (definir agora, não depois)

```
  ┌────────┬─────┬──────────┬────────┐
  │ LEN(2) │CMD(1)│ PAYLOAD  │CRC32(4)│
  └────────┴─────┴──────────┴────────┘
   big-endian, LEN cobre CMD+PAYLOAD
```

Resposta: `LEN | STATUS(1) | PAYLOAD | CRC32`. Timeout de 2 s no host.
Metade dos bugs de HSM caseiro nasce de framing frouxo — este é fechado desde o
primeiro commit.

### Comandos da fase

`0x01 PING` → `PONG` · `0x02 GET_VERSION` · `0x03 GET_DNA` (lê `DNA_PORT`)

Os tres validados em hardware. O `GET_DNA` so fechou na Fase 2, com o CFS:
o `DNA_PORT` e primitiva Xilinx e precisava de um caminho ate a CPU.

### Critérios de aceitação

- [x] `hsmtool.py ping` responde em < 50 ms, 10.000 iterações sem erro de CRC —
      em hardware 2026-07-31: 0 erros, mediana 4,36 ms, p99 4,85 ms, máx 6,50 ms
- [x] Frame malformado → `STATUS_BAD_CRC`, nunca trava a máquina de estados —
      `tb_uart_frame` em simulação, e opcode desconhecido confirmado na placa
- [x] Relatório de utilização arquivado em `doc/utilization_fase1.txt` (linha base)
- [x] Timing clean com 100 MHz — WNS +5,950 ns, todas as restrições atendidas

---

## 3. Fase 2 — engines e self-test

**Objetivo:** primitivas corretas e verificáveis. Correção antes de desempenho.

### Cores

| Bloco | Fonte | Notas |
|---|---|---|
| AES-256 | secworks/aes | ECB e CBC; encrypt + decrypt |
| SHA-256 | secworks/sha256 | HMAC em firmware sobre o core |
| TRNG | neoTRNG (NEORV32) | fonte de entropia bruta |
| CTR_DRBG | firmware | AES-256, reseed por política |

**Cuidado térmico:** manter o array de osciladores em anel pequeno (meia dúzia
de anéis). Centenas geram calor e ruído de alimentação localizado sem ganho.

### Health tests — onde está o aprendizado real

Implementar em firmware, sobre a fonte bruta, conforme SP 800-90B:

- **RCT** (Repetition Count Test) — corta na repetição de amostra idêntica
- **APT** (Adaptive Proportion Test) — janela de 512/1024 amostras
- Falha em qualquer um → estado `TAMPERED`, DRBG parado, LED vermelho

Escrever esses testes ensina mais sobre certificação de HSM que qualquer
whitepaper: eles são o motivo de um HSM real levar meses de validação.

### POST — power-on self-test

No boot, antes de aceitar qualquer comando, o firmware roda os KAT:

- AES-256 ECB/CBC — vetores CAVP (`vectors/aes256.txt`)
- SHA-256 — vetores FIPS 180-4
- HMAC-SHA-256 — RFC 4231
- DRBG — vetores SP 800-90A

**Falhou um vetor → o HSM não entra em operação.** Não é capricho: é literalmente
o requisito de self-test do FIPS 140-3. Você implementa a exigência e entende de
onde ela veio.

Os mesmos vetores rodam em simulação nos testbenches. Se um KAT passa no
testbench e falha no POST, o problema está no barramento, não no core.

Por isso o barramento tem testbench próprio: `tb_cfs` replica os vetores do
NIST **através do mapa de registradores** do coprocessador, e não direto nos
cores. É a mesma família de defeito que o parágrafo acima antecipa — ordem de
palavra trocada, handshake mal esperado — pega em simulação, onde custa
segundos.

### Comandos da fase

`0x10 AES_ENC` · `0x11 AES_DEC` · `0x12 SHA256` · `0x13 HMAC` · `0x14 RANDOM`
· `0x15 SELFTEST`

### Critérios de aceitação

- [x] Todos os KAT passam em simulação **e** no POST — AES-256 (1620 vetores
      CAVP) e SHA-256 (65 mensagens SHAVS) em simulação, nos cores e através
      do barramento do CFS; e AES, SHA, HMAC-SHA-256 e CTR_DRBG no POST,
      **verificados em hardware** em 2026-08-08.
- [x] `RANDOM` de 1 MB passa em `ent` — **1 MB colhido da placa passa nas
      cinco medidas** (`scripts/entstat.py`, reimplementação do `ent`, com
      as faixas verificadas contra fontes sabidamente ruins). O
      `dieharder -a` **saiu do critério em 2026-11-27**: ele consome cerca de
      250 GB, e com 1 MB relê o arquivo cerca de 235 mil vezes. A amostra da
      placa e um controle do `/dev/urandom` reprovaram igual. Pela UART
      (8,4 KB/s), 250 GB levam quase um ano. No lugar dele, a **SP 800-22
      (STS do NIST)** com 100 sequências de 1 Mbit: 188 de 188 e, numa
      primeira amostra, 187 de 188, dentro do acaso. Ver `doc/fase2-notas.md`.
- [x] Forçar falha artificial no RCT leva o dispositivo a `TAMPERED` —
      `tb_post_tamper`: POST reprova, LED de tamper acende, `PING` é
      recusado com `WRONG_STATE` e o `SELFTEST` acusa o TRNG.
- [x] Utilização e timing arquivados — `doc/utilization_fase2.txt` e
      `doc/timing_fase2.txt`, atualizados em 2026-08-09 com o TRNG dentro:
      **7392 LUT** (35,5%), **7475 FF** (18,0%), 5 BRAM, 0 DSP,
      **WNS +0,359 ns**, WHS +0,026.

---

## 4. Fase 3 — hierarquia de chaves (o coração)

**Objetivo:** entender por que a API de um HSM é do jeito que é — descobrindo, na
prática, o que ela precisa impedir.

### Key store — **implementado em 2026-08-21** (`fw/src/keystore.c`)

16 slots mais a LMK em região separada, com teste de função crítica no POST.
A API é assimétrica: `keystore_usa_aes()` carrega a chave no coprocessador
sem devolvê-la, e `keystore_exporta()` é o **único** caminho que devolve
bytes — é onde `exportability` decide. Ver `doc/fase3-notas.md`.

Modelar os campos no header TR-31 **desde o início**. Refatorar isso depois é
doloroso porque o MAC cobre o header inteiro.

```c
typedef struct {
    uint8_t  in_use;
    uint8_t  usage[2];      // TR-31: 'B0'=BDK, 'K0'=KEK, 'D0'=data, ...
    uint8_t  algorithm;     // 'A'=AES, 'T'=3DES
    uint8_t  mode_of_use;   // 'E'=encrypt, 'D'=decrypt, 'B'=both, 'N'=none
    uint8_t  exportability; // 'E'=exportável, 'N'=não, 'S'=sensível
    uint8_t  key_len;
    uint8_t  key[32];       // BRAM. Nunca sai daqui em claro.
    uint8_t  kcv[3];
    uint32_t use_count;
} key_slot_t;
```

16 slots + a LMK em região separada.

### Máquina de estados

```
UNINITIALIZED ──LMK completa──► AUTHORIZED ──ativar──► OPERATIONAL
      ▲                              │                      │
      └──────────── zeroize ─────────┴──── tamper/zeroize ───┘
                                     ▼
                                 TAMPERED
```

Comandos sensíveis (carga de componente, export de LMK-derived) existem **apenas**
em `AUTHORIZED`. É o modelo da chave de switch dos HSMs comerciais.
7-seg mostra o estado: `Uni` / `Aut` / `OPE` / `tPr`.

### Cerimônia da LMK

Três componentes de 32 bytes, combinados por XOR. Para cada um: KCV
(AES-ECB de um bloco de zeros, 3 bytes mais significativos). KCV final da LMK
conferido contra o valor calculado no host.

**Dual control em hardware:** `LMK_LOAD_COMPONENT` só é aceito com os **dois
botões pressionados simultaneamente**. É simplório e é surpreendentemente
instrutivo — separa "quem digita" de "quem autoriza" fisicamente.

Cada custodiante carrega apenas o seu componente e não vê os demais (split
knowledge). Nenhum componente isolado revela nada sobre a LMK.

#### Entrada de componente — o buraco conhecido, e o que fica para o fim

*Registrado em 2026-08-29. **Não é tarefa desta fase nem das próximas.**
Fica para o final do projeto, e está aqui para não ser reinventado do zero
quando chegar a hora.*

**O que existe hoje não é split knowledge — é encenação de split
knowledge.** Os componentes entram **pela mesma UART por onde o host
fala**, e `lmk-load --random` os gera *no host*, que portanto conhece os
três. Está documentado no `cmd.c`, no `hsmtool.py` e no manual, e não
escondido — mas é a maior distância entre este projeto e o modelo.

Num HSM de pagamento comercial o componente entra por um **cartão do
custodiante**, e vale desmontar o que esse cartão faz, porque são quatro
propriedades distintas e este projeto tem **uma**:

| Propriedade | Hoje |
|---|---|
| **canal local** — o componente nunca passa pelo link do host | ✗ |
| **posse** — o custodiante leva o componente embora, num objeto | ✗ (papel) |
| **conhecimento** — um PIN, além da posse | ✗ |
| **presença simultânea de dois** | ✓ (e só isso) |

Os dois botões provam que *duas mãos estavam ali no mesmo instante* — nem
sequer que são de duas pessoas. É a mais fraca das quatro.

**Caminhos possíveis neste hardware, em ordem de honestidade:**

1. **Cartão síncrono de memória** (família de 256 bytes de EEPROM com PSC
   de 3 bytes em hardware, contador de tentativas no próprio cartão). É um
   smartcard de verdade, com PIN de verdade, e o protocolo é **síncrono, de
   duas linhas** (CLK + I/O bidirecional, mais RST) — sem ATR, sem T=0.
   Cabe em algumas centenas de LUTs. Entrega as quatro propriedades de uma
   vez.

   O PIN precisa de entrada local, e é aí que entram os **dois botões
   livres** (SW3=N6, SW4=R5, ver `doc/pinout.md`): um avança o dígito, o
   outro confirma, e o display de 7 segmentos mostra o dígito corrente.
   Feio, lento, e **local** — que é exatamente o ponto.

2. **microSD como degrau intermediário.** Os pinos já existem e estão
   livres (J5 CS, K5 MOSI, E6 CLK, B5 MISO). Mestre SPI e leitura de setor
   fixo, sem FAT. Fecha **só** o canal local: o cartão não autentica
   ninguém, é *portador*, não smartcard. Serve porque o RTL de SPI é
   reaproveitado na Fase 4 de qualquer jeito.

3. **Cartão assíncrono ISO 7816 T=0.** O "certo" de verdade, e o mais
   caro: relógio fornecido por nós, I/O half-duplex com convenção direta
   *e* inversa, ATR, APDU. É um projeto inteiro dentro do projeto e
   engoliria uma fase.

4. **Ortogonal e barato: trocar XOR 3-de-3 por Shamir k-de-n** sobre
   GF(2⁸). Hoje, se um custodiante sumir, a LMK morre. Com 2-de-3, não.
   São dezenas de linhas de C e **nenhum hardware novo** — dá para fazer
   antes de qualquer cartão, e independente deles.

5. **Quantidade de componentes da LMK configurável** — *ideia registrada
   em 2026-10-18, a pedido do usuário; divergência do padrão, não
   implementada.* Hoje a LMK tem sempre 3 componentes
   (`KS_LMK_N_COMPONENTES`, constante). Um HSM comercial deixa o operador
   escolher quantos na hora de formar a LMK. Continuaria XOR, então seria
   n-de-n: todos os componentes obrigatórios — o que muda é só quantos.
   Distinto do item 4, que muda o *esquema* (k-de-n, quórum). A chave de
   trabalho por componentes (`0x2C`) já faz isso, com o total de 2 a 9
   informado no primeiro componente; o caminho seria o mesmo para o
   `0x20`, inclusive o total gravado no registro persistente.

6. **Componentes da LMK em smartcards, como na categoria** — *ideia
   registrada em 2026-11-25, a pedido do usuário; não implementada.* Cada
   custodiante com um cartão (Java Card) que guarda o seu componente atrás de
   um PIN; e, à parte, cartões de autorização no lugar dos dois botões. A
   pergunta que decide é onde fica o leitor: no PC, melhora só o
   armazenamento; na placa (ISO 7816, item 3), fecha também o caminho.
   Análise em `doc/ideia-lmk-em-cartao.md`.

⚠ **O bloqueio real não é o cartão.** É que a LMK **não sobrevive ao
desligamento** (BRAM, como manda a regra 2), então toda sessão de bancada
refaz a cerimônia digitando 3×64 caracteres em hexadecimal. A **Fase 4**
elimina essa dor sem hardware nenhum — *feito em 2026-10-15: a LMK persiste
na flash, tratada como memória segura.* Ordem sugerida quando o
assunto voltar: Fase 4 → Shamir → microSD → cartão com PIN pelos botões
livres.

### Key blocks ANSI X9.143 (TR-31 versão D)

*Formato fixado em 2026-08-08 pela decisão de rumo da seção 0: X9.143, que é
o formato que os HSM de pagamento comerciais consomem e produzem. TR-31
"genérico" não existe como alvo —
o que existe é a versão D do padrão, e é ela.*

- KBEK e KBAK derivados da LMK por CMAC (derivação por propósito)
- Corpo em AES-CBC, autenticação por CMAC sobre header + corpo
- Header em ASCII, contado no MAC — **um byte errado explode tudo**

**Escrever o parser/gerador duas vezes:** em C no firmware e em Python no host.
Fazer os dois se validarem mutuamente é de longe a forma mais rápida de aprender
o padrão de verdade, porque a menor divergência aparece como MAC inválido.

### Zeroize

Comando + trigger por falha de health test. Sobrescrita da BRAM (padrão, depois
zeros), com um teste que **prova** que apagou: dump da região e verificação.

### Comandos da fase

`0x20 LMK_LOAD_COMPONENT` · `0x21 LMK_STATUS` (só KCV) · `0x22 GEN_KEY`
· `0x23 EXPORT_KEY` (TR-31) · `0x24 IMPORT_KEY` · `0x25 KEY_INFO`
· `0x26 SET_STATE` · `0x2F ZEROIZE`

### Critérios de aceitação

- [ ] Cerimônia de 3 componentes com KCV conferido a cada passo
- [ ] `LMK_LOAD_COMPONENT` rejeitado sem os dois botões
- [ ] Gerar chave → exportar TR-31 → reimportar → usar em AES: resultado idêntico
- [ ] Parser Python e firmware C concordam em 100 blocos aleatórios
- [ ] Alterar 1 bit do header ou do corpo → MAC inválido, import recusado
- [ ] Chave marcada `exportability='N'` não pode ser exportada, em nenhum caminho
- [ ] **Captura da UART durante toda a suíte não contém nenhum byte de chave em
      claro** (grep automatizado contra as chaves conhecidas do teste)

O último item é o critério que realmente importa. Automatizar em `host/audit.py`.

---

## 5. Transversal — log de auditoria

Desde a fase 3, não como extra: registro em SPI flash com contador monotônico,
gravado **antes** de executar o comando, não depois. Entradas: contador, estado,
comando, slot afetado, resultado. Sem material de chave, obviamente.

Motivo de ser "antes": o log precisa capturar tentativas que falharam ou que
travaram o dispositivo. Log escrito depois só registra sucesso — inútil como
trilha forense.

---

## 6. Fases seguintes (esboço)

**Fase 4 — NV storage.** Blobs wrapped na SPI flash, MAC de integridade,
contador anti-rollback, recuperação de estado no boot. Modelo real de HSM.
*Em andamento desde 2026-10-15; persistência validada em hardware em
2026-10-18. O desenho que entrou, e o que dele ficou de
fora por ser além do necessário num HSM didático, está em
`doc/fase4-notas.md`.*

**Fase 5 — API de host: command set ASCII de HSM de pagamento.** *Decisão de rumo
tomada em 2026-08-08 — ver "Alvo declarado" na seção 0.* Em vez de um subconjunto
PKCS#11 como `.so`, um command set ASCII sobre socket, no formato de um HSM de
pagamento: código de comando de dois caracteres, código de resposta = comando + 1,
códigos de erro numéricos, campos posicionais.

Não é só troca de sintaxe. PKCS#11 é uma API de *biblioteca* — objetos, sessões,
atributos. Um command set de HSM de pagamento é um protocolo de *serviço*, sem
sessão e sem estado do lado do cliente, e essa diferença muda como o dispositivo
tem de se defender: cada comando chega sozinho e precisa se bastar.

Aqui se entende por que a API é o que é: é você que precisa impedi-la de vazar
material de chave.

*Iniciada em 2026-11-02 (`doc/fase5-notas.md`). Decidido: o firmware
interpreta o ASCII e o PC só tem uma ponte TCP↔UART; console (binário) e
host (ASCII) separados por protocolo na mesma UART; e a chave de trabalho
viaja no comando como key block sob a LMK — o dispositivo não a guarda. A
"sessão" acima estava dita ao contrário: o estado (as chaves embrulhadas)
fica do lado do cliente, e o HSM é que não tem estado de sessão.*

**Fase 6 — tamper e ataques.** XADC monitorando temperatura/tensão dispara
zeroize. Depois, ataque o próprio HSM: glitch de clock via DRP do MMCM, observe a
assinatura sair errada, implemente contramedidas (dupla execução, verificação de
resultado). Bitstream encriptado com chave em BBRAM como confidencialidade de
firmware.

*Iniciada em 2026-11-04 (`doc/fase6-notas.md`). Feitos os sensores de ambiente
e a perda de lock, validados em 2026-11-05. O glitch de clock foi feito por `BUFGMUX`, e
não pelo DRP, que exige reset, com dupla execução como contramedida. O RO-PUF foi
medido em 2026-11-06 (`doc/puf_resultados.md`). O bitstream cifrado com chave em BBRAM foi provado na SRAM, com a produção sem cifra.*

**Entrada de componente por cartão — depois de tudo.** *Registrado em
2026-08-29 e deliberadamente sem fase própria.* O caminho está desenhado na
§4, "Entrada de componente"; é o item que fecha a distância entre a
cerimônia deste projeto e a de um HSM de pagamento comercial, e não bloqueia
nada do que vem antes.

**Fase 7 — assimétrico.** RSA-2048 por Montgomery nos 90 DSP48E1; P-256 depois.
Deixar por último: o aprendizado de HSM está nas fases 3 a 5.

*Iniciada em 2026-11-06 (`doc/fase7-notas.md`). Verificação RSA-2048 pronta e
validada na placa em 2026-11-08: produto de Montgomery no CFS com 4 DSP, KAT do CAVP
no POST e comando `R4`. Metade privada validada na placa em 2026-11-09: chave
privada em key block, assinatura por CRT verificada antes de sair, geração de
chave pela FIPS 186-5 e comandos `R0`/`R2`. ECDSA P-256 validado na placa em
2026-11-14: mesmo coprocessador, chave em key block, comandos `E0`/`E2`/`E4`. O
acordo de chave (ECDH) ficou fora, por decisão de 2026-11-13.*

**Fase 8 — criptografia de pagamento (esboço, decidido em 2026-08-08).**
Depois que a hierarquia de chaves e a API existirem, é o que falta para o
projeto encostar de verdade no assunto. Nem tudo é
ensinável aqui; o que separa é o **hardware** e a **procedência dos
vetores**, não a dificuldade.

| Assunto | Dá? | O que decide |
|---|---|---|
| **PIN block ISO 9564 formato 4** | **sim** | é AES, que já temos. Formatação, XOR com o PAN, cifra |
| **PIN block formato 0** | **sim** | 3DES no uso real, mas a *estrutura* é a mesma e o ataque não depende da cifra |
| **PIN translate** | **sim** | o comando de tradução é o alvo clássico de ataque de API |
| **Ataque de tabela de decimalização** | **sim, e é o melhor item da lista** | Bond/Clulow. Não precisa de 3DES nem de vetor da Visa: o ataque é sobre a *API*, e reproduz num esquema nosso com AES |
| **DUKPT AES (X9.24-3)** | **sim** | cabe no hardware AES-only. Ensina gerenciamento de chave em escala |
| **CVV / CVC** | **não sem 3DES** | inerentemente 3DES nos esquemas de cartão. Não existe variante AES em uso |
| **PVV** | **não sem 3DES** | idem. O *ataque* sobre ele é ensinável sem ele |
| **DUKPT TDES (X9.24-1)** | **não sem 3DES** | idem |

*O esboço acima é de 2026-08-08. A tabela e o parágrafo seguinte foram superados em
2026-11-14: o 3DES entra, e os itens "não sem 3DES" passam a ser etapas. O plano em
vigor vem depois deles.*

**O 3DES é uma decisão de arquitetura, não uma tarefa.** O CFS tem `keylen`
fixo em AES-256 **sem caminho de downgrade**, de propósito (§3). Um core DES
contradiz isso. É defensável como engine separado e rotulado como legado —
que é honestamente o que um HSM de pagamento real tem — mas é escolha
consciente, e a decisão fica para quando a fase chegar.

**O obstáculo maior são os vetores.** A regra inviolável nº 5 exige
procedência verificável, e para cripto de pagamento os vetores oficiais
estão atrás de paywall (ANSI X9.24-3) ou dentro de manual de fabricante.
Sem vetor autoritativo não há KAT, e "implementei e parece certo" é
exatamente o que a regra proíbe. Onde não houver vetor público, o item
**não entra** — ou entra explicitamente marcado como não verificado.

*Planejada em 2026-11-14, e replanejada no mesmo dia, quando o usuário decidiu que
**o 3DES entra**. O critério dele: "que se aproxime o máximo do mercado de meios de
pagamento, o objetivo não é ser o melhor, o objetivo é aprender como o mercado
trabalha". As decisões:*

- *3DES em todos os papéis em que o mercado o usa: chaves de trabalho, chaves de
  troca entre instituições e dados. Motor em C, no firmware. Chaves de comprimento
  duplo e triplo; DES simples fica fora.*
- *A LMK continua AES-256, que é a configuração atual do mercado. A LMK antiga, em
  3DES com variantes, é ideia registrada.*
- *Uma chave nunca sai embrulhada por outra mais fraca: uma chave de troca 3DES não
  transporta chave AES.*
- *Vetores de terceiros valem onde não há vetor oficial público, fixados por hash no
  `MANIFEST.txt` e marcados como tal. O 3DES tem vetor oficial do NIST.*
- *A verificação de PIN usa o método real, sobre DES. A versão com AES saiu do plano.*

| Etapa | Entrega | Situação |
|---|---|---|
| 8.1 | PIN block formato 4 e tradução de PIN (`P0`) | validada na placa em 2026-11-14 |
| 8.2 | Motor DES e 3DES, com autoteste nos vetores do NIST | validada na placa em 2026-11-15 |
| 8.3 | Chave 3DES no key store: algoritmo `T` no key block, paridade, KCV | validada na placa em 2026-11-15 |
| 8.4 | PIN block formato 0, tradução entre formatos e entre chaves | validada na placa em 2026-11-15 |
| 8.5 | Verificação de PIN: offset com tabela de decimalização, o ataque, e PVV | validada na placa em 2026-11-15 |
| 8.6 | CVV: gerar e verificar | validada na placa em 2026-11-21 |
| 8.7 | Troca de chaves 3DES: chave de troca 3DES e key block para 3DES | validada na placa em 2026-11-22 |
| 8.8 | DUKPT TDES e AES, e a tradução de PIN de terminal para chave de zona | validada na placa em 2026-11-23 |
| 8.9 | MAC de mensagem e cifra de dados com 3DES | validada na placa em 2026-11-25 (8.9a, 3DES) e 2026-11-26 (8.9b, DUKPT) |
| 8.10 | ARQC: chave do cartão derivada da chave mestra do emissor, verificar o ARQC (o chip o gera), gerar o ARPC | validada na placa em 2026-11-26 |

**Fase 8 fechada em 2026-11-28**: suíte completa de 36 testbenches em 26 h 55, sem
falha, e `regressao.py` com 21 passos em 433 s. Ver `doc/fase8-notas.md`.

*Decisões do usuário para a 8.8 (2026-11-22): o DUKPT AES aceita BDK AES-128 ou
AES-256, e chave de trabalho AES-128 ou AES-256, como o mercado usa. O coprocessador
só faz AES-256; o AES-128 entra como motor em C, rotulado como o do DES, e só para o
DUKPT (decisão revista no mesmo dia: a primeira versão era só AES-256, e o usuário
perguntou se isso estava de acordo com o mercado). Entram a BDK (uso `B0`) por
componentes, a tradução de PIN de terminal DUKPT para chave de zona e a geração da
chave inicial do terminal (IPEK), que sai sob KEK. MAC e dados com chave DUKPT ficam
para a 8.9. A etapa vai à placa em duas partes: 8.8a TDES, 8.8b AES. Os vetores vêm
de uma fonte de terceiros (`openemv/dukpt`, que transcreve a X9.24-1:2009 A.4 e o
suplemento da X9.24-3:2017), fixada por commit e hash.*

*Decisões do usuário para a 8.9 (2026-11-23):*

- *MAC com chave 3DES: só o retail MAC (ISO/IEC 9797-1, algoritmo 3; a X9.19), com
  os preenchimentos 1 e 2 e MAC de 4 ou 8 bytes. Vetores do `psec` e do RustCrypto
  `retail-mac` (que transcreve a ISO/IEC 9797-1:2011, B.4).*
- *Dados com chave 3DES: os mesmos `C0`/`C2`, em CBC com IV explícito, como o AES.
  Vetores do NIST, já em `vectors/tdes/`.*
- *DUKPT: MAC e dados com a chave da transação, TDES e AES. No TDES, o MAC de pedido
  e de resposta (retail MAC sob a variante) e os dados de pedido e de resposta. No
  AES, CMAC e dados em AES-CBC. Sem HMAC. Vetores do `openemv/dukpt` e do
  `moov-io/dukpt`.*
- *A etapa vai à placa em duas partes: 8.9a 3DES, 8.9b DUKPT.*

*Candidato para depois, fora desta lista: emissão de PIN.*

*Decisão do usuário em 2026-11-14: o conteúdo do key block de uma chave RSA ou de
ECDSA passa do layout próprio para **PKCS#8** (RFC 5958), em DER, para a chave ser
legível por outras ferramentas. A norma do key block é paga, e este projeto não
confirmou que é essa a codificação que ela manda usar. A mudança leva o limite de
mensagem a 3072 bytes e a memória de dados a 32 KB.*

*Revisão ao terminar o DUKPT (2026-11-23), decisões do usuário:*

- *IMEM de 64 para 128 KB. O pedido foi 96 KB, e o NEORV32 só faz potência de 2
  (ver `doc/fase8-notas.md`, "IMEM de 128 KB"). Mudança de RTL, com a suíte
  completa.*
- *Vetores de terceiros continuam valendo, fixados por commit e hash. A partir da
  etapa 8.9, onde não há vetor oficial (o MAC de varejo, por exemplo), são
  **pelo menos duas fontes independentes**, como no CVV. Se só houver uma, a
  decisão volta ao usuário.*
- *O ARQC entra como etapa 8.10. O ARQC é o criptograma EMV que o chip calcula a
  cada transação, e o emissor o confere no HSM. Numa compra com o cartão presente,
  ele é hoje o controle principal, à frente do CVV da tarja.*
- *O `program.sh` continua sem examinar a saída do gravador. Depois de gravar,
  quem confere é o `hsmtool build`.*

*Decisões do usuário para a 8.10 (2026-11-26):*

- *Chave do cartão (MK) derivada da IMK pela Opção A do EMV (PAN de até 16
  dígitos). Só 3DES: a variante AES do EMV fica de fora.*
- *Conferir o ARQC com a chave de sessão comum do EMV (CSK, EMV Book 2 A1.3) e
  com o método antigo sem chave de sessão (CVN 10, a MK direto).*
- *ARPC pelos métodos 1 (ARQC XOR código de resposta, cifrado, 8 bytes) e 2 (MAC
  sobre ARQC e CSU, 4 bytes).*
- *Função de emissão: derivar a MK de um cartão e entregá-la só em key block sob
  KEK, para a personalização, na forma do `I0`.*
- *Vetores de pelo menos duas fontes independentes, como desde a 8.9.*
- *O HSM não gera ARQC: quem gera é o chip. Nos testes, o chip é `host/emv.py`.
  Um HSM que gerasse ARQC sob a IMK forjaria transações de qualquer cartão. É a
  regra da 8.9b, "só o lado que o HSM faz".*
- *Um comando confere o ARQC e, se conferir, gera o ARPC (método 0, 1 ou 2).
  Não conferiu: `01` e nenhum ARPC.*
- *A IMK é uso `E0`, modo `X`. A MK de um cartão sai sob KEK com `E0`, modo
  `X`, exportabilidade `N`, como a IPEK sai com `B1`/`X`/`N`.*
- *PAN com mais de 16 dígitos é recusado: a Opção B ficou fora.*

*Pedido do usuário para o manual da 8.10 (2026-11-25), a escrever junto com a
etapa: a seção do ARQC traz, **como casos de uso** e com figura, onde mora cada
chave e por que nenhuma delas sai ("é exatamente isto que eu quero"). Inclui
o caso "tenho o cartão do meu banco: consigo abri-lo neste dispositivo?" e a
resposta, ponto a ponto:*

- *A chave do cartão (MK) fica dentro do chip, um elemento seguro feito para
  nunca entregá-la; nem o dono do cartão a lê.*
- *A chave mestra do emissor (IMK) existe só nos HSMs do emissor, embrulhada
  sob a LMK deles. Conferir um ARQC exige essa chave.*
- *Por isso, com um leitor no PC, dá para pedir ao chip um ARQC, mas não dá
  para conferi-lo fora do emissor: é o que impede falsificar transações.*
- *O HSM nunca toca no cartão: quem lê o chip é o terminal, e ao HSM chegam
  só o ARQC, o PAN, o contador e os dados da transação.*
- *Nos testes, o "chip" é um programa no PC com uma MK derivada de uma IMK de
  teste e um PAN `999999…`.*

**Fase 9 — porta host em Ethernet.** *Iniciada em 2026-11-30, no branch
`ethernet`. O `master` continua sendo o sistema principal e só recebe esta fase
por merge, se ela der certo (decisão do usuário).* O objetivo é o desvio que a
seção 0 chama de aderência: host na Ethernet, console sozinho na UART, como no
equipamento comercial. Análise, recursos e riscos em `doc/ideia-ethernet.md`,
"Plano proposto".

*Decisões do usuário (2026-11-30):*

- *D1: o MAC liga à CPU pelo XBUS do NEORV32, com um decodificador que só
  mapeia o MAC. A DDR3 continua inacessível.*
- *D2: pilha uIP, uma conexão TCP por vez, IP fixo, porta 1500.*
- *D3: MAC de um core aberto de terceiros, como submódulo fixado em tag.*
- *D4 ("o que for melhor"): o ASCII sai da UART no fim da fase, como no
  equipamento comercial. Até a 9.4 a UART fica como está. A forma de levar os
  testbenches para a Ethernet se decide na 9.4, com o tempo de simulação
  medido.*
- *D4, feita em 2026-12-03 (aprovada pelo usuário): a UART recusa o ASCII
  com `UNKNOWN_CMD`; os testbenches de porta host usam um cliente TCP comum
  (`sim/tb/inc/rede_host.vh`); saem o `hsm_ponte.py` e o `hsmhost.py
  --serial`.*
- *D3, escolha do core: `verilog-ethernet` (MIT, Verilog-2001), fixado no
  commit `77320a9` porque não tem tags. O sucessor do mesmo autor, `taxi`, é
  SystemVerilog e usa a licença CERN-OHL-S, que é copyleft forte. O
  `verilog-ethernet` não recebe mais manutenção. Isso basta para um
  submódulo fixo: o MAC MII dele é estável.*
- *DDR3, se for necessária (2026-11-30): pode guardar buffers de rede e
  dados da pilha. Nunca chave, nem em claro nem embrulhada: a regra nº 2
  continua valendo. "Não é necessário ter as proteções comerciais, porque é
  fisicamente impossível, mas o principal das proteções deve existir, para
  simbolizar os conceitos de segurança." Com a uIP, a DMEM deve bastar, e a
  DDR3 fica fora enquanto bastar.*
- *D5: configuração de rede (2026-11-30), entra na 9.3. Só pelo console:
  comandos binários `NET_SET` e `NET_READ`, com opcodes acima de `0x80`, e
  `net-set` e `net-show` no `hsmtool`. Não há comando de rede pela rede. Os
  campos são IP, máscara, gateway e porta TCP. O comando é permitido em
  `UNINITIALIZED` e `OPERATIONAL` e recusado em `TAMPERED`. Não tem dual
  control. Entra no log antes de executar. Recusa valores impossíveis. A
  configuração nova vale no próximo boot. Ela fica num par A/B próprio na
  região segura da flash, gravado pelo `flash.c`, e sobrevive ao `ZEROIZE`
  porque não é segredo. Padrão de fábrica, sem configuração na flash:
  `10.10.10.10/24`, sem gateway, porta 1500, MAC `02:48:53:4D:00:01`. A rede
  de bancada é `10.10.10.0/24`: o laptop é `.1` e o NAS é `.2`. DHCP fica
  fora (D2). A lista de clientes permitidos fica para depois.*

| Etapa | Conteúdo | Estado |
|---|---|---|
| 9.1 | pinagem do PHY e bitstream de diagnóstico sem CPU, que ecoa quadros | validada na placa em 2026-11-30 |
| 9.2 | MAC no SoC pelo XBUS, modelo de PHY MII, `tb_eth_xbus` e `tb_eth_soc` | suíte completa em 2026-12-01: 38 testbenches, sem `FAIL` (`tb_pin0` e `tb_cvv` no timeout, sem falha); na placa em 2026-12-02, com o firmware de teste da 9.3 |
| 9.3 | uIP: ARP, IPv4, ICMP eco, TCP na porta 1500; primeiro no PC, depois `tb_eth_tcp` | pilha com 9 patches, provada no PC (`host/test_pilha.py`, fuzzing), no `tb_eth_tcp` e na placa em 2026-12-02 (`ping`, eco TCP, regressão com eco em paralelo); produção `0.9.0` na placa, regressão PASS; `pilha_tap.py` PASS. ✅ Completa em 2026-12-02 |
| 9.4 | porta host na Ethernet; ASCII fora da UART; `hsmhost.py` direto na placa | porta host na produção (`fw/src/porta_host.c`), conexões no log com o IP (decisão de 2026-12-02); `tb_eth_host` PASS; na placa em 2026-12-02: `porta_rede.py` e `regressao.py --rede` PASS (273 s). Log de 8 MB por causa do desgaste (0.9.1, 2026-12-03, regressão pela rede PASS em 295 s). D4 feita (0.9.2, 2026-12-03): a UART recusa o ASCII, os testbenches usam a rede, regressão PASS em 306 s |
| 9.5 | robustez: pacotes malformados, segunda conexão, rajada de broadcast | prazo de inatividade de 60 s (decisão do usuário, 2026-12-03), motivo 4 no log; `test_pilha.py` (grupo ROBUSTEZ), `tb_eth_robusto` e `porta_rede.py` PASS; `0.9.3` na placa em 2026-12-03: `hsmtool build` CONFERE, `regressao.py` PASS (407 s), `confere` de 1000 voltas numa conexão. ✅ Completa |
| fechamento | suíte completa e regressão | 40 testbenches, 4 por vez, em 21 h 34, sem `FAIL`; o firmware de teste da rede não compilava desde a 9.4 (inicializador de `ocupado` em `rede_eco.c`), consertado, e `tb_eth_soc`/`tb_eth_tcp` PASS; `regressao.py` PASS (23 passos, 429 s). ✅ Fase fechada em 2026-12-04 |

**Fase 10 — duas aplicações de teste: compra e saque.** *Pedida pelo
usuário em 2026-12-03; arquitetura aprovada no mesmo dia, no lugar de uma
primeira ideia (base de dados com campos cifrados), que virou uma parte
desta. Começa depois do fechamento da fase 9.* O objetivo é ver o HSM agir
como num ambiente real: no meio de uma transação de cartão, e não só
cifrando dados.

*Decisão do usuário (2026-12-04):* são **duas aplicações de teste**, sobre a
mesma infraestrutura (cerimônias, emissor, base de cartões, página web):

- **Aplicação 1 — compra** num terminal de loja: terminal, adquirente,
  bandeira e emissor (atos 1 a 4);
- **Aplicação 2 — saque** num ATM do emissor, com cartão, PIN e
  biometria simulada (ato 5).

*Decisões do usuário (2026-12-03):* Python e SQLite, como o resto de
`host/`; página web local; dados de portador fictícios (PAN com o prefixo
`999999`). A bandeira entra como personagem. Há uma placa só: as três
instituições dividem o mesmo HSM, num "on-us geral".

Os personagens são programas Python no PC; a placa é o HSM:

```
 TERMINAL ──▶ ADQUIRENTE ──▶ BANDEIRA ──▶ EMISSOR (base de cartões)
 DUKPT, chip,     │             │            │
 PIN digitado     ▼             ▼            ▼
             HSM (a placa), porta 1500, uma LMK
             console (UART): cerimônias, log
```

Na vida real, adquirente, bandeira e emissor têm cada um o seu HSM e a sua
LMK. Aqui os três dividem a placa ("on-us geral"), mas cada par de
instituições tem a sua chave de zona, trocada como entre instituições
separadas. A página diz isso, para não ensinar o caso particular como o
geral.

**Aplicação 1 — compra.** O roteiro:

1. **Cerimônias, no console.** LMK; BDK do adquirente por componentes; duas
   chaves de zona (KEK), adquirente–bandeira e bandeira–emissor, por
   componentes, com um custodiante de cada lado; as chaves de PIN de cada
   zona, trocadas sob a KEK da zona (`K4`/`K6`); chave de
   verificação de PIN, chave de CVV, IMK do chip e chave de dados da base do
   emissor. Todas saem como key block.
2. **Emissão do cartão, no emissor.** CVV (`W0`), PVV do PIN escolhido
   (`V4`), MK do chip (`A2`). A base guarda o PAN cifrado (`C0`), o PVV e o
   CVV.
3. **Injeção da chave no terminal.** IPEK derivada da BDK (`I0`).
4. **Uma compra.** O terminal monta o PIN block DUKPT, o chip gera o ARQC e o
   terminal faz o MAC do pedido. O adquirente confere o MAC (`M4`) e traduz
   o PIN da chave do terminal para a zona adquirente–bandeira (`P2`). A
   bandeira traduz o PIN para a zona bandeira–emissor (`P0`). O emissor confere
   o PIN pelo PVV (`V6`), confere o ARQC e gera o ARPC (`A0`); sem cartão
   presente, confere o CVV2 (`W2`); abre o PAN na base (`C2`). O adquirente
   faz o MAC da resposta (`M6`). O PIN nunca aparece em claro fora do HSM e
   do terminal.

O que a página mostra:

- o diagrama, com cada mensagem acendendo no caminho por onde passa;
- em cada salto, o que viaja cifrado e o que viaja em claro;
- cada chamada ao HSM: comando, campos, resposta e tempo;
- o log de auditoria, lido pelo console;
- cenários de recusa: PIN errado, ARQC forjado, MAC adulterado no caminho,
  CVV2 errado, key block alterado, chave de PIN usada para decifrar dados.
  Cada um mostra em que passo o HSM recusa.

Firmware novo: nenhum. A fase também é uma prova: o que as fases 1 a 9
construíram deve bastar para uma operação que simula a real (objetivo do
usuário desde o começo). Um comando que faltar é um achado, como o
`DELETE_KEY` e os componentes da fase 3: entra registrado, com o motivo, e
a decisão volta ao usuário. O terminal e o chip usam os módulos Python que já existem
(`host/dukpt.py`, `host/pinblock.py`, `host/emv.py`). O formato das
mensagens entre os personagens é nosso, simplificado, inspirado na ISO 8583
(pública). O HSM atende uma conexão por vez: um processo só fala com a placa
pelos dois personagens, em fila, e a página mostra esse limite.

**Aplicação 2 — saque no ATM, com biometria simulada (ato 5).** *Pedido pelo
usuário em 2026-12-04. Decisões dele: cartão + PIN + dedo (a biometria soma
ao PIN, não o substitui); o ATM usa 3DES e PIN block formato 0, como a maior
parte dos ATMs do mercado.*

O ATM é do próprio emissor ("on-us"): é onde o mercado oferece biometria.
O saque não passa pelo adquirente nem pela bandeira.

```
 ATM ──▶ EMISSOR (autorizador) ──▶ SERVIDOR BIOMÉTRICO
 teclado de PIN cifrado,  conta, saldo            base própria de
 leitor biométrico        │ M2 V6 A0 M0           templates cifrados
 (simulado), chip         ▼                       │ C2
                     HSM (a placa)  ◀─────────────┘
```

O emissor e o servidor biométrico são clientes do HSM, cada um com os seus
comandos. Na vida real podem ter HSMs separados; aqui dividem a placa, como
no resto da fase.

A compra mostra o modelo do terminal de loja (DUKPT); o ATM mostra o modelo
**mestre/sessão**:

1. **Cerimônia no ATM.** Dois custodiantes carregam a chave mestra do
   terminal (TMK), 3DES, por componentes. No HSM ela é uma KEK
   (`comp-load --uso K0 --alg T2`).
2. **Chaves de sessão.** O emissor gera a chave de PIN (TPK), a de MAC (TAK) e
   a de dados (TEK), 3DES, e as manda ao ATM sob a TMK (`K4`, key block
   versão B).
3. **Emissão.** Além do ato 2, o template biométrico de referência entra na
   base do **servidor biométrico**, cifrado pelo HSM (`C0`) sob uma chave de
   dados própria, que existe só como key block sob a LMK. A base de templates
   fica separada da base de contas: dado biométrico é dado sensível, com
   acesso restrito.
4. **O saque.** O chip gera o ARQC. O teclado cifra o PIN em formato 0 sob a
   TPK. O ATM cifra a captura biométrica sob a TEK, junto com o número da
   transação, e faz o MAC do pedido (retail MAC, TAK). O emissor confere o MAC
   (`M2`), o PIN pelo PVV (`V6`) e o ARQC com o ARPC (`A0`), e repassa a
   captura, ainda cifrada, ao servidor biométrico. O servidor biométrico
   decifra a captura e o template de referência (`C2`), compara e devolve só o
   veredito. O emissor confere o saldo e debita. A resposta volta com MAC (`M0`), e o ATM entrega
   as notas.
5. **Estorno.** Se a entrega das notas falha depois da autorização, o ATM
   manda um estorno, e o emissor devolve o valor à conta.

A biometria é só simulada: nenhum hardware e nenhum dado biométrico real. O
template é um vetor sintético gerado por uma semente para cada cliente
fictício. A captura OK é o template do cliente com ruído pequeno; a captura
não OK é o template de outra pessoa. A comparação é uma nota de semelhança
contra um limiar, e a página mostra a nota, o falso aceite e a falsa
rejeição.

⚠ **O HSM não compara biometria**, e não é para criar comando que compare. Um
HSM de pagamento compara por igualdade (PIN, MAC), e uma captura nunca é igual
à outra. Quem compara é o servidor biométrico (Python), e nele o template
existe em claro, na memória, só durante a comparação. O emissor nunca vê um
template em claro. A página mostra esse limite e o contraste com o
PIN, que nunca sai do HSM em claro.

Cenários de recusa do ato 5: biometria não OK com PIN certo, PIN errado,
saldo insuficiente, MAC adulterado, captura antiga reenviada (o número da
transação vai cifrado junto) e falha na entrega das notas (estorno).

A conferir na etapa: o `V6` com a TPK do ATM direto, sem tradução. Comando
que faltar é achado registrado, e a decisão volta ao usuário.

| Etapa | Conteúdo | Estimativa | Estado |
|---|---|---|---|
| 10.1 | roteiro de cerimônias e inventário das chaves (atos 1 e 3) | 1 dia | `app/cerimonia.py` e `app/inventario.py`: 14 chaves e a IPEK do T1; cerimônia com os botões na placa (2026-12-05), 6 chaves por componentes. ✅ |
| 10.2 | emissão e base do emissor (ato 2) | 1 dia | `app/emissor.py` e `app/equipamentos.py`: dois cartões emitidos na placa (2026-12-05), conferidos por W2, V6, A0, M0 e C2; achado: o HSM não gera PIN (carta-senha). ✅ |
| 10.3 | aplicação 1: o fluxo da compra em linha de comando (ato 4), com a bandeira | 2 dias | `app/compra.py`, `adquirente.py`, `bandeira.py`, `mensagens.py`: compra aprovada e recusas 51/55/75 na placa (2026-12-05); achado: MAC DUKPT até 160 bytes. ✅ |
| 10.4 | a página web (as duas aplicações) | 2 dias | `app/web.py` e `app/web/index.html`: a compra repetida passo a passo, mensagens por salto, chamadas ao HSM com campos, log pelo console; testada na placa com Chrome sem tela (2026-12-05). A aba do saque entra com a 10.6. ✅ |
| 10.5 | cenários de recusa e ataque; capítulo no manual | 1 a 2 dias | `app/cenarios.py`: 9 cenários conferidos na placa (PIN errado, ARQC forjado, MAC adulterado, repetição, venda digitada, CVV2 errado, key block alterado, chave de PIN como dados), também na página; manual seção 54. Achados corrigidos por decisão do usuário: contador de KSN no adquirente, pedidos atendidos e contador de CVV2 no emissor; 13 de 13 cenários (2026-12-05). ✅ |
| 10.6 | aplicação 2: saque no ATM, com biometria simulada (ato 5), recusas e seção no manual | 2 a 3 dias | `app/saque.py`, `app/biometria.py`, `Emissor.saque()`/`estorno()`; V6 com a TPK do ATM sem tradução (nenhum comando faltou); 8 de 8 cenários na placa; aba na página; manual seção 55; TMK por componentes com os botões, 21 de 21 cenários (2026-12-05). ✅ |
| fechamento | suíte completa e regressão | suíte completa sem `FAIL` em 23 h 03 (com os cortes novos do TRNG, firmware `0.9.4`); `regressao.py` PASS (23 passos, 540 s); inventário conferido e 21 de 21 cenários na placa. Falhas conhecidas ficam como estão, por decisão do usuário. ✅ Fase fechada em 2026-12-07 |
| 10.7 | o concentrador dos ATMs e a troca de zona (pedido do usuário, 2026-12-09, depois do fechamento) | 1 a 2 dias | comando ASCII novo `C8` (tradução de dados entre chaves, o claro fica no key store), firmware `0.9.5`, `tb_traduz`, `dados-confere`; `app/concentrador.py`: o PIN (`P0`, TPK → ZPK_CE), a captura (`C8`, TEK → ZEK_CE, e no emissor ZEK_CE → ZEK_EB) e o MAC mudam de zona em cada salto; manual seção 55.3. Simulação PASS; na placa `build` CONFERE, `regressao.py` PASS (24 passos, 492 s), 21 de 21 cenários (2026-12-09). ✅ |

⚠ **Nenhum PAN real, nunca**, pela mesma razão que nenhuma chave de
produção. Gerar CVV ou PIN para um número de cartão que existe deixa de ser
exercício.

⚠ **Não nomear fabricante nem produto, e não copiar documentação deles.**
O modelo de referência é a *categoria* — HSM de pagamento — e a documentação
deste projeto fala dela sem citar marca. Não há vínculo, endosso nem
alegação de compatibilidade com equipamento comercial algum.

O conteúdo técnico sai de **normas públicas** (ISO 9564, ANSI X9.24 e
X9.143, NIST) e de **literatura acadêmica publicada**. Tabela de comandos,
código de erro e esquema de chave de manual de fabricante são material
licenciado e **não entram aqui em nenhuma hipótese**.

Quando a fase 5 definir o command set ASCII, ele será **nosso**: o formato
geral (código de dois caracteres, resposta = comando + 1) é público e
observável, e é só dele que a inspiração vem.

---

## 7. Estrutura do repositório

```
hsm-a7/
├── PLANO.md                  este arquivo
├── constraints/
│   ├── qmtech_a35t.xdc       pinos, verificados em hardware
│   └── eth.xdc               pinos do PHY Ethernet (fase 9)
├── rtl/
│   ├── top/hsm_top.v         toplevel: a lista de portas da fronteira
│   ├── soc/                  NEORV32, clock e reset, debounce, xbus_dec
│   ├── crypto/               CFS: AES, SHA, TRNG, Montgomery, XADC
│   ├── eth/                  registradores do MAC, MDIO, partida do PHY
│   ├── diag/                 bitstreams de diagnóstico sem CPU
│   └── puf/                  o experimento de RO-PUF
├── sim/tb/, sim/models/      testbenches; modelos da flash e do PHY
├── fw/src/, fw/include/      firmware: comandos, key store, cripto, rede
├── host/                     hsmtool (console), hsmhost (host, pela rede),
│                             as segundas implementações em Python e os
│                             testes no PC, inclusive os da pilha TCP/IP
├── patches/                  patches de terceiros: sha256, uip
├── third_party/              NEORV32, AES, SHA, verilog-ethernet, uIP: iguais ao upstream
├── scripts/                  sim, build, gravação, vetores, PDF
├── vectors/                  vetores de teste, com procedência e hash
└── doc/                      manual, notas de fase, bancada, relatórios
```

## 8. Ordem de trabalho

Uma regra só, e ela vale para as três fases: **nada vai para a placa sem passar
antes no testbench.** Depurar cripto por UART, no hardware, sem visibilidade
interna, é a forma mais lenta possível de descobrir que faltou um byte no
padding. Simulação primeiro, sempre.
