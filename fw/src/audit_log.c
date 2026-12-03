/* fw/src/audit_log.c -- log de auditoria na flash
 *
 * FRONTEIRA: dentro, sem material de chave. Ver audit_log.h.
 */
#include "audit_log.h"
#include "cmd.h"
#include "flash.h"

#define REG_POR_SUB   (FLASH_SUBSETOR / LOG_REG_LEN)     /* 256 */
#define N_SUB         (LOG_TAMANHO / FLASH_SUBSETOR)     /* 2048 */

static uint32_t g_prox;      /* seq do proximo registro */
static int      g_ok;        /* 1 se log_init() achou a flash */

static uint32_t endereco(uint32_t seq)
{
    return LOG_BASE + (seq % LOG_N_REG) * LOG_REG_LEN;
}

static uint32_t be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

static uint32_t crc_reg(const uint8_t r[LOG_REG_LEN])
{
    uint8_t t[11];
    uint8_t i;

    /* bytes 0..6 e 8..11: o resultado (7) fica de fora, ver o header */
    for (i = 0u; i < 7u; i++) {
        t[i] = r[i];
    }
    for (i = 0u; i < 4u; i++) {
        t[7u + i] = r[8u + i];
    }
    return crc32_hsm(t, sizeof t);
}

static int valido(const uint8_t r[LOG_REG_LEN])
{
    return (be32(&r[12]) == crc_reg(r)) ? 1 : 0;
}

/* O primeiro registro do subsetor `sub` de um anel: 1 se e valido e e
 * mesmo o primeiro daquele subsetor (seq na posicao certa), com o seq em
 * *seq; 0 se nao; -1 se a leitura falhou. */
static int cabeca(uint32_t base, uint32_t nsub, uint32_t sub, uint32_t *seq)
{
    uint8_t r[LOG_REG_LEN];

    if (flash_le(base + sub * FLASH_SUBSETOR, r, LOG_REG_LEN) != 0) {
        return -1;
    }
    if (!valido(r)) {
        return 0;
    }
    *seq = be32(r);
    return ((*seq % (nsub * REG_POR_SUB)) == sub * REG_POR_SUB) ? 1 : 0;
}

/* O proximo seq de um anel em `base`, com `nsub` subsetores: 1 e *prox se
 * achou registros; 0 se o anel esta vazio; -1 se a leitura falhou.
 *
 * O anel e escrito em ordem, e um subsetor so e apagado ao entrar nele.
 * Entao, na volta corrente, o subsetor 0 tem o primeiro registro com seq
 * s0, e o subsetor m tem s0 + 256*m, ate o mais novo; depois dele vem a
 * volta anterior (seq menor) ou nada. Isso e monotono, e a busca binaria
 * acha o mais novo em log2(nsub) leituras: 11 para os 2048 subsetores do
 * anel de 8 MB. Ler a cabeca de cada um custaria 2048. */
static int fim_anel(uint32_t base, uint32_t nsub, uint32_t *prox)
{
    uint8_t  r[LOG_REG_LEN];
    uint32_t s0, sq, lo, hi, meio, maior, j, nreg = nsub * REG_POR_SUB;
    int      k;

    k = cabeca(base, nsub, 0u, &s0);
    if (k < 0) {
        return -1;
    }
    if (k == 1) {
        lo = 0u;
        hi = nsub;
        while ((hi - lo) > 1u) {
            meio = lo + (hi - lo) / 2u;
            k = cabeca(base, nsub, meio, &sq);
            if (k < 0) {
                return -1;
            }
            if ((k == 1) && (sq == s0 + meio * REG_POR_SUB)) {
                lo = meio;
            } else {
                hi = meio;
            }
        }
        maior = s0 + lo * REG_POR_SUB;
    } else {
        /* Subsetor 0 sem cabeca: anel vazio, ou a energia caiu logo depois
         * de apaga-lo na virada. No segundo caso, o ultimo subsetor tem a
         * volta anterior inteira, e o mais novo esta nele. */
        k = cabeca(base, nsub, nsub - 1u, &sq);
        if (k < 0) {
            return -1;
        }
        if (k == 0) {
            *prox = 0u;
            return 0;
        }
        maior = sq;
    }

    /* Dentro do subsetor mais novo, o primeiro buraco e o fim. */
    *prox = maior + 1u;
    for (j = 1u; j < REG_POR_SUB; j++) {
        sq = maior + j;
        if (flash_le(base + (sq % nreg) * LOG_REG_LEN, r, LOG_REG_LEN) != 0) {
            return -1;
        }
        if (!valido(r) || (be32(r) != sq)) {
            break;
        }
        *prox = sq + 1u;
    }
    return 1;
}

void log_init(void)
{
    uint32_t prox = 0u;
    int      k;

    g_ok   = 0;
    g_prox = 0u;
    if (!flash_presente()) {
        return;
    }

    k = fim_anel(LOG_BASE, N_SUB, &prox);
    if (k < 0) {
        return;
    }
    if (k == 0) {
        /* Anel novo vazio: a numeracao continua depois de onde o anel
         * antigo, de 64 KB, parou. Uma trilha que recomeca do zero
         * esconderia o que veio antes. O anel antigo fica como esta.
         *
         * Comeca no proximo multiplo de LOG_N_REG: o primeiro registro tem
         * de cair no subsetor 0, ou fim_anel() nao o acharia no boot
         * seguinte. O salto na numeracao marca a troca de regiao. */
        k = fim_anel(LOG_BASE_ANTIGO, LOG_TAM_ANTIGO / FLASH_SUBSETOR, &prox);
        if (k < 0) {
            return;
        }
        if (k == 1) {
            prox = ((prox + LOG_N_REG - 1u) / LOG_N_REG) * LOG_N_REG;
        }
    }
    g_prox = prox;
    g_ok   = 1;
}

int log_registra(uint8_t comando, uint8_t estado, uint8_t argumento,
                 uint32_t *seq)
{
    static const uint8_t zero[4] = { 0u, 0u, 0u, 0u };

    return log_registra_extra(comando, estado, argumento, zero, seq);
}

int log_registra_extra(uint8_t comando, uint8_t estado, uint8_t argumento,
                       const uint8_t extra[4], uint32_t *seq)
{
    uint8_t  r[LOG_REG_LEN];
    uint32_t a, c;
    uint8_t  i;

    if (!g_ok) {
        return -1;
    }
    a = endereco(g_prox);

    /* Comeco de subsetor: apagar antes. Os 256 registros mais velhos vao
     * embora aqui -- e o preco do anel. */
    if ((a % FLASH_SUBSETOR) == 0u) {
        if (flash_apaga_4k(a) != 0) {
            return -1;
        }
    }

    r[0] = (uint8_t)(g_prox >> 24);
    r[1] = (uint8_t)(g_prox >> 16);
    r[2] = (uint8_t)(g_prox >> 8);
    r[3] = (uint8_t)g_prox;
    r[4] = comando;
    r[5] = estado;
    r[6] = argumento;
    r[7] = LOG_PENDENTE;
    for (i = 8u; i < 12u; i++) {
        r[i] = extra[i - 8u];
    }
    c = crc_reg(r);
    r[12] = (uint8_t)(c >> 24);
    r[13] = (uint8_t)(c >> 16);
    r[14] = (uint8_t)(c >> 8);
    r[15] = (uint8_t)c;

    if (flash_grava(a, r, LOG_REG_LEN) != 0) {
        return -1;
    }
    if (seq != 0) {
        *seq = g_prox;
    }
    g_prox++;
    return 0;
}

int log_resultado(uint32_t seq, uint8_t resultado)
{
    if (!g_ok) {
        return -1;
    }
    return flash_grava(endereco(seq) + 7u, &resultado, 1u);
}

uint32_t log_proximo(void)
{
    return g_prox;
}

int log_le(uint32_t seq, uint8_t out[LOG_REG_LEN])
{
    if (!g_ok || (seq >= g_prox) || ((g_prox - seq) > LOG_N_REG)) {
        return -1;
    }
    if (flash_le(endereco(seq), out, LOG_REG_LEN) != 0) {
        return -1;
    }
    if (!valido(out) || (be32(out) != seq)) {
        return -1;
    }
    return 0;
}

uint32_t log_pula(uint32_t seq)
{
    uint8_t  r[LOG_REG_LEN];
    uint32_t cab = seq - (seq % REG_POR_SUB), i;
    int      apagado = 1;

    if (!g_ok || (flash_le(endereco(cab), r, LOG_REG_LEN) != 0)) {
        return seq + 1u;
    }
    for (i = 0u; i < LOG_REG_LEN; i++) {
        if (r[i] != 0xFFu) {
            apagado = 0;
        }
    }
    if (apagado || (valido(r) && (be32(r) != cab))) {
        return cab + REG_POR_SUB;
    }
    return seq + 1u;
}
