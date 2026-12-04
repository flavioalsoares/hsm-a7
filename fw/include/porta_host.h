/* fw/include/porta_host.h -- a porta host na Ethernet (fase 9, etapa 9.4)
 *
 * FRONTEIRA: na borda. Nada aqui toca material de chave. O que chega pela
 * rede e entrada nao confiavel; quem interpreta o comando e o despachante
 * ASCII (fw/src/cmd_ascii.c), dentro da fronteira. Desde a D4 da fase 9 a
 * porta host e so a rede: a UART recusa o ASCII.
 *
 * O servico da porta TCP configurada (padrao 1500), uma conexao por vez. O
 * enquadramento e o da fase 5:
 *
 *   pedido:   LEN(2, big-endian) + mensagem ASCII
 *   resposta: LEN(2, big-endian) + resposta ASCII
 *
 * So o ASCII passa. Mensagem cujo primeiro byte nao e '0'..'~' (um opcode
 * binario de console), LEN fora de 1..CMD_MAX_LEN ou pedido que nao termina
 * em PORTA_HOST_PRAZO_MS fecham a conexao. A cerimonia, o estado e a
 * configuracao de rede continuam so no console, pela UART.
 *
 * Conexao ociosa: sem pedido nenhum por PORTA_HOST_OCIOSA_MS, ela e fechada
 * (decisao do usuario, 2026-12-03, etapa 9.5). Com uma conexao so, uma
 * ociosa seguraria a porta para sempre: a pilha TCP nao tem prazo de
 * inatividade, e o keepalive nao pega o cliente vivo que segura a porta de
 * proposito. O relogio para enquanto ha resposta sem confirmacao: quem
 * cuida desse caso e a retransmissao da uIP.
 *
 * Um pedido por vez: enquanto a resposta nao foi confirmada pelo outro
 * lado, o pedido seguinte espera na janela TCP.
 *
 * Abrir e fechar a conexao entram no log de auditoria, com o IP do outro
 * lado (decisao do usuario, 2026-12-02). Sem o registro de abertura, a
 * conexao e fechada sem atender pedido nenhum: sem log, sem execucao.
 */
#ifndef PORTA_HOST_H
#define PORTA_HOST_H

#include <stdint.h>

#include "rede.h"

/* Prazo para um pedido comecado terminar de chegar. */
#define PORTA_HOST_PRAZO_MS  5000u

/* Prazo de inatividade: conexao sem pedido nenhum e sem resposta pendente. */
#define PORTA_HOST_OCIOSA_MS 60000u

/* Motivo do fechamento, no argumento do registro de log. */
#define PORTA_HOST_FECHOU      0u   /* o outro lado fechou, ou a conexao caiu */
#define PORTA_HOST_RECUSOU     1u   /* pedido malformado ou nao ASCII */
#define PORTA_HOST_PRAZO       2u   /* pedido incompleto alem do prazo */
#define PORTA_HOST_SEM_LOG     3u   /* o registro de abertura falhou */
#define PORTA_HOST_OCIOSA      4u   /* sem pedido por PORTA_HOST_OCIOSA_MS */

/* Liga a pilha com a configuracao dada e o servico da porta host. */
void porta_host_inicio(const rede_cfg_t *cfg);

/* A cada volta do laco principal: roda a pilha e atende um pedido pronto. */
void porta_host_poll(void);

/* O que a porta pede da plataforma. No firmware, em fw/src/cmd.c; no teste
 * do PC, em host/pilha/pc.c.
 *
 *   porta_host_executa()  executa a mensagem ASCII (sem o LEN) e devolve a
 *                         resposta em *resp; o valor e o comprimento. A
 *                         resposta vale ate porta_host_limpa().
 *   porta_host_limpa()    apaga a resposta.
 *   porta_host_registra() grava no log de auditoria a abertura
 *                         (abriu = 1) ou o fechamento (abriu = 0), com o IP
 *                         do outro lado e o motivo. 0 em sucesso. */
uint16_t porta_host_executa(const uint8_t *msg, uint16_t n,
                            const uint8_t **resp);
void     porta_host_limpa(void);
int      porta_host_registra(int abriu, const uint8_t ip[4], uint8_t motivo);

#endif /* PORTA_HOST_H */
