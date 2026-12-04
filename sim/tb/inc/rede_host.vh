// sim/tb/inc/rede_host.vh -- o host ASCII pela rede, para os testbenches
//
// Fase 9, D4: a porta host e so a Ethernet, e a UART e so o console. Este
// arquivo da a `ascii_troca` que os testbenches ja usavam na UART, com a
// mesma interface: manda req[0..req_len-1] como LEN(2) + mensagem e poe a
// resposta em resp[0..resp_len-1], sem o LEN. Por baixo, o testbench faz o
// papel do PC: ARP, conexao TCP, segmentos de ate 1460 bytes (um por vez,
// esperando a confirmacao) e a confirmacao de cada segmento da resposta.
//
// Incluir DEPOIS das declaracoes de req, req_len, resp, resp_len e rst_n,
// e com rede_fios.vh incluido antes da instancia do hsm_top.
//
// Um reset da placa (rst_n em 0) derruba a conexao; a troca seguinte abre
// outra, com outra porta de origem. Falha de rede (sem ARP, sem SYN-ACK,
// resposta que nao chega) e FAIL e fim da simulacao: os passos seguintes
// nao provariam nada.
//
// O cliente e o mesmo do tb_eth_host, que prova a porta host por si.

    localparam [47:0] REDE_MAC_HSM = 48'h02_48_53_4D_00_01;
    localparam [47:0] REDE_MAC_PC  = 48'h02_00_00_00_00_AA;
    localparam [31:0] REDE_IP_HSM  = {8'd10, 8'd10, 8'd10, 8'd10};
    localparam [31:0] REDE_IP_PC   = {8'd10, 8'd10, 8'd10, 8'd1};
    localparam [15:0] REDE_PORTA   = 16'd1500;
    localparam integer REDE_MSS    = 1460;
    // espera por quadro, em us: um comando longo (geracao RSA, assinatura)
    // so responde no fim. A simulacao inteira tem o proprio sim-timeout.
    localparam integer REDE_ESPERA_US = 600_000_000;

    reg [7:0]  rede_q  [0:2047];
    integer    rede_qlen;
    integer    rede_vistos = 0;
    reg [7:0]  rede_tx [0:4199];
    reg [7:0]  rede_rx [0:4199];
    reg        rede_aberta = 1'b0;
    // para forjar quadros (tb_eth_robusto): FCS errado, outro MAC de destino
    reg        rede_fcs_ruim = 1'b0;
    reg [47:0] rede_dst      = REDE_MAC_HSM;
    reg [15:0] rede_sport  = 16'd40000;
    reg [31:0] rede_seq_pc, rede_seq_hsm;

    always @(negedge rst_n) rede_aberta = 1'b0;

    task rede_fatal(input [8*60-1:0] msg);
        begin
            $display("[%m] FAIL -- rede: %0s  (%0.1f ms)", msg, $realtime / 1.0e6);
            $finish;
        end
    endtask

    task rede_espera_quadro(input integer limite_us);
        integer t, i;
        begin
            t = 0;
            rede_qlen = 0;
            while (phy.tx_quadros == rede_vistos && t < limite_us) begin
                #1000; t = t + 1;
            end
            if (phy.tx_quadros != rede_vistos) begin
                rede_vistos = rede_vistos + 1;
                if (phy.tx_quadros != rede_vistos)
                    rede_fatal("dois quadros sem tempo de conferir");
                if (!phy.tx_fcs_ok) rede_fatal("quadro com FCS errado");
                rede_qlen = phy.tx_len;
                for (i = 0; i < rede_qlen; i = i + 1) rede_q[i] = phy.tx_buf[i];
            end
        end
    endtask

    function [15:0] rede_q16(input integer i);
        rede_q16 = {rede_q[i], rede_q[i + 1]};
    endfunction
    function [31:0] rede_q32(input integer i);
        rede_q32 = {rede_q[i], rede_q[i + 1], rede_q[i + 2], rede_q[i + 3]};
    endfunction

    task rede_poe16(input integer i, input [15:0] v);
        begin phy.rx_buf[i] = v[15:8]; phy.rx_buf[i + 1] = v[7:0]; end
    endtask
    task rede_poe32(input integer i, input [31:0] v);
        begin rede_poe16(i, v[31:16]); rede_poe16(i + 2, v[15:0]); end
    endtask

    function [31:0] rede_soma_rx(input integer ini, input integer n, input [31:0] s0);
        integer i;
        reg [31:0] s;
        begin
            s = s0;
            for (i = 0; i < n; i = i + 2)
                s = s + {phy.rx_buf[ini + i], (i + 1 < n) ? phy.rx_buf[ini + i + 1] : 8'h00};
            rede_soma_rx = s;
        end
    endfunction
    function [31:0] rede_soma_q(input integer ini, input integer n, input [31:0] s0);
        integer i;
        reg [31:0] s;
        begin
            s = s0;
            for (i = 0; i < n; i = i + 2)
                s = s + {rede_q[ini + i], (i + 1 < n) ? rede_q[ini + i + 1] : 8'h00};
            rede_soma_q = s;
        end
    endfunction
    function [15:0] rede_dobra(input [31:0] s0);
        reg [31:0] s;
        begin
            s = s0;
            while (s[31:16] != 0) s = s[15:0] + s[31:16];
            rede_dobra = s[15:0];
        end
    endfunction

    task rede_cab_eth(input [47:0] dst, input [15:0] tipo);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) begin
                phy.rx_buf[i]     = dst[47 - 8*i -: 8];
                phy.rx_buf[6 + i] = REDE_MAC_PC[47 - 8*i -: 8];
            end
            rede_poe16(12, tipo);
        end
    endtask

    task rede_envia(input integer len);
        integer i;
        begin
            for (i = len; i < 60; i = i + 1) phy.rx_buf[i] = 8'h00;
            phy.envia_quadro(len < 60 ? 60 : len, rede_fcs_ruim);
        end
    endtask

    // Segmento TCP do PC para a placa; os dados (ndados) ja estao em
    // phy.rx_buf a partir de 54 + opc.
    task rede_tcp(input [31:0] seq, input [31:0] ack, input [7:0] flags,
                  input integer opc, input integer ndados);
        integer tcplen;
        begin
            tcplen = 20 + opc + ndados;
            rede_cab_eth(rede_dst, 16'h0800);
            phy.rx_buf[14] = 8'h45; phy.rx_buf[15] = 8'h00;
            rede_poe16(16, 20 + tcplen);
            rede_poe16(18, 16'h1234);
            rede_poe16(20, 16'h4000);
            phy.rx_buf[22] = 8'd64; phy.rx_buf[23] = 8'd6;
            rede_poe16(24, 16'h0000);
            rede_poe32(26, REDE_IP_PC);
            rede_poe32(30, REDE_IP_HSM);
            rede_poe16(24, ~rede_dobra(rede_soma_rx(14, 20, 0)));
            rede_poe16(34, rede_sport);
            rede_poe16(36, REDE_PORTA);
            rede_poe32(38, seq);
            rede_poe32(42, ack);
            phy.rx_buf[46] = ((20 + opc) / 4) << 4;
            phy.rx_buf[47] = flags;
            rede_poe16(48, 16'd8192);
            rede_poe16(50, 16'h0000);
            rede_poe16(52, 16'h0000);
            rede_poe16(50, ~rede_dobra(rede_soma_rx(34, tcplen,
                  REDE_IP_PC[31:16] + REDE_IP_PC[15:0] + REDE_IP_HSM[31:16] +
                  REDE_IP_HSM[15:0] + 32'd6 + tcplen)));
            rede_envia(34 + tcplen);
        end
    endtask

    // 1 se rede_q e um segmento TCP da placa para esta conexao, com as
    // somas de verificacao certas
    function rede_nosso(input integer dummy);
        integer il, tl;
        begin
            rede_nosso = 1'b0;
            if (rede_qlen >= 54 && rede_q16(12) == 16'h0800 && rede_q[23] == 8'd6 &&
                rede_q32(26) == REDE_IP_HSM && rede_q32(30) == REDE_IP_PC &&
                rede_q16(34) == REDE_PORTA && rede_q16(36) == rede_sport) begin
                il = rede_q16(16);
                tl = il - 20;
                if (rede_dobra(rede_soma_q(14, 20, 0)) == 16'hFFFF &&
                    rede_dobra(rede_soma_q(34, tl, REDE_IP_PC[31:16] + REDE_IP_PC[15:0] +
                          REDE_IP_HSM[31:16] + REDE_IP_HSM[15:0] + 32'd6 + tl)) == 16'hFFFF)
                    rede_nosso = 1'b1;
            end
        end
    endfunction

    // ARP ate a placa responder (o link do modelo do PHY leva ~140 ms), e
    // depois a conexao TCP, com uma porta de origem nova.
    task rede_abre;
        integer n, k;
        begin
            n = 0;
            rede_qlen = 0;
            while (rede_qlen == 0 && n < 200) begin
                rede_vistos = phy.tx_quadros;
                rede_cab_eth(48'hFF_FF_FF_FF_FF_FF, 16'h0806);
                rede_poe16(14, 16'h0001); rede_poe16(16, 16'h0800);
                phy.rx_buf[18] = 8'd6; phy.rx_buf[19] = 8'd4;
                rede_poe16(20, 16'h0001);
                for (k = 0; k < 6; k = k + 1) begin
                    phy.rx_buf[22 + k] = REDE_MAC_PC[47 - 8*k -: 8];
                    phy.rx_buf[32 + k] = 8'h00;
                end
                rede_poe32(28, REDE_IP_PC);
                rede_poe32(38, REDE_IP_HSM);
                rede_envia(42);
                rede_espera_quadro(2000);
                if (rede_qlen != 0 && !(rede_q16(12) == 16'h0806 &&
                    rede_q16(20) == 16'h0002 && rede_q32(28) == REDE_IP_HSM))
                    rede_qlen = 0;
                n = n + 1;
                if (rede_qlen == 0) #3_000_000;
            end
            if (rede_qlen == 0) rede_fatal("a placa nao respondeu ao ARP");

            rede_sport   = rede_sport + 1;
            rede_seq_pc  = 32'd1000;
            rede_vistos  = phy.tx_quadros;
            phy.rx_buf[54] = 8'd2; phy.rx_buf[55] = 8'd4;   // MSS 1460
            rede_poe16(56, 16'd1460);
            rede_tcp(rede_seq_pc, 0, 8'h02, 4, 0);
            rede_espera_quadro(20000);
            if (rede_qlen == 0 || !rede_nosso(0) || rede_q[47] != 8'h12 ||
                rede_q32(42) != rede_seq_pc + 1)
                rede_fatal("sem SYN-ACK");
            rede_seq_hsm = rede_q32(38) + 1;
            rede_seq_pc  = rede_seq_pc + 1;
            rede_tcp(rede_seq_pc, rede_seq_hsm, 8'h10, 0, 0);
            rede_aberta = 1'b1;
        end
    endtask

    task ascii_troca;
        integer j, off, n, got, total, hl, plen, voltas, ok;
        reg [15:0] len;
        begin
            if (!rede_aberta) rede_abre();

            len = req_len;
            rede_tx[0] = len[15:8];
            rede_tx[1] = len[7:0];
            for (j = 0; j < req_len; j = j + 1) rede_tx[2 + j] = req[j];
            total = req_len + 2;

            // o pedido, em segmentos de ate 1460 bytes, um por vez: a janela
            // da placa e de um segmento
            rede_vistos = phy.tx_quadros;
            off = 0;
            while (off < total) begin
                n = (total - off > REDE_MSS) ? REDE_MSS : (total - off);
                for (j = 0; j < n; j = j + 1) phy.rx_buf[54 + j] = rede_tx[off + j];
                rede_tcp(rede_seq_pc, rede_seq_hsm, 8'h18, 0, n);
                rede_seq_pc = rede_seq_pc + n;
                off = off + n;
                if (off < total) begin
                    ok = 0; voltas = 0;
                    while (!ok && voltas < 20) begin
                        rede_espera_quadro(200000);
                        voltas = voltas + 1;
                        if (rede_qlen == 0) voltas = 20;
                        else if (rede_nosso(0) && rede_q32(42) == rede_seq_pc) ok = 1;
                    end
                    if (!ok) rede_fatal("um segmento do pedido nao foi confirmado");
                end
            end

            // a resposta: junta os segmentos e confirma cada um
            got = 0; total = -1; voltas = 0;
            while ((total < 0 || got < total + 2) && voltas < 400) begin
                rede_espera_quadro(REDE_ESPERA_US);
                voltas = voltas + 1;
                if (rede_qlen == 0) rede_fatal("a resposta nao chegou");
                if (rede_nosso(0)) begin
                    if (rede_q[47] & 8'h05)   // FIN ou RST
                        rede_fatal("a placa fechou a conexao");
                    hl   = (rede_q[46] >> 4) * 4;
                    plen = rede_q16(16) - 20 - hl;
                    if (plen > 0 && rede_q32(38) == rede_seq_hsm) begin
                        for (j = 0; j < plen; j = j + 1)
                            rede_rx[got + j] = rede_q[34 + hl + j];
                        got          = got + plen;
                        rede_seq_hsm = rede_seq_hsm + plen;
                        rede_tcp(rede_seq_pc, rede_seq_hsm, 8'h10, 0, 0);
                    end
                    if (got >= 2) total = {rede_rx[0], rede_rx[1]};
                end
            end
            if (total < 0 || got < total + 2) rede_fatal("resposta incompleta");
            resp_len = total;
            for (j = 0; j < resp_len; j = j + 1) resp[j] = rede_rx[2 + j];
        end
    endtask
