-- =====================================================================
-- neorv32_wrapper.vhd -- configuracao do SoC NEORV32 para o HSM
--
-- Wrapper fino sobre neorv32_top. Existe por dois motivos:
--
--   1. neorv32_top tem ~130 generics, muitos deles do tipo boolean, e
--      portas de tipo customizado (trace_port_t). Instanciar isso direto
--      de Verilog e impraticavel. O proprio upstream resolve assim
--      (rtl/verilog/neorv32_verilog_wrapper.vhd).
--   2. Este arquivo passa a ser o LUGAR UNICO onde a configuracao do
--      processador esta escrita -- e num projeto de seguranca a lista do
--      que esta DESLIGADO importa tanto quanto a do que esta ligado.
--
-- O core externo fica intocado em third_party/neorv32 (submodulo fixado
-- na tag v1.13.3). Este wrapper e codigo proprio do projeto.
--
-- Portas em std_logic com conversao explicita: funciona tanto em VHDL-93
-- quanto em 2008, e evita depender do modo de compilacao da ferramenta.
-- =====================================================================

library ieee;
use ieee.std_logic_1164.all;

library neorv32;
use neorv32.neorv32_package.all;

entity neorv32_wrapper is
  port (
    clk_i       : in  std_logic;                     -- 100 MHz
    rstn_i      : in  std_logic;                     -- ativo baixo
    uart0_txd_o : out std_logic;
    uart0_rxd_i : in  std_logic;
    gpio_o      : out std_logic_vector(7 downto 0);
    gpio_i      : in  std_logic_vector(7 downto 0);
    -- SPI -- flash de configuracao (fase 4). O clock sai pela STARTUPE2
    -- no toplevel; aqui e so o sinal.
    spi_clk_o   : out std_logic;
    spi_dat_o   : out std_logic;
    spi_dat_i   : in  std_logic;
    spi_csn_o   : out std_logic;
    -- XBUS -- fase 9, etapa 9.2. Vai so ao decodificador (rtl/soc/xbus_dec.v),
    -- que mapeia o MAC e mais nada.
    xbus_adr_o  : out std_logic_vector(31 downto 0);
    xbus_dat_o  : out std_logic_vector(31 downto 0);
    xbus_tag_o  : out std_logic_vector(2 downto 0);
    xbus_we_o   : out std_logic;
    xbus_sel_o  : out std_logic_vector(3 downto 0);
    xbus_stb_o  : out std_logic;
    xbus_cyc_o  : out std_logic;
    xbus_dat_i  : in  std_logic_vector(31 downto 0);
    xbus_ack_i  : in  std_logic;
    xbus_err_i  : in  std_logic
  );
end entity;

architecture rtl of neorv32_wrapper is

  signal gpio_out_v : std_ulogic_vector(31 downto 0);
  signal gpio_in_v  : std_ulogic_vector(31 downto 0);
  signal spi_csn_v  : std_ulogic_vector(7 downto 0);
  signal spi_clk_u  : std_ulogic;
  signal spi_dat_u  : std_ulogic;
  signal xbus_adr_u : std_ulogic_vector(31 downto 0);
  signal xbus_dat_u : std_ulogic_vector(31 downto 0);
  signal xbus_tag_u : std_ulogic_vector(2 downto 0);
  signal xbus_sel_u : std_ulogic_vector(3 downto 0);
  signal xbus_we_u, xbus_stb_u, xbus_cyc_u : std_ulogic;

begin

  gpio_in_v(7 downto 0)  <= std_ulogic_vector(gpio_i);
  gpio_in_v(31 downto 8) <= (others => '0');
  gpio_o <= std_logic_vector(gpio_out_v(7 downto 0));

  -- So o CS0 tem dono: a flash. Os outros sete ficam sem pino.
  spi_csn_o <= std_logic(spi_csn_v(0));
  spi_clk_o <= std_logic(spi_clk_u);
  spi_dat_o <= std_logic(spi_dat_u);

  xbus_adr_o <= std_logic_vector(xbus_adr_u);
  xbus_dat_o <= std_logic_vector(xbus_dat_u);
  xbus_tag_o <= std_logic_vector(xbus_tag_u);
  xbus_sel_o <= std_logic_vector(xbus_sel_u);
  xbus_we_o  <= std_logic(xbus_we_u);
  xbus_stb_o <= std_logic(xbus_stb_u);
  xbus_cyc_o <= std_logic(xbus_cyc_u);

  u_neorv32: neorv32_top
  generic map (
    -- ---------------------------------------------------------------
    -- Geral
    -- ---------------------------------------------------------------
    -- Precisa bater com o clock real: o firmware deriva o divisor de
    -- baud daqui. Errar isto quebra a UART de um jeito que parece bug
    -- de protocolo.
    CLOCK_FREQUENCY  => 100_000_000,

    -- ---------------------------------------------------------------
    -- Boot
    -- ---------------------------------------------------------------
    -- 0 = bootloader interno (aceita upload de firmware pela UART)
    -- 2 = imagem embutida na IMEM, gravada junto com o bitstream
    --
    -- ESTA EM 2, e e assim que fica.
    --
    -- Com o bootloader ligado, qualquer um com acesso a UART reprograma o
    -- dispositivo e contorna a maquina de estados e a fronteira
    -- criptografica inteira -- num HSM de verdade e o problema de
    -- autenticidade de firmware. Ficou em 0 durante o entregavel 3 apenas
    -- porque nao havia firmware; agora ha.
    --
    -- Consequencia pratica: trocar o firmware exige regerar o bitstream.
    -- A imagem vem de fw/ (make image) e e substituida na lista de
    -- arquivos pelo build, sem tocar no submodulo -- ver doc/submodulos.md.
    --
    -- Para iterar rapido durante bring-up de bancada da para voltar a 0
    -- temporariamente e usar 'make exe' + upload pela UART. Nao commitar
    -- assim.
    BOOT_MODE_SELECT => 2,

    -- ---------------------------------------------------------------
    -- Debugger on-chip -- DESLIGADO, e nao e negociavel
    -- ---------------------------------------------------------------
    -- O OCD da acesso irrestrito de leitura e escrita a memoria via
    -- JTAG. Num dispositivo que guarda a LMK em BRAM, isso e um caminho
    -- direto de extracao de chave. E o generic mais importante do
    -- arquivo.
    OCD_EN           => false,

    -- ---------------------------------------------------------------
    -- ISA -- RV32IMC (PLANO secao 2)
    -- ---------------------------------------------------------------
    RISCV_ISA_C      => true,   -- comprimida: economiza IMEM
    RISCV_ISA_M      => true,   -- mul/div
    RISCV_ISA_Zicntr => true,   -- contadores base (cycle/instret):
                                -- timeouts e medida dos health tests

    -- As extensoes de cripto do RISC-V (Zkne/Zknd/Zknh) ficam
    -- DESLIGADAS de proposito. AES e SHA vao para o fabric como
    -- coprocessadores no CFS -- e isso e o objetivo do projeto, nao um
    -- detalhe de implementacao. Usar a instrucao pronta pularia
    -- exatamente a parte que se quer aprender.

    -- ---------------------------------------------------------------
    -- Tuning
    -- ---------------------------------------------------------------
    -- Barrel shifter: codigo de cripto em firmware (CMAC, HMAC, DRBG)
    -- e pesado em deslocamento. O shifter serial custa um ciclo por bit.
    CPU_FAST_SHIFT_EN => true,
    -- Multiplicador em DSP: desligado. Os 90 DSP48E1 estao reservados
    -- para o RSA de Montgomery da fase 7, e multiplicacao nao e caminho
    -- quente aqui.
    CPU_FAST_MUL_EN   => false,

    -- ---------------------------------------------------------------
    -- Memoria interna -- as chaves vivem aqui, e SO aqui
    -- ---------------------------------------------------------------
    IMEM_EN          => true,
    -- Fase 4: 16 -> 32 KB de IMEM e 8 -> 16 KB de DMEM. A IMEM estava em
    -- 90,7% ao fim da fase 3, e a persistencia e o log de auditoria nao
    -- cabiam; a DMEM ganha o buffer do registro persistente (~2,4 KB).
    -- Custa 6 BRAM36 a mais, de 50.
    -- Fase 8: 16 -> 32 KB de DMEM. Com a chave RSA em PKCS#8 o key block
    -- chega a 2512 caracteres, o limite de mensagem foi a 3072 bytes, e os
    -- tres buffers de mensagem passaram a custar 9 KB.
    -- Fase 7: 32 -> 64 KB de IMEM. O RSA deixou 2,7 KB livres, e o ECDSA
    -- nao cabia. Decisao do usuario, 2026-11-13.
    -- Fase 8: 64 -> 128 KB de IMEM. O DUKPT AES deixou 2,7 KB livres, e a
    -- etapa 8.9 nao cabia. O NEORV32 arredonda IMEM_SIZE para a potencia de
    -- 2 de cima (neorv32_top.vhd, imem_size_c): 96 KB daria 128 KB no
    -- hardware e 96 KB no linker. A ROM fisica, porem, tem o tamanho da
    -- IMAGEM arredondado (neorv32_imem_rom.vhd), e o resto espelha: so custa
    -- 16 BRAM36 a mais quando o firmware passar de 64 KB.
    -- Decisao do usuario, 2026-11-23.
    IMEM_SIZE        => 128*1024,
    DMEM_EN          => true,
    DMEM_SIZE        => 32*1024,

    -- ---------------------------------------------------------------
    -- Caches -- DESLIGADAS
    -- ---------------------------------------------------------------
    -- Duas razoes independentes, ambas suficientes:
    --   1. Inuteis: IMEM e DMEM ja sao BRAM on-chip, latencia 1 ciclo.
    --   2. Nocivas: cache introduz tempo de execucao dependente do dado,
    --      que e a base de ataque de canal lateral por temporizacao.
    ICACHE_EN        => false,
    DCACHE_EN        => false,

    -- ---------------------------------------------------------------
    -- Barramento externo -- LIGADO na fase 9, e so para o MAC
    -- ---------------------------------------------------------------
    -- Ate a fase 8 ficava desligado: sem XBUS nao havia caminho fisico
    -- para material de chave sair do die. A Ethernet precisa de um
    -- (decisao D1 do usuario, 2026-11-30, PLANO.md fase 9). O que limita o
    -- caminho e o decodificador, rtl/soc/xbus_dec.v: uma janela de 8 KB
    -- para o MAC, erro de barramento no resto, e erro em toda busca de
    -- instrucao. A DDR3 continua sem ligacao nenhuma.
    --
    -- O MAC nao e mestre de barramento (sem DMA): nao alcanca a DMEM.
    -- Timeout: o padrao (2048 ciclos); o decodificador responde todo
    -- pedido em um ciclo.
    XBUS_EN          => true,
    SMC_EN           => false,

    -- ---------------------------------------------------------------
    -- Perifericos
    -- ---------------------------------------------------------------
    IO_CLINT_EN      => true,   -- machine timer: timeouts do protocolo
    IO_UART0_EN      => true,   -- canal do hsmtool.py
    IO_UART0_RX_FIFO => 64,     -- folga para frames do protocolo
    IO_UART0_TX_FIFO => 64,
    IO_GPIO_NUM      => 8,      -- LEDs de estado + botoes de dual control

    -- ---------------------------------------------------------------
    -- CFS -- o coprocessador criptografico
    -- ---------------------------------------------------------------
    -- Aqui moram AES-256, SHA-256 e o DNA_PORT. O arquivo do upstream e
    -- um template de exemplo; o build compila rtl/crypto/neorv32_cfs.vhd
    -- no lugar dele, na mesma biblioteca -- sem patch e sem tocar em
    -- third_party/ (doc/submodulos.md, grau 2 da escada).
    --
    -- E o CFS, e nao o XBUS, justamente porque o XBUS esta desligado por
    -- decisao de seguranca: o coprocessador precisa estar DENTRO da
    -- fronteira criptografica, nao pendurado num barramento externo.
    IO_CFS_EN        => true,

    -- ---------------------------------------------------------------
    -- Ligados em fases seguintes -- listados para nao ficarem esquecidos
    -- ---------------------------------------------------------------
    -- IO_TRNG_EN : fase 2. neoTRNG. Ao ligar, manter IO_TRNG_NUM_RO
    --              pequeno (meia duzia) -- ver PLANO secao 3, cuidado
    --              termico com o array de osciladores em anel.
    -- PMP_*      : fase 3+. Separacao de privilegio para a fronteira
    --              criptografica.
    IO_TRNG_EN       => false,
    -- SPI: fase 4. A flash MT25QL128 -- a MESMA que guarda o bitstream --
    -- guarda a LMK, os slots embrulhados e o log de auditoria, a partir
    -- de 4 MB. O firmware recusa gravar abaixo disso (fw/src/flash.c).
    IO_SPI_EN        => true,
    IO_SPI_FIFO      => 1,
    PMP_NUM_REGIONS  => 0,

    -- Tracer: buffer de execucao. Desligado -- e observabilidade que
    -- nao queremos num dispositivo que guarda chave.
    IO_TRACER_EN     => false
  )
  port map (
    clk_i       => clk_i,
    rstn_i      => rstn_i,
    uart0_txd_o => uart0_txd_o,
    uart0_rxd_i => uart0_rxd_i,
    gpio_o      => gpio_out_v,
    gpio_i      => gpio_in_v,
    spi_clk_o   => spi_clk_u,
    spi_dat_o   => spi_dat_u,
    spi_dat_i   => std_ulogic(spi_dat_i),
    spi_csn_o   => spi_csn_v,
    xbus_adr_o  => xbus_adr_u,
    xbus_dat_o  => xbus_dat_u,
    xbus_cti_o  => open,
    xbus_tag_o  => xbus_tag_u,
    xbus_we_o   => xbus_we_u,
    xbus_sel_o  => xbus_sel_u,
    xbus_stb_o  => xbus_stb_u,
    xbus_cyc_o  => xbus_cyc_u,
    xbus_dat_i  => std_ulogic_vector(xbus_dat_i),
    xbus_ack_i  => std_ulogic(xbus_ack_i),
    xbus_err_i  => std_ulogic(xbus_err_i)
  );

end architecture;
