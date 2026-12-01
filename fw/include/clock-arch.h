/*
 * clock-arch.h -- relogio da pilha uIP (fase 9, etapa 9.3)
 *
 * clock_time() conta milissegundos desde o boot. No firmware vem do CLINT
 * (fw/src/rede_neorv32.c); no teste do PC, do relogio que o teste controla
 * (host/pilha/pc.c).
 */
#ifndef CLOCK_ARCH_H
#define CLOCK_ARCH_H

#include <stdint.h>

typedef uint32_t clock_time_t;
#define CLOCK_CONF_SECOND 1000u

#endif
