/* fw/src/eth.c -- driver do MAC Ethernet (fase 9, etapa 9.2)
 *
 * FRONTEIRA: na borda. Ver fw/include/eth.h. O que este arquivo le do
 * buffer de recepcao foi escrito pela rede: o tamanho vem conferido contra o
 * limite de quem chama antes de qualquer copia.
 *
 * O build de producao da etapa 9.2 nao chama nada daqui: o ligador descarta
 * as funcoes (--gc-sections), e a imagem da IMEM fica igual. Quem chama e o
 * firmware de teste (HSM_TESTE_ETH, fw/src/eth_teste.c).
 */
#include "eth.h"

#define REG(o)      (*(volatile uint32_t *)(ETH_BASE + (o)))
#define R_ID        0x000u
#define R_ESTADO    0x004u
#define R_RX_TAM    0x008u
#define R_RX_LIBERA 0x00Cu
#define R_TX_TAM    0x010u
#define R_MAC_ALTO  0x014u
#define R_MAC_BAIXO 0x018u
#define R_PHY       0x01Cu
#define R_CNT_RX    0x020u
#define R_CNT_ERR   0x024u
#define R_CNT_TX    0x028u
#define RX_BUF      0x800u
#define TX_BUF      0x1000u

/* Uma transmissao de 1514 bytes a 100 Mbit/s leva ~122 us. Cada volta le um
 * registrador pelo XBUS (alguns ciclos a 100 MHz): 100 000 voltas passam de
 * 1 ms, com folga. */
#define TX_ESPERA_MAX 100000u

int eth_presente(void)
{
    return REG(R_ID) == ETH_ID_ESPERADO;
}

uint32_t eth_estado(void)
{
    return REG(R_ESTADO);
}

uint32_t eth_phy(void)
{
    return REG(R_PHY);
}

void eth_mac_define(const uint8_t mac[6])
{
    REG(R_MAC_ALTO)  = ((uint32_t)mac[0] << 8) | mac[1];
    REG(R_MAC_BAIXO) = ((uint32_t)mac[2] << 24) | ((uint32_t)mac[3] << 16) |
                       ((uint32_t)mac[4] << 8)  |  (uint32_t)mac[5];
}

int eth_recebe(uint8_t *buf, uint32_t max)
{
    uint32_t n, i, w;

    if ((REG(R_ESTADO) & ETH_EST_RX) == 0u) {
        return 0;
    }
    n = REG(R_RX_TAM);
    if ((n > max) || (n > ETH_QUADRO_MAX + 4u) || (n < ETH_QUADRO_MIN)) {
        REG(R_RX_LIBERA) = 1u;
        return -1;
    }
    for (i = 0; i < n; i += 4u) {
        w = REG(RX_BUF + i);
        buf[i] = (uint8_t)w;
        if (i + 1u < n) { buf[i + 1u] = (uint8_t)(w >> 8);  }
        if (i + 2u < n) { buf[i + 2u] = (uint8_t)(w >> 16); }
        if (i + 3u < n) { buf[i + 3u] = (uint8_t)(w >> 24); }
    }
    REG(R_RX_LIBERA) = 1u;
    return (int)n;
}

int eth_envia(const uint8_t *buf, uint32_t len)
{
    uint32_t i, w, k, espera = 0;

    if ((len < ETH_QUADRO_MIN) || (len > ETH_QUADRO_MAX)) {
        return -1;
    }
    /* O buffer de transmissao e um so: escrever nele durante o envio
     * anterior trocaria bytes do quadro que esta saindo. */
    while ((REG(R_ESTADO) & ETH_EST_TX) != 0u) {
        if (++espera >= TX_ESPERA_MAX) {
            return -1;
        }
    }
    for (i = 0; i < len; i += 4u) {
        w = 0u;
        for (k = 0; (k < 4u) && (i + k < len); k++) {
            w |= (uint32_t)buf[i + k] << (8u * k);
        }
        REG(TX_BUF + i) = w;
    }
    REG(R_TX_TAM) = len;
    return 0;
}

void eth_contadores(uint32_t c[3])
{
    c[0] = REG(R_CNT_RX);
    c[1] = REG(R_CNT_ERR);
    c[2] = REG(R_CNT_TX);
}
