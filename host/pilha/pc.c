/* host/pilha/pc.c -- a pilha do firmware rodando no PC (fase 9, etapa 9.3)
 *
 * Compila fw/src/rede.c, fw/src/rede_eco.c e a uIP de build/uip/ (com os
 * patches) para o PC, no lugar do driver do MAC e do CLINT. Quem conduz e
 * host/test_pilha.py, por linhas no stdin:
 *
 *   E <hex>   um quadro chega pelo "MAC"; roda rede_poll() uma vez
 *   P         roda rede_poll() sem quadro
 *   T <ms>    acerta o relogio da pilha
 *
 * Argumento opcional: o IP da pilha (padrao 10.10.10.10).
 *
 * Compilado com -DPC_PORTA_HOST, o servico da porta e o da porta host
 * (fw/src/porta_host.c, etapa 9.4), e nao o eco. O despachante ASCII e
 * trocado por um de mentira: a resposta e o pedido com o segundo caractere
 * somado de 1 ("D0abc" -> "D1abc"); o pedido "ZZ" devolve a resposta mais
 * longa, CMD_MAX_PAYLOAD bytes. Linhas a mais na saida:
 *   D <hex>          um pedido chegou ao despachante
 *   L A|F <ip> <m>   registro de log: abertura ou fechamento, IP, motivo
 * Com a variavel PH_SEM_LOG no ambiente, o registro de log falha.
 *
 * Depois de cada comando, uma linha "S <hex>" por quadro que a pilha enviou,
 * e uma linha ".".
 *
 * Os quadros que entram passam pela mesma checagem do MAC (14 a 1514 bytes);
 * o filtro de destino do MAC nao existe aqui, e o teste so manda o que o
 * filtro deixaria passar.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>

#include "eth.h"
#include "rede.h"
#include "rede_eco.h"
#include "clock.h"
#ifdef PC_PORTA_HOST
#include "cmd.h"
#include "porta_host.h"
#endif

static uint8_t  g_ent[2048];
static int      g_ent_n = -1;
static uint32_t g_ms;

int eth_recebe(uint8_t *buf, uint32_t max)
{
    int n = g_ent_n;

    if (n < 0) {
        return 0;
    }
    g_ent_n = -1;
    if ((uint32_t)n > max) {
        return -1;
    }
    memcpy(buf, g_ent, (size_t)n);
    return n;
}

int eth_envia(const uint8_t *buf, uint32_t len)
{
    uint32_t i;

    if ((len < ETH_QUADRO_MIN) || (len > ETH_QUADRO_MAX)) {
        printf("X tamanho %u\n", (unsigned)len);
        return -1;
    }
    printf("S ");
    for (i = 0; i < len; i++) {
        printf("%02x", buf[i]);
    }
    printf("\n");
    return 0;
}

void eth_mac_define(const uint8_t mac[6]) { (void)mac; }

clock_time_t clock_time(void) { return g_ms; }

int rede_aleatorio(uint8_t *b, uint32_t n)
{
    return (getrandom(b, n, 0) == (ssize_t)n) ? 0 : -1;
}

#ifdef PC_PORTA_HOST
static uint8_t g_resp[CMD_MAX_PAYLOAD];

uint16_t porta_host_executa(const uint8_t *msg, uint16_t n,
                            const uint8_t **resp)
{
    uint16_t i;

    printf("D ");
    for (i = 0; i < n; i++) {
        printf("%02x", msg[i]);
    }
    printf("\n");
    *resp = g_resp;
    if ((n >= 2u) && (msg[0] == 'Z') && (msg[1] == 'Z')) {
        for (i = 0; i < CMD_MAX_PAYLOAD; i++) {
            g_resp[i] = (uint8_t)('A' + (i % 26u));
        }
        return CMD_MAX_PAYLOAD;
    }
    if (n > CMD_MAX_PAYLOAD) {
        n = CMD_MAX_PAYLOAD;
    }
    memcpy(g_resp, msg, n);
    if (n >= 2u) {
        g_resp[1] = (uint8_t)(g_resp[1] + 1u);
    }
    return n;
}

void porta_host_limpa(void)
{
    memset(g_resp, 0, sizeof g_resp);
}

int porta_host_registra(int abriu, const uint8_t ip[4], uint8_t motivo)
{
    if (getenv("PH_SEM_LOG") != NULL) {
        return -1;
    }
    printf("L %c %u.%u.%u.%u %u\n", abriu ? 'A' : 'F',
           ip[0], ip[1], ip[2], ip[3], (unsigned)motivo);
    return 0;
}
#endif

static void outro(uint8_t *q, uint16_t n)
{
    printf("O %u\n", (unsigned)n);
    (void)q;
}

int main(int argc, char **argv)
{
    static char linha[8192];
    rede_cfg_t cfg = {
        { 0x02, 0x48, 0x53, 0x4D, 0x00, 0x01 },
        { 10, 10, 10, 10 }, { 255, 255, 255, 0 }, { 0, 0, 0, 0 },
        1500
    };
    rede_servico_t srv = rede_eco;

    /* argv[1], opcional: outro IP, para o teste pela tap
     * (scripts/pilha_tap.py) nao colidir com a rede de bancada */
    if (argc > 1) {
        unsigned a, b, c, d;
        if (sscanf(argv[1], "%u.%u.%u.%u", &a, &b, &c, &d) != 4) {
            fprintf(stderr, "IP invalido: %s\n", argv[1]);
            return 2;
        }
        cfg.ip[0] = (uint8_t)a; cfg.ip[1] = (uint8_t)b;
        cfg.ip[2] = (uint8_t)c; cfg.ip[3] = (uint8_t)d;
    }
    srv.outro_quadro = outro;
    setvbuf(stdout, NULL, _IOLBF, 0);
#ifdef PC_PORTA_HOST
    (void)srv;
    porta_host_inicio(&cfg);
#define POLL() porta_host_poll()
#else
    rede_inicio(&cfg, &srv);
#define POLL() rede_poll()
#endif

    while (fgets(linha, sizeof linha, stdin) != NULL) {
        if (linha[0] == 'E') {
            size_t k, n = 0;
            for (k = 2; linha[k] && linha[k + 1] && linha[k] != '\n'; k += 2) {
                unsigned v;
                if (sscanf(&linha[k], "%2x", &v) != 1 || n >= sizeof g_ent) {
                    break;
                }
                g_ent[n++] = (uint8_t)v;
            }
            if (n >= ETH_QUADRO_MIN && n <= ETH_QUADRO_MAX) {
                g_ent_n = (int)n;
            }
            POLL();
        } else if (linha[0] == 'P') {
            POLL();
        } else if (linha[0] == 'T') {
            g_ms = (uint32_t)strtoul(&linha[2], NULL, 10);
        }
        printf(".\n");
    }
    return 0;
}
