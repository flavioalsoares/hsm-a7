`timescale 1ns/1ps
//
// tb_eth_robusto -- a porta host sob trafego ruim, no MAC (fase 9, etapa 9.5)
//
// sim-timeout: 21600
//
// Firmware de PRODUCAO, com a porta host aberta pelo cliente TCP comum
// (sim/tb/inc/rede_host.vh). O host/test_pilha.py prova a pilha e a porta
// host no PC, quadro a quadro; este prova o que o PC nao alcanca: o MAC, a
// FIFO de recepcao e o PHY, com a CPU e o firmware reais. Sem cerimonia: o
// D0 responde em qualquer estado, e a resposta dele e sempre a mesma.
//
//   1. o D0 de referencia, pela rede
//   2. um segmento TCP forjado, no numero de sequencia certo e com um pedido
//      ASCII dentro, chega (a) com FCS errado, (b) com RXER no meio,
//      (c) para outro MAC: a placa nao reage a nenhum, e o D0 seguinte
//      responde igual ao de referencia
//   3. quadros curtos (20 bytes) e gigantes (2000 bytes): nenhuma reacao, e
//      o D0 responde igual
//   4. rajada de 40 quadros broadcast de 1514 bytes, em velocidade de linha,
//      mais que a FIFO de recepcao (2 KB) guarda: o D0 responde igual, e o
//      console responde pela UART
//   5. o POST continua aprovado (D5 apagado)
//
// O prazo de inatividade (60 s) e o cliente que some nao cabem aqui (60 s
// simulados custariam dias): host/test_pilha.py e host/porta_rede.py.
//
module tb_eth_robusto;

    localparam real BIT_NS = 1000000000.0 / 115200.0;
    localparam integer TB_CLK_HZ     = 100_000;
    localparam real    BTN_SETTLE_NS = 1000000.0;

    localparam [7:0] CMD_GET_VERSION = 8'h02;
    localparam [7:0] ST_OK           = 8'h00;

    reg  sys_clk = 1'b0;
    reg  rst_n   = 1'b0;
    reg  uart_rx = 1'b1;
    reg  btn_a   = 1'b1;
    reg  btn_b   = 1'b1;

    wire       uart_tx;
    wire [4:0] led;
    wire [7:0] seg;
    wire [2:0] seg_an;

    integer errors = 0;
    integer erros_antes;
    integer i;

    reg [7:0] resp [0:2047];
    integer   resp_len;
    reg [7:0] st;

    reg [7:0] req [0:2047];
    integer   req_len;



    always #10 sys_clk = ~sys_clk;
    wire flash_csn, flash_mosi, flash_miso;

    `include "rede_fios.vh"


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
        `HSM_ETH_PORTAS
    );

    spi_flash_model flash (
        .sck  (dut.flash_sck),
        .csn  (flash_csn),
        .mosi (flash_mosi),
        .miso (flash_miso)
    );

    // ------------------------------------------------------------------
    // CRC32 IEEE 802.3 refletido -- so o console usa
    // ------------------------------------------------------------------
    function [31:0] crc32_update;
        input [31:0] crc;
        input [7:0]  b;
        integer k;
        reg [31:0] c;
        begin
            c = crc ^ {24'd0, b};
            for (k = 0; k < 8; k = k + 1) begin
                if (c[0]) c = (c >> 1) ^ 32'hEDB88320;
                else      c = c >> 1;
            end
            crc32_update = c;
        end
    endfunction

    function [7:0] hexdig;
        input [3:0] v;
        hexdig = (v < 10) ? (8'd48 + v) : (8'd55 + v);
    endfunction

    // Dois digitos hex -> um byte, numa chamada so, com nomes que nao
    // existem em nenhum outro escopo. A versao anterior -- {hexval(x),
    // hexval(y)} -- leu "47" como 4B nesta simulacao, enquanto o firmware
    // e o console concordavam em 47 (2026-11-03). Num modulo isolado a mesma
    // expressao funcionou; a causa no xsim nao foi isolada, e o padrao foi
    // trocado por este, que nao depende de duas chamadas da mesma funcao
    // estatica na mesma expressao.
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

    // ---- montagem do pedido ------------------------------------------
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

    // ---- porta HOST: LEN(2) + mensagem, sem CRC ----------------------
    // fase 9, D4: a porta host e so a rede (sim/tb/inc/rede_host.vh)
    `include "rede_host.vh"

    // Confere cabecalho devolvido, codigo de resposta e erro.
    task confere(input [7:0] r0, input [7:0] r1, input integer erro,
                 input [8*24-1:0] nome);
        begin
            if (resp_len < 8 ||
                resp[0] !== "T" || resp[1] !== "B" || resp[2] !== "0" || resp[3] !== "1") begin
                $display("[tb_eth_robusto] FAIL: %0s -- resposta curta ou cabecalho trocado (len=%0d)",
                         nome, resp_len);
                errors = errors + 1;
            end else if (resp[4] !== r0 || resp[5] !== r1) begin
                $display("[tb_eth_robusto] FAIL: %0s -- resposta %c%c, esperado %c%c",
                         nome, resp[4], resp[5], r0, r1);
                errors = errors + 1;
            end else if (((resp[6] - 8'd48) * 10 + (resp[7] - 8'd48)) !== erro) begin
                $display("[tb_eth_robusto] FAIL: %0s -- erro %c%c, esperado %0d",
                         nome, resp[6], resp[7], erro);
                errors = errors + 1;
            end
        end
    endtask

    // ---- console: o frame binario de sempre ---------------------------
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
            for (k = 0; k < req_len; k = k + 1)
                crc = crc32_update(crc, req[k]);
            crc = ~crc;

            uart_put(len[15:8]);
            uart_put(len[7:0]);
            uart_put(opcode);
            for (k = 0; k < req_len; k = k + 1)
                uart_put(req[k]);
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
            if (crc !== crc_rx) begin
                $display("[tb_eth_robusto] FAIL: CRC da resposta do console invalido");
                errors = errors + 1;
            end
            st = resp[0];
        end
    endtask

    // ------------------------------------------------------------------
    reg [7:0] ref [0:63];
    integer   ref_len, k, j, quadros_antes;

    task falha(input [8*80-1:0] msg);
        begin
            $display("[tb_eth_robusto] FAIL: %0s", msg);
            errors = errors + 1;
        end
    endtask

    task d0_igual(input [8*60-1:0] onde);
        begin
            limpa(); inicio("D", "0");
            ascii_troca();
            if (resp_len !== ref_len) falha(onde);
            else
                for (k = 0; k < ref_len; k = k + 1)
                    if (resp[k] !== ref[k]) begin
                        falha(onde);
                        k = ref_len;
                    end
        end
    endtask

    // Segmento TCP no numero de sequencia certo, com um pedido ASCII inteiro
    // dentro (LEN 2, "X8"). Aceito, ele faria a placa responder.
    task forja;
        begin
            phy.rx_buf[54] = 8'h00; phy.rx_buf[55] = 8'h02;
            phy.rx_buf[56] = "X";   phy.rx_buf[57] = "8";
            rede_tcp(rede_seq_pc, rede_seq_hsm, 8'h18, 0, 4);
        end
    endtask

    // nenhum quadro da placa em 3 ms
    task sem_reacao(input [8*60-1:0] o_que);
        begin
            #3_000_000;
            if (phy.tx_quadros != quadros_antes) begin
                $display("[tb_eth_robusto]   %0d quadro(s) da placa", phy.tx_quadros - quadros_antes);
                falha(o_que);
            end
        end
    endtask

    task quadro_lixo(input [47:0] dst, input integer len);
        begin
            for (j = 0; j < 6; j = j + 1) begin
                phy.rx_buf[j]     = dst[47 - 8*j -: 8];
                phy.rx_buf[6 + j] = REDE_MAC_PC[47 - 8*j -: 8];
            end
            phy.rx_buf[12] = 8'h08; phy.rx_buf[13] = 8'h00;
            for (j = 14; j < len; j = j + 1) phy.rx_buf[j] = j[7:0] ^ 8'h5A;
            phy.envia_quadro(len, 1'b0);
        end
    endtask

    initial begin
        #1_000_000_000;                 // 1 s
        $display("[tb_eth_robusto] FAIL -- timeout");
        $display("[tb_eth_robusto] FAIL");
        $finish;
    end

    initial begin
        $display("[tb_eth_robusto] inicio");
        #200;
        rst_n = 1'b1;
        wait ((led[1] === 1'b0) || (led[4] === 1'b0));
        #1000;
        if (led[4] === 1'b0) begin
            $display("[tb_eth_robusto] FAIL: o POST reprovou no boot");
            $display("[tb_eth_robusto] FAIL");
            $finish;
        end

        // ---- 1. referencia -------------------------------------------
        limpa(); inicio("D", "0");
        ascii_troca();
        ref_len = resp_len;
        for (k = 0; k < resp_len; k = k + 1) ref[k] = resp[k];
        if (resp_len !== 21 || resp[4] !== "D" || resp[5] !== "1" ||
            resp[6] !== "0" || resp[7] !== "0")
            falha("D0 de referencia");
        else
            $display("[tb_eth_robusto] D0 de referencia pela rede  (%0.1f ms)", $realtime / 1.0e6);

        // ---- 2. segmentos forjados -----------------------------------
        erros_antes = errors;
        quadros_antes = phy.tx_quadros;
        // o quadro forjado tem 60 bytes (0 a 59); o RXER sobe no byte 56,
        // o primeiro do pedido. Cada caso conta os quadros da placa do zero.
        rede_fcs_ruim = 1'b1; forja(); rede_fcs_ruim = 1'b0;
        sem_reacao("segmento com FCS errado");
        quadros_antes = phy.tx_quadros;
        phy.rx_er_byte = 56; forja(); phy.rx_er_byte = -1;
        sem_reacao("segmento com RXER");
        quadros_antes = phy.tx_quadros;
        rede_dst = 48'h02_00_00_00_00_BB; forja(); rede_dst = REDE_MAC_HSM;
        sem_reacao("segmento para outro MAC");
        d0_igual("D0 depois dos segmentos forjados");
        if (errors == erros_antes)
            $display("[tb_eth_robusto] forjados (FCS errado, RXER, outro MAC): nenhuma reacao; D0 igual  (%0.1f ms)",
                     $realtime / 1.0e6);

        // ---- 3. curtos e gigantes ------------------------------------
        erros_antes = errors;
        quadros_antes = phy.tx_quadros;
        for (k = 0; k < 10; k = k + 1) quadro_lixo(REDE_MAC_HSM, 20);
        for (k = 0; k < 3; k = k + 1)  quadro_lixo(REDE_MAC_HSM, 2000);
        sem_reacao("quadros curtos e gigantes");
        d0_igual("D0 depois dos curtos e gigantes");
        if (errors == erros_antes)
            $display("[tb_eth_robusto] 10 curtos e 3 gigantes: nenhuma reacao; D0 igual  (%0.1f ms)",
                     $realtime / 1.0e6);

        // ---- 4. rajada -----------------------------------------------
        erros_antes = errors;
        quadros_antes = phy.tx_quadros;
        for (k = 0; k < 40; k = k + 1) quadro_lixo(48'hFF_FF_FF_FF_FF_FF, 1514);
        sem_reacao("rajada de broadcast");
        d0_igual("D0 depois da rajada");
        limpa();
        console(CMD_GET_VERSION);
        if (st !== ST_OK) falha("o console nao respondeu depois da rajada");
        if (errors == erros_antes)
            $display("[tb_eth_robusto] rajada de 40 x 1514 bytes: nenhuma reacao; D0 igual; console responde  (%0.1f ms)",
                     $realtime / 1.0e6);

        // ---- 5. POST -------------------------------------------------
        if (led[4] === 1'b0) falha("D5 aceso no fim");

        if (errors == 0) $display("[tb_eth_robusto] PASS");
        else $display("[tb_eth_robusto] FAIL (%0d erro(s))", errors);
        $finish;
    end

endmodule
