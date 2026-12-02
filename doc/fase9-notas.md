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

**Falta:** a placa, com o firmware de teste.
