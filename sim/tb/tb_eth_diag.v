`timescale 1ns/1ps
//
// tb_eth_diag -- verifica o bitstream de diagnostico da Ethernet (fase 9,
// etapa 9.1) contra o modelo de PHY (sim/models/mii_phy_model.v).
//
// Regra 4: este design e um instrumento de medida. Vai para a placa so
// depois de passar aqui.
//
// O que este testbench prova:
//   1. reset do PHY com >= 10 ms em baixo e nenhum acesso MDIO antes de
//      30 ms (o modelo confere); MDC dentro dos tempos do datasheet
//   2. o GBCR e escrito com o bit 9 em 0 e a negociacao reinicia: o link
//      sobe em 100 Mbit/s, e NAO em 1000 (que seria GMII)
//   3. o DUT le o PHYSR pelo MDIO e ve o link
//   4. quadro com EtherType 0x88B5 volta com destino = origem recebida,
//      origem = MAC do diagnostico, resto igual, FCS valido
//   5. quadro de outro EtherType (ARP) nao volta, e e contado
//   6. quadro com FCS errado nao volta, e e contado
//   7. quadro de 1000 bytes volta inteiro
//   8. a linha de estado na UART traz os contadores certos
//
// Os tempos do reset do PHY sao os da placa (20 ms + 50 ms): o modelo cobra
// os minimos do datasheet, e encolhe-los aqui tiraria a prova. So a leitura
// periodica, a mensagem e o baud sao encurtados.
//
// sim-timeout: 7200
//
module tb_eth_diag;

    localparam integer BAUD_DIV = 16;
    localparam real    BIT_NS   = BAUD_DIV * 10.0;

    reg  sys_clk = 1'b0;
    reg  rst_n   = 1'b1;
    always #10 sys_clk = ~sys_clk;

    wire       uart_txd;
    wire [4:0] led;
    wire       rx_clk, rx_dv, rx_er, tx_clk, tx_en, tx_er, mdc, phy_rst_n;
    wire [3:0] rxd, txd;
    wire       mdio;
    pullup (mdio);

    eth_diag_top #(
        .POLL_CYC (100_000),        // 1 ms
        .MSG_DIV  (400_000),        // 4 ms
        .BAUD_DIV (BAUD_DIV)
    ) dut (
        .sys_clk_i    (sys_clk),
        .rst_n_i      (rst_n),
        .uart_rxd_i   (1'b1),
        .uart_txd_o   (uart_txd),
        .btn_a_i      (1'b1),
        .btn_b_i      (1'b1),
        .led_o        (led),
        .seg_o        (),
        .seg_an_o     (),
        .flash_csn_o  (),
        .flash_mosi_o (),
        .flash_miso_i (1'b1),
        .flash_wp_n_o (),
        .flash_hold_n_o (),
        .eth_rx_clk_i (rx_clk),
        .eth_rxd_i    (rxd),
        .eth_rx_dv_i  (rx_dv),
        .eth_rx_er_i  (rx_er),
        .eth_tx_clk_i (tx_clk),
        .eth_txd_o    (txd),
        .eth_tx_en_o  (tx_en),
        .eth_tx_er_o  (tx_er),
        .eth_mdc_o    (mdc),
        .eth_mdio_io  (mdio),
        .eth_rst_n_o  (phy_rst_n)
    );

    mii_phy_model #(.PHYAD(5'd1)) phy (
        .rst_n  (phy_rst_n),
        .rx_clk (rx_clk),
        .rxd    (rxd),
        .rx_dv  (rx_dv),
        .rx_er  (rx_er),
        .tx_clk (tx_clk),
        .txd    (txd),
        .tx_en  (tx_en),
        .tx_er  (tx_er),
        .mdc    (mdc),
        .mdio   (mdio)
    );

    integer erros;
    initial erros = 0;

    task falha(input [8*80-1:0] msg);
        begin
            $display("[tb_eth_diag] FAIL -- %0s", msg);
            erros = erros + 1;
        end
    endtask

    localparam [47:0] MAC_DIAG = 48'h02_48_53_4D_00_01;
    localparam [47:0] MAC_PC   = 48'h02_00_00_00_00_AA;

    // monta um quadro em phy.rx_buf: destino, origem, EtherType, carga
    task monta(input [47:0] dst, input [47:0] src, input [15:0] et,
               input integer len, input integer semente);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) begin
                phy.rx_buf[i]     = dst[47 - 8*i -: 8];
                phy.rx_buf[6 + i] = src[47 - 8*i -: 8];
            end
            phy.rx_buf[12] = et[15:8];
            phy.rx_buf[13] = et[7:0];
            for (i = 14; i < len; i = i + 1)
                phy.rx_buf[i] = (i * 7 + semente) & 8'hFF;
        end
    endtask

    // confere o ultimo quadro transmitido como eco do quadro em rx_buf
    task confere_eco(input integer len, input [47:0] src);
        integer i, dif;
        begin
            dif = 0;
            if (!phy.tx_fcs_ok) falha("eco com FCS ou preambulo errado");
            if (phy.tx_len != len) begin
                $display("[tb_eth_diag]   eco com %0d bytes, esperado %0d", phy.tx_len, len);
                falha("tamanho do eco");
            end
            for (i = 0; i < 6; i = i + 1) begin
                if (phy.tx_buf[i]     !== src[47 - 8*i -: 8])      dif = dif + 1;
                if (phy.tx_buf[6 + i] !== MAC_DIAG[47 - 8*i -: 8]) dif = dif + 1;
            end
            for (i = 12; i < len; i = i + 1)
                if (phy.tx_buf[i] !== phy.rx_buf[i]) dif = dif + 1;
            if (dif != 0) begin
                $display("[tb_eth_diag]   %0d byte(s) diferentes no eco", dif);
                falha("conteudo do eco");
            end
        end
    endtask

    task espera_tx(input integer n, input integer limite_us);
        integer t;
        begin
            t = 0;
            while (phy.tx_quadros < n && t < limite_us) begin #1000; t = t + 1; end
        end
    endtask

    // ---------------- receptor UART do testbench ----------------
    reg [7:0] linha [0:63];
    integer   nlinha;

    task le_byte(output [7:0] b);
        integer k;
        begin
            @(negedge uart_txd);
            #(BIT_NS * 1.5);
            for (k = 0; k < 8; k = k + 1) begin
                b[k] = uart_txd;
                #(BIT_NS);
            end
        end
    endtask

    task le_linha;
        reg [7:0] b;
        begin
            // sincroniza: descarta ate o fim de uma linha
            b = 8'h00;
            while (b != 8'h0A) le_byte(b);
            nlinha = 0;
            b = 8'h00;
            while (b != 8'h0A && nlinha < 64) begin
                le_byte(b);
                linha[nlinha] = b;
                nlinha = nlinha + 1;
            end
        end
    endtask

    function [8*4-1:0] campo(input integer ini);
        campo = {linha[ini], linha[ini+1], linha[ini+2], linha[ini+3]};
    endfunction

    // ---------------- sequencia ----------------
    integer t, i;

    initial begin
        $display("[tb_eth_diag] inicio");

        // 1-2. reset, MDIO e negociacao
        t = 0;
        while (!phy.link && t < 100) begin #1_000_000; t = t + 1; end
        if (!phy.link) falha("o link nao subiu em 100 ms");
        $display("[tb_eth_diag] link no modelo em %0.1f ms", $realtime / 1.0e6);
        if (phy.erros_reset != 0) falha("tempos de reset do PHY");
        if (phy.erros_mdc != 0)   falha("tempos do MDC");
        if (phy.escritas_gbcr != 1) falha("o GBCR nao foi escrito uma vez");
        if (phy.r_gbcr[9] !== 1'b0) falha("o GBCR ainda anuncia 1000BASE-T");
        if (phy.reinicios_an != 1)  falha("a negociacao nao reiniciou");
        if (phy.gigabit)            falha("link em 1000 Mbit/s");

        // 3. o DUT le o link pelo MDIO
        t = 0;
        while (!dut.link && t < 50) begin #100_000; t = t + 1; end
        if (!dut.link) falha("o DUT nao leu o link pelo PHYSR");
        if (dut.physr[15:14] !== 2'b01) falha("o DUT nao le 100 Mbit/s no PHYSR");
        if (led[3] !== 1'b0) falha("D4 (100 Mbit/s) apagado");

        // 4. eco de um quadro minimo
        monta(MAC_DIAG, MAC_PC, 16'h88B5, 60, 3);
        phy.envia_quadro(60, 1'b0);
        espera_tx(1, 500);
        if (phy.tx_quadros != 1) falha("o quadro 0x88B5 nao voltou");
        else confere_eco(60, MAC_PC);

        // 5. ARP: nao volta
        monta(48'hFF_FF_FF_FF_FF_FF, MAC_PC, 16'h0806, 60, 5);
        phy.envia_quadro(60, 1'b0);
        #300_000;
        if (phy.tx_quadros != 1) falha("um quadro ARP voltou");
        if (dut.n_ign != 1)      falha("quadro ignorado nao contado");

        // 6. FCS errado: nao volta
        monta(MAC_DIAG, MAC_PC, 16'h88B5, 60, 9);
        phy.envia_quadro(60, 1'b1);
        #300_000;
        if (phy.tx_quadros != 1) falha("um quadro com FCS errado voltou");
        if (dut.n_fcs != 1)      falha("FCS errado nao contado");
        if (led[4] !== 1'b0)     falha("D5 (erro) apagado depois de FCS errado");

        // 7. quadro grande
        monta(MAC_DIAG, 48'h02_11_22_33_44_55, 16'h88B5, 1000, 11);
        phy.envia_quadro(1000, 1'b0);
        espera_tx(2, 1000);
        if (phy.tx_quadros != 2) falha("o quadro de 1000 bytes nao voltou");
        else confere_eco(1000, 48'h02_11_22_33_44_55);

        if (dut.n_rx != 3)  falha("contador de quadros bons");
        if (dut.n_eco != 2) falha("contador de ecos");
        if (phy.gmii_quadros != 0) falha("trafego com o link em GMII");

        // 8. linha de estado
        le_linha;
        $write("[tb_eth_diag] UART: ");
        for (i = 0; i < nlinha - 2; i = i + 1) $write("%c", linha[i]);
        $write("\n");
        if (nlinha != 54)                              falha("linha da UART com tamanho errado");
        if ({linha[0],linha[1],linha[2],linha[3],linha[4],linha[5],linha[6],linha[7]}
            != "ETH-DIAG")                             falha("prefixo da linha");
        if (linha[15] != "1")                          falha("link na linha");
        if (campo(18) != "0003")                       falha("R na linha");
        if (campo(24) != "0002")                       falha("E na linha");
        if (campo(30) != "0001")                       falha("F na linha");
        if (campo(36) != "0001")                       falha("X na linha");

        if (erros == 0) $display("[tb_eth_diag] PASS");
        else            $display("[tb_eth_diag] FAIL -- %0d erro(s)", erros);
        $finish;
    end

endmodule
