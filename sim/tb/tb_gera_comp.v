`timescale 1ns/1ps
//
// tb_gera_comp -- GEN_COMPONENT (0x83): o HSM sorteia o componente
//
// sim-timeout: 21600
//
// Item 9 de doc/ideia-console-comercial.md. Contra o firmware real no
// NEORV32, pelo console (UART).
//
//   1. sem os botoes: NOT_AUTHORIZED;
//   2. em UNINITIALIZED, so 'A' 32 (componente da LMK). Os outros pares e o
//      payload malformado sao BAD_PARAM, e a recusa NAO gasta o aperto: o
//      pedido certo logo depois, sem soltar, passa;
//   3. tres componentes da LMK gerados, cada um com aperto novo. Tem 32
//      bytes, nao e zero, e os tres diferem;
//   4. os tres carregados pelo LMK_LOAD_COMPONENT (0x20): o KCV de cada um e
//      o que o 0x83 devolveu, e o dispositivo vai a AUTHORIZED;
//   5. em AUTHORIZED: WRONG_STATE;
//   6. em OPERATIONAL: 'A' 32, 'A' 16, 'T' 16 e 'T' 24. O 3DES tem paridade
//      impar em todo byte. Cada componente entra no KEY_FROM_COMPONENTS
//      (0x2C) e o KCV e o mesmo; o 'T' 24 forma uma chave completa, com
//      dois componentes gerados, e ganha handle;
//   7. em OPERATIONAL, par invalido: BAD_PARAM;
//   8. o log: um registro 0x83 por pedido, com o algoritmo no argumento e o
//      resultado certo. O componente nunca entra no log: o registro tem um
//      byte de argumento so.
//
// ⚠ O QUE ESTE TESTE NAO PROVA: que o KCV esta certo. O componente e
// aleatorio, e o testbench nao tem AES nem 3DES para calcular o KCV por
// conta propria. Aqui se prova a CONCORDANCIA entre o KCV do 0x83 e o do
// 0x20/0x2C (funcoes de KCV ja cobertas por vetor oficial no tb_zeroize,
// tb_keystore e tb_kek3). A conta independente e do Python, na placa:
// host/regressao.py e `hsmtool.py comp-gen`, com a biblioteca cryptography.
//
module tb_gera_comp;

    localparam real BIT_NS = 1000000000.0 / 115200.0;

    // Ver tb_uart_frame: clock nominal reduzido so para encolher o divisor
    // do debounce. O clock real continua sendo o de 100 MHz.
    localparam integer TB_CLK_HZ     = 100_000;
    localparam real    BTN_SETTLE_NS = 1000000.0;

    localparam [7:0] CMD_GET_VERSION = 8'h02;
    localparam [7:0] CMD_LMK_LOAD    = 8'h20;
    localparam [7:0] CMD_SET_STATE   = 8'h26;
    localparam [7:0] CMD_COMPONENTS  = 8'h2C;
    localparam [7:0] CMD_AUDIT_READ  = 8'h2D;
    localparam [7:0] CMD_GEN_COMP    = 8'h83;

    localparam [7:0] ST_OK          = 8'h00;
    localparam [7:0] ST_BAD_PARAM   = 8'h11;
    localparam [7:0] ST_WRONG_STATE = 8'h20;
    localparam [7:0] ST_NOT_AUTH    = 8'h21;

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
    integer i, j, k, base;

    reg [7:0] resp [0:299];
    integer   resp_len;
    reg [7:0] st;

    reg [7:0] req_pl [0:63];
    integer   req_plen;

    // Os tres componentes da LMK e os KCVs que o 0x83 devolveu.
    reg [7:0] lmk_comp [0:2][0:31];
    reg [7:0] lmk_kcv  [0:2][0:2];

    // O ultimo componente gerado (ate 32 bytes) e o KCV dele.
    reg [7:0] comp [0:31];
    reg [7:0] kcv  [0:2];
    integer   comp_n;

    // Contagem do log.
    reg [31:0] seq, proximo, continuar;
    integer    log_ok_a, log_ok_t, log_bad, log_wrong, log_noauth;

    always #10 sys_clk = ~sys_clk;
    wire flash_csn, flash_mosi, flash_miso;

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
        .flash_hold_n_o ()
    );

    // Flash SPI (fase 4). O CCLK nao e porta do toplevel -- sai pela
    // STARTUPE2 --, entao o modelo o le por hierarquia.
    spi_flash_model flash (
        .sck  (dut.flash_sck),
        .csn  (flash_csn),
        .mosi (flash_mosi),
        .miso (flash_miso)
    );

    // ------------------------------------------------------------------
    // CRC32 IEEE 802.3 refletido -- implementacao independente do firmware
    // ------------------------------------------------------------------
    function [31:0] crc32_update;
        input [31:0] crc;
        input [7:0]  b;
        integer n;
        reg [31:0] c;
        begin
            c = crc ^ {24'd0, b};
            for (n = 0; n < 8; n = n + 1) begin
                if (c[0]) c = (c >> 1) ^ 32'hEDB88320;
                else      c = c >> 1;
            end
            crc32_update = c;
        end
    endfunction

    task uart_put(input [7:0] b);
        integer n;
        begin
            uart_rx = 1'b0;  #(BIT_NS);
            for (n = 0; n < 8; n = n + 1) begin
                uart_rx = b[n];  #(BIT_NS);
            end
            uart_rx = 1'b1;  #(BIT_NS);
        end
    endtask

    task uart_get(output [7:0] data);
        integer n;
        reg     valid;
        begin
            valid = 1'b0;
            while (!valid) begin
                @(negedge uart_tx);
                #(BIT_NS * 0.5);
                if (uart_tx === 1'b0) valid = 1'b1;
            end
            for (n = 0; n < 8; n = n + 1) begin
                #(BIT_NS);
                data[n] = uart_tx;
            end
            #(BIT_NS);
        end
    endtask

    // Pedido com payload em req_pl[0..req_plen-1]. Verilog-2001 nao passa
    // array por argumento de task; nao e elegancia, e a linguagem.
    task send_cmd_pl;
        input [7:0]  opcode;
        reg   [31:0] crc;
        reg   [15:0] len;
        integer      n;
        begin
            len = req_plen + 1;
            crc = 32'hFFFFFFFF;
            crc = crc32_update(crc, len[15:8]);
            crc = crc32_update(crc, len[7:0]);
            crc = crc32_update(crc, opcode);
            for (n = 0; n < req_plen; n = n + 1)
                crc = crc32_update(crc, req_pl[n]);
            crc = ~crc;

            uart_put(len[15:8]);
            uart_put(len[7:0]);
            uart_put(opcode);
            for (n = 0; n < req_plen; n = n + 1)
                uart_put(req_pl[n]);
            uart_put(crc[31:24]); uart_put(crc[23:16]);
            uart_put(crc[15:8]);  uart_put(crc[7:0]);
        end
    endtask

    task get_response;
        reg [15:0] len;
        reg [31:0] crc, crc_rx;
        reg [7:0]  b;
        integer    n;
        begin
            uart_get(b); len[15:8] = b;
            uart_get(b); len[7:0]  = b;

            crc = 32'hFFFFFFFF;
            crc = crc32_update(crc, len[15:8]);
            crc = crc32_update(crc, len[7:0]);

            resp_len = len;
            for (n = 0; n < len; n = n + 1) begin
                uart_get(b);
                if (n < 300) resp[n] = b;
                crc = crc32_update(crc, b);
            end
            crc = ~crc;

            uart_get(b); crc_rx[31:24] = b;
            uart_get(b); crc_rx[23:16] = b;
            uart_get(b); crc_rx[15:8]  = b;
            uart_get(b); crc_rx[7:0]   = b;

            if (crc !== crc_rx) begin
                $display("[tb_gera_comp] FAIL: CRC da resposta invalido");
                errors = errors + 1;
            end
            st = resp[0];
        end
    endtask

    task espera_status;
        input [8*24-1:0] nome;
        input [7:0]      esperado;
        begin
            if (st !== esperado) begin
                $display("[tb_gera_comp] FAIL: %0s -> status 0x%02h, esperado 0x%02h",
                         nome, st, esperado);
                errors = errors + 1;
            end
        end
    endtask

    // Botoes ATIVOS BAIXOS no pino: 0 = pressionado.
    task apertar; begin btn_a = 1'b0; btn_b = 1'b0; #(BTN_SETTLE_NS); end endtask
    task soltar;  begin btn_a = 1'b1; btn_b = 1'b1; #(BTN_SETTLE_NS); end endtask
    task aperto_novo; begin soltar(); apertar(); end endtask

    // GEN_COMPONENT sem mexer nos botoes. O status fica em `st`.
    task pede_gera;
        input [7:0] alg;
        input [7:0] n;
        begin
            req_pl[0] = alg; req_pl[1] = n; req_plen = 2;
            send_cmd_pl(CMD_GEN_COMP);
            get_response();
        end
    endtask

    // Gera um componente valido e o guarda em comp/kcv. Confere o
    // comprimento, que nao e zero, e a paridade impar do 3DES.
    task gera;
        input [7:0] alg;
        input [7:0] n;
        reg   [7:0] tudo_or;
        begin
            aperto_novo();
            pede_gera(alg, n);
            soltar();
            espera_status("GEN_COMPONENT", ST_OK);
            comp_n = n;
            if (st === ST_OK) begin
                if (resp_len !== 1 + n + 3) begin
                    $display("[tb_gera_comp] FAIL: %c %0d: resposta com %0d bytes, esperado %0d",
                             alg, n, resp_len - 1, n + 3);
                    errors = errors + 1;
                end
                tudo_or = 8'h00;
                for (k = 0; k < n; k = k + 1) begin
                    comp[k] = resp[1 + k];
                    tudo_or = tudo_or | resp[1 + k];
                    if ((alg == "T") && (^resp[1 + k] !== 1'b1)) begin
                        $display("[tb_gera_comp] FAIL: %c %0d: byte %0d = %02h sem paridade impar",
                                 alg, n, k, resp[1 + k]);
                        errors = errors + 1;
                    end
                end
                for (k = 0; k < 3; k = k + 1) kcv[k] = resp[1 + n + k];
                if (tudo_or === 8'h00) begin
                    $display("[tb_gera_comp] FAIL: %c %0d: componente zerado", alg, n);
                    errors = errors + 1;
                end
            end
        end
    endtask

    // KEY_FROM_COMPONENTS com o componente de `comp`. Confere que o KCV do
    // componente e o mesmo que o 0x83 devolveu.
    task forma;
        input [7:0] alg;
        input [7:0] n;
        input [7:0] total;
        input [8*2-1:0] uso;
        input [7:0] modo;
        begin
            req_pl[0] = n; req_pl[1] = total;
            req_pl[2] = uso[15:8]; req_pl[3] = uso[7:0];
            req_pl[4] = alg; req_pl[5] = modo; req_pl[6] = "E";
            for (k = 0; k < comp_n; k = k + 1) req_pl[7 + k] = comp[k];
            req_plen = 7 + comp_n;
            aperto_novo();
            send_cmd_pl(CMD_COMPONENTS);
            get_response();
            soltar();
            espera_status("KEY_FROM_COMPONENTS", ST_OK);
            if ((st === ST_OK) &&
                ((resp[1] !== kcv[0]) || (resp[2] !== kcv[1]) || (resp[3] !== kcv[2]))) begin
                $display("[tb_gera_comp] FAIL: %c %0d: KCV no 0x2C %02h%02h%02h, no 0x83 %02h%02h%02h",
                         alg, comp_n, resp[1], resp[2], resp[3], kcv[0], kcv[1], kcv[2]);
                errors = errors + 1;
            end
        end
    endtask

    // ------------------------------------------------------------------
    initial begin
        // 3 s simulados. Com 1 s, o tempo acabou depois do passo 6: o
        // autoteste de primeiro uso do 3DES e do AES-128 roda na simulacao.
        #(3000000000.0);
        $display("[tb_gera_comp] FAIL: timeout");
        $display("[tb_gera_comp] FAIL");
        $finish;
    end

    initial begin
        $display("[tb_gera_comp] inicio");

        #200;
        rst_n = 1'b1;

        wait ((led[1] === 1'b0) || (led[4] === 1'b0));
        #1000;
        if (led[4] === 1'b0) begin
            $display("[tb_gera_comp] FAIL: o POST reprovou no boot");
            $display("[tb_gera_comp] FAIL");
            $finish;
        end
        $display("[tb_gera_comp] POST verde em %.2f ms", $realtime / 1000000.0);

        // GET_VERSION: prova que o laco principal roda (ver tb_zeroize).
        req_plen = 0;
        send_cmd_pl(CMD_GET_VERSION);
        get_response();
        if ((st !== ST_OK) || (resp[4] !== 8'd0)) begin
            $display("[tb_gera_comp] FAIL: esperado UNINITIALIZED (st=0x%02h, estado=%0d)",
                     st, resp[4]);
            errors = errors + 1;
        end

        // ---- 1. sem os botoes -------------------------------------------
        pede_gera("A", 8'd32);
        espera_status("sem botoes", ST_NOT_AUTH);
        if (resp_len !== 1) begin
            $display("[tb_gera_comp] FAIL: NOT_AUTHORIZED com %0d bytes de payload", resp_len - 1);
            errors = errors + 1;
        end

        // ---- 2. pares invalidos em UNINITIALIZED, sem gastar o aperto ----
        erros_antes = errors;
        aperto_novo();
        pede_gera("T", 8'd16);
        espera_status("UNINIT T 16", ST_BAD_PARAM);
        pede_gera("A", 8'd16);
        espera_status("UNINIT A 16", ST_BAD_PARAM);
        req_pl[0] = "A"; req_plen = 1;
        send_cmd_pl(CMD_GEN_COMP);
        get_response();
        espera_status("payload de 1 byte", ST_BAD_PARAM);
        // SEM soltar: o mesmo aperto tem de valer.
        pede_gera("A", 8'd32);
        espera_status("UNINIT A 32 mesmo aperto", ST_OK);
        soltar();
        for (k = 0; k < 32; k = k + 1) lmk_comp[0][k] = resp[1 + k];
        for (k = 0; k < 3; k = k + 1)  lmk_kcv[0][k]  = resp[33 + k];
        if (errors == erros_antes)
            $display("[tb_gera_comp] UNINITIALIZED: so A 32; tres recusas sem gastar o aperto");

        // ---- 3. os outros dois componentes da LMK ------------------------
        erros_antes = errors;
        for (i = 1; i < 3; i = i + 1) begin
            gera("A", 8'd32);
            for (k = 0; k < 32; k = k + 1) lmk_comp[i][k] = comp[k];
            for (k = 0; k < 3; k = k + 1)  lmk_kcv[i][k]  = kcv[k];
        end
        for (i = 0; i < 3; i = i + 1) begin
            j = 0;
            for (k = 0; k < 32; k = k + 1)
                if (lmk_comp[i][k] !== lmk_comp[(i + 1) % 3][k]) j = 1;
            if (j == 0) begin
                $display("[tb_gera_comp] FAIL: componentes %0d e %0d iguais", i, (i + 1) % 3);
                errors = errors + 1;
            end
        end
        if (errors == erros_antes)
            $display("[tb_gera_comp] tres componentes da LMK gerados, diferentes entre si");

        // ---- 4. carregados pelo 0x20 --------------------------------------
        erros_antes = errors;
        for (i = 0; i < 3; i = i + 1) begin
            req_pl[0] = i[7:0];
            for (k = 0; k < 32; k = k + 1) req_pl[1 + k] = lmk_comp[i][k];
            req_plen = 33;
            aperto_novo();
            send_cmd_pl(CMD_LMK_LOAD);
            get_response();
            soltar();
            espera_status("LMK_LOAD", ST_OK);
            if ((resp[1] !== lmk_kcv[i][0]) || (resp[2] !== lmk_kcv[i][1]) ||
                (resp[3] !== lmk_kcv[i][2])) begin
                $display("[tb_gera_comp] FAIL: componente %0d: KCV no 0x20 %02h%02h%02h, no 0x83 %02h%02h%02h",
                         i, resp[1], resp[2], resp[3],
                         lmk_kcv[i][0], lmk_kcv[i][1], lmk_kcv[i][2]);
                errors = errors + 1;
            end
        end
        if (resp[5] !== 8'd1) begin
            $display("[tb_gera_comp] FAIL: estado %0d depois da LMK, esperado AUTHORIZED", resp[5]);
            errors = errors + 1;
        end
        if (errors == erros_antes)
            $display("[tb_gera_comp] LMK formada pelo 0x20, KCVs iguais aos do 0x83; AUTHORIZED");

        // ---- 5. AUTHORIZED ------------------------------------------------
        aperto_novo();
        pede_gera("A", 8'd32);
        espera_status("AUTHORIZED", ST_WRONG_STATE);
        // O aperto nao foi gasto: a mascara recusou antes do handler.
        req_pl[0] = 8'd2; req_plen = 1;
        send_cmd_pl(CMD_SET_STATE);
        get_response();
        soltar();
        espera_status("SET_STATE", ST_OK);

        // ---- 6. OPERATIONAL -----------------------------------------------
        erros_antes = errors;
        gera("A", 8'd32);  forma("A", 8'd0, 8'd2, "K0", "B");
        gera("A", 8'd16);  forma("A", 8'd0, 8'd2, "B0", "X");
        gera("T", 8'd16);  forma("T", 8'd0, 8'd2, "K0", "B");
        gera("T", 8'd24);  forma("T", 8'd0, 8'd2, "K0", "B");
        gera("T", 8'd24);  forma("T", 8'd1, 8'd2, "K0", "B");
        if (resp[6] === 8'd0) begin
            $display("[tb_gera_comp] FAIL: a chave 3DES tripla nao ganhou handle (%0d de %0d)",
                     resp[4], resp[5]);
            errors = errors + 1;
        end
        if (errors == erros_antes)
            $display("[tb_gera_comp] OPERATIONAL: A 32, A 16, T 16, T 24 com KCV igual ao do 0x2C; chave 3DES formada no handle %0d",
                     resp[6]);

        // ---- 7. par invalido em OPERATIONAL --------------------------------
        aperto_novo();
        pede_gera("T", 8'd32);
        espera_status("OPER T 32", ST_BAD_PARAM);
        pede_gera("X", 8'd16);
        espera_status("OPER X 16", ST_BAD_PARAM);
        soltar();

        // ---- 8. o log -------------------------------------------------------
        erros_antes = errors;
        log_ok_a = 0; log_ok_t = 0; log_bad = 0; log_wrong = 0; log_noauth = 0;
        seq = 0;
        proximo = 1;
        while (seq < proximo) begin
            req_pl[0] = seq[31:24]; req_pl[1] = seq[23:16];
            req_pl[2] = seq[15:8];  req_pl[3] = seq[7:0];
            req_plen = 4;
            send_cmd_pl(CMD_AUDIT_READ);
            get_response();
            if (st !== ST_OK) begin
                $display("[tb_gera_comp] FAIL: AUDIT_READ -> 0x%02h", st);
                errors = errors + 1;
                proximo = 0;
            end else begin
                proximo   = {resp[1], resp[2], resp[3], resp[4]};
                continuar = {resp[5], resp[6], resp[7], resp[8]};
                for (j = 0; j < (resp_len - 9) / 16; j = j + 1) begin
                    base = 9 + j * 16;
                    if (resp[base+4] === CMD_GEN_COMP) begin
                        case (resp[base+7])
                            ST_OK: begin
                                if (resp[base+6] === "A")      log_ok_a = log_ok_a + 1;
                                else if (resp[base+6] === "T") log_ok_t = log_ok_t + 1;
                                else begin
                                    $display("[tb_gera_comp] FAIL: registro 0x83 com argumento %02h",
                                             resp[base+6]);
                                    errors = errors + 1;
                                end
                            end
                            ST_BAD_PARAM:   log_bad    = log_bad + 1;
                            ST_WRONG_STATE: log_wrong  = log_wrong + 1;
                            ST_NOT_AUTH:    log_noauth = log_noauth + 1;
                            default: begin
                                $display("[tb_gera_comp] FAIL: registro 0x83 com resultado %02h",
                                         resp[base+7]);
                                errors = errors + 1;
                            end
                        endcase
                    end
                end
                seq = continuar;
            end
        end
        // A: 3 da LMK + A 32 + A 16. T: T 16 + duas T 24.
        // BAD_PARAM: 3 em UNINITIALIZED + 2 em OPERATIONAL.
        if ((log_ok_a != 5) || (log_ok_t != 3) || (log_bad != 5) ||
            (log_wrong != 1) || (log_noauth != 1)) begin
            $display("[tb_gera_comp] FAIL: log com A=%0d T=%0d BAD=%0d WRONG=%0d NOAUTH=%0d, esperado 5 3 5 1 1",
                     log_ok_a, log_ok_t, log_bad, log_wrong, log_noauth);
            errors = errors + 1;
        end
        if (errors == erros_antes)
            $display("[tb_gera_comp] log: 15 registros 0x83, com o algoritmo e o resultado");

        if (errors == 0)
            $display("[tb_gera_comp] PASS");
        else
            $display("[tb_gera_comp] FAIL: %0d erro(s)", errors);

        $finish;
    end

endmodule
