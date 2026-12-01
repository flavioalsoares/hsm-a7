/* fw/src/relogio.c -- relogio da pilha TCP/IP (fase 9, etapa 9.3)
 *
 * FRONTEIRA: nenhuma; nao toca chave. clock_time() da uIP (clock.h): ms
 * desde o boot, do CLINT, que conta na frequencia do clock do sistema. Da a
 * volta em 49 dias; timer.c da uIP compara por diferenca, e a volta nao
 * atrapalha.
 */
#include <stdint.h>
#include <neorv32.h>

#include "clock.h"

clock_time_t clock_time(void)
{
    uint64_t por_ms = (uint64_t)NEORV32_SYSINFO->CLK / 1000ull;

    if (por_ms == 0u) {
        por_ms = 1u;
    }
    return (clock_time_t)(neorv32_clint_time_get() / por_ms);
}
