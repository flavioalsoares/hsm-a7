# Fase 9 — porta host em Ethernet

*Iniciada em 2026-11-30, no branch `ethernet`. O `master` continua sendo o
sistema principal e só recebe esta fase por merge, se ela der certo. Plano e
decisões no `PLANO.md`, fase 9; análise em `doc/ideia-ethernet.md`.*

## Etapa 9.1 — pinagem do PHY e diagnóstico sem CPU

### A pinagem

Lida do esquemático da daughterboard e conferida no Vivado: tabela em
`doc/pinout.md`, seção "Ethernet"; restrições em `constraints/eth.xdc`.

Três fatos do datasheet do RTL8211EG mudaram o desenho:

1. **O PHY anuncia 1000 Mbit/s pelos resistores da placa** (AN = 11). Com uma
   placa de rede gigabit do outro lado, ele negociaria 1000 e passaria a GMII,
   com 125 MHz. O projeto usa MII a 100 Mbit/s. Por isso o FPGA escreve o
   registrador 9 (GBCR) com o bit 9 em 0 pelo MDIO e reinicia a negociação.
   Sem isso, o link sobe e nenhum quadro passa.
2. **O TXCLK chega num pino que não é de clock** (A4). O BUFG o recebe por
   roteamento comum. A 25 MHz há folga: o PHY pede 10 ns de setup num período
   de 40 ns.
3. **O reset do PHY tem tempos**: 10 ms em baixo, e 30 ms antes do primeiro
   acesso ao registrador. O diagnóstico usa 20 ms e 50 ms.

### O MAC

`verilog-ethernet` (`third_party/verilog-ethernet`, commit `77320a9`), módulo
`eth_mac_mii_fifo`: MAC MII com FIFOs assíncronas que cruzam do clock do PHY
para o clock do sistema. Os 15 arquivos de que ele depende estão em
`scripts/eth-files.txt`, lista lida pelo `sim.sh` e pelos builds.

O MDIO é código nosso (`rtl/eth/eth_mdio.v`): o core não traz um.

### O diagnóstico

`rtl/diag/eth_diag_top.v`, sem CPU, como o `hsm_diag_top` da UART. Configura o
PHY, ecoa os quadros de EtherType `0x88B5` (uso experimental local) com os
endereços trocados, e escreve uma linha de estado na UART:

```
ETH-DIAG ssss Ll Rrrrr Eeeee Fffff Xxxxx Bbbbb Ppppp
```

`l` é o link; `r`, `e`, `f`, `x` contam quadros bons, ecoados, com FCS errado
e ignorados; `b` e `p` são o BMSR e o PHYSR do PHY.

Prova na simulação: `tb_eth_diag`, contra o modelo `sim/models/mii_phy_model.v`,
escrito do datasheet. O modelo cobra os tempos de reset e do MDC, e recusa
passar quadros se o link subir em 1000 Mbit/s.

Na placa: `scripts/build-eth-diag.tcl` gera `build/eth_diag.bit`, e
`scripts/eth_diag.py` manda quadros brutos pela placa de rede do PC e confere
o eco (precisa de root, por usar socket bruto).

### Resultado na simulação e no build (2026-11-30)

`tb_eth_diag`: **PASS**, em 272 s. O modelo viu o reset com os tempos do
datasheet, o GBCR escrito com 0, a negociação reiniciada e o link em
100 Mbit/s. Os quadros de 60 e de 1000 bytes voltaram com o FCS certo; o ARP e
o quadro com FCS errado não voltaram e foram contados. A linha da UART:

```
ETH-DIAG 0012 L1 R0003 E0002 F0001 X0001 B796D P6C00
```

Build do diagnóstico: timing **+4,043 ns** (setup) e **+0,086 ns** (hold),
0 critical warnings, 702 LUTs e 2 BRAM. É o custo do MAC com FIFOs de 2 KB,
mais o MDIO, o eco e a UART, sem CPU.

### Resultado na placa (2026-11-30)

✅ **Etapa 9.1 validada em hardware.** `build/eth_diag.bit` na SRAM, pelo JTAG,
e cabo direto da placa à `enp3s0` do PC.

| Prova | Resultado |
|---|---|
| Negociação | PHYSR `0x6C02`: link, **100 Mbit/s**, full duplex. A placa de rede do PC também diz 100. A escrita do GBCR funciona na placa |
| Recepção | quadros de broadcast do PC chegam com FCS bom e são ignorados (`X`); nenhum quadro com FCS errado (`F0000`) |
| Eco | `eth_diag.py`: **100 de 100 ecos certos**, de 60 a 1514 bytes, em 0,02 s. Rodou duas vezes: a placa contou 200 ecos |

Linha da UART no fim:

```
ETH-DIAG 0109 L1 R0156 E00C8 F0000 X008E B796D P6C02
```

Na bancada:

- O JTAG falhou cinco vezes antes de gravar, com `CRC Error` ou `Done = 0`,
  inclusive com o `hsm_diag.bit` antigo. A produção carregada da flash subia
  normal. A causa foi mau contato no plug de alimentação da placa: mexer na
  placa durante a gravação a desligava por instantes. Está na tabela de
  discriminadores do `doc/bancada.md`.
- O `sudo` não pede senha pelo `!` do Claude Code: o `eth_diag.py` roda num
  terminal comum.
- O display fica apagado durante o diagnóstico. É esperado: não há firmware.

## Etapa 9.2 — o MAC no SoC, pelo XBUS

*2026-11-30.* Decisão D1: o MAC liga à CPU pelo barramento externo (XBUS) do
NEORV32, com um decodificador que só mapeia o MAC. A DDR3 continua sem
ligação nenhuma.

### O caminho

```
NEORV32 --XBUS--> xbus_dec --> eth_mac_regs --> eth_mac_mii_fifo --> PHY
                     |              |
                     |              +-- eth_phy_ctl (reset, GBCR, BMCR, leitura)
                     +-- erro: fora da janela, ou busca de instrução
```

| Arquivo | O que faz |
|---|---|
| `rtl/soc/xbus_dec.v` | Uma janela de 8 KB em `0xF0000000` para o MAC. Fora dela, erro de barramento. Busca de instrução, erro em qualquer endereço |
| `rtl/eth/eth_mac_regs.v` | Registradores, filtro de destino, um buffer de recepção e um de transmissão (2 KB cada), contadores |
| `rtl/eth/eth_phy_ctl.v` | A partida do PHY da etapa 9.1, num módulo. O diagnóstico fica como está: é instrumento já provado |
| `rtl/soc/neorv32_wrapper.vhd` | `XBUS_EN => true` |
| `fw/src/eth.c` | Driver: copia quadros com load e store |

### As proteções

Três, cada uma com prova no `tb_eth_xbus` e, pela CPU, no `tb_eth_soc`:

1. **Uma janela só.** Todo endereço do XBUS fora dos 8 KB do MAC responde erro,
   e a CPU toma exceção de acesso. Não há endereço que alcance a DDR3.
2. **Nada executa da rede.** Busca de instrução no XBUS responde erro, mesmo
   dentro da janela. Sem isso, um salto para o buffer de recepção executaria o
   que chegou pela rede. O MAC nem vê o pedido.
3. **Sem DMA.** O MAC não é mestre de barramento: não lê nem escreve a DMEM,
   onde moram as chaves. A CPU copia cada quadro. Um MAC com DMA alcançaria a
   memória das chaves, e a fronteira dependeria do descritor que o firmware
   escreveu.

O filtro de destino descarta no hardware o que não é para o dispositivo
(unicast de outro MAC, multicast). Broadcast passa, porque o ARP precisa.

### O mapa

Em `rtl/eth/eth_mac_regs.v`. Resumo: `ID` (`ETH0`), `ESTADO` (link, 100 Mbit/s,
quadro no buffer, transmissão em curso, PHY configurado), `RX_TAM`,
`RX_LIBERA`, `TX_TAM` (a escrita dispara; fora de 14..1514, ou com transmissão
em curso, é recusada e contada), `MAC_ALTO`/`MAC_BAIXO`, `PHY`, três
contadores; buffer de recepção em `+0x800`, de transmissão em `+0x1000`.

Um quadro por vez no buffer de recepção. Enquanto a CPU não libera, os
seguintes esperam na FIFO de 2 KB do MAC.

### O firmware

O de produção não chama o driver, e o ligador o descarta (`--gc-sections`): a
imagem ficou **igual, byte a byte** (71 824 bytes, mesmo SHA-256). Quem usa o
driver é o firmware de teste, `make HSM_TESTE_ETH=1` (`fw/src/eth_teste.c`):
boot e POST de produção, a prova do decodificador pela CPU (uma exceção de
leitura, uma de escrita e uma de busca), e um eco de quadros `0x88B5` no laço
principal, com o MAC do diagnóstico. O `scripts/eth_diag.py` serve aos dois.

### Resultado na simulação e no build

| Testbench | Tempo | Resultado |
|---|---|---|
| `tb_eth_xbus` (sem CPU) | 21 s | **PASS**: decodificador, partida do PHY, filtro, FCS errado, fila na FIFO, byte no buffer de transmissão, preenchimento até 60, `TX_TAM` recusado, 1514 bytes nos dois sentidos |
| `tb_eth_soc` (hsm_top + firmware de teste) | 33 min | **PASS**: `id ok`, `dec ok`, `link ok`; eco de 60 e de 1514 bytes; ARP e outro unicast não voltam; POST aprovado |

O `tb_eth_xbus` foi conferido com duas mutações: o decodificador aceitando
busca de instrução, e o filtro deixando tudo passar. As duas deram `FAIL`.

O firmware vê o link 100 ms depois do PHY: é o período da leitura do PHYSR.

Build do HSM com o MAC (`doc/timing_fase9_2.txt`, `doc/utilization_fase9_2.txt`):

| | Fase 8 | 9.2 |
|---|---|---|
| Timing (setup) | +0,280 ns | **+0,400 ns** |
| Critical warnings | 0 | 0 |
| LUTs | 8 086 | 8 759 |
| FF | 7 914 | 8 881 |
| BRAM | 41,5 | **44,5 de 50** |
| DSP | 4 | 4 |

O MAC custa 3 BRAM: as FIFOs de 2 KB e os dois buffers. Sobram 5,5.

### A suíte completa (2026-11-30 a 2026-12-01)

38 testbenches, 3 por vez, em **29 h 35**: **36 PASS** e 2 cortados pelo limite
de tempo de relógio **sem nenhuma linha `FAIL`**, que contam como aprovados por
decisão do usuário (2026-11-28). Os mais longos: `tb_ecdsa` 10 h 04, `tb_kek3`
9 h 40, `tb_dukpt_mac` 5 h 47, `tb_pinv` 5 h 41, `tb_arqc` 5 h 15.

Os dois cortados, e o passo que não rodou:

| Testbench | Passos que passaram | Não rodou |
|---|---|---|
| `tb_pin0` | cerimônia; formato 0→0, 4→0 e 0→4 contra o Python | as recusas |
| `tb_cvv` | cerimônia; os 4 valores de terceiros; W0 com PAN de 19 e de 12 contra o Python | W2 (certo confere, errado não) e as recusas |

Os passos que não rodaram passaram nas rodadas anteriores (fase 8), e o
`pinblock.c`, o `cvv.c` e os dois testbenches não mudaram desde então. A 9.2
não toca em nada disso. A lentidão veio de carga extra na madrugada: o fuzzing
da pilha (etapa 9.3) rodou em paralelo até as 02:08.

Em 2026-12-02 o `sim-timeout` dos dois subiu para 18 000 s (decisão do
usuário), para o último passo rodar. Rodados juntos, com a produção 0.9.0:
`tb_pin0` PASS em 4 h 12 (15 137 s) e `tb_cvv` PASS em 4 h 26 (15 943 s),
com todos os passos, as recusas inclusive.

Na placa, a 9.2 passou junto com a 9.3, com o firmware de teste, em
2026-12-02 (ver "Resultado na placa").

## Etapa 9.3 — a pilha TCP/IP

*Começada em 2026-11-30, no branch `ethernet-9.3`.* Decisão D2: uIP, uma
conexão TCP por vez, IP fixo, porta 1500. Decisão D5: a configuração de rede
vem do console (ainda não implementada).

### A pilha

A uIP 1.0 entrou como submódulo em `third_party/uip`, fixada na tag `uip-1-0`
(commit `a49def7`). É fim de linha: o autor não a mantém, e as falhas
publicadas nela nunca receberam correção (CISA, ICSA-20-343-01: "uIP is EOL").

| Arquivo | O que faz |
|---|---|
| `fw/include/uip-conf.h` | Configuração: uma conexão, uma porta, buffer de 1514 bytes (MSS 1460), sem UDP, sem remontagem de fragmentos, sem dados urgentes, sem log |
| `fw/src/rede.c` | Liga a uIP ao driver do MAC: lê o quadro, envia a resposta, roda os temporizadores, e guarda a fila de saída até a confirmação (a uIP não guarda cópia do que enviou: quem retransmite é a aplicação) |
| `fw/src/rede_neorv32.c` | O que a pilha pede da plataforma: `clock_time()` em ms, do CLINT, e bytes aleatórios, do DRBG |
| `fw/src/rede_eco.c` | Serviço de eco na porta 1500, só no firmware de teste |
| `scripts/uip-prep.sh` | Copia a uIP para `build/uip/` e aplica `patches/uip/` |

Sem UDP, o cliente DNS da uIP não entra no binário, e quatro falhas do
AMNESIA:33 ficam de fora (CVE-2020-17439, 17440, 24334, 24335). Sem remontagem
de fragmentos, fica de fora a CVE-2020-17438.

### Os patches

Mesmo princípio do RTL de terceiros: `third_party/` fica igual ao upstream, e
cada correção é um arquivo em `patches/uip/`, aplicado numa cópia.

| Patch | Defeito | Origem |
|---|---|---|
| `0001-ip-comprimento` | O comprimento IP era comparado com o quadro **inteiro**, cabeçalho Ethernet incluído: podia passar em até 14 bytes, e a pilha usava o resto de um quadro anterior. O eco ICMP devolvia esses bytes. E um comprimento menor que 20 fazia a soma TCP ler 64 KB | CVE-2020-13987 (a leitura); o vazamento de 14 bytes foi achado aqui |
| `0002-tcp-cabecalho` | O deslocamento de dados TCP não era conferido: menor que 5 ou maior que o pacote, o tamanho dos dados dava a volta. E os dados eram lidos sempre 20 bytes depois do cabeçalho IP, mesmo com opções TCP | mesma classe da CVE-2020-13987; o das opções, achado aqui |
| `0003-tcp-opcoes` | O contador das opções TCP tinha 8 bits: uma opção de comprimento 255 o fazia dar a volta, e o laço não terminava. MSS 0 era aceito. Sem opção MSS, o MSS da conexão ficava sem valor (0 numa tabela nova): a conexão abria e nunca enviava dados | CVE-2020-13988; o MSS sem valor, achado aqui |
| `0004-tcp-urgente` | O ponteiro urgente era subtraído do tamanho dos dados sem conferência: os dados saíam do buffer | CVE-2020-17437 |
| `0005-icmp-soma` | A soma do ICMP não era conferida, e a mensagem curta era respondida | RFC 1122, 3.2.2 |
| `0006-tcp-isn` | O número de sequência inicial era um contador: sem o relógio andar, todas as conexões começavam em `00000000`. Agora vem do DRBG a cada conexão; sem aleatório, a conexão não abre | RFC 6528 |
| `0007-tcp-rst` | Qualquer RST com as portas certas derrubava a conexão. Agora só o RST com o número exato; dentro da janela, ACK de desafio; fora, descarte | RFC 5961, 3.2 |
| `0008-tcp-ack` | Os dados eram aceitos com qualquer número de confirmação. Agora a confirmação tem de estar entre o que foi confirmado e o que foi enviado; senão, descarte e ACK | RFC 5961, 5.2 |
| `0009-arp-formato` | O ARP não tinha o formato conferido: um pedido com tipo de protocolo `0x0803` era respondido. E um MAC de grupo (broadcast, multicast) como origem entrava na tabela. Agora: só Ethernet/IPv4, comprimentos 6 e 4, origem unicast | achado pelo fuzzing |

Fontes das CVEs: o relatório AMNESIA:33 (Forescout, 2020), tabela 3, e o
alerta da CISA ICSA-20-343-01.

⚠ **O vazamento do `0001` mostra por que importa.** Na etapa 9.4 o que passa
por `uip_buf` são as respostas da porta host. Sem o patch, um ping com o
comprimento IP inflado devolveria os últimos 14 bytes do quadro anterior, que
pode ser a resposta dada a outro host. O teste no PC prova isso: sem o patch,
o eco traz os bytes da conexão TCP anterior.

### O fuzzing

Duas lições do primeiro dia, as duas sobre o instrumento:

- **O libFuzzer aprende o que o harness compara.** Ele intercepta as
  comparações e guarda os operandos. Com um padrão secreto fixo, ele o pôs na
  entrada em menos de um segundo; depois, em 19 milhões de sessões, montou um
  ping cuja resposta, com o tipo e a soma trocados pela pilha, formava 8 bytes
  do padrão. Dois falsos positivos. O padrão passou a ser sorteado a cada
  sessão: o que o fuzzer aprende numa não vale na seguinte, e um vazamento de
  verdade aparece com qualquer padrão.
- **O falso positivo achou um defeito real.** O ARP da segunda entrada tinha
  o tipo de protocolo `0x0803`, e a pilha o respondeu: patch `0009`. O fuzzer
  não tem como julgar se uma resposta é certa; quem julga é quem lê o achado.

Duas rodadas de 2 horas com os nove patches (2026-12-01): **53,9 e 46,5
milhões de sessões, nenhum defeito**. A cobertura ficou em 308 arestas nas
duas: a segunda rodada partiu do corpus da primeira e não achou caminho novo.

### Limitações conhecidas

- **A pilha divide a CPU e a DMEM com as chaves.** Risco aceito por decisão do
  usuário (2026-11-30). A pilha não chama o key store, e a busca de instrução
  fora da ROM é bloqueada, mas um defeito de memória que os patches e o
  fuzzing não acharam alcança a DMEM inteira. Separar exige um segundo
  processador ou a proteção de memória (PMP) da CPU; neste hardware faltam de
  1 a 2 BRAM para o primeiro, e os dois custam semanas. Análise em
  `doc/ideia-processador-rede.md`.
- **ARP sem autenticação.** É do protocolo, não da pilha.
- **Uma conexão por vez.** A segunda recebe silêncio até a primeira fechar.

### A configuração de rede (D5)

Só pelo console, como na categoria: quem muda a rede pela própria rede pode
se trancar fora ou desviar o tráfego.

| Comando | Opcode | Estados | Log |
|---|---|---|---|
| `NET_SET`: IP, máscara, gateway, porta | `0x81` | `UNINITIALIZED`, `OPERATIONAL` | sim, antes, inclusive recusado |
| `NET_READ`: em vigor, gravada, MAC | `0x82` | todos | não |

No `hsmtool`: `net-set --ip 10.10.10.20 --mascara /24 --gateway 10.10.10.1
--porta 1600` e `net-show`.

- A gravada vale no **próximo boot**. A pilha não troca de endereço com uma
  conexão aberta. O `net-show` mostra as duas e avisa quando diferem.
- `fw/src/redecfg.c` grava num par A/B próprio (`0x402000` e `0x403000`),
  pela `flash.c`. Cada gravação vai para a cópia que não está em uso; uma
  cópia corrompida faz valer a anterior; sem cópia válida, vale a de fábrica
  (`10.10.10.10/24`, sem gateway, porta 1500).
- O `ZEROIZE` não apaga a rede: não é segredo, como o log.
- `NET_SET` recusa (`BAD_PARAM`): máscara não contígua, ou fora de /1 a /30; IP
  em 0/8, 127/8, multicast ou 240/4; IP igual ao endereço de rede ou ao
  broadcast; gateway fora da sub-rede, igual ao IP, ou rede ou broadcast;
  porta 0.
- O MAC é fixo, `02:48:53:4D:00:01`.
- O firmware de produção carrega a configuração no boot, mas ainda não liga a
  pilha (etapa 9.4). Firmware de produção: 73 056 bytes (+1 232).

### Testes

| Teste | Onde | O que prova |
|---|---|---|
| `host/test_pilha.py` | PC, 2 s | A pilha do firmware compilada para o PC com AddressSanitizer, conduzida quadro a quadro contra o scapy: ARP, ping, descartes, RST, eco TCP, retransmissão, MSS do cliente, segunda conexão, e um caso para cada patch. **23 de 23** |
| `host/test_pilha.py --sem-patch` | PC | A uIP original: os **13** casos de ataque pegam o defeito (2 estouros de memória vistos pelo AddressSanitizer, 1 laço infinito, 1 vazamento, 9 respostas erradas). Um caso que passa sem o patch não testa nada |
| `host/fuzz_pilha.py` | PC, libFuzzer | A mesma pilha com AddressSanitizer e UBSan, contra milhões de sessões geradas e mutadas. O harness corrige as somas (para a mutação chegar ao TCP) e fixa o número de sequência inicial (para o handshake fechar). Defeito: o que os sanitizers pegam, laço infinito, quadro de saída malformado, e vazamento (um padrão secreto, sorteado a cada sessão, no resto de `uip_buf`). Com `--sem-patch`, a uIP original cai em cerca de mil sessões |
| `scripts/pilha_tap.py` | PC, com `sudo` | A mesma pilha contra o TCP do Linux, por uma interface tap: ping, eco de até 64 KB, 50 conexões seguidas, porta recusada |
| `host/pilha/test_redecfg.c` | PC, pelo `test_pilha.py` | As regras do `NET_SET` (18 casos) e as duas cópias: gravação na que não está em uso, cópia corrompida, volta à de fábrica |
| `tb_eth_tcp` | xsim | A pilha no NEORV32, pelo MAC: ARP, ICMP, conexão com MSS 1460, eco de 100 e 1460 bytes, RST, FIN, reabertura, eco `0x88B5`. E a D5 pela CPU: `NET_READ` de fábrica, dez `NET_SET` impossíveis recusados, um gravado que só vale depois do boot, `ZEROIZE`, religar, o IP e a porta novos respondem e os velhos não, os onze `NET_SET` no log |

Firmware de teste: 81 728 bytes de código (+7,0 KB) e 24 732 de `bss`
(+3,1 KB), de 32 KB de DMEM. O de produção não chama a pilha, e a imagem
continua igual byte a byte.

**`tb_eth_tcp`: PASS em 1 h 34** (2026-12-01). Tempos simulados: rede no ar a
173 ms (o link aparece a 171,6 ms, pela leitura do PHYSR a cada 100 ms); ARP,
ICMP, conexão, eco de 100 e 1460 bytes, fechamento e reabertura em 18 ms;
`NET_SET` gravado a 235 ms; depois de religar, IP e porta novos respondendo a
442 ms.

Firmware de teste para a placa: 83 200 bytes.

### Resultado na placa (2026-12-02)

✅ **A pilha funciona na placa.** Firmware de teste gravado na flash
(`hsmtool build`: CONFERE, 83 232 bytes), cabo direto à `enp3s0` do PC
(`10.10.10.1/24`). Bitstream com timing +0,400 ns, 0 critical warnings, os
mesmos recursos da 9.2.

| Prova | Resultado |
|---|---|
| UART no boot | `[eth] id ok`, `dec ok`, `link ok`, `rede ok` |
| `ping 10.10.10.10` | 3 de 3, cerca de 0,3 ms; o ARP resolve `02:48:53:4d:00:01` |
| Eco TCP na porta 1500 | 1, 100, 1460, 1461, 5000 e 65 536 bytes aleatórios, todos certos; 65 536 bytes em 135 ms |
| 50 conexões seguidas, 64 bytes cada | 50 de 50, em 2,1 s |
| Porta 23 | recusada com RST |
| `regressao.py` com eco TCP em paralelo | **PASS**, 22 passos em 459 s; o eco, 3 007 de 3 018 certos e nenhum errado |

**A primeira gravação não deu link.** O firmware esperava o link por 500 ms,
calibrados na simulação, onde o modelo do PHY dá link em cerca de 140 ms. O
PHY real leva de 2 a 3 s, porque anuncia 1000 Mbit/s e renegocia em 100. A
UART mostrou `[eth] link FALHA`, e a pilha não ligava: o `ping` dava
`Destination Host Unreachable`. Correção em `fw/src/eth_teste.c` (commit
`3f4aed0`): espera até 5 s, e liga a pilha mesmo sem link. `tb_eth_tcp` e
`tb_eth_soc` passaram de novo com ela.

**Duas observações, as duas da arquitetura, e não defeitos:**

- **Comando longo para a rede.** As 11 falhas do eco em paralelo foram
  prazos de 5 s estourados, e nenhuma resposta veio errada. O laço principal
  atende um comando por vez, e um `R0` (de 13 a 44 s) ou um `E0` segura o
  laço inteiro, a pilha inclusive. Na 9.4, com os comandos ASCII pela rede,
  o mesmo vale para um cliente esperando a resposta de outro.
- **Reconexão imediata depois de uma sessão muito curta.** Uma conexão
  aberta menos de 50 ms depois do fim de uma sessão de 1 ou 2 bytes leva
  cerca de 1 s para abrir. Com 10 bytes ou mais, ou com 50 ms de espera,
  abre em 1 ms. A uIP tem uma conexão só, que ainda está fechando, e o
  primeiro SYN fica sem resposta; o Linux o repete depois de 1 s. Medido
  três vezes, sempre igual. Nenhum dado se perde.

### Produção 0.9.0 na placa (2026-12-02)

A placa voltou ao firmware de produção, agora o da 9.3, com `NET_SET` e
`NET_READ`. A versão passou a `0.9.0` (decisão do usuário). A produção carrega
a configuração de rede no boot e não liga a pilha: `ping` e porta 1500 não
respondem, como devem até a 9.4.

| Passo | Resultado |
|---|---|
| Simulação com a imagem de produção | `tb_soc_silent` 7 min, `tb_uart_frame` 25 min, `tb_persist` 55 min: PASS |
| Bitstream | timing +0,400 ns, WHS 0,041 ns, 0 critical warnings |
| `hsmtool build` | CONFERE, v0.9.0, 73 052 bytes, SHA-256 `8b567935…` |
| `net-show` | configuração de fábrica, em vigor e gravada |
| `regressao.py` | 22 passos em 482 s: PASS |

⚠ **Não usar a serial com a regressão rodando.** Um `net-show` dado no meio
dela leu parte de uma resposta do `P0`: o `hsmtool` acusou `LEN invalido`
(`0x3030`, os caracteres `"00"`) e a regressão reprovou o passo do `P0` com
`cabecalho trocado`. A segunda rodada, sem acesso concorrente, passou.

### `pilha_tap.py` (2026-12-02)

A pilha contra o TCP do Linux, por uma interface tap, no PC: **PASS**. `ping`
com 5 ecos; eco TCP de 1, 100, 1460, 1461, 5000 e 65 536 bytes (o maior em
0,04 s); 50 conexões seguidas, 50 de 50; porta 23 recusada. 459 quadros
entraram e 274 saíram.

✅ **Etapa 9.3 completa.** Próxima: 9.4, os comandos ASCII pela rede.

## Etapa 9.4 — a porta host na Ethernet

*Começada em 2026-12-02, no branch `ethernet-9.4`.* O firmware de produção
liga a pilha no boot e atende na porta TCP o mesmo ASCII da UART. O
`hsmhost.py` conecta direto na placa (`10.10.10.10:1500` por padrão), sem o
`hsm_ponte.py`. O ASCII continua também na UART até o fim da fase (D4).

### Como funciona

| Arquivo | O que faz |
|---|---|
| `fw/src/porta_host.c` | O serviço da porta: monta o pedido (LEN(2) + mensagem, o enquadramento da fase 5) a partir dos segmentos, entrega ao despachante ASCII e põe a resposta inteira na fila de saída. Não usa nada do NEORV32: roda também no PC |
| `fw/src/cmd.c` | `porta_host_executa()` chama o mesmo `ascii_despacha()` da UART, com o mesmo `g_out`; `porta_host_registra()` grava a conexão no log |
| `fw/src/rede.c` | Fila de saída de 3076 bytes (cabe a maior resposta inteira), o IP do outro lado, e janela zero quando o serviço está ocupado |
| `fw/src/main.c` | Na produção, depois do POST e do registro de boot: `porta_host_inicio()` com a configuração em vigor. Não espera o link |

- **Um pedido por vez.** O pedido seguinte só é executado com a resposta
  anterior confirmada pelo outro lado. Enquanto isso, a pilha anuncia janela
  zero.
- **Só o ASCII passa.** Fecham a conexão, sem resposta: primeiro byte que não
  é `'0'`..`'~'` (um opcode de console), LEN fora de 1..3073, pedido que não
  termina em 5 s (`PORTA_HOST_PRAZO_MS`), e bytes de pedidos seguidos que não
  cabem no buffer de um pedido máximo.
- **Log** (decisão do usuário, 2026-12-02): abrir e fechar a conexão entram no
  log, com o IP do outro lado nos bytes 8 a 11 do registro (antes,
  reservados). Códigos `0x0D TCP_ABRE` e `0x0E TCP_FECHA`, que não são
  opcodes. O argumento do fechamento é o motivo: 0 normal, 1 pedido recusado,
  2 prazo, 3 sem log. Sem o registro de abertura, a conexão fecha sem atender
  nada.
- **Estados:** a rede aceita conexão em todos; o despachante recusa o que o
  estado não permite. Em `TAMPERED` sem DRBG, a conexão não abre (o número de
  sequência inicial vem do DRBG).

Firmware de produção: 81 588 bytes de código, 27 720 de `bss` (+7,9 KB:
`uip_buf`, a fila de saída e o buffer do pedido). Sobram cerca de 4,9 KB de
DMEM para a pilha de chamadas (eram 12,9 KB). A maior moldura medida com
`-fstack-usage` é de 336 bytes (`h_k0`, `h_a2`).

### Testes

| Teste | Onde | O que prova |
|---|---|---|
| `host/test_pilha.py` | PC, 2 s | 10 casos da porta host, com um despachante de mentira: pedido partido em 4 pedaços, pedido e resposta máximos (3 segmentos cada), dois pedidos no mesmo segmento, opcodes de console, LEN impossível, excesso, prazo, fechamento pelo cliente, sem log. Tirar a checagem do primeiro byte, ou alongar o prazo, faz o caso falhar |
| `tb_eth_host` | xsim, 43 min | Firmware de produção: ARP sem esperar o link; D0 e K0 pela rede antes da cerimônia; cerimônia pela UART com a conexão aberta; K0, K2, C0 e C2 pela rede; o mesmo K2 e o mesmo C0 pela UART dão o mesmo resultado; opcode de console pela rede fecha; o log com as conexões e o IP |
| `host/porta_rede.py` | placa, 6 s | As recusas e o prazo de 5 s, contra a placa |
| `regressao.py --rede` | placa | Os comandos ASCII pela Ethernet; o console na UART |

⚠ **O `tb_eth_host` não prova o prazo de 5 s.** O relógio do firmware anda em
tempo real na simulação (só o debounce é encolhido), e 5 s simulados custariam
cerca de 30 h. O prazo é provado no PC e na placa (decisão do usuário,
2026-12-02). A primeira versão do testbench esperava o prazo em 5 ms e
falhou por isso.

**A medida para a D4:** o mesmo `K2` de 150 bytes levou **1,98 ms pela rede e
16,43 ms pela UART**, em tempo simulado.

### Resultado

**Simulação (2026-12-02):** `tb_eth_host` PASS em 43 min; `tb_soc_silent` e
`tb_uart_frame` PASS com a produção nova (os pinos Ethernet soltos não
atrapalham a produção que agora lê o MAC).

**Placa (2026-12-02):** bitstream com timing +0,400 ns, 0 critical warnings.

| Passo | Resultado |
|---|---|
| `hsmtool build` | CONFERE, v0.9.0, 81 588 bytes, SHA-256 `90c087c0…` |
| `ping` | 3 de 3, cerca de 0,2 ms |
| `hsmhost.py diag` pela rede | `OPERATIONAL`, v0.9.0 |
| `porta_rede.py` | PASS; o prazo fechou em 5,00 s |
| `regressao.py --rede` | **23 passos em 273 s: PASS** (pela serial, 482 s) |
| Log | `TCP_ABRE` e `TCP_FECHA` com `10.10.10.1`; motivos "pedido recusado" e "prazo" onde deviam |

⚠ **O anel do log enche numa regressão.** Uma rodada grava perto de 4 000
registros, e os 4096 do anel passam por cima do que veio antes. Para ver os
registros de um teste, leia o log logo depois dele.

⚠ **A primeira gravação não deu rede:** a `enp3s0` estava ligada ao NAS, a
1000 Mbit/s. Com o cabo direto na placa, o link sobe a 100 Mbit/s.

### O log de 8 MB (2026-12-02)

**O problema.** Gravar um registro quase não gasta a flash; apagar gasta, e o
anel apaga cada subsetor uma vez por volta. A MT25QL128 aguenta da ordem de
100 000 apagamentos por subsetor (valor típico da categoria; o datasheet do
chip não está em `doc/datasheets/`). Medido na placa, com a 9.4:

| Carga | Registros/s | Volta do anel de 64 KB | Log gasto em |
|---|---|---|---|
| `K0` recusado em laço, pela rede | 545 | 7,5 s | cerca de 9 dias |
| só abrir e fechar conexão | cerca de 33 | 2 min | cerca de 5 meses |
| uma regressão completa | cerca de 4 000 por rodada | 1 por rodada | 100 000 rodadas |

Log gasto não perde chave: toda gravação falha, e o dispositivo recusa os
comandos que entram no log (`LOG_FAIL`). É negação de serviço permanente, ao
alcance de qualquer máquina que chegue à porta 1500.

**A decisão** (do usuário, 2026-12-02): o log vai para `0x800000`, com 8 MB
(524 288 registros). O mesmo laço de 545/s leva 16 min por volta, e cerca de
3 anos para gastar o log. A guarda do bitstream continua em 4 MB; a região do
HSM vai agora até o fim da flash (`FLASH_REGIAO_FIM = 0x1000000`).

**O boot.** Ler a cabeça dos 2048 subsetores, como se fazia com 16, custaria
2048 leituras. Como o anel é escrito em ordem e um subsetor só é apagado
quando a escrita entra nele, a numeração das cabeças cresce de 256 em 256 até
o subsetor mais novo: busca binária, 11 leituras. Se a energia cair logo
depois de apagar o subsetor 0 na virada, o mais novo está no último
subsetor; `fim_anel()` trata esse caso.

**A troca de região.** Com o anel novo vazio, o boot lê o fim do anel antigo
(`0x410000`) e continua a numeração no próximo múltiplo de 524 288. O
primeiro registro tem de cair no subsetor 0, ou a busca binária não o
acharia no boot seguinte. O anel antigo não é apagado nem lido pelo
`AUDIT_READ`; o salto na numeração marca a troca. `log_pula()` faz o
`AUDIT_READ` atravessar o salto de 256 em 256, e o pedido tem teto de 4096
leituras; o host continua de onde ele parou.

**Testes.** `host/test_log.py` (1 s, no PC): uma volta e meia do anel com
boots no caminho (no máximo 2 apagamentos por subsetor, no máximo 300
leituras por boot), as bordas dos subsetores nas pontas do anel, a virada
interrompida, a migração, e a leitura completa como o `AUDIT_READ`. Tirar o
arredondamento da migração, encurtar a busca binária em um subsetor, ou tirar
o pulo do `log_pula()` faz o teste falhar. Na simulação, o modelo de flash
passou a cobrir de 4 MB a 16 MB; o `tb_soc_silent` não ficou mais lento
(368 s).

Simulação com o firmware novo (2026-12-03): `tb_persist` PASS (59 min),
`tb_eth_host` PASS (42 min), `tb_tamper` PASS (220 min).

Firmware `0.9.1`, 81 984 bytes.

**Placa (2026-12-03), firmware `0.9.1`:** timing +0,400 ns (WHS +0,041), 0
critical warnings; 8759 LUTs, 8881 FF, BRAM 44,5 de 50
(`doc/timing_fase9_4.txt`, `doc/utilization_fase9_4.txt`). `hsmtool build`
CONFERE. No primeiro boot, o log continuou em **524 288** (o anel antigo
parou em 162 565). `regressao.py --rede`: **23 passos em 295 s, PASS**.
Depois dela, o `hsmtool audit` mostra os **6 498 registros** da regressão
inteira, sem volta do anel, em 13 s; com 64 KB, sobravam só os últimos 4096.

### D4: o ASCII sai da UART (2026-12-03)

*Aprovada pelo usuário em 2026-12-03.* Como no equipamento comercial, a porta
host é só a rede, e a UART é só o console.

**Firmware.** Em `rx_byte()` (`fw/src/cmd.c`), uma mensagem cujo primeiro
byte cai em `'0'`..`'~'` é recusada assim que o corpo chega, com o status
binário `UNKNOWN_CMD` (`0x10`) num frame de console. A recusa não espera o
CRC, que o remetente ASCII não manda: esperar só faria a resposta vir pelo
timeout de 250 ms. Nenhum opcode binário cai nessa faixa, então nenhum
comando de console é afetado. `dispatch_ascii()` saiu. O ASCII recusado na
UART não entra no log, como qualquer opcode desconhecido. Firmware `0.9.2`,
81 864 bytes.

**Testbenches.** Os 14 que mandavam ASCII pela UART usam agora um cliente
TCP comum, em dois arquivos incluídos (`scripts/sim.sh` passa
`-i sim/tb/inc` ao `xvlog`):

| Arquivo | O que tem |
|---|---|
| `sim/tb/inc/rede_fios.vh` | os fios MII, o `pullup` do MDIO, o modelo do PHY e a macro `HSM_ETH_PORTAS` para a instância do `hsm_top` |
| `sim/tb/inc/rede_host.vh` | a `ascii_troca` de sempre, com a mesma interface (`req`, `resp`), sobre TCP: ARP com repetição até o link subir, conexão na primeira troca, pedido em segmentos de até 1460 bytes (um por vez, esperando a confirmação), e a resposta juntada e confirmada segmento a segmento. Um reset da placa derruba a conexão; a troca seguinte abre outra, com outra porta de origem |

Falha de rede é `FAIL` e fim da simulação. O cliente é o do `tb_eth_host`,
que continua provando a porta por si. No `tb_ascii`, o passo novo 1b manda
o `D0` pela UART e exige `UNKNOWN_CMD` sem esperar o timeout, e o console
respondendo em seguida. No `tb_eth_host`, o `K2` pela UART passou a exigir a
recusa, e o `C0` pela UART saiu.

**Host.** Saíram o `host/hsm_ponte.py` e o `hsmhost.py --serial`. O
`regressao.py` usa a rede sempre (`--tcp`, padrão `10.10.10.10:1500`), e o
`porta_rede.py` é um dos passos.

**Medida.** O `tb_pin` levou **26 min pela rede, contra 93 min pela UART**,
sozinho na máquina. O `tb_ascii` levou 65 min, contra 174, com 7 simulações
dividindo a máquina.

**Simulação (2026-12-03), firmware `0.9.2`:** `tb_pin`, `tb_ascii` (o `D0`
na UART recusado em 3,0 ms), `tb_eth_host` (o `K2` na UART recusado em
13,9 ms), `tb_uart_frame` e `tb_soc_silent`: PASS.

**Placa (2026-12-03), firmware `0.9.2`:** o RTL não mudou, e o bitstream
fechou com o mesmo timing da `0.9.1` (+0,400 ns, WHS +0,041, 0 critical
warnings, 8759 LUTs, 8881 FF). `hsmtool build` CONFERE (SHA-256
`4650b0cc…`). Um `D0` mandado direto na serial volta como `UNKNOWN_CMD`
(`0x10`) em 3,7 ms, com CRC certo, e o `ping` responde em seguida.
`regressao.py`, agora sempre pela rede: **23 passos em 306 s, PASS**.

**A suíte dos 14 testbenches convertidos (2026-12-03).** Rodou com 7 a 9
simulações ao mesmo tempo, numa máquina de 4 núcleos físicos (8 threads).
Isso foi erro: com mais simulações que núcleos, cada uma anda a menos da
metade, e o total não ganha nada. PASS: `tb_pin`, `tb_ascii`, `tb_eth_host`,
`tb_dukpt_mac`. `tb_cvv` (5 h), `tb_dukpt` e `tb_pinv` (6 h) estouraram o
limite sem `FAIL`, e só o `tb_pinv` passou da cerimônia. `tb_arqc`,
`tb_mac3` e `tb_pin0` foram parados, e `tb_dukpt_aes` e `tb_tdes` não
começaram. *Por decisão do usuário, esses oito ficam para a suíte de
fechamento da fase*, que roda os 38 testbenches com o firmware final, 3 por
vez. `tb_kek3`, `tb_ecdsa` e `tb_rsa` continuaram rodando.

## Etapa 9.5 — robustez da porta host

O objetivo é que nada vindo da rede prenda a porta, derrube a placa ou
mude o que ela responde.

### O prazo de inatividade (decisão do usuário, 2026-12-03)

Com uma conexão só (D2), uma conexão aberta e parada prende a porta para
todos. O usuário perguntou o que fazem os equipamentos comerciais e as
pilhas dos sistemas operacionais: nenhum dos dois fecha a conexão ociosa,
mas os dois aceitam muitas conexões, e ali uma parada ocupa um lugar entre
muitos. O keepalive do TCP vem desligado, e só descobre o cliente morto,
não o vivo que não pede nada. Diante disso, a decisão: **prazo de
inatividade**.

- `PORTA_HOST_OCIOSA_MS` = 60 000 (`fw/include/porta_host.h`). Sem pedido
  nesse tempo, a conexão fecha sem resposta, com o motivo **4** no log
  (`, ociosa` no `hsmtool audit`).
- O relógio recomeça na abertura e a cada byte recebido.
- Com resposta na fila, sem confirmação, o relógio **para**: quem decide se
  o outro lado ainda está lá é a retransmissão do TCP, que desiste em cerca
  de 124 s.
- O valor de 60 s não veio do usuário; está num `#define` só.

Firmware `0.9.3`, 81 924 bytes.

### Testes

| Onde | Casos |
|---|---|
| PC (`host/test_pilha.py`, grupo ROBUSTEZ) | segunda conexão enquanto a primeira está aberta; RST no meio do pedido e no meio da resposta; cliente que some no meio da resposta (a pilha desiste em cerca de 124,5 s); conexão ociosa (59 s fica aberta, um SYN novo recebe silêncio, fecha antes de 61 s com o motivo 4, a seguinte funciona); lixo no meio da conversa; rajada de 600 broadcasts. Com a checagem de inatividade removida, o caso da conexão ociosa falha |
| simulação (`tb_eth_robusto`, novo) | segmentos TCP forjados no número de sequência certo, com um pedido inteiro: com FCS errado, com RXER no meio, e para outro MAC; 10 quadros curtos e 3 gigantes; 40 broadcasts de 1514 bytes seguidos. Depois de cada grupo: nenhum quadro da placa em 3 ms, o `D0` igual ao de referência, e o console responde |
| placa (`host/porta_rede.py`) | os casos da 9.4, mais: segunda conexão (abre só quando a primeira fecha), RST no meio do pedido, 2000 broadcasts UDP, e a conexão ociosa, que tem de fechar entre 60 e 62 s (`--sem-ociosa` pula esse) |

O modelo do PHY (`sim/models/mii_phy_model.v`) ganhou `rx_er_byte`: o RXER
sobe durante esse byte do quadro. O cliente da simulação ganhou
`rede_fcs_ruim` e `rede_dst`.

A primeira rodada do `tb_eth_robusto` acusou dois casos. O defeito era do
testbench: o RXER estava no byte 60 de um quadro de 60 bytes (0 a 59), e
não subiu; a placa recebeu um quadro válido e respondeu, como devia. O
segundo caso contava os mesmos quadros do primeiro, porque o contador não
era zerado entre casos. Os dois consertos deixam o teste mais estrito.

### Resultado (2026-12-03), firmware `0.9.3`

- **Simulação:** `tb_eth_host` e `tb_eth_robusto` PASS. O RTL não mudou.
- **Bitstream:** WNS +0,400 ns, 0 critical warnings.
- **Placa:** `hsmtool build` CONFERE (SHA-256 `627455f5…`).
  `porta_rede.py` PASS em 72 s: o pedido incompleto fechou em 5,00 s, a
  conexão ociosa em 60,00 s, a segunda conexão abriu em 2,0 s, e a rajada
  de 2000 broadcasts não mudou o `D0`. O log mostra o fechamento como
  `TCP_FECHA … 10.10.10.1, ociosa`. `regressao.py`: **23 passos em 407 s,
  PASS**. Um `confere` com 1000 voltas numa conexão só, por 85 s: 1000 de
  1000, e a conexão fechou com o motivo 0. O prazo não fecha uma conexão em
  uso.

## Fechamento da fase 9

*2026-12-04.* A suíte completa e a regressão na placa, com o branch `ethernet`
em `b5c36f2` (firmware de produção `0.9.3`, o mesmo da validação da 9.5).

**Suíte:** 40 testbenches (o `tb_hmac_kat` é só registro e fica de fora), 4 por
vez, de 2026-12-03 19:35 a 2026-12-04 17:10: **21 h 34** (1294 min). Nenhuma
linha `FAIL` e nenhum testbench cortado pelo limite de tempo. Os mais lentos:

| Testbench | Tempo | Testbench | Tempo |
|---|---|---|---|
| `tb_ecdsa` | 10 h 03 | `tb_cvv` | 4 h 35 |
| `tb_kek3` | 9 h 49 | `tb_tamper` | 4 h 16 |
| `tb_arqc` | 5 h 31 | `tb_mac3` | 4 h 15 |
| `tb_dukpt` | 5 h 28 | `tb_pin0` | 3 h 51 |
| `tb_dukpt_mac` | 5 h 12 | `tb_dukpt_aes` | 3 h 49 |
| `tb_pinv` | 4 h 52 | `tb_tdes` | 3 h 28 |

Com 4 simulações por vez (a máquina tem 4 núcleos físicos), cada uma anda mais
devagar que com 3, mas a suíte termina antes: 21 h 34 com 40 testbenches,
contra 26 h 55 com 36 no fechamento da fase 8. Os três testbenches de firmware
de teste rodam sozinhos no fim: `tb_rsa_mr` em 2 h 29.

**Defeito achado: o firmware de teste da rede não compilava desde a 9.4.** Na
etapa 9.4 a estrutura `rede_servico_t` (`fw/include/rede.h`) ganhou o campo
`ocupado`, usado pela porta host. O serviço de eco do firmware de teste
(`fw/src/rede_eco.c`) não ganhou o inicializador, e o build com
`HSM_TESTE_ETH=1` parava em `-Werror=missing-field-initializers`. Por isso o
`tb_eth_soc` e o `tb_eth_tcp` constaram como falha na suíte sem ter rodado. As
simulações da 9.4 e da 9.5 rodaram só os testbenches de produção que cobriam o
código alterado, e o defeito ficou escondido até a suíte completa. O conserto é
uma linha: `ocupado` vazio, que quer dizer "sempre aceita", o comportamento do
eco. O código fica dentro de `#ifdef HSM_TESTE_ETH`: a imagem de produção não
muda (o SHA-256 é o mesmo). Depois do conserto, os dois rodaram sozinhos:
`tb_eth_soc` PASS em 34 min, `tb_eth_tcp` PASS em 1 h 28.

**Placa:** `hsmtool build` CONFERE (`627455f5…`), sem regravar. `regressao.py`
com **23 passos em 429 s**, PASS.
