`timescale 1ns/1ps
//
// tb_eth_xbus -- o MAC visto pelo barramento, sem CPU (fase 9, etapa 9.2).
//
// Um mestre de barramento do testbench faz o papel do NEORV32, com o mesmo
// protocolo do neorv32_xbus.vhd (stb de um ciclo, cyc ate ack ou err).
// Atras dele: o decodificador (rtl/soc/xbus_dec.v), o MAC com os
// registradores (rtl/eth/eth_mac_regs.v) e o modelo do PHY
// (sim/models/mii_phy_model.v). O tb_eth_soc prova o mesmo caminho com a
// CPU e o firmware; este cobre os casos de borda, que la custariam caro.
//
// O que este testbench prova:
//   1. o ID responde; fora da janela de 8 KB, o decodificador responde erro
//   2. busca de instrucao responde erro, inclusive DENTRO da janela, e o
//      MAC nem ve o pedido
//   3. a partida do PHY: tempos do datasheet (o modelo cobra), GBCR em 0,
//      link em 100 Mbit/s, e o ESTADO mostra isso
//   4. recepcao: quadro para o MAC programado chega inteiro ao buffer, com
//      o tamanho certo; RX_LIBERA devolve o buffer
//   5. filtro: outro unicast e multicast param no MAC; broadcast passa
//   6. FCS errado nao chega a CPU, e e contado
//   7. com o buffer ocupado, o quadro seguinte espera na FIFO e chega depois
//      da liberacao
//   8. transmissao: o que a CPU escreveu sai igual, com FCS certo; escrita
//      de byte no buffer de transmissao respeita a mascara; quadro curto sai
//      preenchido ate 60 bytes
//   9. TX_TAM fora da faixa, ou com transmissao em curso, e ignorado e
//      contado
//  10. quadro de 1514 bytes nos dois sentidos
//
// Os tempos do reset do PHY sao os da placa (20 ms + 50 ms), como no
// tb_eth_diag: o modelo cobra os minimos do datasheet.
//
// sim-timeout: 7200
//
module tb_eth_xbus;

    reg clk = 1'b0;
    always #5 clk = ~clk;                       // 100 MHz
    reg rst_n = 1'b0;

    // ---------------- mestre de barramento ----------------
    reg  [31:0] m_adr = 32'd0, m_dat = 32'd0;
    reg  [2:0]  m_tag = 3'd0;
    reg         m_we = 1'b0, m_stb = 1'b0, m_cyc = 1'b0;
    reg  [3:0]  m_sel = 4'd0;
    wire [31:0] s_dat;
    wire        s_ack, s_err;

    wire        eth_stb, eth_we, eth_ack;
    wire [12:0] eth_adr;
    wire [3:0]  eth_sel;
    wire [31:0] eth_dat_w, eth_dat_r;

    xbus_dec #(.BASE (32'hF000_0000)) dec (
        .clk_i (clk), .rst_n_i (rst_n),
        .adr_i (m_adr), .dat_i (m_dat), .tag_i (m_tag), .we_i (m_we),
        .sel_i (m_sel), .stb_i (m_stb), .cyc_i (m_cyc),
        .dat_o (s_dat), .ack_o (s_ack), .err_o (s_err),
        .eth_stb_o (eth_stb), .eth_we_o (eth_we), .eth_adr_o (eth_adr),
        .eth_sel_o (eth_sel), .eth_dat_o (eth_dat_w),
        .eth_ack_i (eth_ack), .eth_dat_i (eth_dat_r)
    );

    wire       rx_clk, rx_dv, rx_er, tx_clk, tx_en, tx_er, mdc, phy_rst_n;
    wire [3:0] rxd, txd;
    wire       mdio;
    pullup (mdio);

    eth_mac_regs #(.POLL_CYC (100_000)) dut (
        .clk_i (clk), .rst_n_i (rst_n),
        .stb_i (eth_stb), .we_i (eth_we), .adr_i (eth_adr), .sel_i (eth_sel),
        .dat_i (eth_dat_w), .ack_o (eth_ack), .dat_o (eth_dat_r),
        .eth_rx_clk_i (rx_clk), .eth_rxd_i (rxd), .eth_rx_dv_i (rx_dv),
        .eth_rx_er_i (rx_er), .eth_tx_clk_i (tx_clk), .eth_txd_o (txd),
        .eth_tx_en_o (tx_en), .eth_tx_er_o (tx_er), .eth_mdc_o (mdc),
        .eth_mdio_io (mdio), .eth_rst_n_o (phy_rst_n)
    );

    mii_phy_model #(.PHYAD(5'd1)) phy (
        .rst_n (phy_rst_n), .rx_clk (rx_clk), .rxd (rxd), .rx_dv (rx_dv),
        .rx_er (rx_er), .tx_clk (tx_clk), .txd (txd), .tx_en (tx_en),
        .tx_er (tx_er), .mdc (mdc), .mdio (mdio)
    );

    integer erros = 0;
    task falha(input [8*80-1:0] msg);
        begin
            $display("[tb_eth_xbus] FAIL -- %0s", msg);
            erros = erros + 1;
        end
    endtask

    // Um acesso. Devolve o dado e se veio erro. Conta ciclos ate a resposta.
    reg [31:0] r_dat;
    reg        r_err;
    integer    eth_stbs = 0;
    always @(posedge clk) if (eth_stb) eth_stbs = eth_stbs + 1;

    task acesso(input [31:0] a, input we, input [31:0] d, input [3:0] sel,
                input [2:0] tag);
        integer n;
        begin
            @(posedge clk); #1;
            m_adr = a; m_dat = d; m_we = we; m_sel = sel; m_tag = tag;
            m_stb = 1'b1; m_cyc = 1'b1;
            @(posedge clk); #1;
            m_stb = 1'b0;
            n = 0;
            while (!s_ack && !s_err && n < 100) begin @(posedge clk); #1; n = n + 1; end
            if (n >= 100) falha("barramento sem resposta");
            r_dat = s_dat;
            r_err = s_err;
            if (s_ack && s_err) falha("ack e err juntos");
            m_cyc = 1'b0; m_we = 1'b0; m_tag = 3'd0;
        end
    endtask

    task le(input [31:0] a, output [31:0] d);
        begin acesso(a, 1'b0, 32'd0, 4'hF, 3'd0); d = r_dat;
              if (r_err) falha("erro numa leitura dentro da janela"); end
    endtask
    task escreve(input [31:0] a, input [31:0] d);
        begin acesso(a, 1'b1, d, 4'hF, 3'd0);
              if (r_err) falha("erro numa escrita dentro da janela"); end
    endtask

    localparam [31:0] B        = 32'hF000_0000;
    localparam [31:0] ID       = B + 32'h00, ESTADO = B + 32'h04, RX_TAM = B + 32'h08;
    localparam [31:0] RX_LIB   = B + 32'h0C, TX_TAM = B + 32'h10;
    localparam [31:0] MAC_ALTO = B + 32'h14, MAC_BAIXO = B + 32'h18, PHYR = B + 32'h1C;
    localparam [31:0] CNT_RX   = B + 32'h20, CNT_ERR = B + 32'h24, CNT_TX = B + 32'h28;
    localparam [31:0] RXBUF    = B + 32'h800, TXBUF = B + 32'h1000;

    localparam [47:0] MEU  = 48'h02_48_53_4D_00_02;
    localparam [47:0] PC   = 48'h02_00_00_00_00_AA;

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
                phy.rx_buf[i] = (i * 13 + semente) & 8'hFF;
        end
    endtask

    // espera um quadro no buffer de recepcao; devolve 1 se chegou
    task espera_rx(input integer limite_us, output ok);
        integer t;
        reg [31:0] e;
        begin
            ok = 0; t = 0;
            while (!ok && t < limite_us) begin
                le(ESTADO, e);
                if (e[2]) ok = 1; else begin #1000; t = t + 1; end
            end
        end
    endtask

    // le o buffer de recepcao e compara com phy.rx_buf
    task confere_rx(input integer len);
        integer i, dif;
        reg [31:0] w;
        begin
            le(RX_TAM, w);
            if (w != len) begin
                $display("[tb_eth_xbus]   RX_TAM = %0d, esperado %0d", w, len);
                falha("tamanho na recepcao");
            end
            dif = 0;
            for (i = 0; i < len; i = i + 4) begin
                le(RXBUF + i, w);
                if (w[7:0] !== phy.rx_buf[i]) dif = dif + 1;
                if (i + 1 < len && w[15:8]  !== phy.rx_buf[i + 1]) dif = dif + 1;
                if (i + 2 < len && w[23:16] !== phy.rx_buf[i + 2]) dif = dif + 1;
                if (i + 3 < len && w[31:24] !== phy.rx_buf[i + 3]) dif = dif + 1;
            end
            if (dif != 0) begin
                $display("[tb_eth_xbus]   %0d byte(s) diferentes na recepcao", dif);
                falha("conteudo na recepcao");
            end
        end
    endtask

    // escreve n bytes no buffer de transmissao, em palavras
    reg [7:0] tx_ref [0:2047];
    task carrega_tx(input integer len, input integer semente);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) begin
                tx_ref[i]     = PC[47 - 8*i -: 8];
                tx_ref[6 + i] = MEU[47 - 8*i -: 8];
            end
            tx_ref[12] = 8'h88; tx_ref[13] = 8'hB5;
            for (i = 14; i < len; i = i + 1) tx_ref[i] = (i * 29 + semente) & 8'hFF;
            for (i = 0; i < len; i = i + 4)
                escreve(TXBUF + i, {tx_ref[i+3], tx_ref[i+2], tx_ref[i+1], tx_ref[i]});
        end
    endtask

    task espera_tx(input integer n, input integer limite_us);
        integer t;
        begin
            t = 0;
            while (phy.tx_quadros < n && t < limite_us) begin #1000; t = t + 1; end
        end
    endtask

    task confere_tx(input integer len, input integer len_fio);
        integer i, dif;
        begin
            if (!phy.tx_fcs_ok) falha("transmissao com FCS ou preambulo errado");
            if (phy.tx_len != len_fio) begin
                $display("[tb_eth_xbus]   %0d bytes no fio, esperado %0d", phy.tx_len, len_fio);
                falha("tamanho na transmissao");
            end
            dif = 0;
            for (i = 0; i < len; i = i + 1)
                if (phy.tx_buf[i] !== tx_ref[i]) dif = dif + 1;
            for (i = len; i < len_fio; i = i + 1)
                if (phy.tx_buf[i] !== 8'h00) dif = dif + 1;
            if (dif != 0) begin
                $display("[tb_eth_xbus]   %0d byte(s) diferentes na transmissao", dif);
                falha("conteudo na transmissao");
            end
        end
    endtask

    reg [31:0] w;
    reg        ok;
    integer    t, n0;

    initial begin
        $display("[tb_eth_xbus] inicio");
        repeat (20) @(posedge clk);
        rst_n = 1'b1;

        // 1. ID e decodificacao
        le(ID, w);
        if (w != 32'h4554_4830) falha("ID");
        acesso(B + 32'h2000, 1'b0, 0, 4'hF, 3'd0);
        if (!r_err) falha("fora da janela (logo acima) sem erro");
        acesso(32'hEFFF_FFFC, 1'b0, 0, 4'hF, 3'd0);
        if (!r_err) falha("fora da janela (logo abaixo) sem erro");
        acesso(32'h4000_0000, 1'b1, 32'hDEAD_BEEF, 4'hF, 3'd0);
        if (!r_err) falha("escrita fora da janela sem erro");

        // 2. busca de instrucao, dentro e fora da janela
        n0 = eth_stbs;
        acesso(RXBUF, 1'b0, 0, 4'hF, 3'b100);
        if (!r_err) falha("busca de instrucao no buffer de recepcao sem erro");
        acesso(ID, 1'b0, 0, 4'hF, 3'b101);
        if (!r_err) falha("busca de instrucao privilegiada na janela sem erro");
        if (eth_stbs != n0) falha("o MAC viu um pedido de busca de instrucao");

        // 3. partida do PHY
        t = 0;
        while (!phy.link && t < 100) begin #1_000_000; t = t + 1; end
        if (!phy.link) falha("o link nao subiu em 100 ms");
        $display("[tb_eth_xbus] link no modelo em %0.1f ms", $realtime / 1.0e6);
        if (phy.erros_reset != 0)   falha("tempos de reset do PHY");
        if (phy.erros_mdc != 0)     falha("tempos do MDC");
        if (phy.escritas_gbcr != 1) falha("o GBCR nao foi escrito uma vez");
        if (phy.gigabit)            falha("link em 1000 Mbit/s");
        t = 0; w = 0;
        while (w[1:0] != 2'b11 && t < 50) begin le(ESTADO, w); #100_000; t = t + 1; end
        if (w[4:0] != 5'b10011) begin
            $display("[tb_eth_xbus]   ESTADO = %08h", w);
            falha("ESTADO sem link a 100 Mbit/s e PHY configurado");
        end
        le(PHYR, w);
        if (w[31:30] != 2'b01) falha("PHYSR nao diz 100 Mbit/s");

        // endereco MAC
        escreve(MAC_ALTO, {16'd0, MEU[47:32]});
        escreve(MAC_BAIXO, MEU[31:0]);
        le(MAC_ALTO, w);  if (w != {16'd0, MEU[47:32]}) falha("MAC_ALTO");
        le(MAC_BAIXO, w); if (w != MEU[31:0])           falha("MAC_BAIXO");

        // 4. recepcao: unicast para o MAC programado
        monta(MEU, PC, 16'h88B5, 60, 1);
        phy.envia_quadro(60, 1'b0);
        espera_rx(200, ok);
        if (!ok) falha("quadro unicast nao chegou ao buffer");
        else begin
            confere_rx(60);
            escreve(RX_LIB, 32'd1);
            le(ESTADO, w);
            if (w[2]) falha("RX_LIBERA nao devolveu o buffer");
        end

        // 5. filtro: outro unicast, multicast; broadcast passa
        monta(48'h02_00_00_00_00_BB, PC, 16'h88B5, 60, 2);
        phy.envia_quadro(60, 1'b0);
        monta(48'h01_00_5E_00_00_01, PC, 16'h0800, 64, 3);
        phy.envia_quadro(64, 1'b0);
        #200_000;
        le(ESTADO, w);
        if (w[2]) falha("quadro que o filtro devia parar chegou ao buffer");
        monta(48'hFF_FF_FF_FF_FF_FF, PC, 16'h0806, 60, 4);
        phy.envia_quadro(60, 1'b0);
        espera_rx(200, ok);
        if (!ok) falha("broadcast nao chegou ao buffer");
        else begin confere_rx(60); escreve(RX_LIB, 32'd1); end

        // 6. FCS errado
        monta(MEU, PC, 16'h88B5, 60, 5);
        phy.envia_quadro(60, 1'b1);
        #200_000;
        le(ESTADO, w);
        if (w[2]) falha("quadro com FCS errado chegou ao buffer");

        le(CNT_RX, w);
        if (w != {16'd2, 16'd2}) begin
            $display("[tb_eth_xbus]   CNT_RX = %08h", w);
            falha("contadores de recepcao");
        end
        le(CNT_ERR, w);
        if (w[31:16] != 16'd1) falha("FCS errado nao contado");
        if (w[15:0]  != 16'd0) falha("quadro perdido sem motivo");

        // 7. buffer ocupado: o segundo quadro espera na FIFO
        monta(MEU, PC, 16'h88B5, 100, 6);
        phy.envia_quadro(100, 1'b0);
        espera_rx(200, ok);
        if (!ok) falha("primeiro quadro da fila nao chegou");
        else confere_rx(100);
        monta(MEU, PC, 16'h88B5, 200, 7);
        phy.envia_quadro(200, 1'b0);
        #100_000;
        le(RX_TAM, w);
        if (w != 100) falha("o segundo quadro passou por cima do primeiro");
        escreve(RX_LIB, 32'd1);
        espera_rx(200, ok);
        if (!ok) falha("o segundo quadro nao saiu da FIFO");
        else begin confere_rx(200); escreve(RX_LIB, 32'd1); end

        // 8. transmissao
        carrega_tx(100, 1);
        // escrita de byte: troca o byte 21, e so ele
        acesso(TXBUF + 20, 1'b1, 32'hEEDD_77CC, 4'b0010, 3'd0);
        tx_ref[21] = 8'h77;
        escreve(TX_TAM, 32'd100);
        espera_tx(1, 500);
        if (phy.tx_quadros != 1) falha("o quadro nao saiu");
        else confere_tx(100, 100);
        le(CNT_TX, w);
        if (w != {16'd0, 16'd1}) falha("contador de transmissao");

        // curto: o MAC preenche ate 60
        carrega_tx(20, 2);
        escreve(TX_TAM, 32'd20);
        espera_tx(2, 500);
        if (phy.tx_quadros != 2) falha("o quadro curto nao saiu");
        else confere_tx(20, 60);

        // 9. TX_TAM recusado: pequeno, grande, e com transmissao em curso
        escreve(TX_TAM, 32'd13);
        escreve(TX_TAM, 32'd1515);
        escreve(TX_TAM, 32'h0001_0040);
        carrega_tx(1000, 3);
        escreve(TX_TAM, 32'd1000);
        le(ESTADO, w);
        if (!w[3]) falha("ESTADO sem transmissao em curso");
        escreve(TX_TAM, 32'd60);            // em curso: recusado
        espera_tx(3, 1000);
        if (phy.tx_quadros != 3) falha("o quadro de 1000 bytes nao saiu");
        else confere_tx(1000, 1000);
        #100_000;
        if (phy.tx_quadros != 3) falha("saiu quadro de um TX_TAM recusado");
        le(CNT_TX, w);
        if (w != {16'd4, 16'd3}) begin
            $display("[tb_eth_xbus]   CNT_TX = %08h", w);
            falha("TX_TAM recusados nao contados");
        end

        // 10. tamanho maximo, nos dois sentidos
        carrega_tx(1514, 4);
        escreve(TX_TAM, 32'd1514);
        espera_tx(4, 1000);
        if (phy.tx_quadros != 4) falha("o quadro de 1514 bytes nao saiu");
        else confere_tx(1514, 1514);
        monta(MEU, PC, 16'h88B5, 1514, 8);
        phy.envia_quadro(1514, 1'b0);
        espera_rx(500, ok);
        if (!ok) falha("o quadro de 1514 bytes nao chegou");
        else begin confere_rx(1514); escreve(RX_LIB, 32'd1); end

        le(CNT_ERR, w);
        if (w[15:0] != 16'd0) falha("quadro perdido sem motivo");
        if (phy.gmii_quadros != 0) falha("trafego com o link em GMII");

        if (erros == 0) $display("[tb_eth_xbus] PASS");
        else            $display("[tb_eth_xbus] FAIL -- %0d erro(s)", erros);
        $finish;
    end

endmodule
