# Firmware do HSM. Usa a infraestrutura de build do NEORV32.
#
#   make image   -> neorv32_imem_image.vhd  (embutido no bitstream)
#   make exe     -> neorv32_exe.bin         (upload pelo bootloader)
#   make clean_all
#
# NAO usar 'make install' nem 'make all': o alvo install copia a imagem para
# dentro de third_party/neorv32/rtl/core/, sujando o submodulo. Ver
# doc/submodulos.md. O build da FPGA substitui o arquivo na lista, sem tocar
# no submodulo.

NEORV32_HOME ?= ../third_party/neorv32

# O NEORV32 assume o toolchain xPack (riscv-none-elf-). No Debian/Ubuntu o
# pacote gcc-riscv64-unknown-elf instala com outro prefixo. Sobrescrever com:
#   make RISCV_PREFIX=riscv-none-elf- image
RISCV_PREFIX ?= riscv64-unknown-elf-

# DEPENDENCIAS DE PACOTE (Debian/Ubuntu):
#   gcc-riscv64-unknown-elf        compilador
#   picolibc-riscv64-unknown-elf   biblioteca C
#
# O compilador sozinho nao basta: ele fornece apenas os headers freestanding
# (stdint, stdbool, stddef, stdarg), e neorv32.h precisa de inttypes.h,
# stdlib.h, stdio.h, string.h, fcntl.h e unistd.h. Nao ha libnewlib para
# RISC-V nos repositorios; picolibc e o equivalente.
#
# Nosso codigo em si nao usa libc nenhuma -- a dependencia vem do header do
# NEORV32.

# Precisa casar com o wrapper: RISCV_ISA_C + RISCV_ISA_M + Zicntr.
# Compilar para uma ISA maior que a sintetizada da instrucao ilegal em
# tempo de execucao -- e o tipo de erro que so aparece no caminho raro.
MARCH ?= rv32imc_zicsr_zifencei
MABI  ?= ilp32

# -Os: a IMEM tem 16 KB. Tamanho importa mais que velocidade aqui.
EFFORT ?= -Os

APP_SRC = $(wildcard ./src/*.c)
APP_INC = -I ./include

# ---------------------------------------------------------------------
# Excluir os syscall stubs da newlib
#
# neorv32_newlib.c sao 359 linhas de _open/_read/_write/_sbrk/_exit etc.,
# necessarias so para quem usa printf, malloc ou arquivos. Este firmware
# nao usa nada disso: lacos explicitos, wipe() proprio, sem alocacao
# dinamica (CLAUDE.md).
#
# Alem de desnecessario, o arquivo nao compila contra a picolibc: ele
# declara 'extern int errno' enquanto a picolibc declara errno como
# thread-local. O NEORV32 tem a newlib como alvo, nao a picolibc.
#
# Excluir e CONFIGURACAO, nao modificacao do core -- degrau 0 da escada de
# doc/submodulos.md, sem patch e sem tocar em third_party/. O 'override' e
# necessario porque common.mk reatribui CORE_SRC com '=' e venceria uma
# atribuicao simples feita aqui.
#
# Se algum dia o firmware precisar de libc de verdade, a saida certa NAO e
# reincluir este arquivo com um patch: e trocar para o toolchain xPack
# (riscv-none-elf-gcc), que embute a newlib e e o que o upstream testa.
# ---------------------------------------------------------------------
override CORE_SRC = \
    $(filter-out %/neorv32_newlib.c, $(wildcard $(NEORV32_HOME)/sw/lib/source/*.c)) \
    $(NEORV32_HOME)/sw/common/crt0.S

# -Wall -Wextra por padrao no codigo proprio. Num parser que processa
# entrada arbitraria do host, warning ignorado costuma ser bug de limite.
USER_FLAGS += -Wall -Wextra -Werror

# Tamanhos de memoria -- PRECISAM bater com IMEM_SIZE e DMEM_SIZE em
# rtl/soc/neorv32_wrapper.vhd. O linker do NEORV32 assume 16 KB / 8 KB se
# nada for dito, e um binario maior que isso nao linka; um MENOR que a
# memoria real so desperdica -- mas a DMEM menor faria a pilha nascer no
# meio da RAM, longe do fim. Fase 4: 32 KB / 16 KB. Fase 7: 64 KB / 16 KB.
# Fase 8: 64 KB / 32 KB, e depois 128 KB / 32 KB (2026-11-23).
USER_FLAGS += -Wl,--defsym,__neorv32_rom_size=128k
USER_FLAGS += -Wl,--defsym,__neorv32_ram_size=32k

# O gcc do Debian nao acha a picolibc sozinho: ela vive fora do sysroot do
# compilador e so entra pelo arquivo de specs. Sem isto, neorv32.h falha em
# <inttypes.h>. Com o toolchain xPack (que ja embute newlib) isto e
# desnecessario -- deixar vazio nesse caso:
#   make PICOLIBC_SPECS= image
PICOLIBC_SPECS ?= --specs=picolibc.specs
USER_FLAGS += $(PICOLIBC_SPECS)

# ---------------------------------------------------------------------
# Build de DIAGNOSTICO de bancada -- make HSM_DIAG=1 image
#
# Faz o firmware anunciar por onde passou durante o boot, em vez de
# apenas travar. Existe porque "D2 apagado" diz que main() nao chegou ao
# laco, mas nao diz ONDE parou -- e sem isso a busca vira adivinhacao.
#
# NAO E BUILD DE PRODUCAO, e a diferenca nao e estetica: o dispositivo de
# producao e MUDO ate ser perguntado, e um HSM que narra o proprio boot
# entrega informacao de estado interno a quem so encostou um terminal na
# porta. Aqui isso e aceitavel porque nao ha chave nenhuma no dispositivo
# nesta fase; deixaria de ser no minuto em que houver.
#
# Por isso e um flag de compilacao e nao um comando: nao existe caminho
# em tempo de execucao que ligue esse modo numa placa de producao.
# ---------------------------------------------------------------------
ifdef HSM_DIAG
USER_FLAGS += -DHSM_DIAG
endif

# Build de TESTE do Miller-Rabin -- make HSM_TESTE_MR=1 image
#
# Depois do boot, roda o teste de primalidade sobre os candidatos do KAT do
# CAVP (fw/include/kat_mr.h) e escreve o resultado na UART. Existe porque a
# geracao de chave nao tem como ser simulada de ponta a ponta (a busca de
# primos leva segundos), e o Miller-Rabin nao tem comando proprio. NAO E
# BUILD DE PRODUCAO, pelo mesmo motivo do HSM_DIAG. Quem o usa e o
# tb_rsa_mr, pela diretiva sim-firmware.
ifdef HSM_TESTE_MR
USER_FLAGS += -DHSM_TESTE_MR
endif

# Build de TESTE da Ethernet -- make HSM_TESTE_ETH=1 image
#
# Depois do boot, prova o decodificador do XBUS pela CPU, espera o link, e
# acrescenta ao laco principal um eco de quadros com EtherType 0x88B5
# (fw/src/eth_teste.c). NAO E BUILD DE PRODUCAO, pelo mesmo motivo do
# HSM_DIAG. Quem o usa e o tb_eth_soc, pela diretiva sim-firmware, e a
# bancada, com o scripts/eth_diag.py.
ifdef HSM_TESTE_ETH
USER_FLAGS += -DHSM_TESTE_ETH
endif

# Build de TESTE da coleta de amostras brutas -- make HSM_TESTE_TRNG=N image
#
# Depois do boot, escreve na UART N retratos de 1024 amostras BRUTAS da
# fonte de ruido, e N retratos tirados logo depois de religar a fonte
# (fw/src/trng_coleta.c). Existe para estimar a entropia pela SP 800-90B.
# NAO E BUILD DE PRODUCAO: a amostra bruta atravessa a fronteira. Quem o usa
# e o tb_trng_coleta (N pequeno), pela diretiva sim-firmware, e a bancada,
# com N = 1000 e o scripts/trng_coleta.py.
ifdef HSM_TESTE_TRNG
USER_FLAGS += -DHSM_TESTE_TRNG=$(HSM_TESTE_TRNG)
endif

# ---------------------------------------------------------------------
# Pilha TCP/IP uIP 1.0 (fase 9, etapa 9.3)
#
# Codigo de terceiros: third_party/uip, fixado na tag uip-1-0. Os patches de
# patches/uip/ (falhas publicadas do AMNESIA:33 e outros defeitos) sao
# aplicados numa COPIA em build/uip/ por scripts/uip-prep.sh, como o RTL de
# terceiros em build/patched/. Nunca editar third_party/.
#
# Compila sem -Werror: o codigo e do upstream, e dois avisos dele (um rotulo
# e uma constante sem uso nesta configuracao) nao sao defeito. Os avisos
# continuam aparecendo. O nosso codigo, inclusive fw/src/rede.c, segue com
# -Werror.
#
# O ligador descarta o que ninguem chama (--gc-sections): enquanto so o
# firmware de teste usa a pilha, a imagem de producao nao muda.
# ---------------------------------------------------------------------
UIP_DIR  = ../build/uip
UIP_SRC  = uip.c uip_arp.c timer.c
UIP_OBJ  = $(addprefix build/uip_,$(UIP_SRC:.c=.c.o))
APP_INC += -I $(UIP_DIR)
APP_OBJ += $(UIP_OBJ)

include $(NEORV32_HOME)/sw/common/common.mk

$(UIP_DIR)/.pronto: ../scripts/uip-prep.sh $(wildcard ../patches/uip/*.patch)
	$(Q)../scripts/uip-prep.sh $(abspath $(UIP_DIR))

$(BUILD_DIR)/uip_%.c.o: $(UIP_DIR)/.pronto | $(BUILD_DIR)
	$(Q)$(CC) -c $(filter-out -Werror,$(NEO_CFLAGS)) -MMD -MP -MF $(BUILD_DIR)/uip_$*.c.d -I $(NEORV32_INC_PATH) $(APP_INC) $(UIP_DIR)/$*.c -o $@

# Todo objeto do firmware espera a uIP preparada: rede.c e os que o usam
# incluem os headers dela.
$(filter-out $(UIP_OBJ),$(OBJ)): | $(UIP_DIR)/.pronto
