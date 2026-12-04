`timescale 1ns/1ps
//
// tb_eth_tcp -- a pilha TCP/IP no NEORV32: hsm_top inteiro, firmware de teste
// da Ethernet e o modelo do PHY (fase 9, etapa 9.3)
//
// sim-firmware: HSM_TESTE_ETH=1
// sim-timeout: 18000
//
// Roda o FIRMWARE DE TESTE (make HSM_TESTE_ETH=1): o boot e o POST de
// producao, e depois a pilha uIP (fw/src/rede.c, com os patches de
// patches/uip/) no IP de fabrica 10.10.10.10, com o servico de eco na porta
// 1500 (fw/src/rede_eco.c). O testbench faz o papel do PC: monta quadros
// ARP, ICMP e TCP com as somas certas, e confere cada resposta.
//
// host/test_pilha.py prova a mesma pilha no PC, com os casos de borda e os
// ataques; scripts/pilha_tap.py, contra o TCP do Linux. Este prova que o
// mesmo codigo roda no processador, pelo MAC: o caminho que a porta host da
// etapa 9.4 vai usar.
//
// O que este testbench prova:
//   1. o firmware liga a pilha                          "[eth] rede ok"
//   2. ARP: responde a pergunta pelo IP daqui
//   3. ICMP: eco de 56 bytes, somas IP e ICMP certas
//   4. TCP: SYN -> SYN-ACK com MSS 1460, ACK
//   5. eco de 100 e de 1460 bytes pela conexao, somas TCP certas
//   6. SYN para a porta 23 recebe RST
//   7. FIN -> FIN; a porta aceita outra conexao
//   8. o eco 0x88B5 da etapa 9.1 continua
//   9. o POST passou (D5 apagado)
//  10. D5, pelo console: NET_READ mostra a de fabrica; NET_SET recusa dez
//      configuracoes impossiveis; grava 10.10.10.20/24, gateway 10.10.10.1,
//      porta 1600, que so vale no proximo boot; o ZEROIZE nao a apaga; depois
//      de religar, a pilha responde no IP e na porta novos, e nao nos velhos;
//      os onze NET_SET estao no log
//
module tb_eth_tcp;

    localparam real BIT_NS = 1000000000.0 / 115200.0;
    localparam integer TB_CLK_HZ = 100_000;

    reg  sys_clk = 1'b0;
    reg  rst_n   = 1'b0;
    reg  uart_rx = 1'b1;
    reg  btn_a   = 1'b1;
    reg  btn_b   = 1'b1;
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
        .btn_a_i    (btn_a),
        .btn_b_i    (btn_b),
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

    // ------------------------------------------------------------------
    // UART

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
            $display("[tb_eth_tcp] FAIL -- %0s  (%0.1f ms)", msg, $realtime / 1.0e6);
            erros = erros + 1;
        end
    endtask

    task espera_linha(input [8*40-1:0] esperado);
        begin
            le_linha();
            $display("[tb_eth_tcp] UART: %0s  (%0.1f ms)", linha, $realtime / 1.0e6);
            if (linha != esperado) falha("linha do firmware de teste");
        end
    endtask

    // ------------------------------------------------------------------
    // Quadros. O que entra e montado em phy.rx_buf; o que sai e copiado de
    // phy.tx_buf para q[] no instante em que o modelo o termina de receber.

    localparam [47:0] MAC_HSM = 48'h02_48_53_4D_00_01;
    localparam [47:0] MAC_PC  = 48'h02_00_00_00_00_AA;
    localparam [31:0] IP_FAB  = {8'd10, 8'd10, 8'd10, 8'd10};
    localparam [31:0] IP_NOVO = {8'd10, 8'd10, 8'd10, 8'd20};
    reg [31:0] IP_HSM = IP_FAB;     // o IP em vigor; muda na parte 10
    reg [15:0] PORTA  = 16'd1500;
    localparam [31:0] IP_PC   = {8'd10, 8'd10, 8'd10, 8'd1};

    reg [7:0] q [0:2047];
    integer   q_len;
    integer   vistos = 0;

    // espera o proximo quadro do HSM; q_len = 0 se nao veio em limite_us
    task espera_quadro(input integer limite_us);
        integer t, i;
        begin
            t = 0;
            q_len = 0;
            while (phy.tx_quadros == vistos && t < limite_us) begin
                #1000; t = t + 1;
            end
            if (phy.tx_quadros != vistos) begin
                vistos = vistos + 1;
                if (phy.tx_quadros != vistos)
                    falha("dois quadros sem tempo de conferir");
                if (!phy.tx_fcs_ok) falha("quadro com FCS errado");
                q_len = phy.tx_len;
                for (i = 0; i < q_len; i = i + 1) q[i] = phy.tx_buf[i];
            end
        end
    endtask

    // nenhum quadro em limite_us
    task espera_nada(input integer limite_us, input [8*60-1:0] msg);
        begin
            espera_quadro(limite_us);
            if (q_len != 0) falha(msg);
        end
    endtask

    function [15:0] q16(input integer i);
        q16 = {q[i], q[i + 1]};
    endfunction
    function [31:0] q32(input integer i);
        q32 = {q[i], q[i + 1], q[i + 2], q[i + 3]};
    endfunction

    task poe16(input integer i, input [15:0] v);
        begin phy.rx_buf[i] = v[15:8]; phy.rx_buf[i + 1] = v[7:0]; end
    endtask
    task poe32(input integer i, input [31:0] v);
        begin poe16(i, v[31:16]); poe16(i + 2, v[15:0]); end
    endtask

    // soma de complemento de um, sobre phy.rx_buf (entra) ou q (sai)
    function [31:0] soma_rx(input integer ini, input integer n, input [31:0] s0);
        integer i;
        reg [31:0] s;
        begin
            s = s0;
            for (i = 0; i < n; i = i + 2)
                s = s + {phy.rx_buf[ini + i], (i + 1 < n) ? phy.rx_buf[ini + i + 1] : 8'h00};
            soma_rx = s;
        end
    endfunction
    function [31:0] soma_q(input integer ini, input integer n, input [31:0] s0);
        integer i;
        reg [31:0] s;
        begin
            s = s0;
            for (i = 0; i < n; i = i + 2)
                s = s + {q[ini + i], (i + 1 < n) ? q[ini + i + 1] : 8'h00};
            soma_q = s;
        end
    endfunction
    function [15:0] dobra(input [31:0] s0);
        reg [31:0] s;
        begin
            s = s0;
            while (s[31:16] != 0) s = s[15:0] + s[31:16];
            dobra = s[15:0];
        end
    endfunction

    task cab_eth(input [47:0] dst, input [15:0] tipo);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) begin
                phy.rx_buf[i]     = dst[47 - 8*i -: 8];
                phy.rx_buf[6 + i] = MAC_PC[47 - 8*i -: 8];
            end
            poe16(12, tipo);
        end
    endtask

    // cabecalho IPv4 sem opcoes em 14..33, com a soma
    task cab_ip(input [7:0] proto, input integer total, input [31:0] dst);
        begin
            phy.rx_buf[14] = 8'h45; phy.rx_buf[15] = 8'h00;
            poe16(16, total);
            poe16(18, 16'h1234);   // id
            poe16(20, 16'h4000);   // DF
            phy.rx_buf[22] = 8'd64; phy.rx_buf[23] = proto;
            poe16(24, 16'h0000);
            poe32(26, IP_PC);
            poe32(30, dst);
            poe16(24, ~dobra(soma_rx(14, 20, 0)));
        end
    endtask

    // envia o que esta em rx_buf, completando ate 60 bytes
    task envia(input integer len);
        integer i;
        begin
            for (i = len; i < 60; i = i + 1) phy.rx_buf[i] = 8'h00;
            phy.envia_quadro(len < 60 ? 60 : len, 1'b0);
        end
    endtask

    // segmento TCP do PC para o HSM; dados de rx_buf[54 + opc ...] ja postos
    task tcp(input [15:0] sport, input [15:0] dport, input [31:0] seq,
             input [31:0] ack, input [7:0] flags, input integer opc,
             input integer ndados);
        integer tcplen;
        begin
            tcplen = 20 + opc + ndados;
            cab_eth(MAC_HSM, 16'h0800);
            cab_ip(8'd6, 20 + tcplen, IP_HSM);
            poe16(34, sport);
            poe16(36, dport);
            poe32(38, seq);
            poe32(42, ack);
            phy.rx_buf[46] = ((20 + opc) / 4) << 4;
            phy.rx_buf[47] = flags;
            poe16(48, 16'd8192);   // janela
            poe16(50, 16'h0000);
            poe16(52, 16'h0000);
            // pseudo-cabecalho: origem, destino, protocolo, comprimento
            poe16(50, ~dobra(soma_rx(34, tcplen,
                  IP_PC[31:16] + IP_PC[15:0] + IP_HSM[31:16] + IP_HSM[15:0] +
                  32'd6 + tcplen)));
            envia(34 + tcplen);
        end
    endtask

    // confere o quadro em q como IPv4 do HSM para o PC, protocolo proto,
    // somas certas; devolve o comprimento do pacote IP
    integer ip_len;
    task confere_ip(input [7:0] proto, input [8*40-1:0] o_que);
        integer i, tl;
        reg ok;
        begin
            ok = 1'b1;
            for (i = 0; i < 6; i = i + 1) begin
                if (q[i]     !== MAC_PC[47 - 8*i -: 8])  ok = 1'b0;
                if (q[6 + i] !== MAC_HSM[47 - 8*i -: 8]) ok = 1'b0;
            end
            if (q16(12) != 16'h0800 || q[14] != 8'h45 || q[23] != proto) ok = 1'b0;
            if (q32(26) != IP_HSM || q32(30) != IP_PC) ok = 1'b0;
            if (dobra(soma_q(14, 20, 0)) != 16'hFFFF) ok = 1'b0;
            ip_len = q16(16);
            if (ip_len < 20 || 14 + ip_len > q_len) ok = 1'b0;
            if (proto == 8'd6) begin
                tl = ip_len - 20;
                if (dobra(soma_q(34, tl, IP_PC[31:16] + IP_PC[15:0] +
                     IP_HSM[31:16] + IP_HSM[15:0] + 32'd6 + tl)) != 16'hFFFF)
                    ok = 1'b0;
            end
            if (proto == 8'd1) begin
                if (dobra(soma_q(34, ip_len - 20, 0)) != 16'hFFFF) ok = 1'b0;
            end
            if (!ok) begin
                $display("[tb_eth_tcp]   %0d bytes: %h %h %h %h ...", q_len,
                         q32(12), q32(16), q32(20), q32(34));
                falha(o_que);
            end
        end
    endtask

    // ------------------------------------------------------------------

    // ------------------------------------------------------------------
    // Console: frames binarios pela UART, como no tb_persist

    localparam [7:0] CMD_AUDIT_READ = 8'h2D;
    localparam [7:0] CMD_ZEROIZE    = 8'h2F;
    localparam [7:0] CMD_NET_SET    = 8'h81;
    localparam [7:0] CMD_NET_READ   = 8'h82;
    localparam [7:0] ST_OK          = 8'h00;
    localparam [7:0] ST_BAD_PARAM   = 8'h11;
    localparam real  BTN_SETTLE_NS  = 1000000.0;

    reg [7:0] req_pl [0:63];
    integer   req_plen;
    reg [7:0] resp [0:299];
    integer   resp_len;
    reg [7:0] st;

    function [31:0] crc32_update(input [31:0] crc, input [7:0] b);
        integer k;
        reg [31:0] c;
        begin
            c = crc ^ {24'd0, b};
            for (k = 0; k < 8; k = k + 1)
                c = c[0] ? ((c >> 1) ^ 32'hEDB88320) : (c >> 1);
            crc32_update = c;
        end
    endfunction

    task uart_put(input [7:0] b);
        integer k;
        begin
            uart_rx = 1'b0;  #(BIT_NS);
            for (k = 0; k < 8; k = k + 1) begin
                uart_rx = b[k];  #(BIT_NS);
            end
            uart_rx = 1'b1;  #(BIT_NS);
        end
    endtask

    task comando(input [7:0] opcode);
        reg [31:0] crc;
        reg [15:0] len;
        reg [7:0]  b;
        integer    k;
        begin
            len = req_plen + 1;
            crc = 32'hFFFFFFFF;
            crc = crc32_update(crc, len[15:8]);
            crc = crc32_update(crc, len[7:0]);
            crc = crc32_update(crc, opcode);
            for (k = 0; k < req_plen; k = k + 1) crc = crc32_update(crc, req_pl[k]);
            crc = ~crc;
            uart_put(len[15:8]); uart_put(len[7:0]); uart_put(opcode);
            for (k = 0; k < req_plen; k = k + 1) uart_put(req_pl[k]);
            uart_put(crc[31:24]); uart_put(crc[23:16]);
            uart_put(crc[15:8]);  uart_put(crc[7:0]);

            uart_get(b); len[15:8] = b;
            uart_get(b); len[7:0]  = b;
            crc = 32'hFFFFFFFF;
            crc = crc32_update(crc, len[15:8]);
            crc = crc32_update(crc, len[7:0]);
            resp_len = len;
            for (k = 0; k < len; k = k + 1) begin
                uart_get(b);
                resp[k] = b;
                crc = crc32_update(crc, b);
            end
            crc = ~crc;
            uart_get(b); if (b != crc[31:24]) falha("CRC da resposta");
            uart_get(b); if (b != crc[23:16]) falha("CRC da resposta");
            uart_get(b); if (b != crc[15:8])  falha("CRC da resposta");
            uart_get(b); if (b != crc[7:0])   falha("CRC da resposta");
            st = resp[0];
        end
    endtask

    // pedido do NET_SET em req_pl
    task net_pedido(input [31:0] ip, input [31:0] m, input [31:0] gw,
                    input [15:0] porta);
        begin
            {req_pl[0], req_pl[1], req_pl[2], req_pl[3]}     = ip;
            {req_pl[4], req_pl[5], req_pl[6], req_pl[7]}     = m;
            {req_pl[8], req_pl[9], req_pl[10], req_pl[11]}   = gw;
            {req_pl[12], req_pl[13]}                         = porta;
            req_plen = 14;
        end
    endtask

    task net_recusa(input [31:0] ip, input [31:0] m, input [31:0] gw,
                    input [15:0] porta, input [8*40-1:0] caso);
        begin
            net_pedido(ip, m, gw, porta);
            comando(CMD_NET_SET);
            if (st !== ST_BAD_PARAM || resp_len != 1) begin
                $display("[tb_eth_tcp]   NET_SET %0s -> 0x%02h", caso, st);
                falha("NET_SET aceitou configuracao impossivel");
            end
        end
    endtask

    // NET_READ; confere fonte, vigor e gravada
    task net_confere(input [7:0] fonte, input [111:0] vigor,
                     input [111:0] gravada);
        integer k;
        reg [111:0] v, g;
        reg [47:0]  mac;
        begin
            req_plen = 0;
            comando(CMD_NET_READ);
            for (k = 0; k < 14; k = k + 1) begin
                v[111 - 8*k -: 8] = resp[2 + k];
                g[111 - 8*k -: 8] = resp[16 + k];
            end
            for (k = 0; k < 6; k = k + 1) mac[47 - 8*k -: 8] = resp[30 + k];
            if (st !== ST_OK || resp_len != 36) falha("NET_READ");
            else begin
                if (resp[1] !== fonte) falha("NET_READ: fonte");
                if (v !== vigor) begin
                    $display("[tb_eth_tcp]   vigor %h, esperado %h", v, vigor);
                    falha("NET_READ: em vigor");
                end
                if (g !== gravada) begin
                    $display("[tb_eth_tcp]   gravada %h, esperado %h", g, gravada);
                    falha("NET_READ: gravada");
                end
                if (mac !== MAC_HSM) falha("NET_READ: MAC");
            end
        end
    endtask

    // ARP: quem tem `alvo`? Devolve em q_len a resposta (0 = nada).
    task arp_pergunta(input [31:0] alvo);
        integer k;
        begin
            cab_eth(48'hFF_FF_FF_FF_FF_FF, 16'h0806);
            poe16(14, 16'h0001); poe16(16, 16'h0800);
            phy.rx_buf[18] = 8'd6; phy.rx_buf[19] = 8'd4;
            poe16(20, 16'h0001);
            for (k = 0; k < 6; k = k + 1) begin
                phy.rx_buf[22 + k] = MAC_PC[47 - 8*k -: 8];
                phy.rx_buf[32 + k] = 8'h00;
            end
            poe32(28, IP_PC);
            poe32(38, alvo);
            envia(42);
            espera_quadro(20000);
        end
    endtask

    localparam [111:0] NET_FAB  = {IP_FAB,  32'hFFFFFF00, 32'h0, 16'd1500};
    localparam [111:0] NET_NOVA = {IP_NOVO, 32'hFFFFFF00,
                                   8'd10, 8'd10, 8'd10, 8'd1, 16'd1600};

    reg [31:0] seq_pc, seq_hsm;
    integer i, n, k;

    // conexao: SYN, SYN-ACK, ACK. Devolve seq_hsm = proximo seq esperado.
    task conecta(input [15:0] sport);
        begin
            seq_pc = 32'd1000;
            phy.rx_buf[54] = 8'd2; phy.rx_buf[55] = 8'd4;   // MSS 1460
            poe16(56, 16'd1460);
            tcp(sport, PORTA, seq_pc, 0, 8'h02, 4, 0);
            espera_quadro(20000);
            if (q_len == 0) falha("sem SYN-ACK");
            else begin
                confere_ip(8'd6, "SYN-ACK");
                if (q[47] != 8'h12)                 falha("flags do SYN-ACK");
                if (q32(42) != seq_pc + 1)          falha("ack do SYN-ACK");
                if (q16(36) != sport || q16(34) != PORTA) falha("portas do SYN-ACK");
                if (q[46] != 8'h60 || q[54] != 8'd2 || q[55] != 8'd4 ||
                    q16(56) != 16'd1460)            falha("MSS do SYN-ACK");
                seq_hsm = q32(38) + 1;
            end
            seq_pc = seq_pc + 1;
            tcp(sport, PORTA, seq_pc, seq_hsm, 8'h10, 0, 0);
            espera_nada(2000, "resposta ao ACK do handshake");
        end
    endtask

    // manda n bytes de dados e confere o eco
    task eco_tcp(input [15:0] sport, input integer n, input integer semente);
        integer j, dif;
        begin
            for (j = 0; j < n; j = j + 1)
                phy.rx_buf[54 + j] = (j * 13 + semente) & 8'hFF;
            tcp(sport, PORTA, seq_pc, seq_hsm, 8'h18, 0, n);
            espera_quadro(20000);
            if (q_len == 0) falha("sem eco TCP");
            else begin
                confere_ip(8'd6, "eco TCP");
                if (q32(38) != seq_hsm)       falha("seq do eco");
                if (q32(42) != seq_pc + n)    falha("ack do eco");
                if (ip_len - 40 != n) begin
                    $display("[tb_eth_tcp]   eco com %0d bytes, esperado %0d", ip_len - 40, n);
                    falha("tamanho do eco TCP");
                end
                dif = 0;
                for (j = 0; j < n; j = j + 1)
                    if (q[54 + j] !== phy.rx_buf[54 + j]) dif = dif + 1;
                if (dif != 0) begin
                    $display("[tb_eth_tcp]   %0d byte(s) diferentes", dif);
                    falha("conteudo do eco TCP");
                end
                seq_hsm = seq_hsm + n;
            end
            seq_pc = seq_pc + n;
            tcp(sport, PORTA, seq_pc, seq_hsm, 8'h10, 0, 0);
            espera_nada(2000, "resposta ao ACK do eco");
        end
    endtask

    initial begin
        #1_200_000_000;                 // 1,2 s
        $display("[tb_eth_tcp] FAIL -- timeout");
        $finish;
    end

    initial begin
        $display("[tb_eth_tcp] inicio");
        #200;
        rst_n = 1'b1;

        // 1. o firmware de teste
        espera_linha("[eth] id ok");
        espera_linha("[eth] dec ok");
        espera_linha("[eth] link ok");
        espera_linha("[eth] rede ok");

        // 2. ARP: quem tem 10.10.10.10?
        cab_eth(48'hFF_FF_FF_FF_FF_FF, 16'h0806);
        poe16(14, 16'h0001); poe16(16, 16'h0800);
        phy.rx_buf[18] = 8'd6; phy.rx_buf[19] = 8'd4;
        poe16(20, 16'h0001);
        for (i = 0; i < 6; i = i + 1) begin
            phy.rx_buf[22 + i] = MAC_PC[47 - 8*i -: 8];
            phy.rx_buf[32 + i] = 8'h00;
        end
        poe32(28, IP_PC);
        poe32(38, IP_HSM);
        envia(42);
        espera_quadro(20000);
        if (q_len == 0) falha("sem resposta ARP");
        else begin
            if (q16(12) != 16'h0806 || q16(20) != 16'h0002) falha("resposta ARP: tipo");
            for (i = 0; i < 6; i = i + 1) begin
                if (q[22 + i] !== MAC_HSM[47 - 8*i -: 8]) falha("resposta ARP: MAC");
                if (q[i]      !== MAC_PC[47 - 8*i -: 8])  falha("resposta ARP: destino");
            end
            if (q32(28) != IP_HSM || q32(38) != IP_PC) falha("resposta ARP: IPs");
        end
        $display("[tb_eth_tcp] ARP ok  (%0.1f ms)", $realtime / 1.0e6);

        // ARP por outro IP: nada
        poe32(38, {8'd10, 8'd10, 8'd10, 8'd2});
        envia(42);
        espera_nada(2000, "respondeu ARP de outro IP");

        // 3. ICMP eco, 56 bytes de dados
        cab_eth(MAC_HSM, 16'h0800);
        cab_ip(8'd1, 20 + 8 + 56, IP_HSM);
        phy.rx_buf[34] = 8'd8; phy.rx_buf[35] = 8'd0;
        poe16(36, 16'h0000);
        poe16(38, 16'hBEEF); poe16(40, 16'd1);
        for (i = 0; i < 56; i = i + 1) phy.rx_buf[42 + i] = i;
        poe16(36, ~dobra(soma_rx(34, 64, 0)));
        envia(98);
        espera_quadro(20000);
        if (q_len == 0) falha("sem eco ICMP");
        else begin
            confere_ip(8'd1, "eco ICMP");
            if (q[34] != 8'd0 || q16(38) != 16'hBEEF || q16(40) != 16'd1 || ip_len != 84)
                falha("cabecalho do eco ICMP");
            for (i = 0; i < 56; i = i + 1)
                if (q[42 + i] !== i[7:0]) falha("dados do eco ICMP");
        end
        $display("[tb_eth_tcp] ICMP ok  (%0.1f ms)", $realtime / 1.0e6);

        // 4-5. TCP
        conecta(16'd40000);
        $display("[tb_eth_tcp] conexao aberta  (%0.1f ms)", $realtime / 1.0e6);
        eco_tcp(16'd40000, 100, 3);
        eco_tcp(16'd40000, 1460, 7);
        $display("[tb_eth_tcp] eco TCP ok  (%0.1f ms)", $realtime / 1.0e6);

        // 6. outra porta: RST
        tcp(16'd40001, 16'd23, 32'd77, 0, 8'h02, 0, 0);
        espera_quadro(20000);
        if (q_len == 0) falha("sem RST para a porta 23");
        else begin
            confere_ip(8'd6, "RST");
            if (q[47] != 8'h14 || q32(42) != 32'd78) falha("RST errado");
        end

        // 7. FIN do PC: o HSM responde FIN-ACK
        tcp(16'd40000, PORTA, seq_pc, seq_hsm, 8'h11, 0, 0);
        espera_quadro(20000);
        if (q_len == 0) falha("sem resposta ao FIN");
        else begin
            confere_ip(8'd6, "FIN");
            if ((q[47] & 8'h01) == 0 || q32(42) != seq_pc + 1) falha("FIN do HSM");
            seq_hsm = q32(38) + 1;
        end
        seq_pc = seq_pc + 1;
        tcp(16'd40000, PORTA, seq_pc, seq_hsm, 8'h10, 0, 0);
        espera_nada(2000, "resposta ao ultimo ACK");
        conecta(16'd40002);
        eco_tcp(16'd40002, 10, 9);
        $display("[tb_eth_tcp] fechou e reabriu  (%0.1f ms)", $realtime / 1.0e6);

        // 8. o eco 0x88B5 continua
        cab_eth(MAC_HSM, 16'h88B5);
        for (i = 14; i < 60; i = i + 1) phy.rx_buf[i] = i;
        envia(60);
        espera_quadro(20000);
        if (q_len != 60 || q16(12) != 16'h88B5 || q[20] != 8'd20)
            falha("eco 0x88B5");

        // 9. POST
        if (led[4] === 1'b0) falha("o POST reprovou (D5 aceso)");

        // 10. D5: configuracao de rede pelo console
        net_confere(8'd0, NET_FAB, NET_FAB);
        req_plen = 13;
        comando(CMD_NET_SET);
        if (st !== ST_BAD_PARAM) falha("NET_SET de 13 bytes");
        net_recusa(IP_NOVO, 32'hFF00FF00, 0, 16'd1600, "mascara nao contigua");
        net_recusa(IP_NOVO, 32'hFFFFFFFE, 0, 16'd1600, "mascara /31");
        net_recusa({8'd10, 8'd10, 8'd10, 8'd0},   32'hFFFFFF00, 0, 16'd1600, "endereco de rede");
        net_recusa({8'd10, 8'd10, 8'd10, 8'd255}, 32'hFFFFFF00, 0, 16'd1600, "broadcast");
        net_recusa({8'd127, 8'd0, 8'd0, 8'd5},    32'hFF000000, 0, 16'd1600, "127/8");
        net_recusa({8'd224, 8'd0, 8'd0, 8'd5},    32'hFFFFFF00, 0, 16'd1600, "multicast");
        net_recusa(IP_NOVO, 32'hFFFFFF00, {8'd10, 8'd10, 8'd11, 8'd1}, 16'd1600, "gateway fora");
        net_recusa(IP_NOVO, 32'hFFFFFF00, IP_NOVO, 16'd1600, "gateway = IP");
        net_recusa(IP_NOVO, 32'hFFFFFF00, 0, 16'd0, "porta 0");
        net_confere(8'd0, NET_FAB, NET_FAB);

        net_pedido(IP_NOVO, 32'hFFFFFF00, {8'd10, 8'd10, 8'd10, 8'd1}, 16'd1600);
        comando(CMD_NET_SET);
        if (st !== ST_OK || resp_len != 1) falha("NET_SET valido recusado");
        net_confere(8'd0, NET_FAB, NET_NOVA);

        // a gravada nao vale ate o boot
        arp_pergunta(IP_FAB);
        if (q_len == 0) falha("o IP de fabrica parou de responder antes do boot");
        $display("[tb_eth_tcp] NET_SET gravou  (%0.1f ms)", $realtime / 1.0e6);

        // ZEROIZE (dual control) nao apaga a rede
        btn_a = 1'b0; btn_b = 1'b0; #(BTN_SETTLE_NS);
        req_plen = 0;
        comando(CMD_ZEROIZE);
        if (st !== ST_OK) falha("ZEROIZE");
        btn_a = 1'b1; btn_b = 1'b1; #(BTN_SETTLE_NS);

        // religa: reset do DUT, a flash fica
        rst_n = 1'b0;
        #2000;
        rst_n = 1'b1;
        vistos = phy.tx_quadros;
        espera_linha("[eth] id ok");
        espera_linha("[eth] dec ok");
        espera_linha("[eth] link ok");
        espera_linha("[eth] rede ok");
        net_confere(8'd1, NET_NOVA, NET_NOVA);

        IP_HSM = IP_NOVO;
        arp_pergunta(IP_FAB);
        if (q_len != 0) falha("o IP de fabrica responde depois do boot");
        arp_pergunta(IP_NOVO);
        if (q_len == 0 || q32(28) != IP_NOVO) falha("o IP novo nao responde ao ARP");

        tcp(16'd40003, 16'd1500, 32'd500, 0, 8'h02, 0, 0);
        espera_quadro(20000);
        if (q_len == 0 || q[47] != 8'h14) falha("a porta 1500 nao recusou depois do boot");
        PORTA = 16'd1600;
        conecta(16'd40004);
        eco_tcp(16'd40004, 20, 5);
        $display("[tb_eth_tcp] IP e porta novos  (%0.1f ms)", $realtime / 1.0e6);

        // os onze NET_SET no log, antes de executar; so o ultimo aceito
        {req_pl[0], req_pl[1], req_pl[2], req_pl[3]} = 32'd0;
        req_plen = 4;
        comando(CMD_AUDIT_READ);
        n = 0; k = 0;
        for (i = 9; i + 16 <= resp_len; i = i + 16)
            if (resp[i + 4] == CMD_NET_SET) begin
                n = n + 1;
                if (resp[i + 7] == ST_OK) k = k + 1;
            end
        if (st !== ST_OK || n != 11 || k != 1) begin
            $display("[tb_eth_tcp]   %0d NET_SET no log, %0d aceitos", n, k);
            falha("NET_SET no log");
        end

        if (led[4] === 1'b0) falha("o POST reprovou depois de religar");

        if (erros == 0) $display("[tb_eth_tcp] PASS");
        else            $display("[tb_eth_tcp] FAIL -- %0d erro(s)", erros);
        $finish;
    end

endmodule
