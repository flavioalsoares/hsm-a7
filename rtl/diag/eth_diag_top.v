`timescale 1ns/1ps
//
// eth_diag_top -- bitstream de diagnostico da Ethernet, SEM CPU (fase 9,
// etapa 9.1).
//
// NAO E O HSM. Existe para provar o caminho fisico ate o PHY antes de haver
// SoC no meio, como o hsm_diag_top faz com a UART: se este bitstream ecoa
// quadros, a pinagem, os clocks do PHY e o MAC estao certos, e um defeito
// posterior e do SoC ou do firmware.
//
// O que ele faz:
//   1. Segura o PHY em reset por 20 ms (o datasheet pede >= 10 ms) e espera
//      50 ms (o datasheet pede 30 ms antes do primeiro acesso ao registrador).
//   2. Pelo MDIO, escreve o registrador 9 (GBCR) com 0: retira o anuncio de
//      1000BASE-T. Os resistores da placa (AN = 11) fazem o PHY anunciar
//      1000, e com uma placa de rede gigabit ele negociaria GMII, que este
//      projeto nao usa. Depois escreve o registrador 0 com 0x1300
//      (negociacao ligada, reinicio da negociacao, full duplex).
//   3. A cada 100 ms le o registrador 1 (BMSR) e o 0x11 (PHYSR: velocidade,
//      duplex, link em tempo real).
//   4. Ecoa os quadros com EtherType 0x88B5 (uso experimental local, IEEE
//      802): destino = origem do quadro recebido, origem = MAC_DIAG, resto
//      igual. O MAC recalcula o FCS. Outros quadros (ARP, IPv6 do PC) sao
//      contados e descartados, para o PC nao receber de volta o proprio
//      trafego.
//   5. Pela UART, a cada ~500 ms:
//        ETH-DIAG ssss Ll Rrrrr Eeeee Fffff Xxxxx Bbbbb Ppppp
//      s = sequencia, l = link (PHYSR bit 10), r = quadros bons recebidos,
//      e = quadros ecoados, f = quadros com FCS errado, x = quadros
//      ignorados (outro EtherType), b = BMSR, p = PHYSR. Tudo em hexadecimal.
//
// LEDs (ativos baixos): D1 heartbeat; D2 link; D3 troca a cada eco;
// D4 link a 100 Mbit/s; D5 erro (FCS errado visto, ou link a 1000 Mbit/s,
// que quer dizer que a escrita do GBCR nao pegou).
//
// O MAC e o eth_mac_mii_fifo do verilog-ethernet (third_party, lista em
// scripts/eth-files.txt).
//
module eth_diag_top #(
    parameter integer CLK_HZ    = 100_000_000,
    parameter integer BAUD_RATE = 115_200,
    parameter integer RST_CYC   = CLK_HZ / 50,       // 20 ms
    parameter integer WAIT_CYC  = CLK_HZ / 20,       // 50 ms
    parameter integer POLL_CYC  = CLK_HZ / 10,       // 100 ms
    parameter integer MSG_DIV   = CLK_HZ / 2,        // ~500 ms
    parameter integer HB_DIV    = CLK_HZ / 2,        // 1 Hz
    parameter integer BAUD_DIV  = CLK_HZ / BAUD_RATE,
    parameter integer MDIO_HALF = 25,                // MDC de 2 MHz
    parameter [4:0]   PHY_ADDR  = 5'd1               // nota do esquematico: 001b
)(
    input  wire       sys_clk_i,    // N11, 50 MHz
    input  wire       rst_n_i,      // B7 (SW1), ativo baixo

    input  wire       uart_rxd_i,   // T15 (sem uso)
    output wire       uart_txd_o,   // T14

    input  wire       btn_a_i,      // sem uso; declarados para o XDC principal
    input  wire       btn_b_i,

    output wire [4:0] led_o,        // D1..D5, ativos baixos
    output wire [7:0] seg_o,        // apagado
    output wire [2:0] seg_an_o,

    // SPI flash: parada (CS em 1). Declarada para o XDC principal, que e o
    // mesmo do design de verdade.
    output wire       flash_csn_o,
    output wire       flash_mosi_o,
    input  wire       flash_miso_i,
    output wire       flash_wp_n_o,
    output wire       flash_hold_n_o,

    // PHY RTL8211EG em MII (constraints/eth.xdc)
    input  wire       eth_rx_clk_i,
    input  wire [3:0] eth_rxd_i,
    input  wire       eth_rx_dv_i,
    input  wire       eth_rx_er_i,
    input  wire       eth_tx_clk_i,
    output wire [3:0] eth_txd_o,
    output wire       eth_tx_en_o,
    output wire       eth_tx_er_o,
    output wire       eth_mdc_o,
    inout  wire       eth_mdio_io,
    output reg        eth_rst_n_o
);

    localparam [47:0] MAC_DIAG  = 48'h02_48_53_4D_00_01;   // administrado localmente
    localparam [15:0] ETYPE_ECO = 16'h88B5;

    assign flash_csn_o    = 1'b1;
    assign flash_mosi_o   = 1'b0;
    assign flash_wp_n_o   = 1'b1;
    assign flash_hold_n_o = 1'b1;

    assign seg_o    = 8'hFF;
    assign seg_an_o = 3'b111;

    // ------------------------------------------------------------------
    // Clock e reset: o mesmo gerador do toplevel de verdade.
    // ------------------------------------------------------------------
    wire clk, rst_n, mmcm_locked;

    clk_rst_gen #(
        .RST_HOLD_CYCLES (64)
    ) u_clk_rst (
        .clk_in_i (sys_clk_i),
        .rst_n_i  (rst_n_i),
        .clk_o    (clk),
        .rst_n_o  (rst_n),
        .locked_o (mmcm_locked)
    );

    // ------------------------------------------------------------------
    // MDIO
    // ------------------------------------------------------------------
    reg         md_start;
    reg         md_read;
    reg  [4:0]  md_reg;
    reg  [15:0] md_wdata;
    wire [15:0] md_rdata;
    wire        md_busy;
    wire        mdio_o, mdio_oe;

    eth_mdio #(.HALF(MDIO_HALF)) u_mdio (
        .clk_i     (clk),
        .rst_n_i   (rst_n),
        .start_i   (md_start),
        .read_i    (md_read),
        .phy_i     (PHY_ADDR),
        .reg_i     (md_reg),
        .wdata_i   (md_wdata),
        .rdata_o   (md_rdata),
        .busy_o    (md_busy),
        .mdc_o     (eth_mdc_o),
        .mdio_o    (mdio_o),
        .mdio_oe_o (mdio_oe),
        .mdio_i    (eth_mdio_io)
    );

    assign eth_mdio_io = mdio_oe ? mdio_o : 1'bz;

    // ------------------------------------------------------------------
    // Sequencia do PHY: reset, espera, GBCR, BMCR, leitura periodica.
    // ------------------------------------------------------------------
    localparam [3:0] P_RST = 4'd0, P_WAIT = 4'd1, P_W9 = 4'd2, P_W9E = 4'd3,
                     P_W0 = 4'd4, P_W0E = 4'd5, P_IDLE = 4'd6, P_R1 = 4'd7,
                     P_R1E = 4'd8, P_R17 = 4'd9, P_R17E = 4'd10;

    reg [3:0]  pst;
    reg [31:0] pcnt;
    reg [15:0] bmsr, physr;

    always @(posedge clk) begin
        md_start <= 1'b0;
        if (!rst_n) begin
            pst         <= P_RST;
            pcnt        <= 32'd0;
            eth_rst_n_o <= 1'b0;
            md_read     <= 1'b0;
            md_reg      <= 5'd0;
            md_wdata    <= 16'd0;
            bmsr        <= 16'd0;
            physr       <= 16'd0;
        end else begin
            case (pst)
            P_RST: begin
                eth_rst_n_o <= 1'b0;
                if (pcnt == RST_CYC - 1) begin pcnt <= 32'd0; pst <= P_WAIT; end
                else pcnt <= pcnt + 32'd1;
            end
            P_WAIT: begin
                eth_rst_n_o <= 1'b1;
                if (pcnt == WAIT_CYC - 1) begin pcnt <= 32'd0; pst <= P_W9; end
                else pcnt <= pcnt + 32'd1;
            end
            P_W9: begin
                md_read <= 1'b0; md_reg <= 5'd9; md_wdata <= 16'h0000;
                md_start <= 1'b1; pst <= P_W9E;
            end
            P_W9E: if (!md_busy && !md_start) pst <= P_W0;
            P_W0: begin
                md_read <= 1'b0; md_reg <= 5'd0; md_wdata <= 16'h1300;
                md_start <= 1'b1; pst <= P_W0E;
            end
            P_W0E: if (!md_busy && !md_start) pst <= P_IDLE;
            P_IDLE: begin
                if (pcnt == POLL_CYC - 1) begin pcnt <= 32'd0; pst <= P_R1; end
                else pcnt <= pcnt + 32'd1;
            end
            P_R1: begin
                md_read <= 1'b1; md_reg <= 5'd1; md_start <= 1'b1; pst <= P_R1E;
            end
            P_R1E: if (!md_busy && !md_start) begin bmsr <= md_rdata; pst <= P_R17; end
            P_R17: begin
                md_read <= 1'b1; md_reg <= 5'd17; md_start <= 1'b1; pst <= P_R17E;
            end
            P_R17E: if (!md_busy && !md_start) begin physr <= md_rdata; pst <= P_IDLE; end
            default: pst <= P_RST;
            endcase
        end
    end

    wire link     = physr[10];
    wire vel_100  = link && (physr[15:14] == 2'b01);
    wire vel_1000 = link && (physr[15:14] == 2'b10);

    // ------------------------------------------------------------------
    // MAC
    // ------------------------------------------------------------------
    wire [7:0] rx_tdata;
    wire       rx_tvalid, rx_tlast, rx_tuser;
    reg        rx_tready;
    reg  [7:0] tx_tdata;
    reg        tx_tvalid, tx_tlast, tx_tuser;
    wire       tx_tready;
    wire       st_rx_bad_frame, st_rx_bad_fcs, st_rx_good;

    eth_mac_mii_fifo #(
        .TARGET            ("XILINX"),
        .CLOCK_INPUT_STYLE ("BUFG"),
        .TX_FIFO_DEPTH     (2048),
        .RX_FIFO_DEPTH     (2048)
    ) u_mac (
        .rst               (~rst_n),
        .logic_clk         (clk),
        .logic_rst         (~rst_n),

        .tx_axis_tdata     (tx_tdata),
        .tx_axis_tkeep     (1'b1),
        .tx_axis_tvalid    (tx_tvalid),
        .tx_axis_tready    (tx_tready),
        .tx_axis_tlast     (tx_tlast),
        .tx_axis_tuser     (tx_tuser),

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
        .rx_error_bad_frame (st_rx_bad_frame),
        .rx_error_bad_fcs   (st_rx_bad_fcs),
        .rx_fifo_overflow   (),
        .rx_fifo_bad_frame  (),
        .rx_fifo_good_frame (st_rx_good),

        .cfg_ifg           (8'd12),
        .cfg_tx_enable     (1'b1),
        .cfg_rx_enable     (1'b1)
    );

    // ------------------------------------------------------------------
    // Eco: guarda os 14 bytes de cabecalho, decide pelo EtherType, manda o
    // cabecalho trocado e depois o resto do quadro direto.
    // ------------------------------------------------------------------
    localparam [1:0] E_CAP = 2'd0, E_HDR = 2'd1, E_PASS = 2'd2, E_DROP = 2'd3;

    reg [1:0]  est;
    reg [3:0]  idx;
    reg [7:0]  hdr [0:13];
    reg [15:0] n_rx, n_eco, n_fcs, n_ign;
    reg        eco_tgl;

    function [7:0] mac_byte(input [2:0] i);
        mac_byte = MAC_DIAG[47 - 8*i -: 8];
    endfunction

    always @(*) begin
        rx_tready = 1'b0;
        tx_tvalid = 1'b0;
        tx_tdata  = 8'd0;
        tx_tlast  = 1'b0;
        tx_tuser  = 1'b0;
        case (est)
        E_CAP:  rx_tready = 1'b1;
        E_DROP: rx_tready = 1'b1;
        E_HDR: begin
            tx_tvalid = 1'b1;
            if (idx < 4'd6)       tx_tdata = hdr[idx + 4'd6];
            else if (idx < 4'd12) tx_tdata = mac_byte(idx - 4'd6);
            else                  tx_tdata = hdr[idx];
        end
        E_PASS: begin
            tx_tvalid = rx_tvalid;
            rx_tready = tx_tready;
            tx_tdata  = rx_tdata;
            tx_tlast  = rx_tlast;
            tx_tuser  = rx_tuser;
        end
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            est     <= E_CAP;
            idx     <= 4'd0;
            n_eco   <= 16'd0;
            n_ign   <= 16'd0;
            eco_tgl <= 1'b0;
        end else begin
            case (est)
            E_CAP: if (rx_tvalid) begin
                hdr[idx] <= rx_tdata;
                if (rx_tlast) begin
                    idx   <= 4'd0;                  // curto demais: descarta
                    n_ign <= n_ign + 16'd1;
                end else if (idx == 4'd13) begin
                    idx <= 4'd0;
                    if ({hdr[12], rx_tdata} == ETYPE_ECO) est <= E_HDR;
                    else                                   est <= E_DROP;
                end else begin
                    idx <= idx + 4'd1;
                end
            end
            E_HDR: if (tx_tready) begin
                if (idx == 4'd13) begin idx <= 4'd0; est <= E_PASS; end
                else idx <= idx + 4'd1;
            end
            E_PASS: if (rx_tvalid && tx_tready && rx_tlast) begin
                est     <= E_CAP;
                n_eco   <= n_eco + 16'd1;
                eco_tgl <= ~eco_tgl;
            end
            E_DROP: if (rx_tvalid && rx_tlast) begin
                est   <= E_CAP;
                n_ign <= n_ign + 16'd1;
            end
            endcase
        end
    end

    // Contadores de estado do MAC (pulsos ja no dominio de clk).
    always @(posedge clk) begin
        if (!rst_n) begin
            n_rx  <= 16'd0;
            n_fcs <= 16'd0;
        end else begin
            if (st_rx_good)    n_rx  <= n_rx  + 16'd1;
            if (st_rx_bad_fcs) n_fcs <= n_fcs + 16'd1;
        end
    end

    // ------------------------------------------------------------------
    // LEDs
    // ------------------------------------------------------------------
    reg [31:0] hb_cnt;
    reg        heartbeat;

    always @(posedge clk) begin
        if (!rst_n) begin
            hb_cnt    <= 32'd0;
            heartbeat <= 1'b0;
        end else if (hb_cnt == HB_DIV - 1) begin
            hb_cnt    <= 32'd0;
            heartbeat <= ~heartbeat;
        end else begin
            hb_cnt <= hb_cnt + 32'd1;
        end
    end

    wire erro = (n_fcs != 16'd0) || vel_1000;
    assign led_o = ~{erro, vel_100, eco_tgl, link, heartbeat};

    // ------------------------------------------------------------------
    // UART: so transmissor, 8N1
    // ------------------------------------------------------------------
    reg [15:0] baud_cnt;
    reg [9:0]  tx_sr;
    reg [3:0]  tx_bits;
    reg [7:0]  u_data;
    reg        u_load;
    wire       u_busy  = (tx_bits != 4'd0);
    wire       u_carga = u_load & ~u_busy;
    wire       baud_tick = (baud_cnt == BAUD_DIV - 1);

    always @(posedge clk) begin
        if (!rst_n)          baud_cnt <= 16'd0;
        else if (u_carga)    baud_cnt <= 16'd0;
        else if (baud_tick)  baud_cnt <= 16'd0;
        else                 baud_cnt <= baud_cnt + 16'd1;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            tx_sr   <= 10'h3FF;
            tx_bits <= 4'd0;
        end else if (u_carga) begin
            tx_sr   <= {1'b1, u_data, 1'b0};
            tx_bits <= 4'd10;
        end else if (baud_tick && u_busy) begin
            tx_sr   <= {1'b1, tx_sr[9:1]};
            tx_bits <= tx_bits - 4'd1;
        end
    end

    assign uart_txd_o = tx_sr[0];

    // ------------------------------------------------------------------
    // Mensagem periodica (54 caracteres)
    // ------------------------------------------------------------------
    localparam integer MSG_LEN = 54;

    function [7:0] hexd(input [3:0] v);
        hexd = (v < 4'd10) ? (8'h30 + v) : (8'h37 + v);
    endfunction

    function [7:0] h4(input [15:0] v, input [1:0] pos);   // pos 0 = mais significativo
        h4 = hexd(v[15 - 4*pos -: 4]);
    endfunction

    reg [15:0] seq;
    reg [5:0]  msg_i;
    reg        msg_on;
    reg [31:0] msg_cnt;

    function [7:0] msg_char(input [5:0] i);
        begin
            case (i)
            6'd0: msg_char = "E"; 6'd1: msg_char = "T"; 6'd2: msg_char = "H";
            6'd3: msg_char = "-"; 6'd4: msg_char = "D"; 6'd5: msg_char = "I";
            6'd6: msg_char = "A"; 6'd7: msg_char = "G"; 6'd8: msg_char = " ";
            6'd9, 6'd10, 6'd11, 6'd12: msg_char = h4(seq, i - 6'd9);
            6'd13: msg_char = " "; 6'd14: msg_char = "L";
            6'd15: msg_char = link ? "1" : "0";
            6'd16: msg_char = " "; 6'd17: msg_char = "R";
            6'd18, 6'd19, 6'd20, 6'd21: msg_char = h4(n_rx, i - 6'd18);
            6'd22: msg_char = " "; 6'd23: msg_char = "E";
            6'd24, 6'd25, 6'd26, 6'd27: msg_char = h4(n_eco, i - 6'd24);
            6'd28: msg_char = " "; 6'd29: msg_char = "F";
            6'd30, 6'd31, 6'd32, 6'd33: msg_char = h4(n_fcs, i - 6'd30);
            6'd34: msg_char = " "; 6'd35: msg_char = "X";
            6'd36, 6'd37, 6'd38, 6'd39: msg_char = h4(n_ign, i - 6'd36);
            6'd40: msg_char = " "; 6'd41: msg_char = "B";
            6'd42, 6'd43, 6'd44, 6'd45: msg_char = h4(bmsr, i - 6'd42);
            6'd46: msg_char = " "; 6'd47: msg_char = "P";
            6'd48, 6'd49, 6'd50, 6'd51: msg_char = h4(physr, i - 6'd48);
            6'd52: msg_char = 8'h0D;
            default: msg_char = 8'h0A;
            endcase
        end
    endfunction

    always @(posedge clk) begin
        u_load <= 1'b0;
        if (!rst_n) begin
            seq     <= 16'd0;
            msg_i   <= 6'd0;
            msg_on  <= 1'b0;
            msg_cnt <= 32'd0;
            u_data  <= 8'd0;
        end else begin
            if (msg_cnt == MSG_DIV - 1) msg_cnt <= 32'd0;
            else                        msg_cnt <= msg_cnt + 32'd1;

            if (!msg_on) begin
                if (msg_cnt == MSG_DIV - 1) begin
                    msg_on <= 1'b1;
                    msg_i  <= 6'd0;
                end
            end else if (!u_busy && !u_load) begin
                u_data <= msg_char(msg_i);
                u_load <= 1'b1;
                if (msg_i == MSG_LEN - 1) begin
                    msg_on <= 1'b0;
                    seq    <= seq + 16'd1;
                end else begin
                    msg_i <= msg_i + 6'd1;
                end
            end
        end
    end

endmodule
