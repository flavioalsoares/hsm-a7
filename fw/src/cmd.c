/* fw/src/cmd.c -- enquadramento, CRC e despacho de comandos
 *
 * FRONTEIRA: fora. Este modulo so ve bytes do host. Nenhum handler daqui
 * pode devolver material de chave em claro -- PLANO.md secao 1.
 *
 * O parser de recepcao e a superficie de ataque mais exposta do dispositivo:
 * e o unico codigo que processa entrada arbitraria antes de qualquer
 * verificacao. Por isso ele e deliberadamente burro -- maquina de estados
 * explicita, todos os limites checados, sem alocacao, sem recursao.
 */
/* Sem <string.h> de proposito. O NEORV32 e freestanding e este firmware
 * tambem: nenhuma funcao de libc, todos os lacos explicitos, limpeza pelo
 * wipe() proprio. Menos codigo linkado e menos superficie -- e num HSM
 * "menos coisa que eu nao escrevi" e um objetivo, nao um efeito colateral. */
#include <neorv32.h>

#include "aes_modos.h"
#include "aes128.h"
#include "cmac.h"
#include "versao.h"
#include "cmd.h"
#include "cmd_ascii.h"
#include "audit_log.h"
#include "persist.h"
#include "porta_host.h"
#include "redecfg.h"
#include "flash.h"
#include "drbg.h"
#include "des.h"
#include "dualctl.h"
#include "hsm_cfs.h"
#include "kat.h"
#include "keystore.h"
#include "sha.h"
#include "state.h"
#include "tr31.h"
#include "wipe.h"

/* ------------------------------------------------------------------ */
/* CRC32 (IEEE 802.3 refletido) -- compativel com zlib.crc32           */
/* ------------------------------------------------------------------ */

/* Sem tabela: 1 KB de IMEM vale mais que os ciclos economizados. A 115200
 * baud sobram ~8600 ciclos de 100 MHz por byte recebido; o laco de 8
 * iteracoes cabe com folga de tres ordens de grandeza. */
uint32_t crc32_hsm(const uint8_t *data, uint32_t len)
{
    uint32_t crc = 0xFFFFFFFFu;

    for (uint32_t i = 0u; i < len; i++) {
        crc ^= (uint32_t)data[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = (uint32_t)(-(int32_t)(crc & 1u));
            crc = (crc >> 1) ^ (0xEDB88320u & mask);
        }
    }

    return ~crc;
}

/* ------------------------------------------------------------------ */
/* Handlers                                                            */
/* ------------------------------------------------------------------ */

/* Assinatura: recebe o payload do pedido, escreve o payload da resposta.
 * out_len entra com o espaco disponivel e sai com o usado. */
typedef hsm_status_t (*cmd_handler_t)(const uint8_t *in, uint16_t in_len,
                                      uint8_t *out, uint16_t *out_len);

static hsm_status_t h_ping(const uint8_t *in, uint16_t in_len,
                           uint8_t *out, uint16_t *out_len)
{
    (void)in;

    /* PING nao leva payload. Recusar payload em vez de ignorar: aceitar
     * lixo silenciosamente esconde erro de enquadramento do host. */
    if (in_len != 0u) {
        *out_len = 0u;
        return STATUS_BAD_PARAM;
    }

    out[0] = 'P';
    out[1] = 'O';
    out[2] = 'N';
    out[3] = 'G';
    *out_len = 4u;

    return STATUS_OK;
}

static hsm_status_t h_get_version(const uint8_t *in, uint16_t in_len,
                                  uint8_t *out, uint16_t *out_len)
{
    (void)in;

    if (in_len != 0u) {
        *out_len = 0u;
        return STATUS_BAD_PARAM;
    }

    /* major, minor, patch, estado atual.
     * O estado vai aqui porque o host precisa saber com o que esta falando
     * antes de mandar qualquer comando sensivel. */
    out[0] = (uint8_t)HSM_VERSAO_MAJOR;
    out[1] = (uint8_t)HSM_VERSAO_MINOR;
    out[2] = (uint8_t)HSM_VERSAO_PATCH;
    out[3] = (uint8_t)state_get();
    *out_len = 4u;

    return STATUS_OK;
}

/* GET_BUILD -- identifica o firmware gravado: major, minor, patch e o
 * SHA-256 da memoria de codigo inteira (128 KB), calculado AGORA.
 *
 * O numero de versao diz a etapa. O hash diz o conteudo, byte a byte: o
 * host o compara com o do arquivo compilado e sabe se e aquele firmware.
 *
 * Checklist:
 *   estados      todo estado normal, inclusive antes da cerimonia: e
 *                diagnostico, como GET_VERSION e GET_DNA.
 *   dual control nao.
 *   vazamento    nenhum. O firmware nao e segredo, e o comando nao toca
 *                chave. Em laco, devolve sempre o mesmo valor.
 *   exportability nao se aplica.
 *   log          nao: informativo, como os demais.
 *
 * A IMEM e ROM e comeca no endereco 0. O ponteiro vem de uma variavel
 * volatile para o compilador nao tratar a leitura do endereco 0 como
 * desreferencia de ponteiro nulo. */
static hsm_status_t h_get_build(const uint8_t *in, uint16_t in_len,
                                uint8_t *out, uint16_t *out_len)
{
    static volatile uintptr_t imem_base = 0u;
    const uint8_t *imem = (const uint8_t *)imem_base;

    (void)in;
    *out_len = 0u;
    if (in_len != 0u) {
        return STATUS_BAD_PARAM;
    }
    out[0] = (uint8_t)HSM_VERSAO_MAJOR;
    out[1] = (uint8_t)HSM_VERSAO_MINOR;
    out[2] = (uint8_t)HSM_VERSAO_PATCH;
    if (hsm_sha256(imem, HSM_IMEM_BYTES, &out[3]) != 0) {
        return STATUS_CRYPTO_FAIL;
    }
    *out_len = (uint16_t)(3u + HSM_SHA256_LEN);
    return STATUS_OK;
}

static hsm_status_t h_get_dna(const uint8_t *in, uint16_t in_len,
                              uint8_t *out, uint16_t *out_len)
{
    (void)in;

    if (in_len != 0u) {
        *out_len = 0u;
        return STATUS_BAD_PARAM;
    }

    /* Devolve a identidade de fabrica do die: 57 bits em 8 bytes,
     * big-endian, com os 7 bits mais altos em zero.
     *
     * O caminho ate aqui e o registrador DNA do CFS. Nao ha outro: o
     * DNA_PORT e primitiva Xilinx e o XBUS esta desligado por decisao de
     * seguranca (rtl/soc/neorv32_wrapper.vhd).
     *
     * Checklist do CLAUDE.md para comando novo:
     *   estados      todos (ST_NORMAL) -- e identidade, nao operacao
     *   dual control nao
     *   vazamento    nenhum. O DNA e publico: qualquer um com JTAG le o
     *                mesmo valor. Chamar em laco devolve sempre a mesma
     *                constante, entao nao ha oraculo aqui.
     *   exportability nao se aplica -- nao e material de chave, e nunca
     *                pode virar material de chave. Ver hsm_cfs.h.
     *
     * Nao ha caminho de erro que revele o estado interno: se o hardware
     * nao terminou a leitura, sai INTERNAL_ERROR sem payload. */
    if (hsm_cfs_dna(out) != 0) {
        *out_len = 0u;
        return STATUS_INTERNAL_ERROR;
    }

    *out_len = HSM_DNA_LEN;
    return STATUS_OK;
}


/* ==================================================================== */
/* Fase 2 -- primitivas                                                 */
/*                                                                      */
/* ⚠ AES_ENC (0x10), AES_DEC (0x11) e HMAC (0x13) NAO EXISTEM MAIS.     */
/*    Os dois primeiros sairam em 2026-09-01; o HMAC em 2026-09-25,     */
/*    quando o substituto ficou pronto.                                 */
/*                                                                      */
/* NENHUM COMANDO DESTE DISPOSITIVO ACEITA MAIS CHAVE EM CLARO. Essa e  */
/* a frase que este bloco existe para poder dizer.                      */
/*                                                                      */
/* Eles recebiam a CHAVE NO PAYLOAD e rodavam so em UNINITIALIZED. A    */
/* justificativa antiga era que uma chave em claro nao pode coexistir   */
/* com chave de verdade -- verdadeira, e o argumento fraco.             */
/*                                                                      */
/* O forte: um comando que recebe chave em claro faz material de chave  */
/* ATRAVESSAR A FRONTEIRA na direcao de ENTRADA. Isso e errado em       */
/* UNINITIALIZED exatamente tanto quanto em OPERATIONAL -- o defeito    */
/* nao e de estado, entao nenhuma mascara conserta. So a remocao.       */
/*                                                                      */
/* E o que decidiu foi mensuravel: o criterio de aceitacao da fase 3 e  */
/* "a captura da UART nao contem nenhum byte de chave em claro".        */
/* Enquanto existissem, esse criterio nao podia passar -- ou passaria   */
/* com uma excecao que o esvaziaria.                                    */
/*                                                                      */
/* Nenhuma das remocoes deixou buraco, porque o substituto veio antes:  */
/*                                                                      */
/*   0x10 / 0x11  ->  0x27 ENCRYPT / 0x28 DECRYPT   (chave por handle)  */
/*   0x13         ->  0x29 MAC_GENERATE / 0x2A MAC_VERIFY               */
/*                                                                      */
/* "Escrever o substituto primeiro e apagar depois" nao e cerimonia: e  */
/* o que impediu que o dispositivo passasse um so instante sem saber    */
/* cifrar ou sem saber autenticar.                                      */
/*                                                                      */
/* Quem quiser primitiva crua para bring-up usa o bitstream de          */
/* diagnostico (rtl/diag/), que nao e build de producao.                */
/*                                                                      */
/* SHA-256 e RANDOM nao recebem chave -- funcao publica e saida do      */
/* DRBG -- e rodam em qualquer estado normal sem nada atravessar.       */
/*                                                                      */
/* Os opcodes 0x10, 0x11 e 0x13 ficam RESERVADOS -- ver cmd.h.          */
/* ==================================================================== */

/* SHA-256 de mensagem inteira.
 *
 * Checklist:
 *   estados      ST_NORMAL -- hash publico, sem chave, nao ha o que vazar
 *   dual control nao
 *   vazamento    nenhum: SHA-256 e funcao publica. Em laco o chamador so
 *                obtem o que qualquer biblioteca daria.
 */
static hsm_status_t h_sha256(const uint8_t *in, uint16_t in_len,
                             uint8_t *out, uint16_t *out_len)
{
    *out_len = 0u;

    if (hsm_sha256(in, in_len, out) != 0) {
        return STATUS_INTERNAL_ERROR;
    }
    *out_len = HSM_SHA256_LEN;
    return STATUS_OK;
}

/* RANDOM -- saida do CTR_DRBG.
 *
 * Payload: n em 2 bytes big-endian.
 *
 * Checklist:
 *   estados      ST_NORMAL
 *   dual control nao
 *   vazamento    NENHUM sobre o estado do DRBG. E o ponto do update apos
 *                cada geracao (SP 800-90A): quem capturar o estado depois
 *                nao reconstroi o que ja saiu. Chamar em laco consome o
 *                intervalo de resemeadura, e a resemeadura acontece
 *                sozinha -- nao ha caminho que entregue bytes sem ela.
 *   fronteira    devolve saida do DRBG. A amostra BRUTA da fonte NUNCA sai
 *                daqui, em nenhum comando. Ver hsm_cfs.h.
 */
static hsm_status_t h_random(const uint8_t *in, uint16_t in_len,
                             uint8_t *out, uint16_t *out_len)
{
    uint32_t n;

    *out_len = 0u;

    if (in_len != 2u) {
        return STATUS_BAD_PARAM;
    }
    n = ((uint32_t)in[0] << 8) | (uint32_t)in[1];
    if ((n == 0u) || (n > CMD_RANDOM_MAX)) {
        return STATUS_BAD_PARAM;
    }

    if (drbg_dispositivo_bytes(out, n) != 0) {
        wipe(out, n);
        return STATUS_INTERNAL_ERROR;
    }
    *out_len = (uint16_t)n;
    return STATUS_OK;
}

/* SELFTEST -- reroda o POST e devolve a mascara de falhas.
 *
 * Checklist:
 *   estados      ST_NORMAL **e** ST_TAMPERED. E a unica excecao ao "um
 *                dispositivo comprometido responde o minimo possivel", e
 *                ela e deliberada: sem isto, um dispositivo que reprovou
 *                no boot fica mudo sobre O QUE reprovou, e o operador nao
 *                tem nada alem de um LED vermelho.
 *   dual control nao
 *   vazamento    revela QUAL primitiva falhou. E informacao de
 *                diagnostico, nao material de chave, e o valor dela para
 *                quem opera supera o valor para quem ataca -- um atacante
 *                que ja consegue derrubar uma primitiva nao precisa que a
 *                gente confirme.
 *
 * Reprovar aqui leva a TAMPERED, igual ao boot. Um dispositivo que passa
 * no boot e falha depois esta pior, nao melhor.
 */
static hsm_status_t h_selftest(const uint8_t *in, uint16_t in_len,
                               uint8_t *out, uint16_t *out_len)
{
    unsigned r;

    (void)in;
    *out_len = 0u;

    if (in_len != 0u) {
        return STATUS_BAD_PARAM;
    }

    r = kat_post();
    out[0]   = (uint8_t)r;
    out[1]   = (uint8_t)(r >> 8);
    *out_len = 2u;

    /* ⚠ O AUTOTESTE E DESTRUTIVO, E ISSO NAO PODE FICAR IMPLICITO.
     *
     * O teste de funcao critica do key store INSTALA e APAGA chaves de
     * teste, e termina zerando o store inteiro -- LMK inclusive. Entao
     * rodar SELFTEST num dispositivo carregado APAGA a chave mestra.
     *
     * Isso ja era verdade antes desta linha existir, e sem ela o
     * dispositivo continuava dizendo OPERATIONAL com o key store vazio:
     * estado e realidade divergindo, que e a pior coisa que uma maquina de
     * estados pode fazer. O operador rodava um diagnostico e o dispositivo
     * mentia sobre ter chave.
     *
     * A escolha aqui e tornar a destruicao VISIVEL, nao evita-la: o
     * autoteste tem de exercitar o key store de verdade para valer alguma
     * coisa, e um autoteste que poupasse a LMK testaria um caminho que
     * nao e o que roda no boot.
     *
     * De TAMPERED nao se sai -- state_set() e absorvente. */
    (void)keystore_zeroiza_tudo();
    state_set(HSM_UNINITIALIZED);

    if (r != KAT_OK) {
        state_set(HSM_TAMPERED);
        return STATUS_SELFTEST_FAIL;
    }

    /* Fase 4: o autoteste continua destruindo a BRAM, mas a flash tem a
     * copia. Restaurar daqui e o mesmo caminho do boot -- e o
     * dispositivo volta ao estado em que estava, agora com o key store
     * exercitado e a LMK conferida pelo KCV na volta. */
    /* Em TAMPERED nao restaura: se apagar a flash tiver falhado, a copia
     * ainda esta la, e o autoteste traria a LMK de volta para a BRAM de um
     * dispositivo violado. */
    if (state_get() != HSM_TAMPERED) {
        uint8_t achou;
        state_set(persist_restaura(&achou));
    }
    return STATUS_OK;
}

/* ZEROIZE -- apaga toda chave, e prova.
 *
 * Payload: vazio. Resposta: estado_atual(1).
 *
 * Checklist:
 *   estados      TODOS, TAMPERED inclusive. E o unico comando com essa
 *                mascara, e a razao e simples: um dispositivo que nao se
 *                deixa apagar nao garante nada alem de que a chave
 *                continua la. Em TAMPERED e ainda mais necessario -- e
 *                exatamente quando se quer apagar.
 *
 *   dual control SIM. E destrutivo e irreversivel, e a exigencia e a mesma
 *                de carregar a LMK: quem pode criar a chave mestra e quem
 *                pode destrui-la.
 *
 *                ⚠ A ASSIMETRIA COM O GATILHO AUTOMATICO E O PONTO. O
 *                autoteste reprovado apaga sem pedir autorizacao a
 *                ninguem. Pessoas precisam de duas pessoas; o dispositivo
 *                que se descobre comprometido nao precisa de ninguem. Se
 *                o gatilho automatico exigisse dual control, bastaria nao
 *                haver operador na sala para a chave sobreviver ao
 *                comprometimento.
 *
 *   vazamento    nada -- ele destroi. Em laco e negacao de servico, e o
 *                dual control ja cobre isso: a recusa NAO gasta o rearme,
 *                entao um host hostil nao consegue nem apagar nem impedir
 *                a cerimonia.
 *
 *   exportability nao se aplica, e vale dizer por que em vez de deixar em
 *                branco: `exportabilidade='N'` protege contra a chave
 *                SAIR, nao contra ser APAGADA. Uma chave que o
 *                dispositivo nao pudesse apagar seria uma chave que ele
 *                nao controla.
 *
 *   log          TODO -- fw/src/audit_log.c ainda e um placeholder. Este e
 *                o comando que mais precisa de registro, e ele ainda nao
 *                existe. Fica anotado aqui e em doc/fase3-notas.md.
 */
static hsm_status_t h_zeroize(const uint8_t *in, uint16_t in_len,
                              uint8_t *out, uint16_t *out_len)
{
    (void)in;
    *out_len = 0u;

    if (in_len != 0u) {
        return STATUS_BAD_PARAM;
    }

    if (!dualctl_autoriza()) {
        return STATUS_NOT_AUTHORIZED;
    }

    /* Apaga e CONFERE. A ordem importa: o estado so desce depois de a
     * prova passar. Descer para UNINITIALIZED com material vivo na BRAM
     * seria anunciar "nao ha chave aqui" sobre uma chave que ficou. */
    if (keystore_zeroiza_tudo() != 0) {
        /* Apagou e nao conseguiu provar. O dispositivo nao tem como saber
         * o que sobrou, entao assume o pior sobre si mesmo -- e essa e a
         * unica transicao para TAMPERED que um comando provoca. */
        state_set(HSM_TAMPERED);
        out[0]   = (uint8_t)state_get();
        *out_len = 1u;
        return STATUS_INTERNAL_ERROR;
    }

    /* Absorvente: se ja estava em TAMPERED, continua. A chave foi embora
     * de qualquer jeito, que era o pedido. */
    state_set(HSM_UNINITIALIZED);

    out[0]   = (uint8_t)state_get();
    *out_len = 1u;

    /* Fase 4: a copia da flash vai junto -- senao a LMK voltaria no
     * proximo boot. O log de auditoria FICA: e o registro de quem
     * zeroizou. Se a flash falhar, a BRAM ja esta limpa mas o
     * dispositivo nao pode dizer que apagou tudo. */
    if (persist_apaga() != 0) {
        return STATUS_STORE_FAIL;
    }
    return STATUS_OK;
}

/* ==================================================================== */
/* Fase 3 -- cerimonia de LMK                                           */
/*                                                                      */
/* Aqui o dispositivo passa a GUARDAR chave, e a diferenca em relacao a  */
/* fase 2 e visivel na assinatura dos comandos: nada do que entra sai de */
/* volta. Entram componentes, sai KCV.                                   */
/* ==================================================================== */

/* LMK_LOAD_COMPONENT -- um componente da chave mestra.
 *
 * Payload: n(1) || componente(32)
 * Resposta: kcv_do_componente(3) || carregados(1) || estado(1)
 *
 * Checklist do CLAUDE.md:
 *
 *   estados      SO ST_UNINIT. Uma LMK so se carrega em dispositivo sem
 *                LMK. Depois do terceiro componente o estado vira
 *                AUTHORIZED e este comando se desliga sozinho, pela
 *                mascara -- nao ha caminho para trocar a chave mestra por
 *                cima da existente, o que seria substituir chave sem
 *                apagar as derivadas dela.
 *
 *   dual control SIM. E o unico comando da fase que exige presenca fisica,
 *                e o motivo e que ele e o unico que CRIA a raiz. Ver
 *                dualctl.h para o que este mecanismo prova e o que nao
 *                prova.
 *
 *   vazamento    em laco com entradas escolhidas, devolve o KCV de
 *                componentes que o proprio chamador escolheu -- que ele
 *                calcularia sozinho com qualquer biblioteca de AES. Sobre
 *                a LMK acumulada nao devolve nada: o KCV que sai aqui e do
 *                COMPONENTE, nunca do acumulado.
 *
 *                O caminho que merece atencao e outro: quem carregar os
 *                componentes 1 e 2 sabendo o 0 obtem, pelo LMK_STATUS, um
 *                oraculo de 3 bytes sobre a LMK inteira. Sao 3 bytes --
 *                sobram 2^232 candidatos, e nao ha ataque. Mas e por essa
 *                razao que uma cerimonia de verdade tem todos os
 *                custodiantes presentes o tempo todo, e nao um de cada vez.
 *
 *   exportability nao se aplica -- a LMK nao tem slot e nao e exportavel
 *                por caminho nenhum (keystore.h).
 *
 *   log          fase 3, junto com audit_log.c. Este e o primeiro comando
 *                do projeto que PRECISA de trilha: quem carregou qual
 *                componente e quando.
 *
 * A honestidade que falta: num HSM de verdade o componente entra por
 * teclado local ou smart card, e nao pela mesma porta serial por onde o
 * host fala. Aqui a porta e uma so, entao o componente atravessa o link do
 * host em claro. E a maior distancia entre este projeto e o modelo -- e
 * esta escrita aqui, e nao escondida.
 */
static hsm_status_t h_lmk_load_component(const uint8_t *in, uint16_t in_len,
                                         uint8_t *out, uint16_t *out_len)
{
    uint8_t kcv[KS_KCV_LEN];
    uint8_t n;

    *out_len = 0u;

    if (in_len != (uint16_t)(1u + KS_KEY_MAX)) {
        return STATUS_BAD_PARAM;
    }
    n = in[0];

    /* Valida ANTES de consumir a autorizacao. Um erro de indice do host nao
     * pode custar um aperto de botao ao operador -- se custasse, cada
     * tentativa malfeita exigiria repetir o gesto, e a cerimonia viraria
     * um jogo de paciencia. */
    if ((n >= KS_LMK_N_COMPONENTES) || (n != lmk_componentes_carregados())) {
        return STATUS_BAD_PARAM;
    }

    if (!dualctl_autoriza()) {
        return STATUS_NOT_AUTHORIZED;
    }

    /* KCV do componente, para o custodiante conferir que digitou o dele e
     * nao o do vizinho. E o unico jeito de errar e descobrir na hora: sem
     * isso, um componente trocado so aparece no KCV final, quando ja nao
     * da para saber qual dos tres estava errado. */
    if (keystore_kcv(&in[1], KS_KEY_MAX, kcv) != 0) {
        return STATUS_INTERNAL_ERROR;
    }

    switch (lmk_componente(n, &in[1])) {
    case 0:
        break;
    case -2:
        /* LMK zerada: a cerimonia recomeca em 0 de 3 (keystore.c). O
         * operador ve isso no LMK_STATUS; o KCV do componente nao sai,
         * porque o componente nao entrou. */
        wipe(kcv, sizeof kcv);
        return STATUS_BAD_PARAM;
    default:
        wipe(kcv, sizeof kcv);
        return STATUS_INTERNAL_ERROR;
    }

    /* Terceiro componente: a raiz existe. O estado muda AQUI e nao por
     * comando separado -- "tenho LMK" e "estou em AUTHORIZED" tem de ser a
     * mesma afirmacao, ou o estado passa a ser uma opiniao. */
    if (lmk_completa()) {
        /* Fase 4: a LMK vai para a flash ANTES de o estado mudar. Uma LMK
         * que o dispositivo diz ter e nao guardou sumiria no proximo
         * desligamento; melhor recusar agora, com a cerimonia ainda na
         * frente de quem a fez. */
        if (persist_salva(HSM_AUTHORIZED) != 0) {
            lmk_zeroiza();
            wipe(kcv, sizeof kcv);
            return STATUS_STORE_FAIL;
        }
        state_set(HSM_AUTHORIZED);
    }

    out[0] = kcv[0];
    out[1] = kcv[1];
    out[2] = kcv[2];
    out[3] = lmk_componentes_carregados();
    out[4] = (uint8_t)state_get();
    *out_len = 5u;

    wipe(kcv, sizeof kcv);
    return STATUS_OK;
}

/* LMK_STATUS -- quantos componentes entraram, e o KCV se estiver completa.
 *
 * Checklist:
 *   estados      ST_NORMAL. E o comando que o operador usa para conferir a
 *                cerimonia, e ele precisa funcionar antes, durante e
 *                depois.
 *   dual control nao. Nao muda nada.
 *   vazamento    3 bytes derivados da LMK, e so quando ela esta completa.
 *                E o unico dado derivado dela que atravessa a fronteira,
 *                por decisao explicita (keystore.h): sem KCV o operador
 *                nao tem como saber se carregou a chave certa, e com 3
 *                bytes ninguem recupera 256 bits.
 *   exportability nao se aplica.
 *
 * Comprimento FIXO, com o KCV zerado enquanto a LMK esta incompleta. Uma
 * resposta que encolhe quando nao ha KCV anunciaria o mesmo fato pelo
 * tamanho do frame -- aqui isso nao seria segredo nenhum, mas o habito de
 * nao deixar o comprimento falar e barato de manter e caro de adquirir
 * depois.
 */
static hsm_status_t h_lmk_status(const uint8_t *in, uint16_t in_len,
                                 uint8_t *out, uint16_t *out_len)
{
    uint8_t i;

    (void)in;
    *out_len = 0u;

    if (in_len != 0u) {
        return STATUS_BAD_PARAM;
    }

    out[0] = lmk_componentes_carregados();
    out[1] = (uint8_t)lmk_completa();

    for (i = 0u; i < KS_KCV_LEN; i++) {
        out[2u + i] = 0x00u;
    }
    if (lmk_completa()) {
        if (lmk_kcv(&out[2]) != 0) {
            wipe(out, 2u + KS_KCV_LEN);
            return STATUS_INTERNAL_ERROR;
        }
    }

    *out_len = (uint16_t)(2u + KS_KCV_LEN);
    return STATUS_OK;
}

/* SET_STATE -- ativa o dispositivo depois da cerimonia.
 *
 * Payload: estado_alvo(1). Resposta: estado_atual(1).
 *
 * Checklist:
 *   estados      SO ST_AUTH, e o unico alvo aceito e OPERATIONAL.
 *
 *                Nao ha caminho de volta por aqui. Voltar a UNINITIALIZED
 *                e trabalho do ZEROIZE, que APAGA -- um SET_STATE capaz de
 *                "desinicializar" deixaria a LMK viva com o estado
 *                dizendo que nao ha chave, e o estado deixaria de ser
 *                verdade sobre o dispositivo. Entrar em TAMPERED por
 *                comando tambem nao: TAMPERED e um veredito do
 *                dispositivo sobre si mesmo.
 *
 *   dual control SIM. Ativar e o momento em que o dispositivo passa a
 *                atender operacao com chave real; e uma decisao de
 *                cerimonia, nao de host.
 *
 *   vazamento    devolve o proprio estado, que o GET_VERSION ja da.
 *   exportability nao se aplica.
 *
 * O efeito colateral que este comando tinha -- os comandos com chave em
 * claro sumindo em OPERATIONAL -- deixou de existir junto com eles: os
 * tres foram REMOVIDOS, e nao apenas restringidos por mascara. Hoje
 * nenhum comando do dispositivo aceita chave em claro, em estado nenhum.
 */
static hsm_status_t h_set_state(const uint8_t *in, uint16_t in_len,
                                uint8_t *out, uint16_t *out_len)
{
    *out_len = 0u;

    if (in_len != 1u) {
        return STATUS_BAD_PARAM;
    }
    if (in[0] != (uint8_t)HSM_OPERATIONAL) {
        return STATUS_BAD_PARAM;
    }

    /* Defesa em profundidade: a mascara ja garante AUTHORIZED, e AUTHORIZED
     * so se alcanca com a LMK completa. Conferir de novo custa uma
     * comparacao e cobre o caso em que alguem, um dia, acrescente outro
     * caminho para AUTHORIZED sem perceber o que ele implica. */
    if (!lmk_completa()) {
        return STATUS_WRONG_STATE;
    }

    if (!dualctl_autoriza()) {
        return STATUS_NOT_AUTHORIZED;
    }

    /* Fase 4: o estado ativado tambem persiste -- o dispositivo religa
     * em OPERATIONAL, como um HSM comercial volta online. */
    if (persist_salva(HSM_OPERATIONAL) != 0) {
        return STATUS_STORE_FAIL;
    }
    state_set(HSM_OPERATIONAL);

    out[0]   = (uint8_t)state_get();
    *out_len = 1u;
    return STATUS_OK;
}

/* ==================================================================== */
/* Fase 3 -- comandos de chave                                          */
/*                                                                      */
/* Os quatro tem a MESMA mascara (ST_OPER) e NENHUM exige dual control.  */
/*                                                                      */
/* Vale dizer por que, porque a intuicao puxa para o lado errado: dual   */
/* control e para CERIMONIA, nao para operacao. Carregar a chave mestra  */
/* e ativar o dispositivo sao eventos raros, com gente na frente da      */
/* placa. Gerar, exportar e importar chave e o que um HSM faz o dia      */
/* inteiro -- exigir dois dedos ali nao aumentaria seguranca nenhuma, so */
/* garantiria que ninguem usa o equipamento, e um controle que impede o  */
/* uso legitimo e desligado no primeiro dia ruim.                        */
/*                                                                      */
/* O que protege estes comandos e outra coisa, e ela e estrutural: a     */
/* chave nunca sai em claro, o key block e autenticado sobre cabecalho   */
/* MAIS corpo, e `exportabilidade` decide quem pode sair.                */
/* ==================================================================== */

/* GEN_KEY -- gera chave dentro da fronteira.
 *
 * Payload: uso(2) || algoritmo(1) || modo(1) || exportabilidade(1).
 * Resposta: handle(1) || kcv(3).
 *
 * Checklist:
 *   estados      ST_OPER. Antes disso nao ha LMK, e uma chave que nao
 *                pode ser embrulhada e uma chave que morre no
 *                desligamento sem ter servido para nada.
 *   dual control nao -- ver o bloco acima.
 *   vazamento    o KCV, tres bytes, por chave gerada. E oraculo de
 *                verificacao, nao de recuperacao: 1 em 16 milhoes de
 *                colisao basta para pegar erro de digitacao e nao basta
 *                para atacar. Em laco, esgota os 16 slots -- negacao de
 *                servico, respondida com STATUS_NO_SLOT, e o operador
 *                apaga o que nao usa.
 *   exportability o host ESCOLHE aqui, e e legitimo: o ponto nao e
 *                impedir que se peca 'E', e que uma vez marcada 'N' a
 *                chave nao saia por caminho nenhum.
 *   log          TODO -- audit_log.c ainda e placeholder.
 *
 * O CONTRASTE COM A FASE 2 e o que este comando ensina. `AES_ENC` recebia
 * a chave no payload; aqui o host escolhe os METADADOS e nunca ve o
 * material. Os dois nao podiam coexistir, e a resolucao foi REMOVER o
 * primeiro -- nao restringi-lo por estado: chave em claro atravessando a
 * fronteira e errado em TODO estado.
 */
static hsm_status_t h_gen_key(const uint8_t *in, uint16_t in_len,
                              uint8_t *out, uint16_t *out_len)
{
    uint8_t      chave[KS_KEY_MAX];
    ks_handle_t  h;
    ks_info_t    info;
    hsm_status_t r = STATUS_INTERNAL_ERROR;
    uint8_t      k;

    *out_len = 0u;

    if (in_len != 5u) {
        return STATUS_BAD_PARAM;
    }

    /* Do CTR_DRBG do dispositivo, semeado por uma fonte que passou nos
     * health tests -- nao do host, e nao de `rand()`. Uma chave gerada
     * fora da fronteira nao e uma chave do dispositivo. */
    if (drbg_dispositivo_bytes(chave, KS_KEY_MAX) != 0) {
        goto fim;
    }

    h = keystore_instala(&in[0], in[2], in[3], in[4], chave, KS_KEY_MAX);
    if (h == KS_HANDLE_INVALIDO) {
        /* Duas causas, e o host merece distingui-las: cabecalho invalido
         * (erro dele) e store cheio (estado do dispositivo). Nenhuma das
         * duas e segredo -- o KEY_INFO ja permite contar slots ocupados
         * --, entao separar ajuda o operador sem dar nada a ninguem. */
        r = (keystore_livres() == 0u) ? STATUS_NO_SLOT : STATUS_BAD_PARAM;
        goto fim;
    }

    /* Fase 4: chave que o dispositivo anuncia tem de estar guardada.
     * Sem a flash, desfaz -- nao ha meia instalacao. */
    if (persist_salva(state_get()) != 0) {
        (void)keystore_apaga(h);
        r = STATUS_STORE_FAIL;
        goto fim;
    }

    if (keystore_info(h, &info) != 0) {
        goto fim;
    }

    out[0] = (uint8_t)h;
    for (k = 0u; k < KS_KCV_LEN; k++) {
        out[1u + k] = info.kcv[k];
    }
    *out_len = 1u + KS_KCV_LEN;
    r = STATUS_OK;

fim:
    /* A chave ja esta no slot; esta copia nao pode sobreviver ao handler.
     * `keystore_instala` copia, nao toma posse. */
    wipe(chave, sizeof chave);
    return r;
}

/* EXPORT_KEY -- a chave sai, embrulhada.
 *
 * Payload: handle(1). Resposta: key block X9.143 em ASCII.
 *
 * Checklist:
 *   estados      ST_OPER -- precisa da LMK para derivar KBEK/KBAK.
 *   dual control nao. O que torna a exportacao segura nao e uma pessoa:
 *                e o embrulho. O host recebe bytes que nao sabe abrir.
 *   vazamento    o mesmo slot exportado duas vezes da blocos DIFERENTES,
 *                porque o enchimento e aleatorio. Isso nao e desperdicio
 *                -- e o que impede um observador de saber que duas
 *                exportacoes carregam a mesma chave.
 *   exportability SIM, e este e O comando onde ela decide.
 *                `keystore_exporta()` e o unico caminho para os bytes, e
 *                recusa 'N'. Um slot 'N' devolve STATUS_NOT_EXPORTABLE.
 *   log          TODO.
 *
 * A LMK NAO aparece aqui. `lmk_deriva_kb()` devolve as duas subchaves
 * derivadas por CMAC; a chave mestra nao sai de keystore.c. Se este
 * handler precisasse dela, existiria um `lmk_exporta()` -- e a promessa
 * "a LMK nao sai" viraria convencao.
 */
static hsm_status_t h_export_key(const uint8_t *in, uint16_t in_len,
                                 uint8_t *out, uint16_t *out_len)
{
    uint8_t      kbek[KS_KEY_MAX], kbak[KS_KEY_MAX];
    uint8_t      chave[KS_KEY_MAX];
    uint8_t      enchimento[TR31_BLOCO];
    ks_info_t    info;
    tr31_cab_t   cab;
    uint32_t     n = 0u;
    uint8_t      klen;
    hsm_status_t r = STATUS_INTERNAL_ERROR;

    *out_len = 0u;

    if (in_len != 1u) {
        return STATUS_BAD_PARAM;
    }
    if (keystore_info(in[0], &info) != 0) {
        return STATUS_BAD_PARAM;          /* handle invalido ou slot vazio */
    }

    klen = keystore_exporta(in[0], chave);
    if (klen == 0u) {
        return STATUS_NOT_EXPORTABLE;
    }

    /* Enchimento do corpo. Vem do DRBG e nao de dentro do tr31.c: uma
     * funcao de formato que puxa entropia por conta propria e impossivel
     * de testar de forma deterministica. */
    if (drbg_dispositivo_bytes(enchimento, sizeof enchimento) != 0) {
        goto fim;
    }
    if (lmk_deriva_kb(kbek, kbak) != 0) {
        goto fim;
    }

    /* Os campos do cabecalho vem do SLOT, nao do pedido. E o que faz o
     * bloco carregar a politica junto com a chave: quem importar recebe
     * `exportabilidade` e `modo` como estavam aqui, autenticados. */
    cab.uso[0]          = info.uso[0];
    cab.uso[1]          = info.uso[1];
    cab.algoritmo       = info.algoritmo;
    cab.modo            = info.modo;
    cab.versao_chave[0] = (uint8_t)'0';
    cab.versao_chave[1] = (uint8_t)'0';
    cab.exportabilidade = info.exportabilidade;

    if (tr31_embrulha(kbek, kbak, &cab, chave, klen,
                      enchimento, (uint8_t)sizeof enchimento,
                      (char *)out, &n) != 0) {
        goto fim;
    }

    *out_len = (uint16_t)n;
    r = STATUS_OK;

fim:
    wipe(chave, sizeof chave);
    wipe(kbek, sizeof kbek);
    wipe(kbak, sizeof kbak);
    wipe(enchimento, sizeof enchimento);
    if (r != STATUS_OK) {
        wipe(out, CMD_MAX_PAYLOAD);
    }
    return r;
}

/* IMPORT_KEY -- a chave volta, e so se o MAC fechar.
 *
 * Payload: key block em ASCII. Resposta: handle(1) || kcv(3).
 *
 * Checklist:
 *   estados      ST_OPER.
 *   dual control nao.
 *   vazamento    E O COMANDO MAIS EXPOSTO DOS QUATRO. Um atacante manda
 *                blocos forjados em laco, e cada resposta e informacao.
 *                Por isso TODA recusa devolve STATUS_BAD_PARAM: bloco
 *                malformado, hexadecimal invalido, MAC errado e
 *                comprimento de chave impossivel sao o MESMO codigo.
 *                Distinguir em qual etapa parou e o oraculo de padding
 *                classico -- o atacante nao precisa da chave, precisa so
 *                que a vitima diga onde a validacao falhou.
 *   exportability vem DO BLOCO, autenticada pelo MAC. E por isso que o
 *                cabecalho X9.143 entra no MAC: sem isso, alterar um
 *                caractere 'N' para 'E' promoveria a chave na importacao.
 *   log          TODO.
 *
 * ⚠ Um bloco com chave de 128 ou 192 bits e RECUSADO, e nao por
 * descuido: o key store so guarda AES-256 (`keystore_instala` exige
 * KS_KEY_MAX). Aceitar e guardar truncado seria pior que recusar.
 */
static hsm_status_t h_import_key(const uint8_t *in, uint16_t in_len,
                                 uint8_t *out, uint16_t *out_len)
{
    uint8_t      kbek[KS_KEY_MAX], kbak[KS_KEY_MAX];
    uint8_t      chave[TR31_CHAVE_MAX];
    uint8_t      klen = 0u;
    tr31_cab_t   cab;
    ks_handle_t  h;
    ks_info_t    info;
    hsm_status_t r = STATUS_INTERNAL_ERROR;
    uint8_t      k;

    *out_len = 0u;

    if ((in_len < TR31_CAB_LEN) || (in_len > TR31_ASCII_MAX)) {
        return STATUS_BAD_PARAM;
    }
    if (lmk_deriva_kb(kbek, kbak) != 0) {
        goto fim;
    }

    if (tr31_desembrulha(kbek, kbak, (const char *)in, (uint32_t)in_len,
                         &cab, chave, &klen) != 0) {
        r = STATUS_BAD_PARAM;             /* UM codigo para toda recusa */
        goto fim;
    }

    h = keystore_instala(cab.uso, cab.algoritmo, cab.modo,
                         cab.exportabilidade, chave, klen);
    if (h == KS_HANDLE_INVALIDO) {
        r = (keystore_livres() == 0u) ? STATUS_NO_SLOT : STATUS_BAD_PARAM;
        goto fim;
    }
    if (persist_salva(state_get()) != 0) {     /* fase 4, ver GEN_KEY */
        (void)keystore_apaga(h);
        r = STATUS_STORE_FAIL;
        goto fim;
    }
    if (keystore_info(h, &info) != 0) {
        goto fim;
    }

    out[0] = (uint8_t)h;
    for (k = 0u; k < KS_KCV_LEN; k++) {
        out[1u + k] = info.kcv[k];
    }
    *out_len = 1u + KS_KCV_LEN;
    r = STATUS_OK;

fim:
    wipe(chave, sizeof chave);
    wipe(kbek, sizeof kbek);
    wipe(kbak, sizeof kbak);
    return r;
}

/* KEY_INFO -- metadados, e nunca chave.
 *
 * Payload: handle(1).
 * Resposta: uso(2)||alg(1)||modo(1)||exp(1)||key_len(1)||kcv(3)||usos(4).
 *
 * Checklist:
 *   estados      ST_OPER.
 *   dual control nao.
 *   vazamento    ocupacao dos slots e o KCV de chaves que o chamador
 *                talvez nao tenha criado. E deliberado e limitado: sem
 *                isto o operador nao tem inventario, e tres bytes de KCV
 *                nao recuperam 256 bits. O que NAO sai e o material --
 *                nao existe "me devolva o slot inteiro", e o tipo que
 *                contem chave nem aparece no header do key store.
 *   exportability nao se aplica: nada de chave atravessa aqui.
 *   log          TODO.
 *
 * O contador de uso vai junto porque e o dado que revela padrao de uso
 * sem revelar uso nenhum -- uma chave de dados com contador zerado num
 * dispositivo em producao e um sintoma, nao uma estatistica.
 */
static hsm_status_t h_key_info(const uint8_t *in, uint16_t in_len,
                               uint8_t *out, uint16_t *out_len)
{
    ks_info_t info;
    uint8_t   k;

    *out_len = 0u;

    if (in_len != 1u) {
        return STATUS_BAD_PARAM;
    }
    if (keystore_info(in[0], &info) != 0) {
        /* Handle invalido e slot vazio devolvem o MESMO codigo: separar
         * permitiria mapear o key store sem instalar nada. */
        return STATUS_BAD_PARAM;
    }

    out[0]  = info.uso[0];
    out[1]  = info.uso[1];
    out[2]  = info.algoritmo;
    out[3]  = info.modo;
    out[4]  = info.exportabilidade;
    out[5]  = info.key_len;
    for (k = 0u; k < KS_KCV_LEN; k++) {
        out[6u + k] = info.kcv[k];
    }
    out[9]  = (uint8_t)(info.contador_uso >> 24);
    out[10] = (uint8_t)(info.contador_uso >> 16);
    out[11] = (uint8_t)(info.contador_uso >> 8);
    out[12] = (uint8_t)(info.contador_uso);
    *out_len = 13u;
    return STATUS_OK;
}

/* ENCRYPT / DECRYPT -- usar uma chave guardada.
 *
 * Payload: handle(1) || iv(16) || dados (multiplo de 16).
 * Resposta: dados processados, mesmo comprimento.
 *
 * ESTES SAO OS COMANDOS QUE FALTAVAM PARA O DISPOSITIVO SER UM HSM. Ate
 * eles, o key store sabia guardar, exportar e importar chave, e nao sabia
 * USA-LA -- um cofre que nao deixa trabalhar com o que guarda e deposito.
 *
 * Checklist:
 *   estados      ST_OPER. Fora dele nao ha slot para referir.
 *   dual control nao -- e operacao, nao cerimonia.
 *   vazamento    E UM ORACULO DE CIFRAGEM, e vale ser honesto sobre isso:
 *                quem tem o handle pode cifrar e decifrar o que quiser
 *                sob aquela chave, em laco. Nao ha como nao ser -- e
 *                exatamente o servico que um HSM presta. O que ele NAO
 *                da e a chave, e e por isso que o handle existe.
 *
 *                O controle real nao esta aqui: esta no `modo` do slot,
 *                que separa cifrar de decifrar, e no log de auditoria,
 *                que ainda nao existe. A Parte III do manual mostra o que
 *                se faz com um oraculo desses quando a separacao de uso
 *                falha.
 *   exportability nao se aplica -- nada de chave sai. Uma chave marcada
 *                'N' PODE ser usada aqui, e deve: nao poder sair e
 *                diferente de nao poder trabalhar.
 *   log          TODO -- e o comando que mais vai precisar dele.
 *
 * A CHAVE NAO PASSA POR AQUI. `keystore_usa_aes()` a carrega no
 * coprocessador e nao devolve os bytes; `aes_cbc()` nao tem parametro de
 * chave. Este handler nunca toca material de chave, e nao ha buffer local
 * onde ele pudesse sobrar.
 */
static hsm_status_t h_cripto(const uint8_t *in, uint16_t in_len,
                             uint8_t *out, uint16_t *out_len, int cifrar)
{
    int r;
    ks_info_t info;
    uint32_t  n;

    *out_len = 0u;

    /* handle + IV + pelo menos um bloco */
    if (in_len < (1u + AES_BLOCO + AES_BLOCO)) {
        return STATUS_BAD_PARAM;
    }
    n = (uint32_t)in_len - 1u - AES_BLOCO;
    if (((n % AES_BLOCO) != 0u) || (n > CMD_CRIPTO_MAX)) {
        return STATUS_BAD_PARAM;
    }

    /* Duas checagens, e a ordem separa duas coisas diferentes: "este slot
     * nao existe" e "existe, mas o modo dele proibe". A segunda e
     * informacao de politica que o operador precisa; a primeira nao
     * revela nada que o KEY_INFO ja nao revele. */
    if (keystore_info(in[0], &info) != 0) {
        return STATUS_BAD_PARAM;
    }
    r = keystore_cbc_confere(in[0],
                             cifrar ? (uint8_t)KS_MODO_CIFRA
                                    : (uint8_t)KS_MODO_DECIFRA,
                             &in[1], &in[1u + AES_BLOCO], out, n, cifrar);
    if (r == -1) {
        return STATUS_BAD_KEY_USE;
    }
    if (r != 0) {
        return (r == -2) ? STATUS_CRYPTO_FAIL : STATUS_INTERNAL_ERROR;
    }

    *out_len = (uint16_t)n;
    return STATUS_OK;
}

static hsm_status_t h_encrypt(const uint8_t *in, uint16_t in_len,
                              uint8_t *out, uint16_t *out_len)
{
    return h_cripto(in, in_len, out, out_len, 1);
}

static hsm_status_t h_decrypt(const uint8_t *in, uint16_t in_len,
                              uint8_t *out, uint16_t *out_len)
{
    return h_cripto(in, in_len, out, out_len, 0);
}

/* MAC_GENERATE / MAC_VERIFY -- autenticar com a chave guardada.
 *
 * MAC_GENERATE  handle(1) || mensagem          -> tag(16)
 * MAC_VERIFY    handle(1) || tag(16) || msg    -> vazio; o veredito e o
 *                                                 STATUS
 * Checklist:
 *   estados      ST_OPER.
 *   dual control nao -- e operacao, nao cerimonia.
 *   vazamento    MAC_GENERATE e um oraculo de MAC sob a chave do slot, e
 *                MAC_VERIFY e um oraculo de verificacao. Os dois sao o
 *                servico; nao ha como um HSM autenticar sem oferece-los.
 *                O que NAO se entrega e a chave.
 *
 *                ⚠ MAC_VERIFY vaza UM BIT por chamada (confere ou nao).
 *                Isso e inerente e esta certo: o valor dele esta em o
 *                atacante nao conseguir mais que esse bit. Devolver o MAC
 *                calculado para o host comparar entregaria 128.
 *   exportability nao se aplica -- nada de chave sai. Uma chave 'N' pode
 *                e deve autenticar.
 *   log          TODO.
 *
 * MODO DE USO: gerar exige 'G' ou 'C'; verificar exige 'V' ou 'C'. Uma
 * chave de cifra ('E'/'D'/'B') e recusada com BAD_KEY_USE, e uma chave de
 * MAC e recusada pelo ENCRYPT do mesmo jeito. Os dois grupos nao se
 * cruzam, e a checagem vive dentro do keystore -- num lugar so.
 *
 * A CHAVE NAO PASSA POR AQUI. `keystore_cmac()` calcula com os bytes que
 * nao saem de keystore.c. Este handler nunca toca material de chave.
 */
static hsm_status_t h_mac_generate(const uint8_t *in, uint16_t in_len,
                                   uint8_t *out, uint16_t *out_len)
{
    int r;
    ks_info_t info;
    uint32_t  n;

    *out_len = 0u;

    if (in_len < 1u) {
        return STATUS_BAD_PARAM;
    }
    n = (uint32_t)in_len - 1u;
    if (n > CMD_MAC_MSG_MAX) {
        return STATUS_BAD_PARAM;
    }

    /* Slot inexistente e modo proibido sao coisas diferentes, e o
     * operador precisa distinguir. Nenhuma das duas revela algo que o
     * KEY_INFO ja nao revele. */
    if (keystore_info(in[0], &info) != 0) {
        return STATUS_BAD_PARAM;
    }
    r = keystore_cmac(in[0], (n > 0u) ? &in[1] : 0, n, out);
    if (r != 0) {
        return (r == -2) ? STATUS_CRYPTO_FAIL : STATUS_BAD_KEY_USE;
    }

    *out_len = CMAC_TAG_LEN;
    return STATUS_OK;
}

static hsm_status_t h_mac_verify(const uint8_t *in, uint16_t in_len,
                                 uint8_t *out, uint16_t *out_len)
{
    ks_info_t info;
    uint32_t  n;
    int       r;

    (void)out;
    *out_len = 0u;

    if (in_len < (1u + CMAC_TAG_LEN)) {
        return STATUS_BAD_PARAM;
    }
    n = (uint32_t)in_len - 1u - CMAC_TAG_LEN;
    if (n > CMD_MAC_MSG_MAX) {
        return STATUS_BAD_PARAM;
    }

    if (keystore_info(in[0], &info) != 0) {
        return STATUS_BAD_PARAM;
    }

    r = keystore_cmac_verifica(in[0],
                               (n > 0u) ? &in[1u + CMAC_TAG_LEN] : 0, n,
                               &in[1]);
    if (r == -2) {
        return STATUS_CRYPTO_FAIL;
    }
    if (r < 0) {
        return STATUS_BAD_KEY_USE;
    }
    /* Um bit, e so. Ver o checklist acima. */
    return (r == 1) ? STATUS_OK : STATUS_MAC_INVALID;
}

/* KEY_FROM_COMPONENTS -- a cerimonia de LMK, um nivel abaixo.
 *
 * Payload: n(1)||total(1)||uso(2)||alg(1)||modo(1)||exp(1)||comp(N).
 * Resposta: kcv(3)||carregados(1)||total(1)||handle(1), comprimento fixo.
 *
 * Etapa 8.7: N e 32 com alg 'A' (AES-256), ou 16 / 24 com alg 'T' (3DES
 * duplo ou triplo) -- a chave de troca 3DES com outra instituicao nasce
 * assim. O tamanho do componente diz o comprimento da chave, e o KCV de
 * cada componente e o do algoritmo. Todos os componentes de uma montagem
 * tem o mesmo algoritmo e o mesmo tamanho.
 *
 * Etapa 8.8b: N tambem pode ser 16 com alg 'A' (AES-128), so para a BDK do
 * DUKPT AES (uso B0, modo 'X'); outro cabecalho e recusado na instalacao.
 *
 * Ver o checklist completo em cmd.h. As duas coisas que decidem a forma
 * deste handler:
 *
 *   1. dual control a CADA componente, como na LMK. E cerimonia, e a
 *      recusa nao gasta o rearme -- um host hostil nao pode consumir as
 *      autorizacoes de quem esta na frente da placa.
 *
 *   2. o KCV que sai e o do COMPONENTE. O do acumulado seria um oraculo
 *      sobre a chave em construcao, e nao serviria para o que o KCV
 *      existe aqui: o custodiante conferir que digitou o dele.
 *
 * A ORDEM importa e e a mesma do LMK_LOAD_COMPONENT: forma do payload,
 * depois parametros, depois dual control, e so entao acumular. Autorizar
 * antes de validar gastaria o aperto do operador num pedido malformado.
 */
static hsm_status_t h_key_from_components(const uint8_t *in, uint16_t in_len,
                                          uint8_t *out, uint16_t *out_len)
{
    uint8_t     kcv[KS_KCV_LEN];
    ks_handle_t h = KS_HANDLE_INVALIDO;
    uint8_t     carregados, total, comp_n;
    uint8_t     k;

    *out_len = 0u;

    if ((in_len != (7u + KS_KEY_MAX)) && (in_len != (7u + TDES_CHAVE_2)) &&
        (in_len != (7u + TDES_CHAVE_3))) {
        return STATUS_BAD_PARAM;
    }
    comp_n = (uint8_t)(in_len - 7u);
    /* AES-256 (32), AES-128 (16, so a BDK do DUKPT AES: a instalacao confere
     * o cabecalho), 3DES duplo (16) ou triplo (24). O algoritmo separa os dois
     * de 16 bytes. */
    if (!(((in[4] == (uint8_t)KS_ALG_AES) &&
           ((comp_n == KS_KEY_MAX) || (comp_n == TDES_CHAVE_2))) ||
          ((in[4] == (uint8_t)KS_ALG_TDES) && (comp_n != KS_KEY_MAX)))) {
        return STATUS_BAD_PARAM;
    }
    if ((in[1] < KS_COMP_MIN) || (in[1] > KS_COMP_MAX) || (in[0] >= in[1])) {
        return STATUS_BAD_PARAM;
    }

    /* ⚠ A SEQUENCIA E VALIDADA ANTES DO DUAL CONTROL, e a ordem e a mesma
     * do LMK_LOAD_COMPONENT.
     *
     * `comp_componente()` tambem recusa fora de ordem -- mas la dentro, e
     * depois. Se a unica checagem fosse essa, um `n` errado gastaria o
     * APERTO do custodiante numa requisicao que ia ser recusada de
     * qualquer jeito. Autorizacao se consome no que vai acontecer, nao no
     * que vai ser rejeitado.
     *
     * `n == 0` sempre passa: e o reinicio. */
    if ((in[0] != 0u) &&
        ((in[0] != comp_carregados()) || (in[1] != comp_total()))) {
        return STATUS_BAD_PARAM;
    }

    /* Componente 3DES: o KCV usa o motor, entao o autoteste de primeiro uso
     * roda antes -- e antes do dual control, para uma reprovacao nao gastar
     * o aperto. Reprovou: o destino de um POST reprovado. */
    if (((in[4] == (uint8_t)KS_ALG_TDES) &&
         (kat_primeiro_uso(KAT_FALHA_TDES) != 0)) ||
        ((in[4] == (uint8_t)KS_ALG_AES) && (comp_n != KS_KEY_MAX) &&
         (kat_primeiro_uso(KAT_FALHA_DUKPT_AES) != 0))) {
        (void)keystore_zeroiza_tudo();
        state_set(HSM_TAMPERED);
        return STATUS_CRYPTO_FAIL;
    }

    if (!dualctl_autoriza()) {
        return STATUS_NOT_AUTHORIZED;
    }

    if (comp_componente(in[0], in[1], in[4], &in[7], comp_n, kcv) != 0) {
        return STATUS_BAD_PARAM;
    }

    /* ⚠ LE A CONTAGEM ANTES DE INSTALAR. `comp_instala()` limpa o
     * acumulador -- de proposito, para nao deixar chave montada pendurada
     * --, entao consultar depois devolveria "0 de 0" no componente que
     * completa a montagem. Foi assim que a primeira versao errou, e o
     * tb_keystore pegou. */
    carregados = comp_carregados();
    total      = comp_total();

    /* Completou? Instala. O cabecalho vem do pedido, e
     * `keystore_instala()` o valida -- um modo invalido, ou um algoritmo
     * diferente do dos componentes, reprova aqui, com a chave ja montada
     * sendo descartada junto. */
    if (carregados == total) {
        h = comp_instala(&in[2], in[4], in[5], in[6]);
        if (h == KS_HANDLE_INVALIDO) {
            wipe(kcv, sizeof kcv);
            return (keystore_livres() == 0u) ? STATUS_NO_SLOT
                                             : STATUS_BAD_PARAM;
        }
        if (persist_salva(state_get()) != 0) {  /* fase 4, ver GEN_KEY */
            (void)keystore_apaga(h);
            wipe(kcv, sizeof kcv);
            return STATUS_STORE_FAIL;
        }
    }

    for (k = 0u; k < KS_KCV_LEN; k++) {
        out[k] = kcv[k];
    }
    out[KS_KCV_LEN]      = carregados;
    out[KS_KCV_LEN + 1u] = total;
    out[KS_KCV_LEN + 2u] = (uint8_t)h;
    *out_len = KS_KCV_LEN + 3u;

    wipe(kcv, sizeof kcv);
    return STATUS_OK;
}

/* GEN_COMPONENT -- o HSM sorteia o componente. Ver o checklist em cmd.h.
 *
 * Payload: algoritmo(1)||tamanho(1). Resposta: componente(tamanho)||kcv(3).
 *
 * A ORDEM e a do KEY_FROM_COMPONENTS: forma do payload, parametros para o
 * estado, autoteste de primeiro uso, e so entao o dual control. Um pedido
 * que vai ser recusado nao gasta o aperto do custodiante.
 *
 * O componente e escrito direto em `out` (g_out), que o despachante apaga
 * depois de enviar. Nenhuma copia fica na DMEM. */
static hsm_status_t h_gen_component(const uint8_t *in, uint16_t in_len,
                                    uint8_t *out, uint16_t *out_len)
{
    uint8_t alg, n, k;
    uint8_t kcv[KS_KCV_LEN];

    *out_len = 0u;

    if (in_len != 2u) {
        return STATUS_BAD_PARAM;
    }
    alg = in[0];
    n   = in[1];

    /* UNINITIALIZED: so o componente da LMK, AES-256. OPERATIONAL: os
     * mesmos pares do KEY_FROM_COMPONENTS. A mascara da tabela ja deixou
     * so esses dois estados chegarem aqui. */
    if (state_get() == HSM_UNINITIALIZED) {
        if ((alg != (uint8_t)KS_ALG_AES) || (n != KS_KEY_MAX)) {
            return STATUS_BAD_PARAM;
        }
    } else if (!(((alg == (uint8_t)KS_ALG_AES) &&
                  ((n == KS_KEY_MAX) || (n == AES128_CHAVE))) ||
                 ((alg == (uint8_t)KS_ALG_TDES) &&
                  ((n == TDES_CHAVE_2) || (n == TDES_CHAVE_3))))) {
        return STATUS_BAD_PARAM;
    }

    /* O KCV usa o motor 3DES ou o AES-128: autoteste antes, e antes do
     * dual control. Reprovou: o destino de um POST reprovado. */
    if (((alg == (uint8_t)KS_ALG_TDES) &&
         (kat_primeiro_uso(KAT_FALHA_TDES) != 0)) ||
        ((alg == (uint8_t)KS_ALG_AES) && (n != KS_KEY_MAX) &&
         (kat_primeiro_uso(KAT_FALHA_DUKPT_AES) != 0))) {
        (void)keystore_zeroiza_tudo();
        state_set(HSM_TAMPERED);
        return STATUS_CRYPTO_FAIL;
    }

    if (!dualctl_autoriza()) {
        return STATUS_NOT_AUTHORIZED;
    }

    if (comp_gera(alg, n, out, kcv) != 0) {
        return STATUS_INTERNAL_ERROR;
    }
    for (k = 0u; k < KS_KCV_LEN; k++) {
        out[n + k] = kcv[k];
    }
    *out_len = (uint16_t)(n + KS_KCV_LEN);

    wipe(kcv, sizeof kcv);
    return STATUS_OK;
}

/* DELETE_KEY -- apaga um slot. Ver o checklist em cmd.h.
 *
 * `keystore_apaga()` ja existia e ja era exercitado pelo POST; faltava
 * so o opcode. Ele SOBRESCREVE a chave, nao marca o slot como livre --
 * a diferenca entre as duas coisas e a fase 4 inteira.
 */
static hsm_status_t h_delete_key(const uint8_t *in, uint16_t in_len,
                                 uint8_t *out, uint16_t *out_len)
{
    *out_len = 0u;

    if (in_len != 1u) {
        return STATUS_BAD_PARAM;
    }

    /* Handle fora da faixa e slot vazio: mesmo codigo. A distincao entre
     * os dois nao ajuda ninguem -- nem o operador, nem quem ataca. */
    if (keystore_apaga(in[0]) != 0) {
        return STATUS_BAD_PARAM;
    }

    /* Fase 4. Aqui nao ha como desfazer -- os bytes ja foram
     * sobrescritos --, entao a falha so pode ser anunciada: a BRAM esqueceu
     * a chave, a flash ainda a tem, e ela VOLTA no proximo boot. */
    if (persist_salva(state_get()) != 0) {
        return STATUS_STORE_FAIL;
    }

    /* Quantos sobraram. Nao e segredo -- o KEY_INFO ja permite contar --
     * e poupa o operador de enumerar dezesseis handles para saber se
     * ainda cabe alguma coisa. */
    out[0]   = keystore_livres();
    *out_len = 1u;
    return STATUS_OK;
}

/* ENV_READ -- ver cmd.h.
 *
 * FRONTEIRA: dentro, sem material de chave. */
static hsm_status_t h_env_read(const uint8_t *in, uint16_t in_len,
                               uint8_t *out, uint16_t *out_len)
{
    hsm_env_t e;

    (void)in;
    *out_len = 0u;
    if (in_len != 0u) {
        return STATUS_BAD_PARAM;
    }

    hsm_env_le(&e);
    /* 0x80 nao e causa de violacao: ambiente.c nunca o ve. */
    out[0]  = (uint8_t)(e.retido | (erro_grave_ativo() ? 0x80u : 0u));
    out[1]  = e.agora;
    out[2]  = e.valido;
    out[3]  = (uint8_t)(e.temp >> 8);
    out[4]  = (uint8_t)e.temp;
    out[5]  = (uint8_t)(e.vccint >> 8);
    out[6]  = (uint8_t)e.vccint;
    out[7]  = (uint8_t)(e.vccaux >> 8);
    out[8]  = (uint8_t)e.vccaux;
    out[9]  = (uint8_t)(e.vccbram >> 8);
    out[10] = (uint8_t)e.vccbram;
    *out_len = 11u;
    return STATUS_OK;
}

/* TABELA_AUTORIZA -- ver o checklist em cmd.h.
 *
 * A ordem e a do KEY_FROM_COMPONENTS: forma do payload, depois dual control.
 * Autorizar antes de validar gastaria o aperto num pedido malformado.
 *
 * FRONTEIRA: dentro. A tabela e o MAC sao publicos; a chave do MAC nao sai
 * de keystore.c. */
static hsm_status_t h_tabela_autoriza(const uint8_t *in, uint16_t in_len,
                                      uint8_t *out, uint16_t *out_len)
{
    uint16_t k;
    int      v;

    *out_len = 0u;
    if (in_len != (uint16_t)(CMD_TABELA_LEN + KS_KCV_LEN)) {
        return STATUS_BAD_PARAM;
    }
    for (k = 0u; k < CMD_TABELA_LEN; k++) {
        if ((in[k] < (uint8_t)'0') || (in[k] > (uint8_t)'9')) {
            return STATUS_BAD_PARAM;
        }
    }
    if (!dualctl_autoriza()) {
        return STATUS_NOT_AUTHORIZED;
    }
    v = keystore_tabela_autoriza(in, &in[CMD_TABELA_LEN],
                                 &out[CMD_TABELA_LEN + KS_KCV_LEN]);
    if (v != 0) {
        return (v == -2) ? STATUS_CRYPTO_FAIL : STATUS_INTERNAL_ERROR;
    }
    for (k = 0u; k < (uint16_t)(CMD_TABELA_LEN + KS_KCV_LEN); k++) {
        out[k] = in[k];
    }
    *out_len = (uint16_t)(CMD_TABELA_LEN + KS_KCV_LEN + KS_TABELA_MAC);
    return STATUS_OK;
}

/* NET_SET -- ver o checklist em cmd.h.
 *
 * FRONTEIRA: dentro, sem material de chave. */
static hsm_status_t h_net_set(const uint8_t *in, uint16_t in_len,
                              uint8_t *out, uint16_t *out_len)
{
    (void)out;
    *out_len = 0u;
    if ((in_len != REDECFG_LEN) || (redecfg_valida(in) != 0)) {
        return STATUS_BAD_PARAM;
    }
    if (redecfg_salva(in) != 0) {
        return STATUS_STORE_FAIL;
    }
    return STATUS_OK;
}

/* NET_READ -- ver o checklist em cmd.h.
 *
 * FRONTEIRA: dentro, sem material de chave. */
static hsm_status_t h_net_read(const uint8_t *in, uint16_t in_len,
                               uint8_t *out, uint16_t *out_len)
{
    rede_cfg_t c;
    uint32_t   i;

    (void)in;
    *out_len = 0u;
    if (in_len != 0u) {
        return STATUS_BAD_PARAM;
    }
    out[0] = (uint8_t)redecfg_vigor(&c);
    redecfg_serializa(&c, &out[1]);
    redecfg_gravada(&out[1u + REDECFG_LEN]);
    for (i = 0u; i < 6u; i++) {
        out[1u + 2u * REDECFG_LEN + i] = c.mac[i];
    }
    *out_len = (uint16_t)(1u + 2u * REDECFG_LEN + 6u);
    return STATUS_OK;
}

/* AUDIT_READ -- ver o checklist em cmd.h. */
static hsm_status_t h_audit_read(const uint8_t *in, uint16_t in_len,
                                 uint8_t *out, uint16_t *out_len)
{
    uint32_t seq, prox, n = 0u, tent = 0u;

    *out_len = 0u;
    if (in_len != 4u) {
        return STATUS_BAD_PARAM;
    }
    seq  = ((uint32_t)in[0] << 24) | ((uint32_t)in[1] << 16) |
           ((uint32_t)in[2] << 8)  | (uint32_t)in[3];
    prox = log_proximo();
    if (!flash_presente()) {
        return STATUS_LOG_FAIL;
    }

    /* Mais velho que o anel guarda: comeca no mais velho possivel. */
    if ((prox > LOG_N_REG) && (seq < prox - LOG_N_REG)) {
        seq = prox - LOG_N_REG;
    }
    /* Teto de leituras por pedido: o host continua de `seq`. O log_pula()
     * atravessa subsetores vazios de 256 em 256. */
    while ((seq < prox) && (n < CMD_AUDIT_MAX_REG) && (tent < 4096u)) {
        tent++;
        if (log_le(seq, &out[8u + n * LOG_REG_LEN]) == 0) {
            n++;
            seq++;
        } else {
            seq = log_pula(seq);
        }
    }
    if (seq > prox) {
        seq = prox;
    }
    out[0] = (uint8_t)(prox >> 24); out[1] = (uint8_t)(prox >> 16);
    out[2] = (uint8_t)(prox >> 8);  out[3] = (uint8_t)prox;
    out[4] = (uint8_t)(seq >> 24);  out[5] = (uint8_t)(seq >> 16);
    out[6] = (uint8_t)(seq >> 8);   out[7] = (uint8_t)seq;
    *out_len = (uint16_t)(8u + n * LOG_REG_LEN);
    return STATUS_OK;
}

/* ------------------------------------------------------------------ */
/* Tabela de comandos                                                  */
/* ------------------------------------------------------------------ */

typedef struct {
    uint8_t       opcode;
    uint32_t      states;      /* mascara de estados permitidos */
    cmd_handler_t handler;
    uint8_t       loga;        /* fase 4: entra no log ANTES de executar */
} cmd_entry_t;

/* Coluna `loga`: L entra no log, I e informativo e nao entra.
 *
 * Informativo e o que nao muda nada e nao usa chave: PING, VERSION, DNA,
 * SHA-256, RANDOM, LMK_STATUS, KEY_INFO e o proprio AUDIT_READ. Todo o
 * resto -- cerimonia, chave, uso de chave, autoteste e zeroize -- entra,
 * inclusive quando e RECUSADO: a tentativa e o que a trilha quer ver. */
#define L 1u
#define I 0u

/* Checklist do CLAUDE.md para cada linha nova:
 *   - em quais estados e permitido?
 *   - exige dual control?
 *   - o que vaza se chamado em laco com entradas escolhidas?
 *   - respeita exportability do slot?
 *   - entra no log de auditoria ANTES da execucao?
 *
 * Os tres comandos da fase 1 sao informativos, sem parametro e sem acesso a
 * key store: nao vazam nada em laco alem da propria existencia do
 * dispositivo. Nenhum exige dual control. */
static const cmd_entry_t g_cmds[] = {
    { CMD_PING,        ST_NORMAL,               h_ping, I },
    { CMD_GET_VERSION, ST_NORMAL,               h_get_version, I },
    { CMD_GET_DNA,     ST_NORMAL,               h_get_dna, I },
    { CMD_GET_BUILD,   ST_NORMAL,               h_get_build, I },

    /* Fase 2. Sobraram os dois que NAO recebem chave: SHA-256 e funcao
     * publica, RANDOM devolve saida do DRBG. AES_ENC, AES_DEC e HMAC
     * foram REMOVIDOS -- ver o bloco de comentario acima. */
    { CMD_SHA256,      ST_NORMAL,               h_sha256, I },
    { CMD_RANDOM,      ST_NORMAL,               h_random, I },

    /* SELFTEST responde ate em TAMPERED, de proposito. Ver o handler. */
    { CMD_SELFTEST,    ST_NORMAL | ST_TAMPERED, h_selftest, L },

    /* Fase 3 -- cerimonia de LMK.
     *
     * LOAD_COMPONENT so em UNINITIALIZED e SET_STATE so em AUTHORIZED: as
     * duas mascaras juntas desenham a cerimonia como uma ESCADA de uma via.
     * Carregou os tres -> AUTHORIZED, e o comando de carregar some. Ativou
     * -> OPERATIONAL, e o de ativar some. Nenhum degrau se repete, e nao ha
     * como descer sem apagar (ZEROIZE).
     *
     * Os dois exigem dual control, e isso NAO esta na tabela de proposito:
     * a mascara diz "em que estado", nao "quem autoriza". Misturar as duas
     * coisas numa coluna so faria a leitura da tabela depender de saber
     * qual bit significa o que. O dual control fica dentro do handler,
     * onde ele pode recusar sem gastar o rearme. */
    { CMD_LMK_LOAD_COMPONENT, ST_UNINIT, h_lmk_load_component, L },
    { CMD_LMK_STATUS,         ST_NORMAL, h_lmk_status, I },
    { CMD_SET_STATE,          ST_AUTH,   h_set_state, L },

    /* Comandos de chave: mesma mascara, nenhum com dual control. O que
     * os protege e o embrulho e a `exportabilidade`, nao uma pessoa. */
    { CMD_GEN_KEY,            ST_OPER,   h_gen_key, L },
    { CMD_EXPORT_KEY,         ST_OPER,   h_export_key, L },
    { CMD_IMPORT_KEY,         ST_OPER,   h_import_key, L },
    { CMD_KEY_INFO,           ST_OPER,   h_key_info, I },

    /* Usar a chave guardada. O `modo` do slot decide o que cada uma pode
     * fazer -- e a checagem vive dentro do keystore, num lugar so. */
    { CMD_ENCRYPT,            ST_OPER,   h_encrypt, L },
    { CMD_DECRYPT,            ST_OPER,   h_decrypt, L },

    /* MAC pela chave guardada. Grupo de modo de uso DIFERENTE do
     * ENCRYPT/DECRYPT: uma chave de cifra nao autentica, e vice-versa. */
    { CMD_MAC_GENERATE,       ST_OPER,   h_mac_generate, L },
    { CMD_MAC_VERIFY,         ST_OPER,   h_mac_verify, L },

    /* Apagar UM slot. Sem dual control, ao contrario do ZEROIZE: apagar
     * um e reversivel pela reimportacao do key block, apagar tudo nao. */
    { CMD_DELETE_KEY,         ST_OPER,   h_delete_key, L },

    /* Montar chave de trabalho por componentes. Unico comando de ST_OPER
     * com dual control: e cerimonia, nao operacao. O dual control fica
     * DENTRO do handler, como nos demais -- a mascara diz "em que
     * estado", nao "quem autoriza". */
    { CMD_KEY_FROM_COMPONENTS, ST_OPER,  h_key_from_components, L },

    /* ZEROIZE e o UNICO comando permitido em todo estado -- ver o handler.
     * Nao ha estado do qual apagar a chave seja a resposta errada. */
    { CMD_ZEROIZE, ST_NORMAL | ST_TAMPERED, h_zeroize, L },

    /* Fase 4. Ler o log nao entra nele -- ver cmd.h. Responde em TAMPERED
     * desde a fase 6: o log e o que se quer ler depois de uma violacao. */
    { CMD_AUDIT_READ, ST_NORMAL | ST_TAMPERED, h_audit_read, I },

    /* Fase 6. Sensores de ambiente -- ver cmd.h. */
    { CMD_ENV_READ,   ST_NORMAL | ST_TAMPERED, h_env_read, I },

    /* Fase 8, etapa 8.5. Autoriza uma tabela de decimalizacao; dual control
     * dentro do handler -- ver cmd.h. */
    { CMD_TABELA_AUTORIZA, ST_OPER, h_tabela_autoriza, L },

    /* Fase 9, D5. Configuracao de rede, so pelo console -- ver cmd.h. */
    { CMD_NET_SET,    ST_UNINIT | ST_OPER,     h_net_set, L },
    { CMD_NET_READ,   ST_NORMAL | ST_TAMPERED, h_net_read, I },

    /* Item 9 do console: o HSM sorteia o componente. Dual control dentro do
     * handler, como no 0x20 e no 0x2C -- ver cmd.h. */
    { CMD_GEN_COMPONENT, ST_UNINIT | ST_OPER,  h_gen_component, L },
};

#undef L
#undef I

#define N_CMDS (sizeof(g_cmds) / sizeof(g_cmds[0]))

/* ------------------------------------------------------------------ */
/* Buffers -- estaticos, sem alocacao dinamica (CLAUDE.md)             */
/* ------------------------------------------------------------------ */

/* rx: LEN(2) + CMD(1) + PAYLOAD + CRC(4). Guardamos o frame inteiro,
 * inclusive LEN, porque o CRC cobre LEN. */
static uint8_t  g_rx[2u + CMD_MAX_LEN + 4u];
static uint8_t  g_tx[2u + CMD_MAX_LEN + 4u];

/* Payload da resposta, escrito pelos handlers. Estatico e nao na pilha: a
 * pilha vive na DMEM de 8 KB e 512 bytes de quadro por comando e caro. */
static uint8_t  g_out[CMD_MAX_PAYLOAD];

/* ------------------------------------------------------------------ */
/* Recepcao                                                            */
/* ------------------------------------------------------------------ */

typedef enum {
    RX_LEN_HI = 0,
    RX_LEN_LO,
    RX_BODY,      /* CMD + PAYLOAD */
    RX_CRC
} rx_state_t;

static rx_state_t g_rx_state;
static uint16_t   g_rx_len;      /* LEN anunciado */
static uint16_t   g_rx_got;      /* bytes ja recebidos do campo corrente */
static uint64_t   g_rx_deadline; /* 0 = nenhum frame em curso */

static uint64_t ms_from_now(uint32_t ms)
{
    /* O CLINT conta na frequencia do clock do sistema. */
    uint64_t ticks = ((uint64_t)NEORV32_SYSINFO->CLK / 1000ull) * (uint64_t)ms;
    return neorv32_clint_time_get() + ticks;
}

static void rx_reset(void)
{
    g_rx_state    = RX_LEN_HI;
    g_rx_len      = 0u;
    g_rx_got      = 0u;
    g_rx_deadline = 0u;
}

static void send_frame(uint8_t status, const uint8_t *payload, uint16_t plen)
{
    uint16_t len = (uint16_t)(plen + 1u);   /* STATUS + payload */
    uint32_t n   = 0u;

    g_tx[n++] = (uint8_t)(len >> 8);
    g_tx[n++] = (uint8_t)(len & 0xFFu);
    g_tx[n++] = status;

    for (uint16_t i = 0u; i < plen; i++) {
        g_tx[n++] = payload[i];
    }

    uint32_t crc = crc32_hsm(g_tx, n);
    g_tx[n++] = (uint8_t)(crc >> 24);
    g_tx[n++] = (uint8_t)(crc >> 16);
    g_tx[n++] = (uint8_t)(crc >> 8);
    g_tx[n++] = (uint8_t)(crc);

    for (uint32_t i = 0u; i < n; i++) {
        neorv32_uart0_putc((char)g_tx[i]);
    }
}

/* Responde um erro de transporte e volta a procurar inicio de frame. */
static void fail(uint8_t status)
{
    send_frame(status, NULL, 0u);
    rx_reset();
}

static void dispatch(void)
{
    const uint8_t *body     = &g_rx[2];              /* CMD + payload */
    uint8_t        opcode   = body[0];
    const uint8_t *payload  = &body[1];
    uint16_t       plen     = (uint16_t)(g_rx_len - 1u);

    /* CRC cobre LEN + CMD + PAYLOAD, tudo menos os 4 bytes do proprio CRC */
    uint32_t crc_calc = crc32_hsm(g_rx, (uint32_t)(2u + g_rx_len));
    const uint8_t *c  = &g_rx[2u + g_rx_len];
    uint32_t crc_rx   = ((uint32_t)c[0] << 24) | ((uint32_t)c[1] << 16) |
                        ((uint32_t)c[2] << 8)  | (uint32_t)c[3];

    if (crc_calc != crc_rx) {
        fail(STATUS_BAD_CRC);
        return;
    }

    const cmd_entry_t *e = NULL;
    for (uint32_t i = 0u; i < N_CMDS; i++) {
        if (g_cmds[i].opcode == opcode) {
            e = &g_cmds[i];
            break;
        }
    }

    if (e == NULL) {
        fail(STATUS_UNKNOWN_CMD);
        return;
    }

    /* Log de auditoria -- AQUI, antes da checagem de estado e antes do
     * handler. Antes do estado porque a tentativa fora de hora tambem e
     * evento; antes do handler porque um registro gravado depois so conta
     * o que deu certo (PLANO.md secao 5, audit_log.h).
     *
     * Sem registro, sem execucao. A excecao e o ZEROIZE: um dispositivo
     * que nao apaga a chave porque o log falhou e pior que um que apaga
     * sem registrar. */
    uint32_t seq    = 0u;
    int      logado = 0;
    if (e->loga) {
        if (log_registra(opcode, (uint8_t)state_get(),
                         (plen > 0u) ? payload[0] : 0u, &seq) == 0) {
            logado = 1;
        } else if (opcode != CMD_ZEROIZE) {
            fail(STATUS_LOG_FAIL);
            return;
        }
    }

    uint16_t     out_len = 0u;
    hsm_status_t st;

    if ((e->states & state_mask()) == 0u) {
        st = STATUS_WRONG_STATE;
    } else {
        st = e->handler(payload, plen, g_out, &out_len);
    }

    if (out_len > CMD_MAX_PAYLOAD) {
        /* Handler com bug: melhor recusar do que transmitir DMEM adjacente. */
        out_len = 0u;
        st = STATUS_INTERNAL_ERROR;
    }

    /* O resultado entra no registro ANTES da resposta sair: quem le o
     * log depois de receber a resposta acha o desfecho la. */
    if (logado) {
        (void)log_resultado(seq, (uint8_t)st);
    }

    send_frame((uint8_t)st, g_out, out_len);

    /* Limpeza dos buffers depois de cada comando.
     * Fase 1 nao movimenta chave, mas na fase 3 estes mesmos buffers
     * carregam componente de LMK e key block. O habito comeca agora. */
    wipe(g_out, sizeof(g_out));
    wipe(g_rx, sizeof(g_rx));
    wipe(g_tx, sizeof(g_tx));

    rx_reset();
}

/* ------------------------------------------------------------------ */
/* Porta host na Ethernet (fase 9, etapa 9.4)                          */
/* ------------------------------------------------------------------ */

/* O que fw/src/porta_host.c pede da plataforma. O pedido que chega pela
 * rede vai para o despachante ASCII, e a resposta usa o mesmo
 * g_out: o laco e unico, e um pedido termina antes de o outro comecar. */
uint16_t porta_host_executa(const uint8_t *msg, uint16_t n,
                            const uint8_t **resp)
{
    uint16_t rn = 0u;

    ascii_despacha(msg, n, g_out, (uint16_t)sizeof g_out, &rn);
    *resp = g_out;
    return rn;
}

void porta_host_limpa(void)
{
    wipe(g_out, sizeof(g_out));
}

/* Abrir e fechar a conexao vao para o log com o IP do outro lado. O
 * resultado e gravado logo: o registro conta o evento, nao um comando. */
int porta_host_registra(int abriu, const uint8_t ip[4], uint8_t motivo)
{
    uint32_t seq;
    uint8_t  cmd = abriu ? LOG_CMD_TCP_ABRE : LOG_CMD_TCP_FECHA;

    if (log_registra_extra(cmd, (uint8_t)state_get(), abriu ? 0u : motivo,
                           ip, &seq) != 0) {
        return -1;
    }
    return (log_resultado(seq, 0x00u) == 0) ? 0 : -1;
}

static void rx_byte(uint8_t b)
{
    /* Rearma a cada byte: o timeout e entre bytes, nao do frame inteiro.
     * A diferenca importa para payload grande -- um key block TR-31 da fase
     * 3 leva ~45 ms a 115200 baud, e um timeout de frame teria de ser
     * afrouxado ate deixar de proteger. */
    g_rx_deadline = ms_from_now(CMD_INTERBYTE_TIMEOUT_MS);

    switch (g_rx_state) {

    case RX_LEN_HI:
        g_rx[0]    = b;
        g_rx_state = RX_LEN_LO;
        break;

    case RX_LEN_LO:
        g_rx[1]  = b;
        g_rx_len = (uint16_t)(((uint16_t)g_rx[0] << 8) | (uint16_t)b);

        if (g_rx_len < CMD_MIN_LEN || g_rx_len > CMD_MAX_LEN) {
            /* LEN invalido: nao da para saber onde este frame termina, entao
             * responder e resincronizar pelo timeout de inter-byte. Continuar
             * lendo com um LEN absurdo seria seguir o atacante. */
            fail(STATUS_BAD_LEN);
            break;
        }

        g_rx_got   = 0u;
        g_rx_state = RX_BODY;
        break;

    case RX_BODY:
        g_rx[2u + g_rx_got] = b;
        g_rx_got++;
        if (g_rx_got == g_rx_len) {
            /* Ate a etapa 9.4, um primeiro byte de '0' a '~' era um pedido
             * da porta host (ASCII, sem CRC). Desde a D4 da fase 9 a porta
             * host e so a rede (porta_host.c), e a UART e so o console: a
             * mensagem ASCII e recusada aqui, logo, sem esperar CRC -- o
             * remetente nao manda CRC, e esperar so faria a recusa chegar
             * pelo timeout. Nenhum opcode binario cai nessa faixa (cmd.h),
             * entao nenhum comando de console e recusado por isto. */
            if ((g_rx[2] >= ASCII_PRIMEIRO_MIN) &&
                (g_rx[2] <= ASCII_PRIMEIRO_MAX)) {
                fail(STATUS_UNKNOWN_CMD);
                break;
            }
            g_rx_got   = 0u;
            g_rx_state = RX_CRC;
        }
        break;

    case RX_CRC:
        g_rx[2u + g_rx_len + g_rx_got] = b;
        g_rx_got++;
        if (g_rx_got == 4u) {
            dispatch();
        }
        break;

    default:
        rx_reset();
        break;
    }
}

/* ------------------------------------------------------------------ */
/* API                                                                 */
/* ------------------------------------------------------------------ */

void cmd_init(void)
{
    rx_reset();
    wipe(g_rx, sizeof(g_rx));
    wipe(g_tx, sizeof(g_tx));
}

void cmd_poll(void)
{
    while (neorv32_uart0_char_received()) {
        rx_byte((uint8_t)neorv32_uart0_char_received_get());
    }

    /* Resincronizacao por timeout.
     *
     * Este bloco e o que satisfaz "frame malformado nunca trava a maquina
     * de estados". Sem ele, um host que morre no meio de um frame deixa o
     * parser esperando bytes que nunca chegam, e o dispositivo fica mudo
     * para sempre -- negacao de servico com um unico byte. */
    if (g_rx_state != RX_LEN_HI && g_rx_deadline != 0u) {
        if (neorv32_clint_time_get() > g_rx_deadline) {
            fail(STATUS_TIMEOUT);
        }
    }
}
