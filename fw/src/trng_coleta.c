/* fw/src/trng_coleta.c -- firmware de TESTE: coleta de amostras BRUTAS da
 * fonte de ruido, para estimar a entropia pela SP 800-90B (H medido no lugar
 * da hipotese H = 0,5 dos cutoffs; ver doc/fase2-notas.md).
 *
 * NAO E BUILD DE PRODUCAO: so compila com make HSM_TESTE_TRNG=N (fw/Makefile).
 * Quem o usa e o tb_trng_coleta, pela diretiva sim-firmware, e a bancada, com
 * o scripts/trng_coleta.py.
 *
 * FRONTEIRA: ATRAVESSA, e de proposito. A amostra bruta nunca sai na
 * producao: quem a conhece preve a semente do DRBG. Aqui ela sai pela UART,
 * porque medir a fonte e o unico jeito de trocar a hipotese por um numero.
 * Por isso este arquivo nao tem comando nenhum: so roda depois do boot, num
 * bitstream que nunca vai para a producao.
 *
 * trng_coleta(), depois do boot, escreve na UART, em hexadecimal:
 *
 *   "[trng] seq N"     e N linhas "s <256 hex>": N retratos de 1024 amostras
 *                      CONSECUTIVAS (o RTL congela 1024 ciclos seguidos).
 *                      Entre um retrato e o seguinte ha um intervalo (o
 *                      tempo de escrever a linha): a sequencia longa da
 *                      norma (secao 3.1.1) e aproximada pela concatenacao.
 *   "[trng] rst N"     e N linhas "r <256 hex>": cada uma depois de desligar
 *                      e religar a fonte. As primeiras 1000 amostras de cada
 *                      linha sao a matriz de reinicio da norma (secao 3.1.4).
 *   "[trng] status XX" o TRNG_STATUS no fim (bit 6 RCT, bit 7 APT retidos).
 *   "[trng] fim"
 *
 * Os bits saem na ordem em que a fonte os produziu: o primeiro hexa da linha
 * traz as quatro amostras mais antigas, a mais antiga no bit mais alto.
 *
 * Depois disso a fonte fica ligada e o laco de comandos roda como sempre.
 */
#ifdef HSM_TESTE_TRNG

#include <neorv32.h>
#include <stdint.h>

#include "hsm_cfs.h"
#include "trng_coleta.h"

static void puts_hex(const uint8_t *p, uint32_t n)
{
    static const char hx[] = "0123456789abcdef";
    uint32_t i;
    for (i = 0u; i < n; i++) {
        neorv32_uart0_putc(hx[p[i] >> 4]);
        neorv32_uart0_putc(hx[p[i] & 0xFu]);
    }
}

static void puts_dec(uint32_t v)
{
    char b[11];
    int i = 10;
    b[i] = '\0';
    do {
        b[--i] = (char)('0' + (v % 10u));
        v /= 10u;
    } while (v != 0u && i > 0);
    neorv32_uart0_puts(&b[i]);
}

/* Um retrato e a linha dele. Devolve -1 se o retrato nao veio. */
static int linha(char tipo)
{
    static uint8_t r[HSM_TRNG_SNAP_BYTES];
    if (hsm_trng_snapshot(r) != 0) {
        neorv32_uart0_puts("[trng] retrato FALHA\r\n");
        return -1;
    }
    neorv32_uart0_putc(tipo);
    neorv32_uart0_putc(' ');
    puts_hex(r, HSM_TRNG_SNAP_BYTES);
    neorv32_uart0_puts("\r\n");
    return 0;
}

void trng_coleta(void)
{
    uint32_t i;
    uint8_t  st;

    hsm_trng_enable(1);

    neorv32_uart0_puts("[trng] seq ");
    puts_dec(HSM_TESTE_TRNG);
    neorv32_uart0_puts("\r\n");
    for (i = 0u; i < (uint32_t)HSM_TESTE_TRNG; i++) {
        if (linha('s') != 0) {
            return;
        }
    }

    neorv32_uart0_puts("[trng] rst ");
    puts_dec(HSM_TESTE_TRNG);
    neorv32_uart0_puts("\r\n");
    for (i = 0u; i < (uint32_t)HSM_TESTE_TRNG; i++) {
        /* Desligar zera os aneis, o retrato e os health tests (RTL). */
        hsm_trng_enable(0);
        hsm_trng_enable(1);
        if (linha('r') != 0) {
            return;
        }
    }

    st = (uint8_t)hsm_trng_status();
    neorv32_uart0_puts("[trng] status ");
    puts_hex(&st, 1u);
    neorv32_uart0_puts("\r\n[trng] fim\r\n");
}

#else
/* Sem HSM_TESTE_TRNG, nada: a producao nao tem este codigo. A declaracao
 * evita a unidade de traducao vazia, que o C99 nao permite. */
typedef int trng_coleta_ausente;
#endif /* HSM_TESTE_TRNG */
