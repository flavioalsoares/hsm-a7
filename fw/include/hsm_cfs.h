/* fw/include/hsm_cfs.h -- driver do coprocessador criptografico (CFS)
 *
 * FRONTEIRA: dentro. Este modulo e o unico caminho do firmware ate o
 * hardware de cripto, e chave em claro passa por aqui. Nenhuma funcao
 * deste arquivo pode ser chamada com um buffer que venha direto do host
 * sem passar antes pela politica -- ver PLANO.md secao 1.
 *
 * O hardware esta em rtl/crypto/hsm_cfs.v, com o mapa de registradores
 * documentado no cabecalho. Este arquivo e o outro lado do mesmo contrato:
 * se um dos dois mudar sozinho, tb_cfs reprova.
 *
 * Divisao de responsabilidade, herdada dos testbenches de KAT:
 *
 *   - o hardware faz AES-256 ECB de UM bloco. CBC, CTR e CMAC sao
 *     encadeamento, e encadeamento e daqui.
 *   - o hardware faz a compressao SHA-256 de UM bloco de 512 bits ja
 *     preenchido. O padding do FIPS 180-4 e daqui.
 *
 * Isso e deliberado: modo de operacao em firmware e legivel e testavel;
 * modo de operacao em RTL custa fabric e esconde erro de padding num lugar
 * onde depurar exige simulacao.
 */
#ifndef HSM_CFS_H
#define HSM_CFS_H

#include <stdint.h>

/* Lido de CFS.ID. Serve para o boot recusar subir sobre um bitstream que
 * nao tem o coprocessador -- falha silenciosa aqui viraria "cripto que nao
 * criptografa", que e a pior falha possivel num HSM. */
#define HSM_CFS_ID_MAGIC   0x48534D31u   /* "HSM1" */

/* Tamanhos, em bytes */
#define HSM_AES_KEY_LEN    32u    /* AES-256, e so */
#define HSM_AES_BLOCK_LEN  16u
#define HSM_SHA_BLOCK_LEN  64u    /* 512 bits, ja preenchido */
#define HSM_SHA_DIGEST_LEN 32u
#define HSM_DNA_LEN         8u    /* 57 bits uteis, 7 bits de zero a frente */

/* RSA: janela sobre as memorias de rtl/crypto/rsa_mont.v. Numeros em
 * big-endian, 2 bytes por limb. 'janela' e {modulo, reg, limb}.
 *
 * FRONTEIRA: dentro. Com a chave privada, passam primos por aqui. */
void hsm_cfs_rsa_n0p(uint16_t v);
void hsm_cfs_rsa_escreve(uint16_t janela, const uint8_t *be, uint32_t limbs);
void hsm_cfs_rsa_le(uint16_t janela, uint8_t *be, uint32_t limbs);

/* As mesmas janelas, com o numero em palavras de 32 bits, a menos
 * significativa primeiro. Cada palavra sao dois limbs. E a forma que o
 * ECDSA usa: ele troca operandos com o core a cada produto, e a conversao
 * de bytes custaria mais que o produto. */
void hsm_cfs_rsa_escreve_w(uint16_t janela, const uint32_t *w, uint32_t palavras);
void hsm_cfs_rsa_le_w(uint16_t janela, uint32_t *w, uint32_t palavras);

/* dst = a * b * R^-1 mod N. Devolve -1 se o core nao terminar. */
int hsm_cfs_rsa_mont(unsigned dst, unsigned a, unsigned b, uint32_t limbs);

/* 1 se o CFS respondeu com o ID esperado. */
int hsm_cfs_present(void);

/* Identidade de fabrica do die, 57 bits, big-endian em 8 bytes.
 *
 * NAO E SEGREDO. O DNA e legivel por JTAG em qualquer placa e nao tem
 * protecao nenhuma. Serve para o dispositivo dizer QUEM ele e -- em log de
 * auditoria, em rastreio de inventario. Derivar chave dele e um erro
 * classico e continua sendo um erro por mais tentador que pareca.
 *
 * Devolve 0 em sucesso, -1 se o hardware nao terminou a leitura. */
int hsm_cfs_dna(uint8_t out[HSM_DNA_LEN]);

/* Carrega a chave e dispara a expansao.
 *
 * FRONTEIRA: dentro. 'key' aponta para material de chave em claro. O
 * chamador e responsavel por zeroizar o buffer de origem com wipe(). */
int hsm_cfs_aes_key(const uint8_t key[HSM_AES_KEY_LEN]);

/* Um bloco de AES-256 ECB. 'encrypt' nao-zero cifra, zero decifra.
 * in e out podem apontar para o mesmo buffer. */
int hsm_cfs_aes_block(const uint8_t in[HSM_AES_BLOCK_LEN],
                      uint8_t out[HSM_AES_BLOCK_LEN],
                      int encrypt);

/* Compressao de um bloco de 512 bits. 'first' nao-zero inicia uma mensagem
 * nova (carrega o IV do FIPS 180-4); zero encadeia no estado corrente. */
int hsm_cfs_sha_block(const uint8_t block[HSM_SHA_BLOCK_LEN], int first);

/* Le o digest corrente. So faz sentido depois do ultimo bloco. */
int hsm_cfs_sha_digest(uint8_t out[HSM_SHA_DIGEST_LEN]);

/* Zeroizacao do coprocessador.
 *
 * Nao e so zerar registrador: o hardware sobrescreve a chave EXPANDIDA no
 * aes_key_mem, o resultado e o estado do SHA. Zerar apenas o que se ve de
 * fora seria teatro. Bloqueia ate terminar (algumas centenas de ciclos). */
int hsm_cfs_wipe(void);

/* ---------------------------------------------------------------------
 * TRNG -- fonte de ruido e health tests
 *
 * FRONTEIRA: tudo aqui esta DENTRO. Em especial hsm_trng_snapshot(), que
 * devolve amostras BRUTAS da fonte de ruido.
 *
 * Nenhum comando de host pode devolver amostra bruta, nem agora nem
 * depois. O comando RANDOM devolve saida do CTR_DRBG. Entregar a fonte a
 * quem esta do lado de fora e entregar o material para prever a semente,
 * e um HSM que faz isso nao protege nada -- por mais forte que seja o AES
 * atras.
 * ------------------------------------------------------------------- */

#define HSM_TRNG_SNAP_BITS   1024u
#define HSM_TRNG_SNAP_BYTES  (HSM_TRNG_SNAP_BITS / 8u)   /* 128 */

/* Bits de TRNG_STATUS */
#define HSM_TRNG_EN         0x01u
#define HSM_TRNG_SRC_READY  0x02u
#define HSM_TRNG_BYTE_VALID 0x04u
#define HSM_TRNG_SNAP_BUSY  0x08u
#define HSM_TRNG_SNAP_READY 0x10u
#define HSM_TRNG_STARTUP_OK 0x20u
#define HSM_TRNG_RCT_FAIL   0x40u
#define HSM_TRNG_APT_FAIL   0x80u

/* Liga ou desliga a fonte. Desligar zera o estado dos health tests: uma
 * contagem de repeticao que atravessa um desligamento nao vale nada,
 * porque as amostras dos dois lados nao sao consecutivas. */
void hsm_trng_enable(int on);

/* Retrato de HSM_TRNG_SNAP_BITS amostras BRUTAS CONSECUTIVAS.
 *
 * Consecutivas e a palavra que importa: RCT e APT sao definidos sobre
 * sequencia, nao sobre amostragem esparsa. O firmware nao conseguiria ler
 * uma amostra por ciclo de 100 MHz, entao o hardware congela a janela e
 * entrega inteira.
 *
 * Devolve 0 em sucesso, -1 se o hardware nao concluiu. */
int hsm_trng_snapshot(uint8_t out[HSM_TRNG_SNAP_BYTES]);

/* Status cru, para o chamador consultar os bits acima. */
uint32_t hsm_trng_status(void);

/* Um byte condicionado (pos von Neumann). Devolve 0 em sucesso, -1 em
 * timeout. NAO e saida de DRBG: serve para SEMEAR o DRBG, nao para
 * responder ao comando RANDOM. */
int hsm_trng_byte(uint8_t *out);

/* ---------------------------------------------------------------------
 * Health tests em firmware -- SP 800-90B secao 4.4, sobre o retrato.
 *
 * Sao os testes de PARTIDA (secao 4.3). Os testes CONTINUOS rodam em
 * hardware, porque so o hardware ve todas as amostras -- ver o cabecalho
 * de rtl/crypto/hsm_health.v.
 *
 * Estao implementados aqui de novo, em C, sobre os mesmos dados que o
 * hardware ja testou. Nao e redundancia inutil: sao duas leituras
 * independentes da mesma norma, e uma discordancia entre elas denuncia
 * erro de interpretacao -- que e o erro mais provavel e o mais dificil de
 * ver, porque um teste errado passa calado.
 * ------------------------------------------------------------------- */

#define HSM_RCT_CUTOFF  56u    /* H = 0,739 bit/amostra (medido), alpha = 2^-40 */
#define HSM_APT_WINDOW  1024u
#define HSM_APT_CUTOFF  723u   /* ver scripts/health-cutoffs.py */

/* 0 se passou, -1 se reprovou. 'bits' e o numero de amostras em 'amostras'. */
int hsm_health_rct(const uint8_t *amostras, unsigned bits);
int hsm_health_apt(const uint8_t *amostras, unsigned bits);

/* Partida completa: liga a fonte, tira o retrato, roda RCT e APT.
 * Devolve 0 se a fonte pode ser usada, -1 caso contrario. Em caso de
 * falha o chamador DEVE levar o dispositivo a TAMPERED -- nao ha uso
 * seguro de uma fonte que reprovou. */
int hsm_trng_startup(void);

/* ---------------------------------------------------------------------
 * Sensores de ambiente -- rtl/crypto/hsm_xadc.v
 *
 * So leitura. Os limites moram no bitstream e o alarme retido nao se
 * limpa daqui: nao ha registrador de escrita para isso.
 * ------------------------------------------------------------------- */

#define HSM_ENV_TEMP_ALTA   0x01u
#define HSM_ENV_VCCINT      0x02u
#define HSM_ENV_VCCAUX      0x04u
#define HSM_ENV_VCCBRAM     0x08u
#define HSM_ENV_TEMP_BAIXA  0x10u
#define HSM_ENV_SENSOR      0x20u
#define HSM_ENV_LOCK        0x40u   /* MMCM perdeu lock; vem pelo GPIO */

typedef struct {
    uint8_t  retido;     /* bits acima, retidos ate reconfigurar o FPGA */
    uint8_t  agora;      /* os mesmos bits, neste instante */
    uint8_t  valido;     /* 1 se ja ha leitura real */
    uint16_t temp;       /* codigos de 12 bits do XADC */
    uint16_t vccint;
    uint16_t vccaux;
    uint16_t vccbram;
} hsm_env_t;

void hsm_env_le(hsm_env_t *e);

#endif /* HSM_CFS_H */
