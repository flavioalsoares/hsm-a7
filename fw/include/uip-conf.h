/*
 * uip-conf.h -- configuracao da pilha uIP 1.0 neste HSM (fase 9, etapa 9.3)
 *
 * A uIP le este arquivo por uipopt.h. Tudo o que nao esta aqui fica no
 * padrao de uipopt.h, e os padroes que importam estao comentados abaixo.
 *
 * Lado da fronteira: nenhum. A pilha nao toca em chave. Ela so recebe e
 * monta quadros em uip_buf, e o que chega pela rede e entrada nao confiavel.
 *
 * O que fica DESLIGADO, e por que:
 *   - UDP: o HSM so atende TCP na porta configurada. Sem UDP nao ha DNS nem
 *     DHCP, e quatro falhas do AMNESIA:33 (todas no cliente DNS) ficam fora
 *     do binario.
 *   - remontagem de fragmentos (UIP_REASSEMBLY, padrao 0): fragmento IP e
 *     descartado. Fecha a CVE-2020-17438.
 *   - dados urgentes (UIP_URGDATA, padrao 0).
 *   - endereco pelo ping (UIP_PINGADDRCONF, padrao 0).
 *   - broadcast IP (UIP_BROADCAST, padrao 0).
 *   - IPv6.
 *   - log e estatisticas: nao ha para onde mandar texto, e o firmware de
 *     producao e mudo.
 */
#ifndef UIP_CONF_H
#define UIP_CONF_H

#include <stdint.h>

typedef uint8_t  u8_t;
typedef uint16_t u16_t;
typedef unsigned short uip_stats_t;

/* Uma conexao TCP por vez, numa porta so (D2). */
#define UIP_CONF_MAX_CONNECTIONS 1
#define UIP_CONF_MAX_LISTENPORTS 1

/* Quadro Ethernet inteiro, sem FCS: 14 + 1500. MSS = 1460. */
#define UIP_CONF_BUFFER_SIZE     1514

#define UIP_CONF_BYTE_ORDER      UIP_LITTLE_ENDIAN
#define UIP_CONF_LOGGING         0
#define UIP_CONF_STATISTICS      0
#define UIP_CONF_UDP             0
#define UIP_CONF_ARPTAB_SIZE     4

/* O servico que atende a porta. Ver fw/include/rede.h. */
typedef struct {
    uint16_t pendente;  /* bytes enviados e ainda nao confirmados */
} uip_tcp_appstate_t;

void rede_appcall(void);
#define UIP_APPCALL rede_appcall

/* Numero de sequencia inicial de cada conexao (patch 0006). No HSM vem do
 * DRBG; sem numero aleatorio, a conexao nao abre. Ver fw/src/rede.c. */
int rede_iss(u8_t iss[4]);
#define UIP_CONF_ISS(iss) rede_iss(iss)

#endif
