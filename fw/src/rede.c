/* fw/src/rede.c -- a pilha TCP/IP sobre o driver do MAC (fase 9, etapa 9.3)
 *
 * FRONTEIRA: na borda. Nenhuma funcao daqui toca material de chave. Ver
 * fw/include/rede.h.
 *
 * A pilha e a uIP 1.0 (third_party/uip), com os patches de patches/uip/,
 * aplicados por scripts/uip-prep.sh numa copia em build/uip/. A uIP usa um
 * buffer so, uip_buf: o quadro que chega e montado ali, e a resposta sai do
 * mesmo lugar. Este arquivo:
 *   - le um quadro do MAC para uip_buf e o entrega a uIP (IPv4 ou ARP);
 *   - envia o que a uIP deixou em uip_buf;
 *   - roda os temporizadores (retransmissao a cada 500 ms, ARP a cada 10 s);
 *   - da a uIP o numero de sequencia inicial de cada conexao, aleatorio;
 *   - atende a porta: entrega ao servico os bytes que chegaram e guarda a
 *     fila de saida ate a confirmacao. A uIP nao guarda copia do que enviou:
 *     na retransmissao, quem envia de novo e a aplicacao, isto e, este
 *     arquivo, a partir de g_fila.
 *
 * Este arquivo nao usa nada do NEORV32: o mesmo codigo roda no teste do PC
 * (host/pilha/), com outro eth_recebe(), eth_envia(), clock_time() e
 * rede_aleatorio().
 */
#include <stdint.h>
#include <string.h>

#include "uip.h"
#include "uip_arp.h"
#include "timer.h"

#include "eth.h"
#include "rede.h"

#define ETH_HDR ((struct uip_eth_hdr *)&uip_buf[0])

static const rede_servico_t *g_srv;

/* Fila de saida. Os primeiros g_pend bytes foram enviados e esperam a
 * confirmacao; o resto ainda nao saiu. A uIP aceita um segmento pendente
 * por vez. */
static uint8_t  g_fila[REDE_TX_MAX];
static uint16_t g_fila_n;
static uint16_t g_pend;
static uint8_t  g_aberta;
static uint8_t  g_fechar;

static struct timer g_t_periodo;
static struct timer g_t_arp;

static void ip_para_uip(uip_ipaddr_t a, const uint8_t ip[4])
{
    uip_ipaddr(a, ip[0], ip[1], ip[2], ip[3]);
}

static void zera_fila(void)
{
    g_fila_n = 0u;
    g_pend   = 0u;
    g_fechar = 0u;
}

void rede_inicio(const rede_cfg_t *cfg, const rede_servico_t *srv)
{
    uip_ipaddr_t a;
    uint32_t i;

    g_srv = srv;
    zera_fila();
    g_aberta = 0u;

    for (i = 0u; i < 6u; i++) {
        uip_ethaddr.addr[i] = cfg->mac[i];
    }
    eth_mac_define(cfg->mac);

    uip_init();
    uip_arp_init();
    ip_para_uip(a, cfg->ip);
    uip_sethostaddr(a);
    ip_para_uip(a, cfg->mascara);
    uip_setnetmask(a);
    ip_para_uip(a, cfg->gateway);
    uip_setdraddr(a);
    uip_listen(HTONS(cfg->porta));

    timer_set(&g_t_periodo, CLOCK_SECOND / 2u);
    timer_set(&g_t_arp, CLOCK_SECOND * 10u);
}

/* O que a uIP deixou em uip_buf sai pelo MAC. Pacote IP: uip_arp_out() poe o
 * cabecalho Ethernet, ou troca o pacote por uma pergunta ARP se ainda nao
 * conhece o destino (o TCP retransmite depois). */
static void envia_ip(void)
{
    if (uip_len > 0u) {
        uip_arp_out();
        (void)eth_envia(uip_buf, uip_len);
        uip_len = 0u;
    }
}

void rede_poll(void)
{
    int n;

    n = eth_recebe(uip_buf, UIP_BUFSIZE);
    if (n >= (int)UIP_LLH_LEN) {
        uip_len = (u16_t)n;
        if (ETH_HDR->type == HTONS(UIP_ETHTYPE_IP)) {
            uip_input();
            envia_ip();
        } else if (ETH_HDR->type == HTONS(UIP_ETHTYPE_ARP)) {
            uip_arp_arpin();
            if (uip_len > 0u) {
                (void)eth_envia(uip_buf, uip_len);
                uip_len = 0u;
            }
        } else if ((g_srv != 0) && (g_srv->outro_quadro != 0)) {
            g_srv->outro_quadro(uip_buf, (uint16_t)n);
        }
        uip_len = 0u;
    }

    /* Ha o que enviar e nada pendente: pede a vez a uIP sem esperar o
     * temporizador de 500 ms. */
    if (g_aberta && (g_pend == 0u) && ((g_fila_n > 0u) || g_fechar)) {
        uip_poll_conn(&uip_conns[0]);
        envia_ip();
    }

    if (timer_expired(&g_t_periodo)) {
        timer_reset(&g_t_periodo);
        uip_periodic(0);
        envia_ip();
        if (timer_expired(&g_t_arp)) {
            timer_reset(&g_t_arp);
            uip_arp_timer();
        }
    }
}

uint16_t rede_envia(const uint8_t *dados, uint16_t n)
{
    uint16_t livre;

    if (!g_aberta || g_fechar) {
        return 0u;
    }
    livre = (uint16_t)(REDE_TX_MAX - g_fila_n);
    if (n > livre) {
        n = livre;
    }
    memcpy(&g_fila[g_fila_n], dados, n);
    g_fila_n = (uint16_t)(g_fila_n + n);
    return n;
}

void rede_fecha(void)
{
    if (g_aberta) {
        g_fechar = 1u;
    }
}

int rede_conectado(void)
{
    return g_aberta ? 1 : 0;
}

uint16_t rede_fila_n(void)
{
    return g_fila_n;
}

void rede_remoto(uint8_t ip[4])
{
    uint32_t i;
    const uint8_t *r = (const uint8_t *)uip_conns[0].ripaddr;

    for (i = 0u; i < 4u; i++) {
        ip[i] = g_aberta ? r[i] : 0u;
    }
}

/* Chamada pela uIP (UIP_CONF_ISS, patch 0006) a cada SYN que vai abrir
 * conexao: o numero de sequencia inicial. Previsivel, ele deixa quem nao ve
 * o trafego injetar segmentos (RFC 6528). Sem aleatorio, devolve erro, e a
 * uIP descarta o SYN: melhor nao abrir do que abrir previsivel. */
int rede_iss(u8_t iss[4])
{
    return rede_aleatorio(iss, 4u);
}

/* Chamada pela uIP (UIP_APPCALL) a cada evento da conexao. */
void rede_appcall(void)
{
    uint16_t n;

    if (uip_connected()) {
        zera_fila();
        g_aberta = 1u;
        if ((g_srv != 0) && (g_srv->conectou != 0)) {
            g_srv->conectou();
        }
    }

    if (uip_closed() || uip_aborted() || uip_timedout()) {
        zera_fila();
        if (g_aberta) {
            g_aberta = 0u;
            if ((g_srv != 0) && (g_srv->fechou != 0)) {
                g_srv->fechou();
            }
        }
        return;
    }

    if (uip_acked() && (g_pend > 0u)) {
        memmove(g_fila, &g_fila[g_pend], (size_t)(g_fila_n - g_pend));
        g_fila_n = (uint16_t)(g_fila_n - g_pend);
        g_pend = 0u;
    }

    if (uip_newdata() && (g_srv != 0) && (g_srv->recebeu != 0)) {
        g_srv->recebeu((const uint8_t *)uip_appdata, uip_datalen());
    }

    /* Controle de fluxo: sem espaco para um segmento cheio na fila, ou com
     * o servico ocupado, a pilha para de aceitar dados; o outro lado
     * retransmite depois. */
    if (((uint16_t)(REDE_TX_MAX - g_fila_n) < (uint16_t)UIP_TCP_MSS) ||
        ((g_srv != 0) && (g_srv->ocupado != 0) && g_srv->ocupado())) {
        uip_stop();
    } else if (uip_stopped(uip_conn)) {
        uip_restart();
    }

    if (uip_rexmit()) {
        /* A uIP pede de novo o mesmo segmento. */
        if (g_pend > 0u) {
            uip_send(g_fila, g_pend);
        }
    } else if (g_pend == 0u) {
        if (g_fila_n > 0u) {
            n = g_fila_n;
            if (n > uip_mss()) {
                n = uip_mss();
            }
            if (n > 0u) {
                uip_send(g_fila, n);
                g_pend = n;
            }
        } else if (g_fechar) {
            uip_close();
        }
    }
}
