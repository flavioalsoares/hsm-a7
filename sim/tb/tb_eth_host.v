`timescale 1ns/1ps
//
// tb_eth_host -- a porta host na Ethernet (fase 9, etapa 9.4): hsm_top
// inteiro, firmware de PRODUCAO e o modelo do PHY
//
// sim-timeout: 18000
//
// O firmware de producao liga a pilha uIP no boot, com a configuracao em
// vigor (aqui, a de fabrica: 10.10.10.10, porta 1500), e atende na porta o
// mesmo ASCII da UART (fw/src/porta_host.c). O testbench faz o papel do
// host: abre a conexao TCP, manda LEN(2) + mensagem e junta a resposta,
// confirmando cada segmento. O console fica na UART, ao mesmo tempo.
//
// host/test_pilha.py prova o enquadramento da porta no PC, com um
// despachante de mentira: pedidos partidos, o maior pedido e a maior
// resposta, pedidos seguidos, LEN impossivel, excesso. Este prova o
// caminho inteiro no processador, com o despachante de verdade.
//
// O que este testbench prova:
//   1. a producao responde ao ARP (a pilha ligou sem esperar o link)
//   2. D0 pela rede em UNINITIALIZED: estado 0; K0 recusado com 20
//   3. a cerimonia pelo console (UART) com a conexao aberta; D0 pela rede
//      ve OPERATIONAL e o KCV da LMK, 46F2FB
//   4. K0 pela rede gera bloco; K2 pela rede confere o mesmo KCV
//   5. o mesmo K2 pela UART (o ASCII continua la ate o fim da fase)
//      responde igual; o tempo de cada caminho vai para a saida
//   6. C0 pela rede e pela UART cifram identico; C2 pela rede volta ao texto
//   7. opcode binario pela rede (GET_VERSION): a conexao fecha sem resposta
//   8. o log: abertura e fechamento de cada conexao, com o IP 10.10.10.1;
//      o fechamento da recusa com motivo 1; K0, C0 e C2
//   9. o POST passou (D5 apagado)
//
// O que este testbench NAO prova: o prazo de 5 s do pedido incompleto
// (PORTA_HOST_PRAZO_MS). O relogio do firmware anda em tempo real na
// simulacao (so o debounce e encolhido), e 5 s simulados custariam cerca de
// 30 h. O prazo e provado no PC (host/test_pilha.py, h_prazo, com o mesmo
// fw/src/porta_host.c) e na placa. Decisao do usuario, 2026-12-02.
//
module tb_eth_host;

    localparam real BIT_NS = 1000000000.0 / 115200.0;
    localparam integer TB_CLK_HZ = 100_000;
    localparam real    BTN_SETTLE_NS = 1000000.0;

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

    integer erros = 0;
    integer erros_antes;
    task falha(input [8*80-1:0] msg);
        begin
            $display("[tb_eth_host] FAIL -- %0s  (%0.1f ms)", msg, $realtime / 1.0e6);
            erros = erros + 1;
        end
    endtask

    function [7:0] hexdig;
        input [3:0] v;
        hexdig = (v < 10) ? (8'd48 + v) : (8'd55 + v);
    endfunction

    // ver tb_ascii: dois digitos hex -> um byte, numa chamada so
    function [7:0] hexbyte;
        input [7:0] hb_hi;
        input [7:0] hb_lo;
        reg   [3:0] hb_a, hb_b;
        begin
            hb_a = (hb_hi >= 8'd65) ? (hb_hi - 8'd55) : (hb_hi - 8'd48);
            hb_b = (hb_lo >= 8'd65) ? (hb_lo - 8'd55) : (hb_lo - 8'd48);
            hexbyte = {hb_a, hb_b};
        end
    endfunction

    // ------------------------------------------------------------------
    // UART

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

    // ------------------------------------------------------------------
    // Pedido e resposta

    reg [7:0] req  [0:1023];
    integer   req_len;
    reg [7:0] resp [0:3199];
    integer   resp_len;
    reg [7:0] st;

    task limpa; begin req_len = 0; end endtask
    task poe(input [7:0] b); begin req[req_len] = b; req_len = req_len + 1; end endtask
    task poe_hex(input [7:0] b); begin poe(hexdig(b[7:4])); poe(hexdig(b[3:0])); end endtask
    task poe_dec4(input integer v);
        begin
            poe(8'd48 + (v / 1000) % 10); poe(8'd48 + (v / 100) % 10);
            poe(8'd48 + (v / 10) % 10);   poe(8'd48 + v % 10);
        end
    endtask
    // cabecalho fixo "TB01" + comando
    task inicio(input [7:0] c0, input [7:0] c1);
        begin limpa(); poe("T"); poe("B"); poe("0"); poe("1"); poe(c0); poe(c1); end
    endtask

    task confere(input [7:0] r0, input [7:0] r1, input integer erro,
                 input [8*24-1:0] nome);
        begin
            if (resp_len < 8 ||
                resp[0] !== "T" || resp[1] !== "B" || resp[2] !== "0" || resp[3] !== "1") begin
                $display("[tb_eth_host]   %0s: resposta curta ou cabecalho trocado (len=%0d)",
                         nome, resp_len);
                falha("resposta ASCII");
            end else if (resp[4] !== r0 || resp[5] !== r1) begin
                $display("[tb_eth_host]   %0s: resposta %c%c, esperado %c%c",
                         nome, resp[4], resp[5], r0, r1);
                falha("codigo de resposta ASCII");
            end else if (((resp[6] - 8'd48) * 10 + (resp[7] - 8'd48)) !== erro) begin
                $display("[tb_eth_host]   %0s: erro %c%c, esperado %0d",
                         nome, resp[6], resp[7], erro);
                falha("erro ASCII");
            end
        end
    endtask

    // ASCII pela UART: LEN(2) + mensagem, como no tb_ascii
    task uart_troca;
        reg [15:0] len;
        reg [7:0]  b;
        integer    k;
        begin
            len = req_len;
            uart_put(len[15:8]);
            uart_put(len[7:0]);
            for (k = 0; k < req_len; k = k + 1) uart_put(req[k]);
            uart_get(b); len[15:8] = b;
            uart_get(b); len[7:0]  = b;
            resp_len = len;
            for (k = 0; k < len; k = k + 1) begin
                uart_get(b);
                resp[k] = b;
            end
        end
    endtask

    // ------------------------------------------------------------------
    // Console: frames binarios pela UART

    localparam [7:0] CMD_GET_VERSION = 8'h02;
    localparam [7:0] CMD_LMK_LOAD    = 8'h20;
    localparam [7:0] CMD_SET_STATE   = 8'h26;
    localparam [7:0] CMD_AUDIT_READ  = 8'h2D;
    localparam [7:0] ST_OK           = 8'h00;
    localparam [7:0] LOG_TCP_ABRE    = 8'h0D;
    localparam [7:0] LOG_TCP_FECHA   = 8'h0E;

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

    task console(input [7:0] opcode);
        reg [31:0] crc, crc_rx;
        reg [15:0] len;
        reg [7:0]  b;
        integer    k;
        begin
            len = req_len + 1;
            crc = 32'hFFFFFFFF;
            crc = crc32_update(crc, len[15:8]);
            crc = crc32_update(crc, len[7:0]);
            crc = crc32_update(crc, opcode);
            for (k = 0; k < req_len; k = k + 1) crc = crc32_update(crc, req[k]);
            crc = ~crc;
            uart_put(len[15:8]); uart_put(len[7:0]); uart_put(opcode);
            for (k = 0; k < req_len; k = k + 1) uart_put(req[k]);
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
            uart_get(b); crc_rx[31:24] = b;
            uart_get(b); crc_rx[23:16] = b;
            uart_get(b); crc_rx[15:8]  = b;
            uart_get(b); crc_rx[7:0]   = b;
            if (crc !== crc_rx) falha("CRC da resposta do console");
            st = resp[0];
        end
    endtask

    reg [7:0] comp0 [0:31];
    reg [7:0] comp1 [0:31];
    reg [7:0] comp2 [0:31];
    reg [7:0] lmk   [0:31];

    task apertar; begin btn_a = 1'b0; btn_b = 1'b0; #(BTN_SETTLE_NS); end endtask
    task soltar;  begin btn_a = 1'b1; btn_b = 1'b1; #(BTN_SETTLE_NS); end endtask

    task cerimonia;
        integer n, k;
        begin
            for (n = 0; n < 3; n = n + 1) begin
                soltar(); apertar();
                limpa();
                poe(n[7:0]);
                for (k = 0; k < 32; k = k + 1)
                    case (n)
                        0: poe(comp0[k]);
                        1: poe(comp1[k]);
                        default: poe(comp2[k]);
                    endcase
                console(CMD_LMK_LOAD);
                if (st !== ST_OK) falha("componente da LMK");
            end
            soltar(); apertar();
            limpa(); poe(8'd2);
            console(CMD_SET_STATE);
            soltar();
            if (st !== ST_OK) falha("SET_STATE");
        end
    endtask

    // ------------------------------------------------------------------
    // Quadros (ver tb_eth_tcp). O que entra e montado em phy.rx_buf; o que
    // sai e copiado de phy.tx_buf para q[].

    localparam [47:0] MAC_HSM = 48'h02_48_53_4D_00_01;
    localparam [47:0] MAC_PC  = 48'h02_00_00_00_00_AA;
    localparam [31:0] IP_HSM  = {8'd10, 8'd10, 8'd10, 8'd10};
    localparam [31:0] IP_PC   = {8'd10, 8'd10, 8'd10, 8'd1};
    localparam [15:0] PORTA   = 16'd1500;

    reg [7:0] q [0:2047];
    integer   q_len;
    integer   vistos = 0;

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

    task cab_ip(input [7:0] proto, input integer total, input [31:0] dst);
        begin
            phy.rx_buf[14] = 8'h45; phy.rx_buf[15] = 8'h00;
            poe16(16, total);
            poe16(18, 16'h1234);
            poe16(20, 16'h4000);
            phy.rx_buf[22] = 8'd64; phy.rx_buf[23] = proto;
            poe16(24, 16'h0000);
            poe32(26, IP_PC);
            poe32(30, dst);
            poe16(24, ~dobra(soma_rx(14, 20, 0)));
        end
    endtask

    task envia(input integer len);
        integer i;
        begin
            for (i = len; i < 60; i = i + 1) phy.rx_buf[i] = 8'h00;
            phy.envia_quadro(len < 60 ? 60 : len, 1'b0);
        end
    endtask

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
            poe16(48, 16'd8192);
            poe16(50, 16'h0000);
            poe16(52, 16'h0000);
            poe16(50, ~dobra(soma_rx(34, tcplen,
                  IP_PC[31:16] + IP_PC[15:0] + IP_HSM[31:16] + IP_HSM[15:0] +
                  32'd6 + tcplen)));
            envia(34 + tcplen);
        end
    endtask

    // 1 se q e um segmento TCP do HSM para a porta `sport`, com somas certas
    function tcp_nosso(input [15:0] sport);
        integer il, tl;
        begin
            tcp_nosso = 1'b0;
            if (q_len >= 54 && q16(12) == 16'h0800 && q[23] == 8'd6 &&
                q32(26) == IP_HSM && q32(30) == IP_PC &&
                q16(34) == PORTA && q16(36) == sport) begin
                il = q16(16);
                tl = il - 20;
                if (dobra(soma_q(14, 20, 0)) == 16'hFFFF &&
                    dobra(soma_q(34, tl, IP_PC[31:16] + IP_PC[15:0] +
                          IP_HSM[31:16] + IP_HSM[15:0] + 32'd6 + tl)) == 16'hFFFF)
                    tcp_nosso = 1'b1;
            end
        end
    endfunction

    task arp_pergunta;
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
            poe32(38, IP_HSM);
            envia(42);
            espera_quadro(2000);
        end
    endtask

    reg [15:0] sport;
    reg [31:0] seq_pc, seq_hsm;

    task conecta(input [15:0] porta_pc);
        begin
            sport  = porta_pc;
            seq_pc = 32'd1000;
            vistos = phy.tx_quadros;
            phy.rx_buf[54] = 8'd2; phy.rx_buf[55] = 8'd4;   // MSS 1460
            poe16(56, 16'd1460);
            tcp(sport, PORTA, seq_pc, 0, 8'h02, 4, 0);
            espera_quadro(20000);
            if (q_len == 0 || !tcp_nosso(sport) || q[47] != 8'h12 ||
                q32(42) != seq_pc + 1)
                falha("sem SYN-ACK");
            seq_hsm = q32(38) + 1;
            seq_pc  = seq_pc + 1;
            tcp(sport, PORTA, seq_pc, seq_hsm, 8'h10, 0, 0);
        end
    endtask

    // ASCII pela rede: req em um segmento, como LEN(2) + mensagem; junta a
    // resposta em resp, confirmando cada segmento que chega.
    reg [7:0] tbuf [0:3199];
    task rede_troca;
        integer j, got, total, hl, plen, voltas;
        reg [15:0] len;
        begin
            vistos = phy.tx_quadros;
            len = req_len;
            phy.rx_buf[54] = len[15:8];
            phy.rx_buf[55] = len[7:0];
            for (j = 0; j < req_len; j = j + 1) phy.rx_buf[56 + j] = req[j];
            tcp(sport, PORTA, seq_pc, seq_hsm, 8'h18, 0, req_len + 2);
            seq_pc = seq_pc + req_len + 2;

            got = 0; total = -1; voltas = 0;
            while ((total < 0 || got < total + 2) && voltas < 40) begin
                espera_quadro(50000);
                voltas = voltas + 1;
                if (q_len == 0) begin
                    falha("rede: a resposta nao chegou");
                    voltas = 40;
                end else if (tcp_nosso(sport)) begin
                    hl   = (q[46] >> 4) * 4;
                    plen = q16(16) - 20 - hl;
                    if (plen > 0 && q32(38) == seq_hsm) begin
                        for (j = 0; j < plen; j = j + 1)
                            tbuf[got + j] = q[34 + hl + j];
                        got     = got + plen;
                        seq_hsm = seq_hsm + plen;
                        tcp(sport, PORTA, seq_pc, seq_hsm, 8'h10, 0, 0);
                    end
                    if (got >= 2) total = {tbuf[0], tbuf[1]};
                end
            end
            resp_len = (total < 0) ? 0 : total;
            for (j = 0; j < resp_len; j = j + 1) resp[j] = tbuf[2 + j];
        end
    endtask

    // espera o FIN do HSM e fecha deste lado
    task espera_fin(input integer limite_us, input [8*40-1:0] o_que);
        integer voltas;
        reg viu;
        begin
            viu = 1'b0;
            voltas = 0;
            while (!viu && voltas < 20) begin
                espera_quadro(limite_us);
                voltas = voltas + 1;
                if (q_len == 0) voltas = 20;
                else if (tcp_nosso(sport) && (q[47] & 8'h01)) begin
                    viu = 1'b1;
                    seq_hsm = q32(38) + 1;
                    tcp(sport, PORTA, seq_pc, seq_hsm, 8'h11, 0, 0);
                    seq_pc = seq_pc + 1;
                end
            end
            if (!viu) falha(o_que);
        end
    endtask

    // ------------------------------------------------------------------

    reg [7:0] bloco [0:143];
    reg [7:0] kcv   [0:5];
    reg [7:0] iv    [0:15];
    reg [7:0] texto [0:31];
    reg [7:0] cifra [0:31];
    reg [7:0] k3_rede [0:18];
    real      t0, t_rede, t_uart;
    integer   i, n, k, seq_log, prox, abre, fecha, fecha1, fecha2, ip_ok, host_k;

    initial begin
        #1_500_000_000;                 // 1,5 s
        $display("[tb_eth_host] FAIL -- timeout");
        $finish;
    end

    initial begin
        $display("[tb_eth_host] inicio");

        // LMK = ECBKeySbox256 do CAVP, KCV 46F2FB -- a mesma do tb_ascii
        lmk[ 0]=8'hC4; lmk[ 1]=8'h7B; lmk[ 2]=8'h02; lmk[ 3]=8'h94;
        lmk[ 4]=8'hDB; lmk[ 5]=8'hBB; lmk[ 6]=8'hEE; lmk[ 7]=8'h0F;
        lmk[ 8]=8'hEC; lmk[ 9]=8'h47; lmk[10]=8'h57; lmk[11]=8'hF2;
        lmk[12]=8'h2F; lmk[13]=8'hFE; lmk[14]=8'hEE; lmk[15]=8'h35;
        lmk[16]=8'h87; lmk[17]=8'hCA; lmk[18]=8'h47; lmk[19]=8'h30;
        lmk[20]=8'hC3; lmk[21]=8'hD3; lmk[22]=8'h3B; lmk[23]=8'h69;
        lmk[24]=8'h1D; lmk[25]=8'hF3; lmk[26]=8'h8B; lmk[27]=8'hAB;
        lmk[28]=8'h07; lmk[29]=8'h6B; lmk[30]=8'hC5; lmk[31]=8'h58;
        for (i = 0; i < 32; i = i + 1) begin
            comp0[i] = 8'h10 + i[7:0];
            comp1[i] = 8'h5A ^ (i[7:0] * 8'h07);
            comp2[i] = lmk[i] ^ comp0[i] ^ comp1[i];
            texto[i] = 8'hA0 + i[7:0];
        end
        for (i = 0; i < 16; i = i + 1) iv[i] = 8'h0F - i[7:0];

        #200;
        rst_n = 1'b1;
        wait ((led[1] === 1'b0) || (led[4] === 1'b0));
        #1000;
        if (led[4] === 1'b0) begin
            falha("o POST reprovou no boot");
            $finish;
        end
        limpa();
        console(CMD_GET_VERSION);
        if (st !== ST_OK) falha("GET_VERSION");

        // ---- 1. ARP: a pilha ligou; o link sobe sozinho --------------
        n = 0;
        q_len = 0;
        while (q_len == 0 && n < 100) begin
            vistos = phy.tx_quadros;
            arp_pergunta();
            n = n + 1;
            if (q_len == 0) #3_000_000;
        end
        if (q_len == 0 || q16(12) != 16'h0806 || q16(20) != 16'h0002 || q32(28) != IP_HSM)
            falha("a producao nao respondeu ao ARP");
        else
            $display("[tb_eth_host] ARP respondido pela producao  (%0.1f ms)", $realtime / 1.0e6);

        // ---- 2. antes da cerimonia -----------------------------------
        erros_antes = erros;
        conecta(16'd40000);
        inicio("D", "0");
        rede_troca();
        confere("D", "1", 0, "D0 pela rede");
        if (resp_len !== 21 || resp[8] !== "0") falha("D0 pela rede em UNINITIALIZED");
        inicio("K", "0"); poe("D"); poe("0"); poe("B"); poe("E");
        rede_troca();
        confere("K", "1", 20, "K0 em UNINITIALIZED");
        if (erros == erros_antes)
            $display("[tb_eth_host] pela rede: D0 com estado 0, K0 recusado com 20  (%0.1f ms)",
                     $realtime / 1.0e6);

        // ---- 3. cerimonia pelo console, com a conexao aberta ---------
        erros_antes = erros;
        cerimonia();
        inicio("D", "0");
        rede_troca();
        confere("D", "1", 0, "D0 em OPERATIONAL");
        if (resp[8] !== "2" || resp[9] !== "4" || resp[10] !== "6" ||
            resp[11] !== "F" || resp[12] !== "2" || resp[13] !== "F" || resp[14] !== "B")
            falha("D0 pela rede depois da cerimonia");
        if (erros == erros_antes)
            $display("[tb_eth_host] cerimonia pela UART; D0 pela rede: estado 2, KCV 46F2FB  (%0.1f ms)",
                     $realtime / 1.0e6);

        // ---- 4. K0 e K2 pela rede ------------------------------------
        erros_antes = erros;
        inicio("K", "0"); poe("D"); poe("0"); poe("B"); poe("E");
        rede_troca();
        confere("K", "1", 0, "K0 pela rede");
        if (resp_len !== 8 + 144 + 6) falha("K1 com tamanho errado");
        for (i = 0; i < 144; i = i + 1) bloco[i] = resp[8 + i];
        for (i = 0; i < 6; i = i + 1)   kcv[i]   = resp[152 + i];

        inicio("K", "2");
        for (i = 0; i < 144; i = i + 1) poe(bloco[i]);
        t0 = $realtime;
        rede_troca();
        t_rede = $realtime - t0;
        confere("K", "3", 0, "K2 pela rede");
        if (resp_len !== 19) falha("K3 com tamanho errado");
        for (i = 0; i < 6; i = i + 1)
            if (resp[13 + i] !== kcv[i]) falha("K3: KCV diferente do K1");
        for (i = 0; i < 19; i = i + 1) k3_rede[i] = resp[i];
        if (erros == erros_antes)
            $display("[tb_eth_host] K0 pela rede gerou bloco; K2 pela rede confere o KCV %c%c%c%c%c%c",
                     kcv[0], kcv[1], kcv[2], kcv[3], kcv[4], kcv[5]);

        // ---- 5. o mesmo K2 pela UART ---------------------------------
        erros_antes = erros;
        inicio("K", "2");
        for (i = 0; i < 144; i = i + 1) poe(bloco[i]);
        t0 = $realtime;
        uart_troca();
        t_uart = $realtime - t0;
        if (resp_len !== 19) falha("K3 pela UART com tamanho errado");
        for (i = 0; i < 19; i = i + 1)
            if (resp[i] !== k3_rede[i]) falha("K2: a UART e a rede responderam diferente");
        $display("[tb_eth_host] K2 de 150 bytes: rede %0.3f ms, UART %0.3f ms (simulados)",
                 t_rede / 1.0e6, t_uart / 1.0e6);

        // ---- 6. C0 pela rede e pela UART; C2 pela rede ---------------
        erros_antes = erros;
        inicio("C", "0");
        for (i = 0; i < 144; i = i + 1) poe(bloco[i]);
        for (i = 0; i < 16; i = i + 1)  poe_hex(iv[i]);
        poe_dec4(32);
        for (i = 0; i < 32; i = i + 1)  poe_hex(texto[i]);
        rede_troca();
        confere("C", "1", 0, "C0 pela rede");
        if (resp_len !== 8 + 4 + 64) falha("C1 com tamanho errado");
        for (i = 0; i < 32; i = i + 1)
            cifra[i] = hexbyte(resp[12 + 2*i], resp[13 + 2*i]);

        inicio("C", "0");
        for (i = 0; i < 144; i = i + 1) poe(bloco[i]);
        for (i = 0; i < 16; i = i + 1)  poe_hex(iv[i]);
        poe_dec4(32);
        for (i = 0; i < 32; i = i + 1)  poe_hex(texto[i]);
        uart_troca();
        confere("C", "1", 0, "C0 pela UART");
        for (i = 0; i < 32; i = i + 1)
            if (hexbyte(resp[12 + 2*i], resp[13 + 2*i]) !== cifra[i])
                falha("C0: a UART e a rede cifraram diferente");

        inicio("C", "2");
        for (i = 0; i < 144; i = i + 1) poe(bloco[i]);
        for (i = 0; i < 16; i = i + 1)  poe_hex(iv[i]);
        poe_dec4(32);
        for (i = 0; i < 32; i = i + 1)  poe_hex(cifra[i]);
        rede_troca();
        confere("C", "3", 0, "C2 pela rede");
        for (i = 0; i < 32; i = i + 1)
            if (hexbyte(resp[12 + 2*i], resp[13 + 2*i]) !== texto[i])
                falha("C2 pela rede nao devolveu o texto");
        if (erros == erros_antes)
            $display("[tb_eth_host] C0 igual pela rede e pela UART; C2 pela rede volta ao texto  (%0.1f ms)",
                     $realtime / 1.0e6);

        // o cliente fecha
        vistos = phy.tx_quadros;
        tcp(sport, PORTA, seq_pc, seq_hsm, 8'h11, 0, 0);
        seq_pc = seq_pc + 1;
        espera_quadro(20000);
        if (q_len == 0 || !tcp_nosso(sport) || (q[47] & 8'h01) == 0)
            falha("sem FIN do HSM depois do FIN do cliente");
        else begin
            seq_hsm = q32(38) + 1;
            tcp(sport, PORTA, seq_pc, seq_hsm, 8'h10, 0, 0);
        end

        // ---- 7. opcode binario pela rede -----------------------------
        erros_antes = erros;
        conecta(16'd40001);
        vistos = phy.tx_quadros;
        phy.rx_buf[54] = 8'h00; phy.rx_buf[55] = 8'h05;        // LEN 5
        phy.rx_buf[56] = CMD_GET_VERSION;
        phy.rx_buf[57] = 8'h00; phy.rx_buf[58] = 8'h00;
        phy.rx_buf[59] = 8'h00; phy.rx_buf[60] = 8'h00;
        tcp(sport, PORTA, seq_pc, seq_hsm, 8'h18, 0, 7);
        seq_pc = seq_pc + 7;
        espera_fin(20000, "o opcode binario pela rede nao fechou a conexao");
        if (erros == erros_antes)
            $display("[tb_eth_host] opcode binario pela rede: conexao fechada  (%0.1f ms)",
                     $realtime / 1.0e6);

        // ---- 8. o log ------------------------------------------------
        #1_000_000;
        erros_antes = erros;
        abre = 0; fecha = 0; fecha1 = 0; fecha2 = 0; ip_ok = 1; host_k = 0;
        seq_log = 0; prox = 1;
        while (seq_log < prox) begin
            limpa();
            poe(seq_log[31:24]); poe(seq_log[23:16]); poe(seq_log[15:8]); poe(seq_log[7:0]);
            console(CMD_AUDIT_READ);
            if (st !== ST_OK) begin
                falha("AUDIT_READ");
                seq_log = prox;
            end else begin
                prox    = {resp[1], resp[2], resp[3], resp[4]};
                seq_log = {resp[5], resp[6], resp[7], resp[8]};
                for (i = 9; i + 16 <= resp_len; i = i + 16) begin
                    if (resp[i + 4] == LOG_TCP_ABRE || resp[i + 4] == LOG_TCP_FECHA) begin
                        if ({resp[i + 8], resp[i + 9], resp[i + 10], resp[i + 11]} != IP_PC)
                            ip_ok = 0;
                        if (resp[i + 7] != 8'h00) ip_ok = 0;
                    end
                    if (resp[i + 4] == LOG_TCP_ABRE) abre = abre + 1;
                    if (resp[i + 4] == LOG_TCP_FECHA) begin
                        fecha = fecha + 1;
                        if (resp[i + 6] == 8'd1) fecha1 = fecha1 + 1;
                        if (resp[i + 6] == 8'd2) fecha2 = fecha2 + 1;
                    end
                    if ((resp[i + 4] == "K" && resp[i + 6] == "0") ||
                        (resp[i + 4] == "C" && (resp[i + 6] == "0" || resp[i + 6] == "2")))
                        host_k = host_k + 1;
                end
            end
        end
        if (abre != 2 || fecha != 2 || fecha1 != 1 || fecha2 != 0 || !ip_ok) begin
            $display("[tb_eth_host]   log: %0d aberturas, %0d fechamentos (%0d recusa, %0d prazo), IP %0s",
                     abre, fecha, fecha1, fecha2, ip_ok ? "certo" : "ERRADO");
            falha("conexoes no log");
        end
        // K0 recusado e K0 aceito, pela rede; C0 pela rede e pela UART; C2
        // pela rede. O K2 nao entra no log (informativo, como o D0).
        if (host_k != 5) begin
            $display("[tb_eth_host]   %0d registros de K0/C0/C2, esperado 5", host_k);
            falha("comandos da rede no log");
        end
        if (erros == erros_antes)
            $display("[tb_eth_host] log: 2 aberturas e 2 fechamentos com o IP 10.10.10.1, um por recusa");

        // ---- 9. POST ------------------------------------------------
        if (led[4] === 1'b0) falha("D5 aceso no fim");

        if (erros == 0) $display("[tb_eth_host] PASS");
        else            $display("[tb_eth_host] FAIL -- %0d erro(s)", erros);
        $finish;
    end

endmodule
