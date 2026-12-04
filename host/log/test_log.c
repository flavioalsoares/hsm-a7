/* host/log/test_log.c -- o log de auditoria no PC (fase 9, etapa 9.4)
 *
 * Compila fw/src/audit_log.c contra uma flash de mentira, com as regras da
 * NOR: gravar so desce bits (AND), apagar um subsetor de 4 KB volta tudo a
 * 0xFF, e nada abaixo de 4 MB (a guarda do bitstream). Quem roda e
 * host/test_log.py.
 *
 * Prova o que a simulacao nao alcanca: uma volta inteira do anel de 8 MB
 * (524 288 registros), o boot achando o fim em qualquer ponto dela, a
 * energia caindo logo depois de apagar o subsetor 0 na virada, a migracao
 * do anel antigo de 64 KB, e quantas vezes cada subsetor foi apagado.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "audit_log.h"
#include "cmd.h"
#include "flash.h"

#define FLASH_TAM 0x1000000u
#define N_REG_ANTIGO (LOG_TAM_ANTIGO / LOG_REG_LEN)

static uint8_t *g_mem;
static uint32_t g_apaga[FLASH_TAM / FLASH_SUBSETOR];
static uint32_t g_leituras;
static int      g_falhas;

uint32_t crc32_hsm(const uint8_t *data, uint32_t len)
{
    uint32_t crc = 0xFFFFFFFFu, i;
    int b;

    for (i = 0u; i < len; i++) {
        crc ^= (uint32_t)data[i];
        for (b = 0; b < 8; b++) {
            crc = (crc >> 1) ^ (0xEDB88320u & (uint32_t)(-(int32_t)(crc & 1u)));
        }
    }
    return ~crc;
}

int flash_init(void) { return 0; }
int flash_presente(void) { return 1; }

int flash_le(uint32_t addr, uint8_t *buf, uint32_t n)
{
    if ((addr < FLASH_REGIAO_INICIO) || (addr + n > FLASH_TAM)) {
        return -1;
    }
    g_leituras++;
    memcpy(buf, &g_mem[addr], n);
    return 0;
}

int flash_apaga_4k(uint32_t addr)
{
    if ((addr < FLASH_REGIAO_INICIO) || (addr % FLASH_SUBSETOR) ||
        (addr + FLASH_SUBSETOR > FLASH_TAM)) {
        return -1;
    }
    memset(&g_mem[addr], 0xFF, FLASH_SUBSETOR);
    g_apaga[addr / FLASH_SUBSETOR]++;
    return 0;
}

int flash_grava(uint32_t addr, const uint8_t *buf, uint32_t n)
{
    uint32_t i;

    if ((addr < FLASH_REGIAO_INICIO) || (addr + n > FLASH_TAM)) {
        return -1;
    }
    for (i = 0; i < n; i++) {
        g_mem[addr + i] &= buf[i];
    }
    return 0;
}

static void falha(const char *caso, const char *msg, unsigned long a, unsigned long b)
{
    printf("FALHA %s: %s (%lu, esperado %lu)\n", caso, msg, a, b);
    g_falhas++;
}

static void confere_prox(const char *caso, uint32_t esperado)
{
    log_init();
    if (log_proximo() != esperado) {
        falha(caso, "proximo seq depois do boot", log_proximo(), esperado);
    }
}

static void grava(uint32_t n)
{
    uint32_t i, seq;

    for (i = 0; i < n; i++) {
        if (log_registra((uint8_t)(i & 0x2Fu), 2u, (uint8_t)i, &seq) != 0) {
            falha("grava", "log_registra falhou", seq, 0);
            return;
        }
        if (log_resultado(seq, 0u) != 0) {
            falha("grava", "log_resultado falhou", seq, 0);
            return;
        }
    }
}

static void zera(void)
{
    memset(g_mem, 0xFF, FLASH_TAM);
    memset(g_apaga, 0, sizeof g_apaga);
}

/* Um registro no formato do firmware antigo, no anel de 64 KB. */
static void grava_antigo(uint32_t seq)
{
    uint8_t r[LOG_REG_LEN], t[11];
    uint32_t c, a = LOG_BASE_ANTIGO + (seq % N_REG_ANTIGO) * LOG_REG_LEN;
    int i;

    if ((a % FLASH_SUBSETOR) == 0u) {
        (void)flash_apaga_4k(a);
    }
    r[0] = (uint8_t)(seq >> 24); r[1] = (uint8_t)(seq >> 16);
    r[2] = (uint8_t)(seq >> 8);  r[3] = (uint8_t)seq;
    r[4] = 0x22u; r[5] = 2u; r[6] = 0x44u; r[7] = 0x00u;
    for (i = 8; i < 12; i++) { r[i] = 0u; }
    for (i = 0; i < 7; i++) { t[i] = r[i]; }
    for (i = 0; i < 4; i++) { t[7 + i] = r[8 + i]; }
    c = crc32_hsm(t, 11u);
    r[12] = (uint8_t)(c >> 24); r[13] = (uint8_t)(c >> 16);
    r[14] = (uint8_t)(c >> 8);  r[15] = (uint8_t)c;
    (void)flash_grava(a, r, LOG_REG_LEN);
}

/* Le o log inteiro como o AUDIT_READ: comeca no mais velho guardado e
 * usa log_pula() nas falhas. Devolve quantos leu e quantas tentativas. */
static uint32_t le_tudo(uint32_t *tent)
{
    uint8_t  r[LOG_REG_LEN];
    uint32_t prox = log_proximo(), seq = 0u, n = 0u, ant = 0u;
    int      prim = 1;

    if ((prox > LOG_N_REG) && (seq < prox - LOG_N_REG)) {
        seq = prox - LOG_N_REG;
    }
    *tent = 0u;
    while (seq < prox) {
        (*tent)++;
        if (log_le(seq, r) == 0) {
            if (!prim && (seq <= ant)) {
                falha("le_tudo", "fora de ordem", seq, ant);
            }
            prim = 0;
            ant = seq;
            n++;
            seq++;
        } else {
            seq = log_pula(seq);
        }
    }
    return n;
}

int main(void)
{
    uint8_t  r[LOG_REG_LEN];
    uint32_t i, total, maior;

    g_mem = malloc(FLASH_TAM);
    if (g_mem == NULL) {
        return 2;
    }

    /* 1. vazio, e alguns registros */
    zera();
    confere_prox("vazio", 0u);
    grava(10u);
    confere_prox("10 registros", 10u);
    if (log_le(9u, r) != 0 || log_le(10u, r) == 0) {
        falha("10 registros", "log_le", 0, 0);
    }
    printf("vazio e 10 registros                ok\n");

    /* 2. uma volta e meia do anel, com boots no caminho */
    zera();
    log_init();
    total = 0u;
    while (total < LOG_N_REG + LOG_N_REG / 2u) {
        uint32_t passo = 1u + (total * 2654435761u >> 20) % 9000u;
        grava(passo);
        total += passo;
        g_leituras = 0u;
        confere_prox("volta e meia", total);
        if (g_leituras > 300u) {
            falha("volta e meia", "leituras no boot", g_leituras, 300u);
        }
        if (g_falhas > 5) {
            break;
        }
    }
    if (log_le(total - 1u, r) != 0) {
        falha("volta e meia", "o mais novo nao se le", total - 1u, 0);
    }
    if (log_le(total - LOG_N_REG + 256u, r) != 0) {
        falha("volta e meia", "um antigo ainda guardado nao se le", 0, 0);
    }
    if (log_le(total - LOG_N_REG - 1u, r) == 0) {
        falha("volta e meia", "um sobrescrito ainda se le", 0, 0);
    }
    maior = 0u;
    for (i = LOG_BASE / FLASH_SUBSETOR; i < (LOG_BASE + LOG_TAMANHO) / FLASH_SUBSETOR; i++) {
        if (g_apaga[i] > maior) {
            maior = g_apaga[i];
        }
    }
    if (maior > 2u) {
        falha("volta e meia", "apagamentos de um subsetor", maior, 2u);
    }
    printf("volta e meia do anel (%u registros) ok, no maximo %u apagamentos por subsetor\n",
           (unsigned)total, (unsigned)maior);

    /* 2b. as bordas: o mais novo no primeiro e no ultimo registro de cada
     *     subsetor das pontas do anel, na primeira e na segunda volta */
    {
        static const uint32_t marcas[] = {
            1u, 255u, 256u, 257u, 511u, 512u,
            LOG_N_REG - 257u, LOG_N_REG - 256u, LOG_N_REG - 255u,
            LOG_N_REG - 1u, LOG_N_REG, LOG_N_REG + 1u, LOG_N_REG + 256u,
            2u * LOG_N_REG - 256u, 2u * LOG_N_REG - 1u, 2u * LOG_N_REG
        };
        uint32_t m;

        zera();
        log_init();
        total = 0u;
        for (m = 0; m < sizeof marcas / sizeof marcas[0]; m++) {
            grava(marcas[m] - total);
            total = marcas[m];
            confere_prox("bordas", total);
        }
    }
    printf("bordas do anel                      ok\n");

    /* 3. a energia cai logo depois de apagar o subsetor 0 na virada */
    zera();
    log_init();
    grava(LOG_N_REG);
    (void)flash_apaga_4k(LOG_BASE);
    confere_prox("virada interrompida", LOG_N_REG);
    grava(1u);
    confere_prox("virada interrompida, depois", LOG_N_REG + 1u);
    printf("virada interrompida                 ok\n");

    /* 4. o mesmo, na segunda volta */
    zera();
    log_init();
    grava(2u * LOG_N_REG);
    (void)flash_apaga_4k(LOG_BASE);
    confere_prox("segunda virada interrompida", 2u * LOG_N_REG);
    printf("segunda virada interrompida         ok\n");

    /* 5. migracao do anel antigo: a numeracao continua, no proximo
     *    multiplo do anel novo, e nao migra de novo no boot seguinte */
    zera();
    for (i = 162565u - 5000u; i < 162565u; i++) {
        grava_antigo(i);
    }
    confere_prox("migracao", LOG_N_REG);
    grava(3u);
    confere_prox("migracao, boot seguinte", LOG_N_REG + 3u);
    if (log_le(LOG_N_REG, r) != 0 || r[0] != 0x00 || r[1] != 0x08) {
        falha("migracao", "primeiro registro novo", 0, 0);
    }
    for (i = 0; i < FLASH_TAM / FLASH_SUBSETOR; i++) {
        if ((i * FLASH_SUBSETOR >= LOG_BASE_ANTIGO) &&
            (i * FLASH_SUBSETOR < LOG_BASE_ANTIGO + LOG_TAM_ANTIGO)) {
            continue;
        }
        if ((i * FLASH_SUBSETOR < LOG_BASE) && g_apaga[i] != 0u) {
            falha("migracao", "apagou fora do anel", i, 0);
        }
    }
    {
        uint32_t lidos, tent;

        lidos = le_tudo(&tent);
        if ((lidos != 3u) || (tent > 4000u)) {
            falha("migracao", "leitura do log (lidos)", lidos, 3u);
            falha("migracao", "leitura do log (tentativas)", tent, 4000u);
        }
        grava(LOG_N_REG);
        lidos = le_tudo(&tent);
        if ((lidos < LOG_N_REG - 256u) || (lidos > LOG_N_REG) || (tent > LOG_N_REG + 4000u)) {
            falha("migracao", "leitura depois de uma volta", lidos, LOG_N_REG);
        }
    }
    printf("migracao do anel antigo             ok\n");

    /* 6. anel antigo vazio e novo vazio: comeca em 0 */
    zera();
    confere_prox("dois vazios", 0u);

    printf(g_falhas ? "FALHOU\n" : "PASS\n");
    free(g_mem);
    return g_falhas ? 1 : 0;
}
