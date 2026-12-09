`timescale 1ns/1ps
//
// tb_traduz -- C8, traducao de dados entre chaves (fase 10, etapa 10.7)
//
// sim-timeout: 21600
//
// Contra o firmware real no NEORV32, pela porta host (rede).
//
//   1. C8 da chave AES do NIST para ela mesma, com o mesmo IV: devolve o
//      criptograma publicado (CBCKeySbox256). So terceiros;
//   2. o mesmo com a chave 3DES tripla do NIST e o vetor de 64 bytes do
//      TCBCMMT3;
//   3. C8 da 3DES para a AES, e da AES para a 3DES: o claro de um vetor sai
//      cifrado sob a outra chave, igual ao que o Python calcula
//      (scripts/mkvectors.py, traduz_tb);
//   4. recusas: origem de modo E (11), destino de modo D (11), chave de PIN
//      (11), tamanho que nao e multiplo de 16 com chave AES (15), dados
//      vazios (15), IV de 16 bytes com origem 3DES (22);
//   5. nada sobra no slot efemero: KEY_INFO(17) pelo console -> BAD_PARAM.
//
// O que ele NAO cobre: chave 3DES dupla, tamanhos ao acaso e as voltas
// conferidas contra chaves geradas. Isso e do hsmhost.py dados-confere, na
// placa. A area do claro (g_dclaro) na prova de zeroizacao e do tb_zeroize.
//
module tb_traduz;

    localparam real BIT_NS = 1000000000.0 / 115200.0;

    // Ver tb_uart_frame: clock nominal reduzido so para encolher o divisor
    // do debounce. O clock real continua sendo o de 100 MHz.
    localparam integer TB_CLK_HZ     = 100_000;
    localparam real    BTN_SETTLE_NS = 1000000.0;

    localparam [7:0] CMD_GET_VERSION = 8'h02;
    localparam [7:0] CMD_LMK_LOAD    = 8'h20;
    localparam [7:0] CMD_SET_STATE   = 8'h26;
    localparam [7:0] CMD_KEY_INFO    = 8'h25;


    localparam [7:0] ST_OK        = 8'h00;
    localparam [7:0] ST_BAD_PARAM = 8'h11;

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
    integer i, c;

    reg [7:0] resp [0:2047];
    integer   resp_len;
    reg [7:0] st;

    reg [7:0] req [0:2047];
    integer   req_len;

    reg [7:0] comp0 [0:31];
    reg [7:0] comp1 [0:31];
    reg [7:0] comp2 [0:31];
    reg [7:0] lmk   [0:31];

    // Blocos sob a LMK. AES (144): 0 a do NIST (D0, B), 1 a mesma (D0, E).
    // 3DES (112): 0 a do NIST (D0, B), 1 a mesma (D0, D), 2 chave de PIN.
    reg [7:0] b144 [0:287];
    reg [7:0] b112 [0:335];
    // ivA(32) . ivT(16) . CA(32) . CT(128) . T->A(128) . A->T(32)
    reg [7:0] dd   [0:367];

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
                $display("[tb_traduz] FAIL: %0s -- resposta curta ou cabecalho trocado (len=%0d)",
                         nome, resp_len);
                errors = errors + 1;
            end else if (resp[4] !== r0 || resp[5] !== r1) begin
                $display("[tb_traduz] FAIL: %0s -- resposta %c%c, esperado %c%c",
                         nome, resp[4], resp[5], r0, r1);
                errors = errors + 1;
            end else if (((resp[6] - 8'd48) * 10 + (resp[7] - 8'd48)) !== erro) begin
                $display("[tb_traduz] FAIL: %0s -- erro %c%c, esperado %0d",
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
                $display("[tb_traduz] FAIL: CRC da resposta do console invalido");
                errors = errors + 1;
            end
            st = resp[0];
        end
    endtask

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
                if (st !== ST_OK) begin
                    $display("[tb_traduz] FAIL: componente %0d -> 0x%02h", n, st);
                    errors = errors + 1;
                end
            end
            soltar(); apertar();
            limpa(); poe(8'd2);
            console(CMD_SET_STATE);
            soltar();
            if (st !== ST_OK) begin
                $display("[tb_traduz] FAIL: SET_STATE -> 0x%02h", st);
                errors = errors + 1;
            end
        end
    endtask

    // ------------------------------------------------------------------
    task poe_b144(input integer q);
        integer k;
        begin for (k = 0; k < 144; k = k + 1) poe(b144[144*q + k]); end
    endtask
    task poe_b112(input integer q);
        integer k;
        begin for (k = 0; k < 112; k = k + 1) poe(b112[112*q + k]); end
    endtask
    task poe_dd(input integer de, input integer n);
        integer k;
        begin for (k = 0; k < n; k = k + 1) poe(dd[de + k]); end
    endtask
    // a = 1: bloco AES q (144); a = 0: bloco 3DES q (112)
    task poe_bloco(input integer a, input integer q);
        begin if (a) poe_b144(q); else poe_b112(q); end
    endtask

    // Compara a resposta, a partir de `de_r`, com dd[de_d .. de_d+n-1].
    task confere_dd(input integer de_r, input integer de_d, input integer n,
                    input [8*24-1:0] nome);
        integer k;
        begin
            if (resp_len != de_r + n) begin
                $display("[tb_traduz] FAIL: %0s -- %0d bytes, esperado %0d",
                         nome, resp_len, de_r + n);
                errors = errors + 1;
            end else
                for (k = 0; k < n; k = k + 1)
                    if (resp[de_r + k] !== dd[de_d + k]) begin
                        $display("[tb_traduz] FAIL: %0s -- caractere %0d: %c, esperado %c",
                                 nome, k, resp[de_r + k], dd[de_d + k]);
                        errors = errors + 1;
                    end
        end
    endtask

    // C8: origem (ao, qo) . destino (ad, qd) . IV de origem . IV de destino
    // . n bytes de dd[de..]. Os IVs vem de dd: o AES em 0, o 3DES em 32.
    // ivo16 = 1 manda IV de 16 bytes na origem qualquer que seja o algoritmo.
    task c8(input integer ao, input integer qo, input integer ad,
            input integer qd, input integer ivo16, input integer de,
            input integer n);
        begin
            inicio("C", "8"); poe_bloco(ao, qo); poe_bloco(ad, qd);
            if (ao || ivo16) poe_dd(0, 32); else poe_dd(32, 16);
            if (ad) poe_dd(0, 32); else poe_dd(32, 16);
            poe_dec4(n); poe_dd(de, 2 * n);
            ascii_troca();
        end
    endtask

    initial begin
        $display("[tb_traduz] inicio");
        $readmemh("../vectors/traduz_b144.hex", b144);
        $readmemh("../vectors/traduz_b112.hex", b112);
        $readmemh("../vectors/traduz_dados.hex", dd);
        if (b144[287] === 8'hxx || b112[335] === 8'hxx || dd[367] === 8'hxx) begin
            $display("[tb_traduz] FAIL: vetores nao carregados");
            $finish;
        end

        // LMK de teste, por tres componentes: a mesma do tb_mac3.
        for (i = 0; i < 32; i = i + 1) begin
            comp0[i] = 8'h10 + i[7:0];
            comp1[i] = 8'h5A ^ (i[7:0] * 8'h07);
            comp2[i] = 8'hC3 + i[7:0];
        end

        #200;
        rst_n = 1'b1;
        wait ((led[1] === 1'b0) || (led[4] === 1'b0));
        #1000;
        if (led[4] === 1'b0) begin
            $display("[tb_traduz] FAIL: o POST reprovou no boot");
            $finish;
        end
        limpa();
        console(CMD_GET_VERSION);

        cerimonia();
        $display("[tb_traduz] %0t ns: cerimonia feita", $time);

        // ---- 1 e 2. para a mesma chave, com o mesmo IV: o vetor do NIST ---
        erros_antes = errors;
        c8(1, 0, 1, 0, 0, 48, 16);
        confere("C", "9", 0, "C8 AES -> AES");
        confere_dd(12, 48, 32, "C8 AES -> AES");
        c8(0, 0, 0, 0, 0, 80, 64);
        confere("C", "9", 0, "C8 3DES -> 3DES");
        confere_dd(12, 80, 128, "C8 3DES -> 3DES");
        if (errors == erros_antes)
            $display("[tb_traduz] %0t ns: C8 para a mesma chave devolve o criptograma do NIST (AES e 3DES)", $time);

        // ---- 3. entre os algoritmos ----------------------------------------
        erros_antes = errors;
        c8(0, 0, 1, 0, 0, 80, 64);
        confere("C", "9", 0, "C8 3DES -> AES");
        confere_dd(12, 208, 128, "C8 3DES -> AES");
        c8(1, 0, 0, 0, 0, 48, 16);
        confere("C", "9", 0, "C8 AES -> 3DES");
        confere_dd(12, 336, 32, "C8 AES -> 3DES");
        if (errors == erros_antes)
            $display("[tb_traduz] %0t ns: C8 entre AES e 3DES, nos dois sentidos, igual ao Python", $time);

        // ---- 4. recusas -----------------------------------------------------
        erros_antes = errors;
        c8(1, 1, 0, 0, 0, 48, 16);
        confere("C", "9", 11, "C8 com origem de modo E");
        c8(1, 0, 0, 1, 0, 48, 16);
        confere("C", "9", 11, "C8 com destino de modo D");
        c8(0, 2, 1, 0, 0, 80, 64);
        confere("C", "9", 11, "C8 com chave de PIN");
        c8(0, 0, 1, 0, 0, 80, 24);
        confere("C", "9", 15, "C8 com 24 bytes e AES");
        c8(1, 0, 0, 0, 0, 48, 0);
        confere("C", "9", 15, "C8 com dados vazios");
        c8(0, 0, 1, 0, 1, 80, 64);
        confere("C", "9", 22, "C8 com IV de 16 no 3DES");
        if (errors == erros_antes)
            $display("[tb_traduz] %0t ns: recusas conferidas", $time);

        // ---- 5. nada sobra no slot efemero ----------------------------------
        limpa(); poe(8'd17);
        console(CMD_KEY_INFO);
        if (st !== ST_BAD_PARAM) begin
            $display("[tb_traduz] FAIL: KEY_INFO(17) -> 0x%02h, o slot efemero nao esta vazio", st);
            errors = errors + 1;
        end else
            $display("[tb_traduz] slot efemero vazio depois dos C8 (KEY_INFO 17 -> BAD_PARAM)");

        if (errors == 0) $display("[tb_traduz] PASS");
        else             $display("[tb_traduz] FAIL: %0d erro(s)", errors);
        $finish;
    end

    initial begin
        #2000000000;     // 2 s
        $display("[tb_traduz] FAIL: timeout");
        $display("[tb_traduz] FAIL");
        $finish;
    end

endmodule
