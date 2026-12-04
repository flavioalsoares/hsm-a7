/* fw/src/porta_host.c -- a porta host na Ethernet (fase 9, etapa 9.4)
 *
 * FRONTEIRA: na borda. Nenhuma funcao daqui toca material de chave: o
 * pedido vai inteiro para porta_host_executa(), que e o despachante ASCII,
 * e a resposta volta inteira para a fila de saida da pilha. Ver
 * fw/include/porta_host.h.
 *
 * Este arquivo nao usa nada do NEORV32: o mesmo codigo roda no teste do PC
 * (host/test_pilha.py, com host/pilha/pc.c no papel da plataforma).
 *
 * O pedido e montado em g_buf a partir dos bytes que a pilha entrega, em
 * qualquer corte de segmentos. Ele so e executado com a fila de saida
 * vazia, isto e, com a resposta anterior ja confirmada; enquanto isso o
 * servico se declara ocupado e a pilha anuncia janela zero. A resposta
 * inteira cabe na fila (REDE_TX_MAX), entao nunca sai pela metade.
 */
#include <stdint.h>
#include <string.h>

#include "clock.h"

#include "cmd.h"
#include "cmd_ascii.h"
#include "porta_host.h"
#include "rede.h"
#include "wipe.h"

#define PH_BUF  (2u + CMD_MAX_LEN)

/* A resposta mais longa (LEN + CMD_MAX_PAYLOAD) cabe na fila de saida. */
typedef char porta_host_fila_cabe[(REDE_TX_MAX >= 2u + CMD_MAX_PAYLOAD) ? 1 : -1];

static uint8_t      g_buf[PH_BUF];
static uint16_t     g_n;          /* bytes em g_buf */
static uint8_t      g_recusa;     /* 1: a conexao vai fechar, nada mais entra */
static uint8_t      g_motivo;     /* motivo do fechamento, para o log */
static uint8_t      g_ip[4];      /* o outro lado, para o log */
static clock_time_t g_inicio;     /* chegada do primeiro byte do pedido */
static clock_time_t g_ultimo;     /* ultima atividade: abertura, byte ou resposta */

static uint16_t len_pedido(void)
{
    return (uint16_t)(((uint16_t)g_buf[0] << 8) | (uint16_t)g_buf[1]);
}

static int completo(void)
{
    return (g_n >= 2u) && (g_n >= (uint16_t)(2u + len_pedido()));
}

static void recusa(uint8_t motivo)
{
    g_recusa = 1u;
    g_motivo = motivo;
    wipe(g_buf, sizeof g_buf);
    g_n = 0u;
    rede_fecha();
}

/* Confere o que ja chegou do pedido: o LEN e o primeiro byte. */
static void confere_cabeca(void)
{
    uint16_t len;

    if (g_n >= 2u) {
        len = len_pedido();
        if ((len < CMD_MIN_LEN) || (len > CMD_MAX_LEN)) {
            recusa(PORTA_HOST_RECUSOU);
            return;
        }
    }
    if (g_n >= 3u) {
        /* So o ASCII do host. Um opcode binario e do console. */
        if ((g_buf[2] < ASCII_PRIMEIRO_MIN) || (g_buf[2] > ASCII_PRIMEIRO_MAX)) {
            recusa(PORTA_HOST_RECUSOU);
        }
    }
}

static void ph_conectou(void)
{
    wipe(g_buf, sizeof g_buf);
    g_n      = 0u;
    g_recusa = 0u;
    g_motivo = PORTA_HOST_FECHOU;
    g_ultimo = clock_time();
    rede_remoto(g_ip);
    if (porta_host_registra(1, g_ip, 0u) != 0) {
        recusa(PORTA_HOST_SEM_LOG);
    }
}

static void ph_recebeu(const uint8_t *dados, uint16_t n)
{
    if (g_recusa || (n == 0u)) {
        return;
    }
    if (n > (uint16_t)(PH_BUF - g_n)) {
        /* Mais que um pedido maximo esperando: so com pedidos enfileirados
         * sem esperar a resposta, que o protocolo nao preve. */
        recusa(PORTA_HOST_RECUSOU);
        return;
    }
    g_ultimo = clock_time();
    if (g_n == 0u) {
        g_inicio = g_ultimo;
    }
    memcpy(&g_buf[g_n], dados, n);
    g_n = (uint16_t)(g_n + n);
    confere_cabeca();
}

static void ph_fechou(void)
{
    wipe(g_buf, sizeof g_buf);
    g_n = 0u;
    (void)porta_host_registra(0, g_ip, g_motivo);
    g_recusa = 0u;
}

static int ph_ocupado(void)
{
    return completo();
}

static const rede_servico_t g_srv = {
    ph_conectou,
    ph_recebeu,
    ph_fechou,
    0,              /* outro_quadro: descartar */
    ph_ocupado
};

void porta_host_inicio(const rede_cfg_t *cfg)
{
    wipe(g_buf, sizeof g_buf);
    g_n      = 0u;
    g_recusa = 0u;
    rede_inicio(cfg, &g_srv);
}

void porta_host_poll(void)
{
    const uint8_t *resp;
    uint8_t  cab[2];
    uint16_t len, rn, resto;

    rede_poll();

    if (!rede_conectado() || g_recusa) {
        return;
    }

    if (completo()) {
        /* A resposta anterior ainda nao foi confirmada: espera. */
        if (rede_fila_n() != 0u) {
            return;
        }
        len = len_pedido();
        rn  = porta_host_executa(&g_buf[2], len, &resp);
        cab[0] = (uint8_t)(rn >> 8);
        cab[1] = (uint8_t)(rn & 0xFFu);
        /* Com a fila vazia, cabe inteira (porta_host_fila_cabe). Se o
         * outro lado fechou durante a execucao, rede_envia() devolve 0 e a
         * resposta se perde, como na ponte. */
        (void)rede_envia(cab, 2u);
        (void)rede_envia(resp, rn);
        porta_host_limpa();

        /* Tira o pedido da frente. O que vem depois e o comeco do proximo. */
        resto = (uint16_t)(g_n - (uint16_t)(2u + len));
        memmove(g_buf, &g_buf[2u + len], resto);
        wipe(&g_buf[resto], (size_t)(PH_BUF - resto));
        g_n = resto;
        if (g_n > 0u) {
            g_inicio = clock_time();
            confere_cabeca();
        }
        return;
    }

    if ((g_n > 0u) &&
        ((clock_time_t)(clock_time() - g_inicio) > (clock_time_t)PORTA_HOST_PRAZO_MS)) {
        recusa(PORTA_HOST_PRAZO);
        return;
    }

    /* Inatividade. Com resposta na fila, o relogio para: a retransmissao
     * da uIP decide se o outro lado ainda esta la. */
    if (rede_fila_n() != 0u) {
        g_ultimo = clock_time();
    } else if ((g_n == 0u) &&
               ((clock_time_t)(clock_time() - g_ultimo) >
                (clock_time_t)PORTA_HOST_OCIOSA_MS)) {
        recusa(PORTA_HOST_OCIOSA);
    }
}
