/* fw/include/redecfg.h -- configuracao de rede persistente (fase 9, D5)
 *
 * FRONTEIRA: dentro, sem material de chave. IP, mascara, gateway e porta
 * nao sao segredo.
 *
 * Quem configura e o console (NET_SET, NET_READ; ver cmd.h). Nao ha comando
 * de rede pela rede: quem muda a rede pela propria rede pode se trancar
 * fora ou desviar o trafego. A configuracao gravada vale no PROXIMO boot; a
 * pilha nao troca de endereco com uma conexao aberta.
 *
 * Duas copias na regiao segura da flash, como o registro da LMK
 * (persist.h), mas separadas dele: o ZEROIZE apaga as chaves e a rede
 * fica, como o log. Cada gravacao vai para a copia que nao esta em uso, e
 * no boot vale a de maior contador cujo CRC e valores conferem. Sem copia
 * valida, vale a configuracao de fabrica.
 *
 *   0..3    "NET1"
 *   4..7    contador
 *   8..11   IP
 *   12..15  mascara
 *   16..19  gateway (0.0.0.0 = sem gateway)
 *   20..21  porta TCP
 *   22..23  reservado (0)
 *   24..27  crc32 sobre 0..23
 */
#ifndef REDECFG_H
#define REDECFG_H

#include <stdint.h>

#include "rede.h"

#define REDECFG_COPIA_A  0x402000u
#define REDECFG_COPIA_B  0x403000u

/* IP(4) mascara(4) gateway(4) porta(2): o pedido do NET_SET */
#define REDECFG_LEN      14u

/* Configuracao de fabrica: 10.10.10.10/24, sem gateway, porta 1500, MAC
 * 02:48:53:4D:00:01 (PLANO.md, fase 9, D5). */
void redecfg_fabrica(rede_cfg_t *c);

/* Le a copia valida mais nova. Sem copia valida, a de fabrica. Devolve 1
 * se veio da flash, 0 se e a de fabrica. */
int redecfg_carrega(rede_cfg_t *c);

/* Confere os 14 bytes de um pedido: mascara contigua de /1 a /30; IP fora
 * de 0/8, 127/8, multicast e 240/4, e nem endereco de rede nem broadcast
 * da sub-rede; gateway 0.0.0.0, ou na mesma sub-rede, diferente do IP, e
 * nem rede nem broadcast; porta diferente de 0. Devolve 0 se valido. */
int redecfg_valida(const uint8_t v[REDECFG_LEN]);

/* Grava na copia que nao esta em uso e confere lendo de volta. So depois
 * de redecfg_valida(). Devolve 0 em sucesso. */
int redecfg_salva(const uint8_t v[REDECFG_LEN]);

/* A configuracao carregada no boot, a que esta valendo. Devolve 1 se veio
 * da flash, 0 se e a de fabrica. Antes de redecfg_carrega(), a de fabrica. */
int redecfg_vigor(rede_cfg_t *c);

/* Os 14 bytes da configuracao gravada (a que vale no proximo boot). */
void redecfg_gravada(uint8_t v[REDECFG_LEN]);

/* Os 14 bytes de uma configuracao. */
void redecfg_serializa(const rede_cfg_t *c, uint8_t v[REDECFG_LEN]);

#endif /* REDECFG_H */
