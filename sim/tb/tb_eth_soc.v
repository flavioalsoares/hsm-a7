`timescale 1ns/1ps
//
// tb_eth_soc -- o MAC pela CPU: hsm_top inteiro, firmware de teste da
// Ethernet e o modelo do PHY (fase 9, etapa 9.2)
//
// sim-firmware: HSM_TESTE_ETH=1
// sim-timeout: 10800
//
// Roda o FIRMWARE DE TESTE (make HSM_TESTE_ETH=1, ver fw/src/eth_teste.c): o
// boot e o POST de producao, e depois o eco de quadros 0x88B5 pelo driver
// fw/src/eth.c. O tb_eth_xbus cobre os registradores e os casos de borda sem
// CPU; este prova o caminho que a 9.4 vai usar: NEORV32 -> XBUS ->
// decodificador -> MAC -> PHY, e a volta.
//
// O que este testbench prova:
//   1. o firmware le o ID do MAC pelo XBUS
//   2. pela CPU, o decodificador responde erro fora da janela (leitura e
//      escrita) e na busca de instrucao dentro do buffer de recepcao: o
//      firmware conta uma excecao de cada tipo e diz "[eth] dec ok"
//   3. o PHY parte com os tempos do datasheet, e o firmware ve o link em
//      100 Mbit/s
//   4. eco de 60 e de 1514 bytes, enderecos trocados, FCS valido
//   5. ARP e unicast para outro MAC nao voltam
//   6. o POST passou (D5 apagado)
//
// Os tempos do reset do PHY sao os da placa (20 ms + 50 ms).
//
module tb_eth_soc;

    localparam real BIT_NS = 1000000000.0 / 115200.0;
    localparam integer TB_CLK_HZ = 100_000;

    reg  sys_clk = 1'b0;
    reg  rst_n   = 1'b0;
    reg  uart_rx = 1'b1;
    wire uart_tx;
    wire [4:0] led;
    wire [7:0] seg;
    wire [2:0] seg_an;

    always #10 sys_clk = ~sys_clk;
    wire flash_csn, flash_mosi, flash_miso;

    wire       rx_clk, rx_dv, rx_er, tx_clk, tx_en, tx_er, mdc, phy_rst_n;
    wire [3:0] rxd, txd;
    wire       mdio;
    pullup (mdio);

    hsm_top #(
        .CLK_HZ (TB_CLK_HZ)
    ) dut (
        .sys_clk_i  (sys_clk),
        .rst_n_i    (rst_n),
        .uart_rxd_i (uart_rx),
        .uart_txd_o (uart_tx),
        .btn_a_i    (1'b1),
        .btn_b_i    (1'b1),
        .led_o      (led),
        .seg_o      (seg),
        .seg_an_o   (seg_an),
        .flash_csn_o    (flash_csn),
        .flash_mosi_o   (flash_mosi),
        .flash_miso_i   (flash_miso),
        .flash_wp_n_o   (),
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

    spi_flash_model flash (
        .sck  (dut.flash_sck),
        .csn  (flash_csn),
        .mosi (flash_mosi),
        .miso (flash_miso)
    );

    mii_phy_model #(.PHYAD(5'd1)) phy (
        .rst_n (phy_rst_n), .rx_clk (rx_clk), .rxd (rxd), .rx_dv (rx_dv),
        .rx_er (rx_er), .tx_clk (tx_clk), .txd (txd), .tx_en (tx_en),
        .tx_er (tx_er), .mdc (mdc), .mdio (mdio)
    );

    task uart_get(output [7:0] data);
        integer k;
        reg     valid;
        begin
            valid = 1'b0;
            while (!valid) begin
                @(negedge uart_tx);
                #(BIT_NS * 0.5);
                if (uart_tx === 1'b0) valid = 1'b1;
            end
            for (k = 0; k < 8; k = k + 1) begin
                #(BIT_NS);
                data[k] = uart_tx;
            end
            #(BIT_NS);
        end
    endtask

    reg [8*40-1:0] linha;
    task le_linha;
        reg [7:0] c;
        begin
            linha = 0;
            uart_get(c);
            while (c != 8'h0A) begin
                if (c != 8'h0D) linha = {linha[8*39-1:0], c};
                uart_get(c);
            end
        end
    endtask

    integer erros = 0;
    task falha(input [8*80-1:0] msg);
        begin
            $display("[tb_eth_soc] FAIL -- %0s", msg);
            erros = erros + 1;
        end
    endtask

    task espera_linha(input [8*40-1:0] esperado);
        begin
            le_linha();
            $display("[tb_eth_soc] UART: %0s  (%0.1f ms)", linha, $realtime / 1.0e6);
            if (linha != esperado) falha("linha do firmware de teste");
        end
    endtask

    localparam [47:0] MAC_HSM = 48'h02_48_53_4D_00_01;
    localparam [47:0] MAC_PC  = 48'h02_00_00_00_00_AA;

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

    task confere_eco(input integer len);
        integer i, dif;
        begin
            dif = 0;
            if (!phy.tx_fcs_ok) falha("eco com FCS ou preambulo errado");
            if (phy.tx_len != len) begin
                $display("[tb_eth_soc]   eco com %0d bytes, esperado %0d", phy.tx_len, len);
                falha("tamanho do eco");
            end
            for (i = 0; i < 6; i = i + 1) begin
                if (phy.tx_buf[i]     !== MAC_PC[47 - 8*i -: 8])  dif = dif + 1;
                if (phy.tx_buf[6 + i] !== MAC_HSM[47 - 8*i -: 8]) dif = dif + 1;
            end
            for (i = 12; i < len; i = i + 1)
                if (phy.tx_buf[i] !== phy.rx_buf[i]) dif = dif + 1;
            if (dif != 0) begin
                $display("[tb_eth_soc]   %0d byte(s) diferentes no eco", dif);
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

    initial begin
        #400_000_000;                   // 400 ms
        $display("[tb_eth_soc] FAIL -- timeout");
        $finish;
    end

    initial begin
        $display("[tb_eth_soc] inicio");
        #200;
        rst_n = 1'b1;

        // 1-3. o firmware de teste
        espera_linha("[eth] id ok");
        espera_linha("[eth] dec ok");
        espera_linha("[eth] link ok");
        if (phy.erros_reset != 0)   falha("tempos de reset do PHY");
        if (phy.erros_mdc != 0)     falha("tempos do MDC");
        if (phy.escritas_gbcr != 1) falha("o GBCR nao foi escrito uma vez");
        if (phy.gigabit)            falha("link em 1000 Mbit/s");

        // 4. eco de 60 bytes
        monta(MAC_HSM, MAC_PC, 16'h88B5, 60, 3);
        phy.envia_quadro(60, 1'b0);
        espera_tx(1, 2000);
        if (phy.tx_quadros != 1) falha("o quadro de 60 bytes nao voltou");
        else confere_eco(60);

        // 5. ARP (broadcast, passa o filtro, o firmware descarta) e unicast
        //    para outro MAC (o filtro descarta)
        monta(48'hFF_FF_FF_FF_FF_FF, MAC_PC, 16'h0806, 60, 5);
        phy.envia_quadro(60, 1'b0);
        monta(48'h02_00_00_00_00_BB, MAC_PC, 16'h88B5, 60, 6);
        phy.envia_quadro(60, 1'b0);
        #1_000_000;
        if (phy.tx_quadros != 1) falha("voltou quadro que devia ser descartado");

        // 4. eco de 1514 bytes
        monta(MAC_HSM, 48'h02_11_22_33_44_55, 16'h88B5, 1514, 11);
        phy.envia_quadro(1514, 1'b0);
        espera_tx(2, 5000);
        if (phy.tx_quadros != 2) falha("o quadro de 1514 bytes nao voltou");
        else begin
            // destino esperado: a origem deste quadro
            if ({phy.tx_buf[0], phy.tx_buf[1], phy.tx_buf[2], phy.tx_buf[3],
                 phy.tx_buf[4], phy.tx_buf[5]} != 48'h02_11_22_33_44_55)
                falha("destino do eco de 1514 bytes");
            if (!phy.tx_fcs_ok)      falha("eco de 1514 bytes com FCS errado");
            if (phy.tx_len != 1514)  falha("tamanho do eco de 1514 bytes");
        end

        if (dut.u_eth.n_filtro != 1) falha("contador do filtro");
        if (phy.gmii_quadros != 0)   falha("trafego com o link em GMII");

        // 6. POST
        if (led[4] === 1'b0) falha("o POST reprovou (D5 aceso)");

        if (erros == 0) $display("[tb_eth_soc] PASS");
        else            $display("[tb_eth_soc] FAIL -- %0d erro(s)", erros);
        $finish;
    end

endmodule
