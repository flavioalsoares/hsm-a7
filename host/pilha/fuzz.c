/* host/pilha/fuzz.c -- fuzzing da pilha TCP/IP do firmware (fase 9, etapa 9.3)
 *
 * libFuzzer, com AddressSanitizer e UndefinedBehaviorSanitizer. Quem compila
 * e roda e host/fuzz_pilha.py. A pilha e a do firmware: fw/src/rede.c,
 * fw/src/rede_eco.c e a uIP de build/uip/, com os patches.
 *
 * Cada entrada do fuzzer e uma sessao: a pilha recomeca do zero e recebe uma
 * sequencia de registros
 *
 *   tipo(1) n(2, big-endian) dados(n)
 *
 *   tipo & 3 == 0   pacote IPv4: o harness poe o cabecalho Ethernet (do PC
 *                   para o HSM)
 *   tipo & 3 == 1   ARP: o mesmo, com EtherType 0x0806
 *   tipo & 3 == 2   quadro Ethernet inteiro, como veio
 *   tipo & 3 == 3   sem quadro: o relogio anda n * 10 ms e a pilha roda
 *   tipo & 4        o harness corrige as somas IP, ICMP e TCP antes de
 *                   entregar. Sem isto, quase toda mutacao morre na soma, e
 *                   o fuzzer nunca chega ao TCP
 *
 * O numero de sequencia inicial e fixo (0x11223344) neste build, para o
 * fuzzer conseguir completar o handshake. No firmware ele vem do DRBG.
 *
 * O que conta como defeito:
 *   - o que os sanitizers pegam: leitura ou escrita fora, estouro inteiro com
 *     sinal, deslocamento invalido...;
 *   - laco infinito (o -timeout do libFuzzer);
 *   - quadro de saida fora de 14..1514 bytes, ou com o comprimento IP maior
 *     que o quadro;
 *   - VAZAMENTO: antes de cada quadro, o resto de uip_buf (depois do que
 *     chegou) recebe um padrao secreto de 16 bytes, sorteado a cada sessao. Se 8
 *     bytes seguidos dele aparecem num quadro de saida, e nao estao na
 *     entrada, a pilha mandou para fora bytes que nao recebeu neste quadro.
 *     Foi o defeito do patch 0001.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>

#include "uip.h"
#include "eth.h"
#include "rede.h"
#include "rede_eco.h"
#include "clock.h"

static const uint8_t MAC_HSM[6] = { 0x02, 0x48, 0x53, 0x4D, 0x00, 0x01 };
static const uint8_t MAC_PC[6]  = { 0x02, 0x00, 0x00, 0x00, 0x00, 0xAA };

static uint8_t  g_ent[ETH_QUADRO_MAX];
static int      g_ent_n = -1;
static uint32_t g_ms;
static uint8_t  g_segredo[16];

/* ------------------------------------------------------------------ */
/* A plataforma da pilha                                               */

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
    /* o resto do buffer recebe o padrao secreto */
    for (uint32_t i = (uint32_t)n; i < max; i++) {
        buf[i] = g_segredo[i & 15u];
    }
    return n;
}

/* A entrada inteira do fuzzer. O libFuzzer intercepta as comparacoes (o
 * memmem abaixo inclusive) e aprende os bytes comparados: ele acaba pondo o
 * padrao secreto na propria entrada, e o eco o devolve legitimamente. So e
 * vazamento se a janela NAO estiver na entrada. */
static const uint8_t *g_dados;
static size_t         g_dados_n;

static int tem_segredo(const uint8_t *b, uint32_t n)
{
    uint8_t janela[8];

    for (uint32_t r = 0; r < 16u; r++) {
        for (uint32_t k = 0; k < 8u; k++) {
            janela[k] = g_segredo[(r + k) & 15u];
        }
        if (n >= 8u && memmem(b, n, janela, 8) != NULL &&
            (g_dados_n < 8u || memmem(g_dados, g_dados_n, janela, 8) == NULL)) {
            if (getenv("FUZZ_MOSTRA") != NULL) {
                fprintf(stderr, "janela:");
                for (uint32_t k = 0; k < 8u; k++) {
                    fprintf(stderr, "%02x", janela[k]);
                }
                fprintf(stderr, "\n");
            }
            return 1;
        }
    }
    return 0;
}

int eth_envia(const uint8_t *buf, uint32_t len)
{
    /* FUZZ_MOSTRA=1: mostra cada quadro de saida (para analisar um achado
     * com host/fuzz_pilha.py --repro) */
    if (getenv("FUZZ_MOSTRA") != NULL) {
        fprintf(stderr, "saida %u:", (unsigned)len);
        for (uint32_t i = 0; i < len; i++) {
            fprintf(stderr, "%02x", buf[i]);
        }
        fprintf(stderr, "\n");
    }
    if ((len < ETH_QUADRO_MIN) || (len > ETH_QUADRO_MAX)) {
        fprintf(stderr, "DEFEITO: quadro de saida com %u bytes\n", (unsigned)len);
        abort();
    }
    if ((len >= 34u) && (buf[12] == 0x08) && (buf[13] == 0x00)) {
        uint32_t ip_len = ((uint32_t)buf[16] << 8) | buf[17];
        if (14u + ip_len > len) {
            fprintf(stderr, "DEFEITO: comprimento IP %u num quadro de %u\n",
                    (unsigned)ip_len, (unsigned)len);
            abort();
        }
    }
    if (tem_segredo(buf, len)) {
        fprintf(stderr, "DEFEITO: o quadro de saida leva bytes que nao chegaram\n");
        abort();
    }
    return 0;
}

void eth_mac_define(const uint8_t mac[6]) { (void)mac; }

clock_time_t clock_time(void) { return g_ms; }

int rede_aleatorio(uint8_t *b, uint32_t n)
{
    static const uint8_t ISN[4] = { 0x11, 0x22, 0x33, 0x44 };
    for (uint32_t i = 0; i < n; i++) {
        b[i] = ISN[i & 3u];
    }
    return 0;
}

/* ------------------------------------------------------------------ */
/* Somas                                                               */

static uint32_t soma(const uint8_t *p, uint32_t n, uint32_t s)
{
    for (uint32_t i = 0; i + 1u < n; i += 2u) {
        s += ((uint32_t)p[i] << 8) | p[i + 1u];
    }
    if (n & 1u) {
        s += (uint32_t)p[n - 1u] << 8;
    }
    return s;
}

static uint16_t dobra(uint32_t s)
{
    while (s >> 16) {
        s = (s & 0xFFFFu) + (s >> 16);
    }
    return (uint16_t)~s;
}

/* q: quadro inteiro, n bytes. So mexe no que cabe. */
static void corrige_somas(uint8_t *q, uint32_t n)
{
    uint8_t *ip = &q[14];
    uint32_t hl, tl, pl;

    if (n < 34u || q[12] != 0x08 || q[13] != 0x00) {
        return;
    }
    hl = (uint32_t)(ip[0] & 0x0Fu) * 4u;
    if (hl < 20u || 14u + hl > n) {
        return;
    }
    ip[10] = 0; ip[11] = 0;
    {
        uint16_t c = dobra(soma(ip, hl, 0));
        ip[10] = (uint8_t)(c >> 8); ip[11] = (uint8_t)c;
    }
    tl = ((uint32_t)ip[2] << 8) | ip[3];
    if (tl < hl || 14u + tl > n) {
        return;
    }
    pl = tl - hl;
    if (ip[9] == 6u && pl >= 20u) {
        uint8_t *t = &ip[hl];
        uint32_t s = soma(&ip[12], 8u, 6u + pl);
        t[16] = 0; t[17] = 0;
        uint16_t c = dobra(soma(t, pl, s));
        t[16] = (uint8_t)(c >> 8); t[17] = (uint8_t)c;
    } else if (ip[9] == 1u && pl >= 4u) {
        uint8_t *t = &ip[hl];
        t[2] = 0; t[3] = 0;
        uint16_t c = dobra(soma(t, pl, 0));
        t[2] = (uint8_t)(c >> 8); t[3] = (uint8_t)c;
    }
}

/* ------------------------------------------------------------------ */

static const rede_cfg_t CFG = {
    { 0x02, 0x48, 0x53, 0x4D, 0x00, 0x01 },
    { 10, 10, 10, 10 }, { 255, 255, 255, 0 }, { 0, 0, 0, 0 },
    1500
};


int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n)
{
    size_t i = 0;
    int quadros = 0;

    /* Segredo novo a cada sessao: o libFuzzer aprende os bytes que o
     * harness compara, e com um segredo fixo ele acaba montando uma resposta
     * que o contem (aconteceu: um eco ICMP cujo campo de soma, recalculado
     * pela pilha, fechava 8 bytes do padrao). Um vazamento de verdade
     * aparece com qualquer segredo. */
    if (getrandom(g_segredo, sizeof g_segredo, 0) != (ssize_t)sizeof g_segredo) {
        abort();
    }
    g_dados = d;
    g_dados_n = n;
    g_ms = 0;
    g_ent_n = -1;
    memset(uip_buf, 0, sizeof uip_buf);
    rede_inicio(&CFG, &rede_eco);

    while (i + 3u <= n && quadros < 64) {
        uint8_t  tipo = d[i];
        uint32_t m = ((uint32_t)d[i + 1] << 8) | d[i + 2];
        uint32_t k = 0;

        i += 3u;
        if (m > n - i) {
            m = (uint32_t)(n - i);
        }
        quadros++;
        switch (tipo & 3u) {
        case 0:
        case 1:
            if (m + 14u > ETH_QUADRO_MAX) {
                m = ETH_QUADRO_MAX - 14u;
            }
            memcpy(&g_ent[0], MAC_HSM, 6);
            memcpy(&g_ent[6], MAC_PC, 6);
            g_ent[12] = 0x08;
            g_ent[13] = ((tipo & 3u) == 1u) ? 0x06 : 0x00;
            memcpy(&g_ent[14], &d[i], m);
            k = m + 14u;
            break;
        case 2:
            if (m > ETH_QUADRO_MAX) {
                m = ETH_QUADRO_MAX;
            }
            memcpy(g_ent, &d[i], m);
            k = m;
            break;
        default:
            g_ms += m * 10u;
            rede_poll();
            continue;
        }
        i += m;
        if (k < ETH_QUADRO_MIN) {
            continue;                   /* o MAC descarta */
        }
        if (tipo & 4u) {
            corrige_somas(g_ent, k);
        }
        g_ent_n = (int)k;
        rede_poll();
    }
    return 0;
}
