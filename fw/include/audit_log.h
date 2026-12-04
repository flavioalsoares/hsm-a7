/* fw/include/audit_log.h -- log de auditoria na flash
 *
 * FRONTEIRA: dentro, e sem material de chave. O log e uma das coisas que
 * PODEM sair (CLAUDE.md, regra 3): ele registra o que foi pedido, em que
 * estado, sobre qual slot, e com que resultado -- nunca bytes de chave,
 * nunca payload.
 *
 * ---------------------------------------------------------------------
 * GRAVADO ANTES DE EXECUTAR
 *
 * PLANO.md secao 5. Um registro escrito depois so conta o que deu certo;
 * a tentativa que travou o dispositivo, ou que foi cortada pela energia
 * no meio, nao apareceria. Entao:
 *
 *   1. antes do handler: o registro vai para a flash com o RESULTADO em
 *      0xFF -- "pendente";
 *   2. depois: so o byte de resultado e programado por cima.
 *
 * O passo 2 nao precisa apagar nada. Flash so DESCE bits, e 0xFF e o
 * valor apagado: programar o resultado sobre ele e uma escrita de um
 * byte. Um registro que ficou em 0xFF e um comando que comecou e nao
 * terminou -- exatamente o que a trilha forense quer ver.
 *
 * E se o registro nao puder ser gravado, o comando NAO executa
 * (STATUS_LOG_FAIL). A unica excecao e o ZEROIZE: um dispositivo que nao
 * consegue apagar a chave porque o log esta com defeito e pior que um
 * que apaga sem registrar.
 *
 * ---------------------------------------------------------------------
 * FORMATO -- 16 bytes por registro, big-endian
 *
 *   0..3   seq        numero de sequencia, sobe 1 por registro
 *   4      comando    opcode; 0x00 = boot, 0x0F = violacao de ambiente
 *   5      estado     estado do dispositivo ANTES do comando
 *   6      argumento  primeiro byte do payload (handle, indice...), ou 0
 *   7      resultado  status devolvido; 0xFF = pendente
 *   8..11  extra      0; nos registros de conexao da porta host, o IP
 *                     do outro lado
 *   12..15 crc32      sobre os bytes 0..6 e 8..11 (o 7 fica de fora,
 *                     porque e escrito depois)
 *
 * Anel de 8 MB = 524 288 registros (64 KB e 4096 ate a etapa 9.4). O
 * registro de numero `seq` mora na posicao seq % LOG_N_REG -- entao achar
 * um registro antigo e conta, nao busca. Ao entrar num subsetor novo, ele
 * e apagado: os 256 registros mais velhos se perdem. Limitacao
 * documentada, nao resolvida.
 *
 * DESGASTE. Gravar um registro quase nao gasta a flash; apagar gasta, e
 * cada subsetor e apagado uma vez por volta do anel. Com 64 KB, um comando
 * em laco pela rede (545 registros/s, medido na placa) dava uma volta a
 * cada 7,5 s, e a flash aguenta da ordem de 100 000 apagamentos por setor:
 * cerca de 9 dias. Com 8 MB, uma volta leva 16 min, e o mesmo laco levaria
 * cerca de 3 anos sem parar. Gasto o log, toda gravacao falha e o
 * dispositivo recusa os comandos que entram nele (LOG_FAIL).
 *
 * MUDANCA DE REGIAO. O anel antigo (0x410000, 64 KB) nao e apagado nem
 * lido pelo AUDIT_READ. Com o anel novo vazio, log_init() continua a
 * numeracao depois de onde o antigo parou, no proximo multiplo de
 * LOG_N_REG (o primeiro registro tem de cair no subsetor 0), para a
 * trilha nao recomecar do zero. O salto marca a troca de regiao.
 */
#ifndef AUDIT_LOG_H
#define AUDIT_LOG_H

#include <stdint.h>

#define LOG_BASE        0x800000u
#define LOG_TAMANHO     0x800000u           /* 8 MB */
#define LOG_BASE_ANTIGO 0x410000u           /* o anel de 64 KB, ate a 9.4 */
#define LOG_TAM_ANTIGO  0x10000u
#define LOG_REG_LEN     16u
#define LOG_N_REG       (LOG_TAMANHO / LOG_REG_LEN)
#define LOG_PENDENTE    0xFFu
#define LOG_CMD_BOOT    0x00u
#define LOG_CMD_TAMPER  0x0Fu   /* argumento = causa, HSM_ENV_* */

/* Porta host na Ethernet (fase 9, etapa 9.4). O IP do outro lado vai nos
 * bytes 8..11. Nenhum dos dois e opcode: um pedido 0x0D ou 0x0E pela UART
 * recebe UNKNOWN_CMD. */
#define LOG_CMD_TCP_ABRE   0x0Du  /* argumento = 0 */
#define LOG_CMD_TCP_FECHA  0x0Eu  /* argumento = motivo, PORTA_HOST_* */

/* Acha o fim do log. Chamado no boot, depois de flash_init(). */
void log_init(void);

/* Grava um registro com resultado pendente. `*seq` recebe o numero dele.
 * Devolve 0 em sucesso. */
int log_registra(uint8_t comando, uint8_t estado, uint8_t argumento,
                 uint32_t *seq);

/* O mesmo, com os bytes 8..11 dados. */
int log_registra_extra(uint8_t comando, uint8_t estado, uint8_t argumento,
                       const uint8_t extra[4], uint32_t *seq);

/* Programa o resultado de um registro ja gravado. */
int log_resultado(uint32_t seq, uint8_t resultado);

/* Proximo numero de sequencia (= quantos registros ja houve). */
uint32_t log_proximo(void);

/* Le o registro `seq` para `out` (16 bytes). Devolve 0 se ele existe e o
 * CRC confere; -1 se foi sobrescrito, nunca existiu ou esta corrompido. */
int log_le(uint32_t seq, uint8_t out[LOG_REG_LEN]);

/* O proximo seq a tentar depois de log_le(seq) falhar. Se o subsetor
 * daquele seq nao tem a volta dele (cabeca apagada, ou com o seq de outra
 * volta), pula o subsetor inteiro: 256 de uma vez. Sem isso, o salto da
 * troca de regiao custaria centenas de milhares de leituras ao AUDIT_READ.
 * Cabeca corrompida (CRC errado, nao apagada) anda de um em um, para nao
 * esconder registros validos depois dela. */
uint32_t log_pula(uint32_t seq);

#endif /* AUDIT_LOG_H */
