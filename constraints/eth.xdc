## constraints/eth.xdc -- PHY Ethernet RTL8211EG (U6) da daughterboard, em MII.
##
## Fonte: esquematico doc/datasheets/DB-FPGA-XC7A35T-DDR3-V03.pdf (nets
## BANK35_<pino>) e datasheet do RTL8211E/EG, Rev. 1.4. Procedencia e
## decisoes em doc/pinout.md, secao "Ethernet". Lido so pelos builds que
## tem as portas eth_* (o XDC principal e lido tambem por bitstreams sem
## elas, e um get_ports vazio vira critical warning).
##
## Banco 35, 3,3 V (o mesmo do reset B7). SELRGV = 1 no esquematico: I/O do
## PHY em 3,3 V.
##
## Usado em MII (100 Mbit/s): so TXD[3:0] e RXD[3:0]. TXD[7:4], RXD[7:4] e
## GTX_CLK (B2) sao do GMII e ficam sem uso. RXD[7:4] sao pinos de
## configuracao do PHY (resistores de 4,7k na placa): o FPGA nao os dirige.

# --- clocks que vem do PHY: 25 MHz em 100 Mbit/s, 2,5 MHz em 10 Mbit/s ---
set_property -dict {PACKAGE_PIN F5 IOSTANDARD LVCMOS33} [get_ports eth_rx_clk_i]  ;# RXCLK, MRCC
set_property -dict {PACKAGE_PIN A4 IOSTANDARD LVCMOS33} [get_ports eth_tx_clk_i]  ;# TXCLK, NAO e pino de clock
create_clock -period 40.000 -name eth_rx_clk [get_ports eth_rx_clk_i]
create_clock -period 40.000 -name eth_tx_clk [get_ports eth_tx_clk_i]
# A4 nao e clock-capable: o BUFG recebe o clock por roteamento comum. A
# 25 MHz a folga e grande (setup de 10 ns no PHY, periodo de 40 ns).
set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets -of_objects [get_ports eth_tx_clk_i]]

# --- recepcao ---
set_property -dict {PACKAGE_PIN F4 IOSTANDARD LVCMOS33} [get_ports {eth_rxd_i[0]}]
set_property -dict {PACKAGE_PIN E1 IOSTANDARD LVCMOS33} [get_ports {eth_rxd_i[1]}]
set_property -dict {PACKAGE_PIN F2 IOSTANDARD LVCMOS33} [get_ports {eth_rxd_i[2]}]
set_property -dict {PACKAGE_PIN E5 IOSTANDARD LVCMOS33} [get_ports {eth_rxd_i[3]}]
set_property -dict {PACKAGE_PIN F3 IOSTANDARD LVCMOS33} [get_ports eth_rx_dv_i]   ;# tambem PHY_AD2 (4,7k a GND)
set_property -dict {PACKAGE_PIN B1 IOSTANDARD LVCMOS33} [get_ports eth_rx_er_i]   ;# tambem AN1 (4,7k a 3V3)

# --- transmissao ---
set_property -dict {PACKAGE_PIN C3 IOSTANDARD LVCMOS33} [get_ports {eth_txd_o[0]}]
set_property -dict {PACKAGE_PIN D4 IOSTANDARD LVCMOS33} [get_ports {eth_txd_o[1]}]
set_property -dict {PACKAGE_PIN A3 IOSTANDARD LVCMOS33} [get_ports {eth_txd_o[2]}]
set_property -dict {PACKAGE_PIN B4 IOSTANDARD LVCMOS33} [get_ports {eth_txd_o[3]}]
set_property -dict {PACKAGE_PIN C2 IOSTANDARD LVCMOS33} [get_ports eth_tx_en_o]
set_property -dict {PACKAGE_PIN C7 IOSTANDARD LVCMOS33} [get_ports eth_tx_er_o]   ;# 4,7k a GND na placa

# --- gerencia e reset ---
set_property -dict {PACKAGE_PIN G4 IOSTANDARD LVCMOS33} [get_ports eth_mdc_o]
set_property -dict {PACKAGE_PIN G5 IOSTANDARD LVCMOS33} [get_ports eth_mdio_io]   ;# 1,5k a 3V3 na placa
set_property -dict {PACKAGE_PIN C4 IOSTANDARD LVCMOS33} [get_ports eth_rst_n_o]   ;# PHYRSTB: >= 10 ms em baixo

# COL (C1) e CRS (A2) so importam em half duplex; o MAC do verilog-ethernet
# nao os usa. Ficam sem porta.

# Entradas do MII: o PHY garante 10 ns de setup antes da borda de subida do
# RXCLK (datasheet, tabela 57). Saidas: o PHY exige 10 ns de setup antes da
# borda do TXCLK (tabela 56); o MAC registra no IOB na borda de subida.
set_input_delay  -clock eth_rx_clk -max 30.0 [get_ports {eth_rxd_i[*] eth_rx_dv_i eth_rx_er_i}]
set_input_delay  -clock eth_rx_clk -min 10.0 [get_ports {eth_rxd_i[*] eth_rx_dv_i eth_rx_er_i}]
set_output_delay -clock eth_tx_clk -max 10.0 [get_ports {eth_txd_o[*] eth_tx_en_o eth_tx_er_o}]
set_output_delay -clock eth_tx_clk -min  0.0 [get_ports {eth_txd_o[*] eth_tx_en_o eth_tx_er_o}]

# Os dois clocks do PHY e o clock do sistema sao assincronos entre si: o
# cruzamento e pelas FIFOs assincronas do MAC.
set_clock_groups -asynchronous -group [get_clocks eth_rx_clk] -group [get_clocks eth_tx_clk] \
    -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *mmcm*/CLKOUT0}]]
