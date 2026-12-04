/* fw/src/rede_neorv32.c -- o que a pilha TCP/IP pede da plataforma
 * (fase 9, etapa 9.3). No teste do PC, host/pilha/pc.c faz o mesmo papel.
 *
 * FRONTEIRA: dentro, sem material de chave.
 *
 * clock_time() da uIP (clock.h): ms desde o boot, do CLINT, que conta na
 * frequencia do clock do sistema. Da a volta em 49 dias; timer.c da uIP
 * compara por diferenca, e a volta nao atrapalha.
 *
 * rede_aleatorio(): bytes do DRBG do dispositivo, o mesmo do RANDOM. O
 * numero de sequencia inicial do TCP nao e chave, mas previsivel ele abre
 * a injecao de segmentos (RFC 6528).
 */
#include <stdint.h>
#include <neorv32.h>

#include "clock.h"
#include "drbg.h"
#include "rede.h"

clock_time_t clock_time(void)
{
    uint64_t por_ms = (uint64_t)NEORV32_SYSINFO->CLK / 1000ull;

    if (por_ms == 0u) {
        por_ms = 1u;
    }
    return (clock_time_t)(neorv32_clint_time_get() / por_ms);
}

int rede_aleatorio(uint8_t *b, uint32_t n)
{
    return (drbg_dispositivo_bytes(b, n) == 0) ? 0 : -1;
}
