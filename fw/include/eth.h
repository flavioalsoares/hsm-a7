/* fw/include/eth.h -- driver do MAC Ethernet (fase 9, etapa 9.2)
 *
 * FRONTEIRA: na borda. Tudo o que chega por aqui vem de fora e e tratado
 * como hostil; tudo o que sai por aqui sai do dispositivo. Nenhuma funcao
 * deste driver toca material de chave.
 *
 * O MAC fica numa janela de 8 KB do XBUS, em ETH_BASE (rtl/eth/eth_mac_regs.v
 * tem o mapa). Sem DMA: estas funcoes copiam os bytes com load e store.
 */
#ifndef ETH_H
#define ETH_H

#include <stdint.h>

#define ETH_BASE        0xF0000000u
#define ETH_ID_ESPERADO 0x45544830u     /* "ETH0" */
#define ETH_QUADRO_MAX  1514u           /* sem FCS */
#define ETH_QUADRO_MIN  14u

/* ESTADO */
#define ETH_EST_LINK    0x01u
#define ETH_EST_100     0x02u
#define ETH_EST_RX      0x04u
#define ETH_EST_TX      0x08u
#define ETH_EST_PHY     0x10u

/* 1 se o ID do MAC responde. */
int      eth_presente(void);
uint32_t eth_estado(void);
/* {PHYSR, BMSR} */
uint32_t eth_phy(void);

/* Programa o filtro de destino. Sem isto, so broadcast passa. */
void     eth_mac_define(const uint8_t mac[6]);

/* Copia o quadro do buffer de recepcao para buf e devolve o buffer ao MAC.
 * Devolve o tamanho; 0 se nao ha quadro; -1 se o quadro nao cabe em max (o
 * quadro e descartado). */
int      eth_recebe(uint8_t *buf, uint32_t max);

/* Escreve o quadro no buffer de transmissao e dispara. Espera a transmissao
 * anterior terminar, com limite. Devolve 0, ou -1 (tamanho fora de
 * 14..1514, ou o MAC nao liberou). */
int      eth_envia(const uint8_t *buf, uint32_t len);

/* c[0] = CNT_RX, c[1] = CNT_ERR, c[2] = CNT_TX (formato no mapa do RTL). */
void     eth_contadores(uint32_t c[3]);

#endif /* ETH_H */
