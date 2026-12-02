/* fw/include/rede.h -- a pilha TCP/IP sobre o driver do MAC (fase 9, etapa 9.3)
 *
 * FRONTEIRA: na borda. Nada aqui toca material de chave. Tudo o que chega
 * pela rede e entrada nao confiavel; a pilha (uIP 1.0, com os patches de
 * patches/uip/) a valida antes de entregar um byte ao servico.
 *
 * O que a pilha responde: ARP para o IP daqui, ICMP eco, e TCP na porta
 * configurada, uma conexao por vez. O resto e descartado sem resposta,
 * exceto o TCP para outra porta, que recebe RST, como manda a RFC 9293.
 *
 * O servico que atende a porta ve um fluxo de bytes: recebeu() entrega o que
 * chegou, e rede_envia() poe bytes na fila de saida. Esta camada parte a fila
 * em segmentos, guarda o que foi enviado ate a confirmacao e retransmite.
 * Com a fila sem espaco para mais um segmento, a pilha para de aceitar dados
 * (o outro lado retransmite depois).
 *
 * Laco unico, sem interrupcao, como o resto do firmware: rede_poll() trata
 * no maximo um quadro e os temporizadores.
 */
#ifndef REDE_H
#define REDE_H

#include <stdint.h>

/* Fila de saida. Cabe uma resposta inteira da porta host (etapa 9.4): o
 * LEN de 2 bytes e ate CMD_MAX_PAYLOAD (3072) bytes. fw/src/porta_host.c
 * confere isso na compilacao. */
#define REDE_TX_MAX 3076u

typedef struct {
    uint8_t  mac[6];
    uint8_t  ip[4];
    uint8_t  mascara[4];
    uint8_t  gateway[4];   /* 0.0.0.0 = sem gateway */
    uint16_t porta;
} rede_cfg_t;

typedef struct {
    void (*conectou)(void);
    void (*recebeu)(const uint8_t *dados, uint16_t n);
    void (*fechou)(void);
    /* Quadro que nao e IPv4 nem ARP. NULL = descartar. Existe para o eco
     * 0x88B5 do firmware de teste (fw/src/eth_teste.c). */
    void (*outro_quadro)(uint8_t *quadro, uint16_t n);
    /* 1 = o servico nao aceita dados agora: a pilha anuncia janela zero e
     * o outro lado espera. NULL = sempre aceita. Existe para a porta host
     * (etapa 9.4), que atende um pedido por vez. */
    int (*ocupado)(void);
} rede_servico_t;

void rede_inicio(const rede_cfg_t *cfg, const rede_servico_t *srv);
void rede_poll(void);

/* Poe bytes na fila de saida. Devolve quantos couberam. So vale com
 * conexao aberta; sem conexao devolve 0. */
uint16_t rede_envia(const uint8_t *dados, uint16_t n);

/* Fecha a conexao depois de esvaziar a fila de saida. */
void rede_fecha(void);

/* 1 com conexao aberta. */
int rede_conectado(void);

/* Bytes na fila de saida: os que ainda nao sairam e os que esperam a
 * confirmacao. 0 = tudo confirmado. */
uint16_t rede_fila_n(void);

/* O IP do outro lado da conexao aberta (0.0.0.0 sem conexao). */
void rede_remoto(uint8_t ip[4]);

/* O que a pilha pede da plataforma. No firmware, em fw/src/rede_neorv32.c;
 * no teste do PC, em host/pilha/pc.c.
 *   clock_time()      relogio da pilha, em ms (clock.h da uIP)
 *   rede_aleatorio()  n bytes aleatorios; 0 em sucesso. No firmware, o
 *                     DRBG. Usado no numero de sequencia inicial do TCP. */
int rede_aleatorio(uint8_t *b, uint32_t n);

#endif /* REDE_H */
