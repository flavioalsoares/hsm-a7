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
 *   3. programa o MAC e espera o link, ate 5 s          "[eth] link ok"
 *      O PHY real leva de 2 a 3 s para negociar (o modelo da simulacao,
 *      cerca de 140 ms). Sem link no prazo, avisa "[eth] link FALHA" e
 *      liga a pilha mesmo assim: o link que subir depois ainda serve.
 *
 *   4. liga a pilha TCP/IP (fw/src/rede.c, etapa 9.3) com a configuracao
 *      em vigor (a gravada pelo NET_SET, ou a de fabrica: 10.10.10.10/24,
 *      porta 1500) e o servico de eco (fw/src/rede_eco.c)
 *                                                       "[eth] rede ok"
 *
 * eth_teste_poll(), a cada volta do laco principal, roda a pilha: responde
 * ARP e ping, e devolve pela conexao TCP cada byte que chega na porta 1500.
 * O quadro com EtherType 0x88B5 volta com destino = origem recebida e
 * origem = o MAC daqui, o mesmo do bitstream de diagnostico da etapa 9.1 (o
 * scripts/eth_diag.py serve aos dois). Os outros quadros sao descartados.
 */
#ifdef HSM_TESTE_ETH

#include <stdint.h>
#include <neorv32.h>

#include "eth.h"
#include "eth_teste.h"
#include "rede.h"
#include "rede_eco.h"
#include "redecfg.h"

static const uint8_t g_mac[6] = { 0x02u, 0x48u, 0x53u, 0x4Du, 0x00u, 0x01u };

/* A configuracao de rede em vigor: a da flash, gravada pelo NET_SET, ou a
 * de fabrica (fw/src/redecfg.c). */
static rede_cfg_t g_cfg;

static rede_servico_t g_srv;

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

/* O eco da etapa 9.1: so o EtherType 0x88B5. rede.c ja tirou da frente os
 * quadros IPv4 e ARP. */
static void eco_l2(uint8_t *q, uint16_t n)
{
    uint32_t i;
    uint8_t t;

    if ((q[12] != 0x88u) || (q[13] != 0xB5u)) {
        return;
    }
    for (i = 0; i < 6u; i++) {
        t = q[6u + i];
        q[i]      = t;
        q[6u + i] = g_mac[i];
    }
    (void)eth_envia(q, (uint32_t)n);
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
          (uint64_t)neorv32_sysinfo_get_clk() * 5u;          /* 5 s */
    while ((eth_estado() & (ETH_EST_LINK | ETH_EST_100)) !=
           (ETH_EST_LINK | ETH_EST_100)) {
        if (neorv32_clint_time_get() > fim) {
            break;
        }
    }
    linha(((eth_estado() & (ETH_EST_LINK | ETH_EST_100)) ==
           (ETH_EST_LINK | ETH_EST_100)) ? "[eth] link ok" : "[eth] link FALHA");

    (void)redecfg_vigor(&g_cfg);
    g_srv = rede_eco;
    g_srv.outro_quadro = eco_l2;
    rede_inicio(&g_cfg, &g_srv);
    linha("[eth] rede ok");
}

void eth_teste_poll(void)
{
    rede_poll();
}

#endif /* HSM_TESTE_ETH */
