/* fw/src/redecfg.c -- configuracao de rede persistente (fase 9, D5)
 *
 * FRONTEIRA: dentro, sem material de chave. Ver fw/include/redecfg.h.
 * Grava so pela flash.c, que recusa tudo abaixo de 4 MB.
 */
#include <stdint.h>

#include "cmd.h"
#include "flash.h"
#include "redecfg.h"

#define REG_LEN   28u
#define CORPO_LEN 24u

static uint32_t g_cont;          /* contador da copia em uso */
static uint32_t g_em_uso;        /* endereco dela; 0 = nenhuma */
static uint8_t  g_gravada[REDECFG_LEN];
/* a carregada no boot; antes dele, a de fabrica */
static uint8_t  g_vigor[REDECFG_LEN] = {
    10u, 10u, 10u, 10u, 255u, 255u, 255u, 0u, 0u, 0u, 0u, 0u, 0x05u, 0xDCu
};
static uint8_t  g_fonte;                /* 1 = flash, 0 = fabrica */

static const uint8_t MAC_FABRICA[6] = { 0x02u, 0x48u, 0x53u, 0x4Du, 0x00u, 0x01u };
static const uint8_t V_FABRICA[REDECFG_LEN] = {
    10u, 10u, 10u, 10u,          /* IP      */
    255u, 255u, 255u, 0u,        /* mascara */
    0u, 0u, 0u, 0u,              /* gateway */
    0x05u, 0xDCu                 /* 1500    */
};

static uint32_t be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

static void poe32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void copia(uint8_t *d, const uint8_t *s, uint32_t n)
{
    uint32_t i;
    for (i = 0u; i < n; i++) {
        d[i] = s[i];
    }
}

static void para_cfg(const uint8_t v[REDECFG_LEN], rede_cfg_t *c)
{
    copia(c->mac, MAC_FABRICA, 6u);
    copia(c->ip, &v[0], 4u);
    copia(c->mascara, &v[4], 4u);
    copia(c->gateway, &v[8], 4u);
    c->porta = (uint16_t)(((uint16_t)v[12] << 8) | v[13]);
}

void redecfg_serializa(const rede_cfg_t *c, uint8_t v[REDECFG_LEN])
{
    copia(&v[0], c->ip, 4u);
    copia(&v[4], c->mascara, 4u);
    copia(&v[8], c->gateway, 4u);
    v[12] = (uint8_t)(c->porta >> 8);
    v[13] = (uint8_t)c->porta;
}

void redecfg_fabrica(rede_cfg_t *c)
{
    para_cfg(V_FABRICA, c);
}

int redecfg_valida(const uint8_t v[REDECFG_LEN])
{
    uint32_t ip  = be32(&v[0]);
    uint32_t m   = be32(&v[4]);
    uint32_t gw  = be32(&v[8]);
    uint32_t inv = ~m;
    uint32_t porta = ((uint32_t)v[12] << 8) | v[13];
    uint8_t  a   = v[0];

    /* mascara contigua, de /1 a /30 */
    if ((m == 0u) || ((inv & (inv + 1u)) != 0u) || (inv < 3u)) {
        return -1;
    }
    /* IP: nem 0/8, nem 127/8, nem multicast nem 240/4 */
    if ((a == 0u) || (a == 127u) || (a >= 224u)) {
        return -1;
    }
    /* nem endereco de rede nem broadcast da sub-rede */
    if (((ip & inv) == 0u) || ((ip & inv) == inv)) {
        return -1;
    }
    if (gw != 0u) {
        if (((gw & m) != (ip & m)) || (gw == ip) ||
            ((gw & inv) == 0u) || ((gw & inv) == inv)) {
            return -1;
        }
    }
    if (porta == 0u) {
        return -1;
    }
    return 0;
}

/* Le uma copia. Devolve 0 se o CRC e os valores conferem. */
static int le_copia(uint32_t base, uint8_t r[REG_LEN])
{
    if (flash_le(base, r, REG_LEN) != 0) {
        return -1;
    }
    if ((r[0] != 'N') || (r[1] != 'E') || (r[2] != 'T') || (r[3] != '1')) {
        return -1;
    }
    if (crc32_hsm(r, CORPO_LEN) != be32(&r[CORPO_LEN])) {
        return -1;
    }
    return redecfg_valida(&r[8]);
}

int redecfg_carrega(rede_cfg_t *c)
{
    uint8_t  ra[REG_LEN], rb[REG_LEN];
    int      va = -1, vb = -1;
    uint8_t *r = 0;

    g_cont   = 0u;
    g_em_uso = 0u;
    if (flash_presente()) {
        va = le_copia(REDECFG_COPIA_A, ra);
        vb = le_copia(REDECFG_COPIA_B, rb);
    }
    if ((va == 0) && ((vb != 0) || (be32(&ra[4]) >= be32(&rb[4])))) {
        r = ra;
        g_em_uso = REDECFG_COPIA_A;
    } else if (vb == 0) {
        r = rb;
        g_em_uso = REDECFG_COPIA_B;
    }
    if (r == 0) {
        copia(g_gravada, V_FABRICA, REDECFG_LEN);
        copia(g_vigor, V_FABRICA, REDECFG_LEN);
        g_fonte = 0u;
    } else {
        g_cont = be32(&r[4]);
        copia(g_gravada, &r[8], REDECFG_LEN);
        copia(g_vigor, &r[8], REDECFG_LEN);
        g_fonte = 1u;
    }
    para_cfg(g_vigor, c);
    return g_fonte;
}

int redecfg_salva(const uint8_t v[REDECFG_LEN])
{
    uint8_t  r[REG_LEN], conf[REG_LEN];
    uint32_t base, i;

    if (!flash_presente() || (redecfg_valida(v) != 0)) {
        return -1;
    }
    r[0] = 'N'; r[1] = 'E'; r[2] = 'T'; r[3] = '1';
    poe32(&r[4], g_cont + 1u);
    copia(&r[8], v, REDECFG_LEN);
    r[22] = 0u;
    r[23] = 0u;
    poe32(&r[CORPO_LEN], crc32_hsm(r, CORPO_LEN));

    /* A copia que nao esta em uso. A outra fica intacta ate esta estar
     * conferida: uma queda no meio deixa a anterior valendo. */
    base = (g_em_uso == REDECFG_COPIA_A) ? REDECFG_COPIA_B : REDECFG_COPIA_A;
    if (flash_apaga_4k(base) != 0) {
        return -1;
    }
    if (flash_grava(base, r, REG_LEN) != 0) {
        return -1;
    }
    if (flash_le(base, conf, REG_LEN) != 0) {
        return -1;
    }
    for (i = 0u; i < REG_LEN; i++) {
        if (conf[i] != r[i]) {
            return -1;
        }
    }
    g_cont   = g_cont + 1u;
    g_em_uso = base;
    copia(g_gravada, v, REDECFG_LEN);
    return 0;
}

void redecfg_gravada(uint8_t v[REDECFG_LEN])
{
    copia(v, g_gravada, REDECFG_LEN);
}

int redecfg_vigor(rede_cfg_t *c)
{
    para_cfg(g_vigor, c);
    return g_fonte;
}
