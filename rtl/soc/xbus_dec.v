`timescale 1ns/1ps
//
// xbus_dec -- decodificador do barramento externo (XBUS) do NEORV32
// (fase 9, etapa 9.2).
//
// Ate a fase 8 o XBUS estava desligado: sem ele nao havia caminho fisico
// para fora do SoC. A Ethernet precisa de um. Este modulo e o que impede o
// caminho de virar "qualquer coisa":
//
//   1. Mapeia UMA janela, de 8 KB em BASE, para o MAC (eth_mac_regs). Todo
//      outro endereco que cair no XBUS responde erro de barramento, e a
//      CPU toma uma excecao de acesso. A DDR3 da placa nao esta ligada a
//      nada: nao ha endereco que a alcance.
//   2. Busca de instrucao no XBUS responde erro, qualquer que seja o
//      endereco (tag[2] = 1 na busca, neorv32_xbus.vhd). Um quadro que
//      chegou pela rede fica no buffer de recepcao, dentro da janela; sem
//      esta regra, um salto para la executaria o que a rede mandou.
//
// Protocolo do lado da CPU (neorv32_xbus.vhd, Wishbone classico): stb dura
// um ciclo, cyc fica alto ate ack ou err. Cada pedido recebe exatamente uma
// resposta, um ciclo depois.
//
module xbus_dec #(
    parameter [31:0] BASE = 32'hF000_0000    // alinhado a 8 KB
)(
    input  wire        clk_i,
    input  wire        rst_n_i,

    // do NEORV32
    input  wire [31:0] adr_i,
    input  wire [31:0] dat_i,
    input  wire [2:0]  tag_i,
    input  wire        we_i,
    input  wire [3:0]  sel_i,
    input  wire        stb_i,
    input  wire        cyc_i,
    output wire [31:0] dat_o,
    output wire        ack_o,
    output reg         err_o,

    // para o MAC
    output wire        eth_stb_o,
    output wire        eth_we_o,
    output wire [12:0] eth_adr_o,
    output wire [3:0]  eth_sel_o,
    output wire [31:0] eth_dat_o,
    input  wire        eth_ack_i,
    input  wire [31:0] eth_dat_i
);

    wire busca  = tag_i[2];
    wire janela = (adr_i[31:13] == BASE[31:13]);
    wire acerta = janela & ~busca;

    assign eth_stb_o = stb_i & acerta;
    assign eth_we_o  = we_i;
    assign eth_adr_o = adr_i[12:0];
    assign eth_sel_o = sel_i;
    assign eth_dat_o = dat_i;

    assign ack_o = eth_ack_i;
    assign dat_o = eth_dat_i;

    always @(posedge clk_i) begin
        if (!rst_n_i) err_o <= 1'b0;
        else          err_o <= stb_i & ~acerta;
    end

    wire _unused = &{1'b0, cyc_i, 1'b0};

endmodule
