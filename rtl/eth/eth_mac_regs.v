`timescale 1ns/1ps
//
// eth_mac_regs -- o MAC Ethernet visto pela CPU (fase 9, etapa 9.2).
//
// Junta o MAC MII do verilog-ethernet (eth_mac_mii_fifo), a partida do PHY
// (eth_phy_ctl) e uma janela de 8 KB de registradores e buffers, que o
// decodificador do XBUS (rtl/soc/xbus_dec.v) liga a CPU.
//
// SEM DMA, de proposito. O MAC nao e mestre de barramento: nao le nem
// escreve a DMEM. Quem copia um quadro entre a DMEM e o buffer e a CPU, com
// load e store. Um MAC com DMA alcancaria a memoria onde moram as chaves, e
// a fronteira passaria a depender do descritor que o firmware escreveu.
//
// Mapa (deslocamento dentro da janela; acessos de 32 bits, exceto no
// buffer de transmissao, que aceita byte e meia palavra):
//
//   0x0000  ID          L   0x45544830 ("ETH0")
//   0x0004  ESTADO      L   [0] link  [1] 100 Mbit/s  [2] quadro no buffer
//                           de recepcao  [3] transmissao em curso
//                           [4] PHY configurado
//   0x0008  RX_TAM      L   bytes do quadro no buffer de recepcao (sem FCS)
//   0x000C  RX_LIBERA   E   qualquer escrita devolve o buffer ao MAC
//   0x0010  TX_TAM      E   bytes a enviar (14..1514); a escrita dispara.
//                           Fora da faixa, ou com transmissao em curso: e
//                           ignorada e contada
//   0x0014  MAC_ALTO    L/E bytes 0 e 1 do endereco MAC, em [15:0]
//   0x0018  MAC_BAIXO   L/E bytes 2 a 5, em [31:0]
//   0x001C  PHY         L   [31:16] PHYSR  [15:0] BMSR
//   0x0020  CNT_RX      L   [31:16] descartados pelo filtro  [15:0] aceitos
//   0x0024  CNT_ERR     L   [31:16] FCS errado  [15:0] perdidos (FIFO cheia,
//                           curto, longo, erro do MAC)
//   0x0028  CNT_TX      L   [31:16] TX_TAM recusados  [15:0] enviados
//   0x0800  buffer de recepcao, 2 KB, so leitura
//   0x1000  buffer de transmissao, 2 KB, so escrita (le 0)
//
// Filtro de destino: passa o quadro cujo destino e o MAC programado, ou
// broadcast (ARP precisa). O resto, multicast inclusive, para aqui e nem
// chega a CPU. Com MAC_ALTO/BAIXO em zero (depois do reset), so passa
// broadcast.
//
// Um quadro por vez no buffer de recepcao. Enquanto a CPU nao libera, os
// seguintes esperam na FIFO de 2 KB do MAC; com ela cheia, o MAC descarta e
// conta em "perdidos".
//
module eth_mac_regs #(
    parameter integer RST_CYC   = 2_000_000,
    parameter integer WAIT_CYC  = 5_000_000,
    parameter integer POLL_CYC  = 10_000_000,
    parameter integer MDIO_HALF = 25,
    parameter [4:0]   PHY_ADDR  = 5'd1
)(
    input  wire        clk_i,
    input  wire        rst_n_i,

    // escravo do decodificador do XBUS: stb_i dura um ciclo, ack_o vem no
    // ciclo seguinte, sempre
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [12:0] adr_i,
    input  wire [3:0]  sel_i,
    input  wire [31:0] dat_i,
    output reg         ack_o,
    output wire [31:0] dat_o,

    // PHY (MII)
    input  wire        eth_rx_clk_i,
    input  wire [3:0]  eth_rxd_i,
    input  wire        eth_rx_dv_i,
    input  wire        eth_rx_er_i,
    input  wire        eth_tx_clk_i,
    output wire [3:0]  eth_txd_o,
    output wire        eth_tx_en_o,
    output wire        eth_tx_er_o,
    output wire        eth_mdc_o,
    inout  wire        eth_mdio_io,
    output wire        eth_rst_n_o
);

    localparam [31:0] ID = 32'h4554_4830;   // "ETH0"

    // ------------------------------------------------------------------
    // PHY
    // ------------------------------------------------------------------
    wire [15:0] bmsr, physr;
    wire        phy_pronto;

    eth_phy_ctl #(
        .RST_CYC   (RST_CYC),
        .WAIT_CYC  (WAIT_CYC),
        .POLL_CYC  (POLL_CYC),
        .MDIO_HALF (MDIO_HALF),
        .PHY_ADDR  (PHY_ADDR)
    ) u_phy (
        .clk_i       (clk_i),
        .rst_n_i     (rst_n_i),
        .phy_rst_n_o (eth_rst_n_o),
        .mdc_o       (eth_mdc_o),
        .mdio_io     (eth_mdio_io),
        .bmsr_o      (bmsr),
        .physr_o     (physr),
        .pronto_o    (phy_pronto)
    );

    wire link    = physr[10];
    wire vel_100 = link && (physr[15:14] == 2'b01);

    // ------------------------------------------------------------------
    // MAC
    // ------------------------------------------------------------------
    wire [7:0] rx_tdata;
    wire       rx_tvalid, rx_tlast, rx_tuser;
    wire       rx_tready;
    wire [7:0] tx_tdata;
    wire       tx_tvalid, tx_tlast;
    wire       tx_tready;
    wire       st_fcs, st_ovf;

    eth_mac_mii_fifo #(
        .TARGET            ("XILINX"),
        .CLOCK_INPUT_STYLE ("BUFG"),
        .TX_FIFO_DEPTH     (2048),
        .RX_FIFO_DEPTH     (2048)
    ) u_mac (
        .rst               (~rst_n_i),
        .logic_clk         (clk_i),
        .logic_rst         (~rst_n_i),

        .tx_axis_tdata     (tx_tdata),
        .tx_axis_tkeep     (1'b1),
        .tx_axis_tvalid    (tx_tvalid),
        .tx_axis_tready    (tx_tready),
        .tx_axis_tlast     (tx_tlast),
        .tx_axis_tuser     (1'b0),

        .rx_axis_tdata     (rx_tdata),
        .rx_axis_tkeep     (),
        .rx_axis_tvalid    (rx_tvalid),
        .rx_axis_tready    (rx_tready),
        .rx_axis_tlast     (rx_tlast),
        .rx_axis_tuser     (rx_tuser),

        .mii_rx_clk        (eth_rx_clk_i),
        .mii_rxd           (eth_rxd_i),
        .mii_rx_dv         (eth_rx_dv_i),
        .mii_rx_er         (eth_rx_er_i),
        .mii_tx_clk        (eth_tx_clk_i),
        .mii_txd           (eth_txd_o),
        .mii_tx_en         (eth_tx_en_o),
        .mii_tx_er         (eth_tx_er_o),

        .tx_error_underflow (),
        .tx_fifo_overflow   (),
        .tx_fifo_bad_frame  (),
        .tx_fifo_good_frame (),
        .rx_error_bad_frame (),
        .rx_error_bad_fcs   (st_fcs),
        .rx_fifo_overflow   (st_ovf),
        .rx_fifo_bad_frame  (),
        .rx_fifo_good_frame (),

        .cfg_ifg           (8'd12),
        .cfg_tx_enable     (1'b1),
        .cfg_rx_enable     (1'b1)
    );

    // ------------------------------------------------------------------
    // Registradores
    // ------------------------------------------------------------------
    reg  [15:0] mac_alto;
    reg  [31:0] mac_baixo;
    wire [47:0] mac = {mac_alto, mac_baixo};

    reg         rx_pronto;
    reg  [11:0] rx_tam;
    reg  [15:0] n_rx, n_filtro, n_fcs, n_perdido, n_tx, n_tx_rej;

    wire acesso = stb_i;
    wire esc    = stb_i & we_i;
    wire [1:0] regiao = adr_i[12:11];          // 0 regs, 1 RX, 2 TX, 3 nada

    wire esc_reg   = esc && (regiao == 2'd0);
    wire libera    = esc_reg && (adr_i[10:2] == 9'h003);
    wire tx_cmd    = esc_reg && (adr_i[10:2] == 9'h004);

    // ------------------------------------------------------------------
    // Buffer de recepcao: 512 x 32, escrito byte a byte pelo MAC, lido em
    // palavras pela CPU.
    // ------------------------------------------------------------------
    reg  [31:0] rx_mem [0:511];
    reg  [31:0] rx_q;
    reg  [11:0] rx_cnt;
    reg         uni_ok, bc_ok;
    wire        rx_byte = rx_tvalid & rx_tready;
    wire        rx_grava = rx_byte && (rx_cnt < 12'd2048);
    wire [3:0]  rx_we = rx_grava ? (4'b0001 << rx_cnt[1:0]) : 4'b0000;
    wire [31:0] rx_din = {4{rx_tdata}};

    integer b;
    always @(posedge clk_i) begin
        for (b = 0; b < 4; b = b + 1)
            if (rx_we[b]) rx_mem[rx_cnt[10:2]][8*b +: 8] <= rx_din[8*b +: 8];
        if (acesso) rx_q <= rx_mem[adr_i[10:2]];
    end

    assign rx_tready = ~rx_pronto;

    wire [7:0] mac_byte_esp = (rx_cnt < 12'd6) ? mac[47 - 8*rx_cnt[2:0] -: 8] : 8'h00;
    wire       uni_ok_n = uni_ok & ((rx_cnt >= 12'd6) | (rx_tdata == mac_byte_esp));
    wire       bc_ok_n  = bc_ok  & ((rx_cnt >= 12'd6) | (rx_tdata == 8'hFF));
    wire [11:0] tam_fim = rx_cnt + 12'd1;
    wire        rx_fim  = rx_byte & rx_tlast;
    wire        rx_ruim = rx_tuser || (tam_fim < 12'd14) || (tam_fim > 12'd1518) ||
                          (rx_cnt == 12'hFFF);
    // perdido: quadro ruim no fim, ou descarte da FIFO cheia (st_ovf). Os
    // dois podem chegar no mesmo ciclo.
    wire [1:0]  perde   = {1'b0, rx_fim & rx_ruim} + {1'b0, st_ovf};

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            rx_cnt    <= 12'd0;
            rx_pronto <= 1'b0;
            rx_tam    <= 12'd0;
            uni_ok    <= 1'b1;
            bc_ok     <= 1'b1;
            n_rx      <= 16'd0;
            n_filtro  <= 16'd0;
            n_fcs     <= 16'd0;
            n_perdido <= 16'd0;
        end else begin
            if (st_fcs) n_fcs <= n_fcs + 16'd1;
            n_perdido <= n_perdido + {14'd0, perde};

            if (libera) rx_pronto <= 1'b0;

            if (rx_byte) begin
                if (!rx_tlast) begin
                    if (rx_cnt != 12'hFFF) rx_cnt <= rx_cnt + 12'd1;
                    uni_ok <= uni_ok_n;
                    bc_ok  <= bc_ok_n;
                end else begin
                    rx_cnt <= 12'd0;
                    uni_ok <= 1'b1;
                    bc_ok  <= 1'b1;
                    if (rx_ruim) begin
                        // contado em n_perdido, acima
                    end else if (!(uni_ok_n | bc_ok_n)) begin
                        n_filtro <= n_filtro + 16'd1;
                    end else begin
                        rx_pronto <= 1'b1;
                        rx_tam    <= tam_fim;
                        n_rx      <= n_rx + 16'd1;
                    end
                end
            end

        end
    end

    // ------------------------------------------------------------------
    // Buffer de transmissao: 512 x 32, escrito pela CPU com mascara de
    // bytes, lido byte a byte para o MAC.
    // ------------------------------------------------------------------
    reg  [31:0] tx_mem [0:511];
    reg  [31:0] tx_q;
    reg  [10:0] tx_idx;
    reg  [10:0] tx_tam;
    reg  [1:0]  tst;
    localparam [1:0] T_LIVRE = 2'd0, T_LE = 2'd1, T_ENV = 2'd2;

    wire        esc_tx = esc && (regiao == 2'd2);

    always @(posedge clk_i) begin
        for (b = 0; b < 4; b = b + 1)
            if (esc_tx && sel_i[b]) tx_mem[adr_i[10:2]][8*b +: 8] <= dat_i[8*b +: 8];
        tx_q <= tx_mem[tx_idx[10:2]];
    end

    wire        tx_ocupado = (tst != T_LIVRE);
    wire [11:0] tx_pedido  = dat_i[11:0];
    wire        tx_aceita  = tx_cmd && !tx_ocupado && (dat_i[31:12] == 20'd0) &&
                             (tx_pedido >= 12'd14) && (tx_pedido <= 12'd1514);

    assign tx_tvalid = (tst == T_ENV);
    assign tx_tdata  = tx_q[8*tx_idx[1:0] +: 8];
    assign tx_tlast  = (tx_idx == tx_tam - 11'd1);

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            tst      <= T_LIVRE;
            tx_idx   <= 11'd0;
            tx_tam   <= 11'd0;
            n_tx     <= 16'd0;
            n_tx_rej <= 16'd0;
        end else begin
            if (tx_cmd && !tx_aceita) n_tx_rej <= n_tx_rej + 16'd1;
            case (tst)
            T_LIVRE: if (tx_aceita) begin
                tx_tam <= tx_pedido[10:0];
                tx_idx <= 11'd0;
                tst    <= T_LE;
            end
            T_LE: tst <= T_ENV;              // tx_q fica valido no fim deste ciclo
            T_ENV: if (tx_tready) begin
                if (tx_tlast) begin
                    tst  <= T_LIVRE;
                    n_tx <= n_tx + 16'd1;
                end else begin
                    tx_idx <= tx_idx + 11'd1;
                    tst    <= T_LE;
                end
            end
            default: tst <= T_LIVRE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Escrita do endereco MAC
    // ------------------------------------------------------------------
    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            mac_alto  <= 16'd0;
            mac_baixo <= 32'd0;
        end else if (esc_reg) begin
            if (adr_i[10:2] == 9'h005) mac_alto  <= dat_i[15:0];
            if (adr_i[10:2] == 9'h006) mac_baixo <= dat_i;
        end
    end

    // ------------------------------------------------------------------
    // Leitura e ack: um ciclo depois do stb, sempre.
    // ------------------------------------------------------------------
    reg  [31:0] reg_q;
    reg  [1:0]  reg_regiao;

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            ack_o      <= 1'b0;
            reg_q      <= 32'd0;
            reg_regiao <= 2'd0;
        end else begin
            ack_o <= acesso;
            if (acesso) begin
                reg_regiao <= regiao;
                case (adr_i[10:2])
                9'h000: reg_q <= ID;
                9'h001: reg_q <= {27'd0, phy_pronto, tx_ocupado, rx_pronto, vel_100, link};
                9'h002: reg_q <= {20'd0, rx_tam};
                9'h005: reg_q <= {16'd0, mac_alto};
                9'h006: reg_q <= mac_baixo;
                9'h007: reg_q <= {physr, bmsr};
                9'h008: reg_q <= {n_filtro, n_rx};
                9'h009: reg_q <= {n_fcs, n_perdido};
                9'h00A: reg_q <= {n_tx_rej, n_tx};
                default: reg_q <= 32'd0;
                endcase
            end
        end
    end

    assign dat_o = (reg_regiao == 2'd0) ? reg_q :
                   (reg_regiao == 2'd1) ? rx_q  : 32'd0;

endmodule
