`timescale 1ns/1ps
//
// eth_phy_ctl -- partida e leitura periodica do PHY RTL8211EG pelo MDIO
// (fase 9, etapa 9.2).
//
// E a mesma sequencia do diagnostico da etapa 9.1 (rtl/diag/eth_diag_top.v),
// validada na placa em 2026-11-30. O diagnostico fica como esta: e um
// instrumento ja provado, e muda-lo para usar este modulo pediria prova
// nova. A sequencia mora aqui para o SoC.
//
//   1. PHYRSTB em baixo por RST_CYC (20 ms; o datasheet pede >= 10 ms).
//   2. Espera WAIT_CYC (50 ms; o datasheet pede 30 ms antes do primeiro
//      acesso ao registrador).
//   3. GBCR (registrador 9) = 0x0000: retira o anuncio de 1000BASE-T. Os
//      resistores da placa (AN = 11) fazem o PHY anunciar 1000, e o projeto
//      usa MII a 100 Mbit/s. Sem isto, com uma placa de rede gigabit, o
//      link sobe em 1000 e nenhum quadro passa.
//   4. BMCR (registrador 0) = 0x1300: negociacao ligada, reinicio, full
//      duplex.
//   5. A cada POLL_CYC, le o BMSR (1) e o PHYSR (17).
//
// A CPU nao fala MDIO: ve so o BMSR, o PHYSR e o pronto_o. Um acesso de
// escrita aos registradores do PHY pela CPU nao traz nada a etapa 9.2, e
// seria mais um caminho para depurar.
//
module eth_phy_ctl #(
    parameter integer RST_CYC   = 2_000_000,    // 20 ms a 100 MHz
    parameter integer WAIT_CYC  = 5_000_000,    // 50 ms
    parameter integer POLL_CYC  = 10_000_000,   // 100 ms
    parameter integer MDIO_HALF = 25,           // MDC de 2 MHz
    parameter [4:0]   PHY_ADDR  = 5'd1          // esquematico: 001b
)(
    input  wire        clk_i,
    input  wire        rst_n_i,

    output reg         phy_rst_n_o,
    output wire        mdc_o,
    inout  wire        mdio_io,

    output reg  [15:0] bmsr_o,
    output reg  [15:0] physr_o,
    output reg         pronto_o      // GBCR e BMCR escritos
);

    reg         md_start;
    reg         md_read;
    reg  [4:0]  md_reg;
    reg  [15:0] md_wdata;
    wire [15:0] md_rdata;
    wire        md_busy;
    wire        mdio_o, mdio_oe;

    eth_mdio #(.HALF(MDIO_HALF)) u_mdio (
        .clk_i     (clk_i),
        .rst_n_i   (rst_n_i),
        .start_i   (md_start),
        .read_i    (md_read),
        .phy_i     (PHY_ADDR),
        .reg_i     (md_reg),
        .wdata_i   (md_wdata),
        .rdata_o   (md_rdata),
        .busy_o    (md_busy),
        .mdc_o     (mdc_o),
        .mdio_o    (mdio_o),
        .mdio_oe_o (mdio_oe),
        .mdio_i    (mdio_io)
    );

    assign mdio_io = mdio_oe ? mdio_o : 1'bz;

    localparam [3:0] P_RST = 4'd0, P_WAIT = 4'd1, P_W9 = 4'd2, P_W9E = 4'd3,
                     P_W0 = 4'd4, P_W0E = 4'd5, P_IDLE = 4'd6, P_R1 = 4'd7,
                     P_R1E = 4'd8, P_R17 = 4'd9, P_R17E = 4'd10;

    reg [3:0]  pst;
    reg [31:0] pcnt;

    always @(posedge clk_i) begin
        md_start <= 1'b0;
        if (!rst_n_i) begin
            pst         <= P_RST;
            pcnt        <= 32'd0;
            phy_rst_n_o <= 1'b0;
            md_read     <= 1'b0;
            md_reg      <= 5'd0;
            md_wdata    <= 16'd0;
            bmsr_o      <= 16'd0;
            physr_o     <= 16'd0;
            pronto_o    <= 1'b0;
        end else begin
            case (pst)
            P_RST: begin
                phy_rst_n_o <= 1'b0;
                if (pcnt == RST_CYC - 1) begin pcnt <= 32'd0; pst <= P_WAIT; end
                else pcnt <= pcnt + 32'd1;
            end
            P_WAIT: begin
                phy_rst_n_o <= 1'b1;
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
            P_W0E: if (!md_busy && !md_start) begin pronto_o <= 1'b1; pst <= P_IDLE; end
            P_IDLE: begin
                if (pcnt == POLL_CYC - 1) begin pcnt <= 32'd0; pst <= P_R1; end
                else pcnt <= pcnt + 32'd1;
            end
            P_R1: begin
                md_read <= 1'b1; md_reg <= 5'd1; md_start <= 1'b1; pst <= P_R1E;
            end
            P_R1E: if (!md_busy && !md_start) begin bmsr_o <= md_rdata; pst <= P_R17; end
            P_R17: begin
                md_read <= 1'b1; md_reg <= 5'd17; md_start <= 1'b1; pst <= P_R17E;
            end
            P_R17E: if (!md_busy && !md_start) begin physr_o <= md_rdata; pst <= P_IDLE; end
            default: pst <= P_RST;
            endcase
        end
    end

endmodule
