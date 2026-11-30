/* fw/src/eth_teste.c -- firmware de TESTE da Ethernet (fase 9, etapa 9.2)
 *
 * NAO E BUILD DE PRODUCAO: so compila com make HSM_TESTE_ETH=1 (fw/Makefile).
 * Quem o usa e o tb_eth_soc, pela diretiva sim-firmware, e a bancada, com o
 * scripts/eth_diag.py.
 *
 * FRONTEIRA: na borda. Nao toca chave. O resto do firmware e o de producao:
 * o boot, o POST e o laco de comandos da UART rodam como sempre; este
 * arquivo so acrescenta, no mesmo laco, um eco de quadros Ethernet.
 *
 * eth_teste_inicio(), depois do boot:
 *   1. le o ID do MAC                                   "[eth] id ok"
 *   2. prova o decodificador do XBUS pela CPU: uma leitura e uma escrita
 *      fora da janela do MAC tomam excecao de acesso, e um salto para
 *      dentro do buffer de recepcao toma excecao de busca de instrucao
 *                                                       "[eth] dec ok"
 *   3. programa o MAC e espera o link, ate 500 ms       "[eth] link ok"
 *
 * eth_teste_poll(), a cada volta do laco principal: o quadro com EtherType
 * 0x88B5 volta com destino = origem recebida e origem = o MAC daqui, o mesmo
 * do bitstream de diagnostico da etapa 9.1 (o scripts/eth_diag.py serve aos
 * dois). Os outros quadros sao descartados.
 */
#ifdef HSM_TESTE_ETH

#include <stdint.h>
#include <neorv32.h>

#include "eth.h"
#include "eth_teste.h"

static const uint8_t g_mac[6] = { 0x02u, 0x48u, 0x53u, 0x4Du, 0x00u, 0x01u };

static uint8_t g_quadro[ETH_QUADRO_MAX];

static volatile uint32_t g_exc_load, g_exc_store, g_exc_busca;

static void trata_load(void)  { g_exc_load++; }
static void trata_store(void) { g_exc_store++; }

/* Na falha de busca o RTE nao avanca o MEPC (o endereco que falhou e o do
 * proprio salto). Volta para quem chamou: o endereco de retorno esta no ra
 * (x1) salvo. */
static void trata_busca(void)
{
    g_exc_busca++;
    neorv32_cpu_csr_write(CSR_MEPC, neorv32_rte_context_get(1));
}

static void linha(const char *s)
{
    neorv32_uart0_puts(s);
    neorv32_uart0_puts("\r\n");
}

void eth_teste_inicio(void)
{
    volatile uint32_t *fora_alto  = (volatile uint32_t *)(ETH_BASE + 0x2000u);
    volatile uint32_t *fora_outro = (volatile uint32_t *)0x40000000u;
    void (*salto)(void) = (void (*)(void))(ETH_BASE + 0x800u);
    uint64_t fim;
    uint32_t lixo;

    linha(eth_presente() ? "[eth] id ok" : "[eth] id FALHA");

    neorv32_rte_setup();
    (void)neorv32_rte_handler_install(TRAP_CODE_L_ACCESS, trata_load);
    (void)neorv32_rte_handler_install(TRAP_CODE_S_ACCESS, trata_store);
    (void)neorv32_rte_handler_install(TRAP_CODE_I_ACCESS, trata_busca);

    lixo = *fora_alto;
    *fora_outro = lixo;
    salto();
    linha(((g_exc_load == 1u) && (g_exc_store == 1u) && (g_exc_busca == 1u))
          ? "[eth] dec ok" : "[eth] dec FALHA");

    eth_mac_define(g_mac);

    fim = neorv32_clint_time_get() +
          (uint64_t)neorv32_sysinfo_get_clk() / 2u;          /* 500 ms */
    while ((eth_estado() & (ETH_EST_LINK | ETH_EST_100)) !=
           (ETH_EST_LINK | ETH_EST_100)) {
        if (neorv32_clint_time_get() > fim) {
            linha("[eth] link FALHA");
            return;
        }
    }
    linha("[eth] link ok");
}

void eth_teste_poll(void)
{
    int n;
    uint32_t i;
    uint8_t t;

    n = eth_recebe(g_quadro, sizeof(g_quadro));
    if (n <= 0) {
        return;
    }
    if ((g_quadro[12] != 0x88u) || (g_quadro[13] != 0xB5u)) {
        return;
    }
    for (i = 0; i < 6u; i++) {
        t = g_quadro[6u + i];
        g_quadro[i]      = t;
        g_quadro[6u + i] = g_mac[i];
    }
    (void)eth_envia(g_quadro, (uint32_t)n);
}

#endif /* HSM_TESTE_ETH */
