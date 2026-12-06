`timescale 1ns/1ps
//
// tb_trng_coleta -- o firmware de teste da coleta de amostras brutas
//
// sim-firmware: HSM_TESTE_TRNG=2
//
// Roda o FIRMWARE DE TESTE (make HSM_TESTE_TRNG=2, ver fw/Makefile e
// fw/src/trng_coleta.c): depois do boot ele escreve dois retratos de 1024
// amostras brutas seguidos ("s") e dois tirados logo depois de religar a
// fonte ("r"). A coleta da placa (N = 1000) alimenta a estimativa de
// entropia da SP 800-90B; se uma linha nao for o retrato que o hardware
// congelou, ou vier com a ordem dos bits trocada, a estimativa mede outra
// coisa. Por isso o testbench le o registrador do retrato (snap_sr) no
// instante em que ele fica pronto e exige a linha igual, bit a bit.
//
// Confere tambem que cada linha "r" vem de um retrato tirado depois de a
// fonte ser desligada (trng_en caiu entre um retrato e o seguinte).
//
module tb_trng_coleta;

    localparam real BIT_NS = 1000000000.0 / 115200.0;
    localparam integer TB_CLK_HZ = 100_000;
    localparam integer N = 2;

    reg  sys_clk = 1'b0;
    reg  rst_n   = 1'b0;
    reg  uart_rx = 1'b1;
    wire uart_tx;
    wire [4:0] led;
    wire [7:0] seg;
    wire [2:0] seg_an;

    always #10 sys_clk = ~sys_clk;
    wire flash_csn, flash_mosi, flash_miso;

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
        .flash_hold_n_o ()
    );

    spi_flash_model flash (
        .sck  (dut.flash_sck),
        .csn  (flash_csn),
        .mosi (flash_mosi),
        .miso (flash_miso)
    );

    // ---- os retratos que o hardware congelou, na ordem ----
    `define CORE dut.u_soc.u_neorv32.io_system.neorv32_cfs_enabled.neorv32_cfs_inst.u_core
    reg [1023:0] retrato [0:63];
    reg          religada [0:63];   // a fonte caiu antes deste retrato?
    integer      n_retratos = 0;
    reg          caiu = 1'b0;

    always @(negedge `CORE.trng_en) caiu = 1'b1;
    always @(posedge `CORE.snap_ready) begin
        if (n_retratos < 64) begin
            retrato[n_retratos]  = `CORE.snap_sr;
            religada[n_retratos] = caiu;
        end
        caiu = 1'b0;
        n_retratos = n_retratos + 1;
    end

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

    // Uma linha da UART, sem o \r\n, em linha (ate 300 caracteres).
    reg [8*300-1:0] linha;
    integer         tam;
    task le_linha;
        reg [7:0] c;
        begin
            linha = 0;
            tam   = 0;
            uart_get(c);
            while (c != 8'h0A) begin
                if (c != 8'h0D) begin
                    linha = {linha[8*299-1:0], c};
                    tam   = tam + 1;
                end
                uart_get(c);
            end
        end
    endtask

    // Os 256 hexas do fim da linha, de volta a 1024 bits.
    function [3:0] nib(input [7:0] c);
        nib = (c >= "a") ? (c - "a" + 4'd10) : (c - "0");
    endfunction
    function [1023:0] bits_da_linha(input [8*300-1:0] l);
        integer k;
        begin
            bits_da_linha = 0;
            for (k = 0; k < 256; k = k + 1)
                bits_da_linha[4*k +: 4] = nib(l[8*k +: 8]);
        end
    endfunction

    integer errors = 0;
    integer k, j, idx, uns;   // k: dentro de confere; j: o laco de fora
    reg [7:0] st;
    reg [1023:0] veio;

    initial begin
        #2000000000;                    // 2 s
        $display("[tb_trng_coleta] FAIL: timeout");
        $finish;
    end

    task confere(input [7:0] tipo, input integer i, input exige_religada);
        begin
            le_linha();
            if (tam != 258 || linha[8*257 +: 8] != tipo || linha[8*256 +: 8] != " ") begin
                $display("[tb_trng_coleta] FAIL: linha %0d '%0s' (%0d caracteres)", idx, linha, tam);
                errors = errors + 1;
            end else begin
                veio = bits_da_linha(linha);
                // A linha idx e o retrato idx + 1: o retrato 0 e o do teste
                // de partida, no POST. Contar, e nao "o ultimo": o firmware
                // tira o retrato seguinte enquanto o \n ainda sai da UART.
                if (n_retratos < idx + 2 || veio !== retrato[idx + 1]) begin
                    $display("[tb_trng_coleta] FAIL: linha %0d difere do retrato %0d do hardware", idx, idx + 1);
                    errors = errors + 1;
                end else if (religada[idx + 1] !== exige_religada) begin
                    $display("[tb_trng_coleta] FAIL: linha %0d, fonte religada = %0b", idx, religada[idx + 1]);
                    errors = errors + 1;
                end else begin
                    uns = 0;
                    for (k = 0; k < 1024; k = k + 1) uns = uns + veio[k];
                    $display("[tb_trng_coleta] linha %0s %0d = retrato %0d, %0d uns em 1024", tipo, i, idx + 1, uns);
                    if (uns == 0 || uns == 1024) begin
                        $display("[tb_trng_coleta] FAIL: retrato constante");
                        errors = errors + 1;
                    end
                end
            end
            idx = idx + 1;
        end
    endtask

    initial begin
        $display("[tb_trng_coleta] inicio");
        #200;
        rst_n = 1'b1;
        idx = 0;

        le_linha();
        if (linha[8*12-1:0] != "[trng] seq 2") begin
            $display("[tb_trng_coleta] FAIL: cabecalho '%0s'", linha);
            errors = errors + 1;
        end
        for (j = 0; j < N; j = j + 1) confere("s", j, 1'b0);

        le_linha();
        if (linha[8*12-1:0] != "[trng] rst 2") begin
            $display("[tb_trng_coleta] FAIL: cabecalho '%0s'", linha);
            errors = errors + 1;
        end
        for (j = 0; j < N; j = j + 1) confere("r", j, 1'b1);

        le_linha();
        $display("[tb_trng_coleta] %0s", linha);
        st = {nib(linha[15:8]), nib(linha[7:0])};
        // Exige ligada (0x01), retrato pronto (0x10) e partida ok (0x20);
        // recusa RCT (0x40) e APT (0x80) retidos. Os outros bits variam.
        if (linha[8*16-1:8*2] != "[trng] status " || (st & 8'hF1) != 8'h31) begin
            $display("[tb_trng_coleta] FAIL: status inesperado");
            errors = errors + 1;
        end
        le_linha();
        if (linha[8*10-1:0] != "[trng] fim") begin
            $display("[tb_trng_coleta] FAIL: fim '%0s'", linha);
            errors = errors + 1;
        end
        if (led[4] === 1'b0) begin
            $display("[tb_trng_coleta] FAIL: o POST reprovou");
            errors = errors + 1;
        end

        if (errors == 0) $display("[tb_trng_coleta] PASS");
        else             $display("[tb_trng_coleta] FAIL: %0d erro(s)", errors);
        $finish;
    end

endmodule
