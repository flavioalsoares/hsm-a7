`timescale 1ns/1ps
//
// mii_phy_model -- modelo de simulacao do PHY RTL8211EG em MII a 100 Mbit/s.
//
// Proprio, escrito do datasheet (RTL8211E/EG Rev. 1.4) e da IEEE 802.3,
// como o spi_flash_model. Se o datasheet foi lido errado, o modelo e o RTL
// concordam no erro: a placa e a prova (etapa 9.1).
//
// O que ele faz:
//   - RXCLK e TXCLK de 25 MHz, saindo do PHY (no MII os dois clocks sao do
//     PHY), com fases diferentes.
//   - Escravo MDIO no endereco PHYAD, registradores 0 (BMCR), 1 (BMSR),
//     9 (GBCR) e 17 (PHYSR). O GBCR comeca com 0x0200: anuncia 1000BASE-T,
//     como os resistores da placa (AN = 11) fazem.
//   - Negociacao: reinicio pelo BMCR bit 9; o link sobe AN_NS depois. Se o
//     GBCR ainda anunciar 1000, o link sobe em 1000 Mbit/s (GMII): o modelo
//     NAO transfere quadros nesse caso e conta em gmii_quadros as tentativas.
//     E o que aconteceria na placa com uma placa de rede gigabit.
//   - Confere o reset: PHYRSTB em baixo por >= 10 ms, e nenhum acesso MDIO
//     antes de 30 ms depois de soltar (erros em erros_reset).
//   - Confere o MDC: periodo >= 400 ns, pulsos >= 160 ns (erros_mdc).
//   - envia_quadro(): o testbench poe bytes em rx_buf e chama; o modelo manda
//     preambulo, SFD, os bytes e o FCS (ou um FCS errado, se pedido). Com
//     rx_er_byte >= 0, o RXER sobe durante esse byte do quadro: o erro de
//     simbolo que o PHY sinaliza ao MAC (etapa 9.5).
//   - Captura do TX: cada quadro transmitido vai para tx_buf (sem preambulo
//     nem FCS), tx_len, e tx_fcs_ok diz se o FCS confere. tx_quadros conta.
//
module mii_phy_model #(
    parameter [4:0] PHYAD = 5'd1,
    parameter real  AN_NS = 100_000.0       // negociacao, encurtada para simular
)(
    input  wire       rst_n,
    output reg        rx_clk,
    output reg  [3:0] rxd,
    output reg        rx_dv,
    output reg        rx_er,
    output reg        tx_clk,
    input  wire [3:0] txd,
    input  wire       tx_en,
    input  wire       tx_er,
    input  wire       mdc,
    inout  wire       mdio
);

    // ---------------- clocks ----------------
    initial begin rx_clk = 1'b0; forever #20.0 rx_clk = ~rx_clk; end
    initial begin tx_clk = 1'b0; #7.0; forever #20.0 tx_clk = ~tx_clk; end

    // ---------------- registradores ----------------
    reg [15:0] r_bmcr, r_gbcr;
    reg        link, gigabit;
    integer    erros_reset, erros_mdc, gmii_quadros;
    integer    escritas_gbcr, reinicios_an;
    realtime   t_rst_baixo, t_rst_alto;

    wire [15:0] r_bmsr  = 16'h7949 | (link ? 16'h0024 : 16'h0000);   // bit 2 link, bit 5 AN completa
    wire [15:0] r_physr = link ? {(gigabit ? 2'b10 : 2'b01), 1'b1, 1'b0, 1'b1, 1'b1, 10'd0}
                               : 16'h4000;

    initial begin
        r_bmcr = 16'h1140; r_gbcr = 16'h0200;
        link = 1'b0; gigabit = 1'b0;
        erros_reset = 0; erros_mdc = 0; gmii_quadros = 0;
        escritas_gbcr = 0; reinicios_an = 0;
        t_rst_baixo = 0; t_rst_alto = -1;
        rxd = 4'd0; rx_dv = 1'b0; rx_er = 1'b0;
    end

    // reset do PHY: >= 10 ms em baixo; zera os registradores
    always @(negedge rst_n) begin
        t_rst_baixo = $realtime;
        r_bmcr = 16'h1140; r_gbcr = 16'h0200; link = 1'b0; gigabit = 1'b0;
    end
    always @(posedge rst_n) begin
        t_rst_alto = $realtime;
        if ($realtime - t_rst_baixo < 10_000_000.0) begin
            erros_reset = erros_reset + 1;
            $display("[phy] ERRO: PHYRSTB ficou %0.3f ms em baixo (minimo 10 ms)",
                     ($realtime - t_rst_baixo) / 1.0e6);
        end
    end

    // negociacao: disparada pelo BMCR bit 9
    event ev_an;
    always @(ev_an) begin
        link = 1'b0;
        #(AN_NS);
        gigabit = r_gbcr[9];
        link    = 1'b1;
        $display("[phy] link em %0s", gigabit ? "1000 Mbit/s (GMII)" : "100 Mbit/s (MII)");
    end

    // ---------------- MDC: tempos ----------------
    realtime t_sobe, t_desce;
    initial begin t_sobe = -1; t_desce = -1; end
    always @(posedge mdc) begin
        if (t_sobe >= 0 && ($realtime - t_sobe) < 400.0) erros_mdc = erros_mdc + 1;
        if (t_desce >= 0 && ($realtime - t_desce) < 160.0) erros_mdc = erros_mdc + 1;
        t_sobe = $realtime;
    end
    always @(negedge mdc) begin
        if (t_sobe >= 0 && ($realtime - t_sobe) < 160.0) erros_mdc = erros_mdc + 1;
        t_desce = $realtime;
    end

    // ---------------- escravo MDIO ----------------
    reg        md_oe, md_o;
    assign mdio = md_oe ? md_o : 1'bz;
    initial begin md_oe = 1'b0; md_o = 1'b1; end

    integer    uns;            // '1' seguidos (preambulo)
    integer    pos;            // bit dentro do quadro, depois do preambulo; -1 = fora
    reg [13:0] cab;            // ST(2) OP(2) PHYAD(5) REGAD(5)
    reg [15:0] dado, saida;
    reg        lendo;

    initial begin uns = 0; pos = -1; lendo = 1'b0; end

    function [15:0] le_reg(input [4:0] r);
        case (r)
            5'd0:  le_reg = r_bmcr;
            5'd1:  le_reg = r_bmsr;
            5'd9:  le_reg = r_gbcr;
            5'd17: le_reg = r_physr;
            default: le_reg = 16'h0000;
        endcase
    endfunction

    always @(posedge mdc) begin : mdio_rx
        reg b;
        b = (mdio === 1'b0) ? 1'b0 : 1'b1;      // linha solta = 1 (pull-up)
        if (pos < 0) begin
            if (b) uns = uns + 1;
            else if (uns >= 32) begin
                // primeiro bit do ST (0)
                pos = 1; cab = 14'd0; cab[13] = 1'b0;
                if (t_rst_alto < 0 || ($realtime - t_rst_alto) < 30_000_000.0) begin
                    erros_reset = erros_reset + 1;
                    $display("[phy] ERRO: acesso MDIO %0.3f ms depois do reset (minimo 30 ms)",
                             (t_rst_alto < 0) ? -1.0 : ($realtime - t_rst_alto) / 1.0e6);
                end
            end else uns = 0;
        end else begin
            if (pos < 14) begin
                cab[13 - pos] = b;
                pos = pos + 1;
                if (pos == 14) begin
                    lendo = (cab[11:10] == 2'b10);
                    if (cab[13:12] != 2'b01 || cab[9:5] != PHYAD) begin
                        pos = -1; uns = 0;              // nao e para este PHY
                    end else if (lendo) begin
                        saida = le_reg(cab[4:0]);
                        // turnaround: o PHY solta no 1o bit e poe 0 no 2o
                        #100.0 md_oe = 1'b0;
                    end
                end
            end else if (pos < 16) begin
                // turnaround
                if (lendo && pos == 14) begin #100.0 md_o = 1'b0; md_oe = 1'b1; end
                if (lendo && pos == 15) begin #100.0 md_o = saida[15]; end
                pos = pos + 1;
            end else begin
                if (lendo) begin
                    if (pos < 31) begin #100.0 md_o = saida[30 - pos]; end
                    else begin #100.0 md_oe = 1'b0; end
                end else begin
                    dado[31 - pos] = b;
                end
                pos = pos + 1;
                if (pos == 32) begin
                    if (!lendo) escreve(cab[4:0], dado);
                    pos = -1; uns = 0;
                end
            end
        end
    end

    task escreve(input [4:0] r, input [15:0] v);
        begin
            $display("[phy] MDIO escreve reg %0d = %04h", r, v);
            case (r)
            5'd0: begin
                r_bmcr = v & ~16'h8200;                 // bits 15 e 9 se limpam
                if (v[9]) begin
                    reinicios_an = reinicios_an + 1;
                    -> ev_an;
                end
            end
            5'd9: begin
                r_gbcr = v;
                escritas_gbcr = escritas_gbcr + 1;
            end
            default: ;
            endcase
        end
    endtask

    // ---------------- CRC-32 da Ethernet ----------------
    function [31:0] crc_byte(input [31:0] c0, input [7:0] d);
        integer k;
        reg [31:0] c;
        begin
            c = c0 ^ {24'd0, d};
            for (k = 0; k < 8; k = k + 1)
                c = c[0] ? ((c >> 1) ^ 32'hEDB88320) : (c >> 1);
            crc_byte = c;
        end
    endfunction

    // ---------------- RX: o PHY entrega um quadro ao MAC ----------------
    reg [7:0] rx_buf [0:2047];
    integer   rx_quadros;
    integer   rx_er_byte;
    initial rx_quadros = 0;
    initial rx_er_byte = -1;

    task envia_nibble(input [3:0] n);
        begin
            @(negedge rx_clk);
            rxd = n; rx_dv = 1'b1;
        end
    endtask

    task envia_byte(input [7:0] b);
        begin envia_nibble(b[3:0]); envia_nibble(b[7:4]); end
    endtask

    task envia_quadro(input integer len, input fcs_errado);
        integer   i;
        reg [31:0] c;
        begin
            if (!link || gigabit) begin
                if (gigabit) gmii_quadros = gmii_quadros + 1;
                $display("[phy] quadro nao enviado: link %0s", gigabit ? "em GMII" : "caido");
            end else begin
                for (i = 0; i < 7; i = i + 1) envia_byte(8'h55);
                envia_byte(8'hD5);
                c = 32'hFFFFFFFF;
                for (i = 0; i < len; i = i + 1) begin
                    rx_er = (i == rx_er_byte);
                    envia_byte(rx_buf[i]);
                    c = crc_byte(c, rx_buf[i]);
                end
                rx_er = 1'b0;
                c = ~c;
                if (fcs_errado) c = c ^ 32'h0000_0001;
                envia_byte(c[7:0]);   envia_byte(c[15:8]);
                envia_byte(c[23:16]); envia_byte(c[31:24]);
                @(negedge rx_clk);
                rx_dv = 1'b0; rxd = 4'd0;
                repeat (24) @(negedge rx_clk);             // intervalo entre quadros
                rx_quadros = rx_quadros + 1;
            end
        end
    endtask

    // ---------------- TX: o MAC entrega um quadro ao PHY ----------------
    reg [7:0] tx_raw [0:2047];
    reg [7:0] tx_buf [0:2047];
    integer   tx_len, tx_quadros, tx_n, tx_meio;
    reg       tx_fcs_ok, tx_em, tx_preambulo_ok;
    reg [3:0] tx_lo;

    initial begin tx_quadros = 0; tx_n = 0; tx_meio = 0; tx_em = 0; tx_len = 0; end

    always @(posedge tx_clk) begin : tx_cap
        integer i, ini;
        reg [31:0] c, fcs;
        if (tx_en) begin
            if (gigabit) gmii_quadros = gmii_quadros + 1;
            if (!tx_em) begin tx_em = 1; tx_n = 0; tx_meio = 0; end
            if (!tx_meio) begin tx_lo = txd; tx_meio = 1; end
            else begin tx_raw[tx_n] = {txd, tx_lo}; tx_n = tx_n + 1; tx_meio = 0; end
        end else if (tx_em) begin
            tx_em = 0;
            // preambulo 55 x 7 e SFD D5
            tx_preambulo_ok = (tx_n >= 8 + 4);
            for (i = 0; i < 7 && tx_preambulo_ok; i = i + 1)
                if (tx_raw[i] != 8'h55) tx_preambulo_ok = 0;
            if (tx_raw[7] != 8'hD5) tx_preambulo_ok = 0;
            ini = 8;
            tx_len = tx_n - ini - 4;
            c = 32'hFFFFFFFF;
            for (i = 0; i < tx_len; i = i + 1) begin
                tx_buf[i] = tx_raw[ini + i];
                c = crc_byte(c, tx_raw[ini + i]);
            end
            c = ~c;
            fcs = {tx_raw[ini + tx_len + 3], tx_raw[ini + tx_len + 2],
                   tx_raw[ini + tx_len + 1], tx_raw[ini + tx_len]};
            tx_fcs_ok = tx_preambulo_ok && (c == fcs);
            tx_quadros = tx_quadros + 1;
            $display("[phy] quadro transmitido: %0d bytes, FCS %0s", tx_len,
                     tx_fcs_ok ? "ok" : "ERRADO");
        end
    end

endmodule
