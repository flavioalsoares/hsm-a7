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
