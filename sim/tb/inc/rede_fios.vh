// sim/tb/inc/rede_fios.vh -- os fios da Ethernet e o modelo do PHY
//
// Para os testbenches que mandam comandos ASCII (fase 9, D4: a porta host e
// so a rede). Incluir ANTES da instancia do hsm_top, e pôr `HSM_ETH_PORTAS
// na lista de portas dela. As tarefas estao em rede_host.vh.
//
    wire       eth_rx_clk, eth_rx_dv, eth_rx_er, eth_tx_clk;
    wire       eth_tx_en, eth_tx_er, eth_mdc, eth_phy_rst_n;
    wire [3:0] eth_rxd, eth_txd;
    wire       eth_mdio;
    pullup (eth_mdio);

    mii_phy_model #(.PHYAD(5'd1)) phy (
        .rst_n (eth_phy_rst_n), .rx_clk (eth_rx_clk), .rxd (eth_rxd),
        .rx_dv (eth_rx_dv), .rx_er (eth_rx_er), .tx_clk (eth_tx_clk),
        .txd (eth_txd), .tx_en (eth_tx_en), .tx_er (eth_tx_er),
        .mdc (eth_mdc), .mdio (eth_mdio)
    );

`ifndef HSM_ETH_PORTAS
`define HSM_ETH_PORTAS \
        .eth_rx_clk_i (eth_rx_clk), \
        .eth_rxd_i    (eth_rxd), \
        .eth_rx_dv_i  (eth_rx_dv), \
        .eth_rx_er_i  (eth_rx_er), \
        .eth_tx_clk_i (eth_tx_clk), \
        .eth_txd_o    (eth_txd), \
        .eth_tx_en_o  (eth_tx_en), \
        .eth_tx_er_o  (eth_tx_er), \
        .eth_mdc_o    (eth_mdc), \
        .eth_mdio_io  (eth_mdio), \
        .eth_rst_n_o  (eth_phy_rst_n)
`endif
