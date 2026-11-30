`timescale 1ns/1ps
//
// eth_mdio -- mestre MDIO (IEEE 802.3 clausula 22) para o PHY RTL8211EG.
//
// Uma operacao por vez: start_i com read_i, phy_i, reg_i e wdata_i; busy_o
// fica em 1 ate o quadro terminar; numa leitura, rdata_o vale quando busy_o
// cai.
//
// Quadro de 64 bits, mais significativo primeiro:
//   32 x '1'  preambulo
//   01        inicio
//   01 / 10   escrita / leitura
//   5 bits    endereco do PHY
//   5 bits    registrador
//   10 / Z0   turnaround: na escrita o mestre manda "10"; na leitura solta a
//             linha e o PHY responde com 0
//   16 bits   dado
//
// Tempos (datasheet do RTL8211E/EG Rev. 1.4, tabela 55): MDC com periodo de
// no minimo 400 ns e pulsos de 160 ns; MDIO com 10 ns de setup e de hold em
// torno da borda de subida; o PHY entrega o dado ate 300 ns depois da borda
// de subida.
//
// Aqui: o mestre muda o MDIO no comeco da fase baixa do MDC (logo depois da
// borda de descida), e le no fim da fase baixa (logo antes da borda de
// subida). Com HALF = 25 a 100 MHz o MDC tem 500 ns: o dado do PHY e lido
// 500 ns depois da borda em que ele o pos, contra 300 ns do datasheet.
//
// A linha MDIO e bidirecional no pino: mdio_o / mdio_oe_o / mdio_i vao a um
// IOBUF no topo. Com oe em 0, o resistor de 1,5k da placa leva a linha a 1.
//
module eth_mdio #(
    parameter integer HALF = 25          // ciclos de clk em cada metade do MDC
)(
    input  wire        clk_i,
    input  wire        rst_n_i,          // sincrono, ativo baixo

    input  wire        start_i,          // pulso de 1 ciclo; ignorado se busy_o
    input  wire        read_i,           // 1 = leitura, 0 = escrita
    input  wire [4:0]  phy_i,
    input  wire [4:0]  reg_i,
    input  wire [15:0] wdata_i,
    output reg  [15:0] rdata_o,
    output wire        busy_o,

    output reg         mdc_o,
    output reg         mdio_o,
    output reg         mdio_oe_o,
    input  wire        mdio_i
);

    // 63 bits depois do primeiro; o primeiro sai junto com o start.
    reg [63:0] sr;          // bits a enviar, o proximo em sr[63]
    reg [63:0] oe_sr;       // 1 = o mestre dirige o bit correspondente
    reg [6:0]  nbits;       // bits que faltam, contando o que esta na linha
    reg [7:0]  cnt;         // posicao dentro do periodo do MDC
    reg        ativo;
    reg        leitura;
    reg [15:0] rx;

    assign busy_o = ativo;

    // sincronizador do MDIO de entrada: o PHY o muda pelo MDC, que e lento
    // perto do clk; dois estagios bastam para metaestabilidade.
    reg [1:0] mdio_sync;
    always @(posedge clk_i) mdio_sync <= {mdio_sync[0], mdio_i};

    always @(posedge clk_i) begin
        if (!rst_n_i) begin
            ativo     <= 1'b0;
            mdc_o     <= 1'b0;
            mdio_o    <= 1'b1;
            mdio_oe_o <= 1'b0;
            cnt       <= 8'd0;
            nbits     <= 7'd0;
            sr        <= 64'd0;
            oe_sr     <= 64'd0;
            leitura   <= 1'b0;
            rx        <= 16'd0;
            rdata_o   <= 16'd0;
        end else if (!ativo) begin
            mdc_o     <= 1'b0;
            mdio_oe_o <= 1'b0;
            mdio_o    <= 1'b1;
            if (start_i) begin
                leitura <= read_i;
                // ST=01, OP=01 (escrita) ou 10 (leitura)
                sr <= {32'hFFFF_FFFF, 2'b01,
                       (read_i ? 2'b10 : 2'b01), phy_i, reg_i,
                       (read_i ? 2'b11 : 2'b10),
                       (read_i ? 16'hFFFF : wdata_i)};
                // leitura: o mestre dirige os 46 primeiros bits e solta o resto
                oe_sr <= read_i ? {{46{1'b1}}, 18'd0} : {64{1'b1}};
                nbits <= 7'd64;
                cnt   <= 8'd0;
                ativo <= 1'b1;
            end
        end else begin
            if (cnt == 8'd0) begin
                // comeco da fase baixa: poe o proximo bit na linha
                mdc_o     <= 1'b0;
                mdio_o    <= sr[63];
                mdio_oe_o <= oe_sr[63];
                sr        <= {sr[62:0], 1'b1};
                oe_sr     <= {oe_sr[62:0], 1'b0};
            end
            if (cnt == HALF - 1) begin
                // fim da fase baixa: le (so importa nos 16 bits de dado da leitura)
                if (leitura && nbits <= 7'd16)
                    rx <= {rx[14:0], mdio_sync[1]};
            end
            if (cnt == HALF) begin
                mdc_o <= 1'b1;                  // borda de subida: o PHY amostra
            end
            if (cnt == 2*HALF - 1) begin
                cnt <= 8'd0;
                if (nbits == 7'd1) begin
                    ativo     <= 1'b0;
                    mdc_o     <= 1'b0;
                    mdio_oe_o <= 1'b0;
                    if (leitura) rdata_o <= rx;
                end
                nbits <= nbits - 7'd1;
            end else begin
                cnt <= cnt + 8'd1;
            end
        end
    end

endmodule
