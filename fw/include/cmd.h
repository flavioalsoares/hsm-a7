/* fw/include/cmd.h -- enquadramento e despacho de comandos
 *
 * FRONTEIRA: fora. Este modulo so ve bytes do host. Nenhum handler pode
 * devolver material de chave em claro por aqui -- ver PLANO.md secao 1.
 *
 * Protocolo (PLANO.md secao 2):
 *
 *   pedido    LEN(2) | CMD(1)    | PAYLOAD | CRC32(4)
 *   resposta  LEN(2) | STATUS(1) | PAYLOAD | CRC32(4)
 *
 * Tudo big-endian. LEN cobre CMD/STATUS + PAYLOAD, e NAO se inclui nem
 * inclui o CRC.
 *
 * O CRC32 cobre LEN + CMD/STATUS + PAYLOAD -- ou seja, todos os bytes do
 * frame menos os quatro do proprio CRC. Polinomio IEEE 802.3 refletido
 * (0xEDB88320), init 0xFFFFFFFF, xor final 0xFFFFFFFF: e o mesmo do
 * zlib.crc32 do Python, o que mantem o host trivial.
 */
#ifndef CMD_H
#define CMD_H

#include <stdint.h>
#include "hsm_status.h"

/* Payload maximo. Dimensionado para o key block de chave privada RSA em
 * PKCS#8, que tem ate 2512 caracteres: a resposta do R0 leva o bloco, o
 * modulo e o expoente, 3040 bytes. Tres buffers deste tamanho custam ~9 KB
 * dos 32 KB de DMEM. */
#define CMD_MAX_PAYLOAD   3072u

/* LEN minimo = 1 (so o byte de CMD, payload vazio) */
#define CMD_MIN_LEN       1u
#define CMD_MAX_LEN       (CMD_MAX_PAYLOAD + 1u)

/* Se um frame parar no meio por mais que isto, o parser resincroniza.
 * E o que garante o criterio "frame malformado nunca trava a maquina de
 * estados" (PLANO.md secao 2): sem timeout, um frame truncado deixaria o
 * parser esperando para sempre e o dispositivo mudo. */
#define CMD_INTERBYTE_TIMEOUT_MS  250u

/* Opcodes -- fase 1 */
#define CMD_PING          0x01u
#define CMD_GET_VERSION   0x02u
#define CMD_GET_DNA       0x03u
#define CMD_GET_BUILD     0x04u   /* versao e SHA-256 da memoria de codigo */

/* ---------------------------------------------------------------------
 * Fase 2 -- primitivas
 *
 * ⚠ 0x10 (AES_ENC), 0x11 (AES_DEC) e 0x13 (HMAC) FORAM REMOVIDOS. Os
 * dois primeiros em 2026-09-01, o HMAC em 2026-09-25. Os opcodes ficam
 * RESERVADOS: nao reaproveitar, para que um host antigo receba
 * UNKNOWN_CMD em vez de acertar outro comando por acidente.
 *
 * NENHUM COMANDO DESTE DISPOSITIVO ACEITA MAIS CHAVE EM CLARO.
 *
 * Eles recebiam a chave no payload. O argumento que decidiu nao foi "nao
 * podem coexistir com chave de verdade" -- foi que um comando assim faz
 * material de chave ATRAVESSAR A FRONTEIRA na direcao de ENTRADA, e isso
 * e errado em UNINITIALIZED tanto quanto em OPERATIONAL. Defeito que nao
 * e de estado nao se conserta com mascara de estado.
 *
 * SUBSTITUTOS, todos escritos ANTES da remocao correspondente:
 *
 *   0x10 / 0x11  ->  0x27 ENCRYPT / 0x28 DECRYPT
 *   0x13         ->  0x29 MAC_GENERATE / 0x2A MAC_VERIFY
 *
 * ⚠ O que sobra aqui NAO recebe chave: SHA-256 e funcao publica e RANDOM
 * devolve saida do DRBG.
 * ------------------------------------------------------------------- */
#define CMD_SHA256        0x12u   /* mensagem                -> 32 bytes  */
#define CMD_RANDOM        0x14u   /* n(2, big-endian)        -> n bytes   */
#define CMD_SELFTEST      0x15u   /* vazio                   -> 1 byte    */

/* Maximo de bytes que RANDOM devolve numa chamada. Limitado pelo buffer de
 * resposta; para 1 MB o host chama em laco. */
#define CMD_RANDOM_MAX    256u

/* ---------------------------------------------------------------------
 * Fase 3 -- hierarquia de chaves
 *
 * A partir daqui o dispositivo GUARDA chave, e a diferenca aparece na
 * tabela: estes comandos nao recebem material de chave para usar e
 * devolver, eles constroem estado interno que so sai como KCV ou handle.
 * ------------------------------------------------------------------- */

/* Cerimonia de LMK. Exige dual control -- ver dualctl.h.
 *   pedido    n(1) || componente(32)
 *   resposta  kcv_do_componente(3) || carregados(1) || estado(1)  */
#define CMD_LMK_LOAD_COMPONENT  0x20u

/*   pedido    vazio
 *   resposta  carregados(1) || completa(1) || kcv_da_lmk(3)
 * O KCV vem zerado enquanto a LMK nao estiver completa. Comprimento fixo
 * de proposito: resposta curta e resposta longa distinguiveis de fora sao
 * um canal, ainda que estreito. */
#define CMD_LMK_STATUS          0x21u

/* ---------------------------------------------------------------------
 * Comandos de chave -- so em OPERATIONAL.
 *
 * Os quatro tem a mesma mascara e nenhum exige dual control, e vale dizer
 * por que: dual control e para CERIMONIA, nao para operacao. Carregar a
 * chave mestra e ativar o dispositivo sao eventos raros, com gente na
 * frente da placa. Gerar, exportar e importar chave e o que o dispositivo
 * faz o dia inteiro -- exigir dois dedos ali nao aumentaria seguranca
 * nenhuma, so garantiria que ninguem usa o equipamento.
 *
 * O que protege estes comandos e outra coisa: a chave nunca sai em claro,
 * o key block e autenticado, e `exportabilidade` decide quem pode sair.
 * ------------------------------------------------------------------- */

/* GEN_KEY -- gera chave DENTRO do dispositivo, do CTR_DRBG.
 *   pedido    uso(2) || algoritmo(1) || modo(1) || exportabilidade(1)
 *   resposta  handle(1) || kcv(3)
 *
 * A chave nunca existe fora da fronteira. E a diferenca entre este
 * comando e o AES_ENC da fase 2, que recebia chave do host: aqui o host
 * escolhe os METADADOS e nao ve o material. */
#define CMD_GEN_KEY             0x22u

/* EXPORT_KEY -- embrulha a chave de um slot num key block X9.143 sob a LMK.
 *   pedido    handle(1)
 *   resposta  key block em ASCII
 *
 * O UNICO comando que faz material de chave atravessar a fronteira, e ele
 * atravessa EMBRULHADO. Respeita `exportabilidade`: um slot marcado 'N'
 * e recusado com STATUS_NOT_EXPORTABLE. */
#define CMD_EXPORT_KEY          0x23u

/* IMPORT_KEY -- desembrulha um key block e instala num slot livre.
 *   pedido    key block em ASCII
 *   resposta  handle(1) || kcv(3)
 *
 * Os metadados vem DO BLOCO, nao do pedido -- e e por isso que o
 * cabecalho entra no MAC. Um bloco adulterado e recusado com
 * STATUS_BAD_PARAM, o mesmo codigo de um bloco malformado: distinguir
 * "MAC invalido" de "enchimento invalido" e o oraculo de padding
 * classico. */
#define CMD_IMPORT_KEY          0x24u

/* KEY_INFO -- metadados de um slot. NUNCA chave.
 *   pedido    handle(1)
 *   resposta  uso(2)||alg(1)||modo(1)||exp(1)||key_len(1)||kcv(3)||usos(4)
 *
 * Nao existe "me devolva o slot inteiro": o tipo que contem chave nem
 * aparece no header do key store. */
#define CMD_KEY_INFO            0x25u

/* ---------------------------------------------------------------------
 * USAR uma chave guardada -- e o que faltava para o dispositivo ser um HSM
 *
 * Ate aqui ele sabia GUARDAR, EXPORTAR e IMPORTAR chave, e nao sabia
 * USA-LA. Um cofre que nao deixa trabalhar com o que guarda nao e cofre,
 * e deposito.
 *
 * A chave e referida por HANDLE. O contraste com os comandos da fase 2 e
 * o ponto: la a chave vinha no payload, aqui vem um numero de gaveta.
 *
 * CBC com IV explicito, e nao ECB de um bloco. ECB para dados e o erro
 * que a Parte III do manual usa como exemplo -- blocos iguais viram
 * criptogramas iguais, e a estrutura do texto claro atravessa a cifra.
 *
 * O IV vem do host e nao e gerado aqui: uma funcao que puxa entropia por
 * conta propria e impossivel de testar de forma deterministica. Quem
 * quiser IV aleatorio pede ao RANDOM.
 * ------------------------------------------------------------------- */

/*   pedido    handle(1) || iv(16) || dados (multiplo de 16)
 *   resposta  dados processados, mesmo comprimento
 *
 * O `modo` do slot decide: uma chave marcada 'E' (so cifrar) recusa
 * DECRYPT com STATUS_BAD_KEY_USE. A checagem vive dentro de
 * `keystore_usa_aes()`, num lugar so -- e a confusao de tipo de chave e a
 * origem de uma familia inteira de ataques de API. */
#define CMD_ENCRYPT             0x27u
#define CMD_DECRYPT             0x28u

/* Maximo de dados por chamada. Cabe no buffer de resposta com folga; para
 * mais que isso o host encadeia, e encadear e trabalho do host -- o
 * dispositivo nao guarda estado entre comandos. */
#define CMD_CRIPTO_MAX    256u

/* ---------------------------------------------------------------------
 * MAC por handle -- CMAC-AES-256 (SP 800-38B)
 *
 * CMAC e nao HMAC, e a escolha nao e de gosto: os slots guardam chaves
 * AES (`algoritmo='A'`), e usa-las para HMAC seria a confusao de tipo que
 * o resto do projeto passa o tempo todo evitando. CMAC e o que a
 * categoria usa para MAC de dados com chave AES, e ja esta validado
 * contra o CAVP.
 *
 * A CHAVE NAO SAI DO KEYSTORE. `cmac_aes256()` precisa dos bytes, entao
 * o calculo mora em `keystore_cmac()`, dentro de keystore.c -- mesmo
 * padrao de `lmk_deriva_kb()`. Um handler que calculasse por conta
 * propria precisaria de `keystore_exporta()`, e aí uma chave marcada
 * 'N' nao poderia mais autenticar -- ou `exportabilidade` viraria um
 * controle sobre USO, que nao e o que ela e.
 *
 * MODO DE USO: estes comandos exigem o grupo de MAC ('G', 'V' ou 'C').
 * Uma chave de cifra ('E'/'D'/'B') e RECUSADA, e vice-versa. Os dois
 * grupos nao se cruzam -- e e isso que fecha a confusao de tipo.
 * ------------------------------------------------------------------- */

/*   pedido    handle(1) || mensagem
 *   resposta  tag(16)
 * Exige modo 'G' ou 'C'. */
#define CMD_MAC_GENERATE        0x29u

/*   pedido    handle(1) || tag(16) || mensagem
 *   resposta  vazio -- o veredito e o STATUS
 * Exige modo 'V' ou 'C'. Devolve STATUS_MAC_INVALID se nao confere.
 *
 * O dispositivo COMPARA e devolve o veredito; ele nao devolve o MAC para
 * o host comparar. Comparar MAC do lado de fora e um canal lateral: o
 * tempo de retorno conta quantos bytes bateram, e com isso se forja tag
 * byte a byte em 16*256 tentativas em vez de 2^128. E por isso que
 * verificar dentro vale mais que gerar. */
#define CMD_MAC_VERIFY          0x2Au

/* Maior mensagem por chamada. Cabe no buffer com folga; para mais que
 * isso o host teria de encadear, e CMAC nao encadeia entre comandos --
 * o dispositivo nao guarda estado. */
#define CMD_MAC_MSG_MAX   256u

/* KEY_FROM_COMPONENTS -- monta uma chave de trabalho a partir de partes.
 *
 *   pedido    n(1) || total(1) || uso(2) || alg(1) || modo(1) || exp(1)
 *             || componente(32)                                = 39 bytes
 *   resposta  kcv_do_componente(3) || carregados(1) || total(1) || handle(1)
 *
 * O handle vem ZERO (invalido) enquanto a montagem nao termina. A
 * resposta tem COMPRIMENTO FIXO de proposito: resposta curta e longa
 * distinguiveis de fora sao um canal, ainda que estreito.
 *
 * E o mesmo split knowledge da cerimonia de LMK, um nivel abaixo -- cada
 * custodiante entra com a sua parte e ninguem ve a chave inteira. A
 * diferenca de destino e toda: a LMK fica DENTRO sem handle, a chave de
 * trabalho vai para um SLOT.
 *
 * Checklist:
 *   estados      ST_OPER. Precisa da LMK, porque a chave montada so vale
 *                se puder ser embrulhada depois.
 *   dual control SIM, a cada componente, com aperto NOVO. E cerimonia,
 *                nao operacao -- a mesma regra do LMK_LOAD_COMPONENT.
 *   vazamento    o KCV de cada COMPONENTE, nunca o do acumulado. E o que
 *                permite ao custodiante conferir o dele; o do acumulado
 *                seria um oraculo sobre a chave em construcao.
 *   exportability o host escolhe, como no GEN_KEY. O ponto nao e impedir
 *                que se peca 'E', e que uma vez marcada 'N' a chave nao
 *                saia.
 *   log          TODO.
 *
 * ⚠ `n == 0` REINICIA a montagem. E como se abandona uma cerimonia
 * comecada errado, sem precisar de um opcode de cancelar.
 *
 * ⚠ O componente atravessa o link em claro, como na cerimonia de LMK --
 * mesma ressalva, mesma razao: ha uma interface so. Ver PLANO.md,
 * "Aderencia antes de variacao".
 */
#define CMD_KEY_FROM_COMPONENTS 0x2Cu

/* DELETE_KEY -- apaga UM slot.
 *   pedido    handle(1)
 *   resposta  livres(1)   -- quantos slots restam livres
 *
 * Checklist (doc/fase3-notas.md §1):
 *   estados      ST_OPER.
 *   dual control NAO, e a assimetria com o ZEROIZE e deliberada: apagar
 *                UM slot e reversivel -- o key block daquela chave
 *                continua existindo fora, e reimportar devolve tudo.
 *                Apagar TUDO nao e reversivel, e por isso o ZEROIZE pede
 *                dois dedos e este nao pede.
 *   vazamento    ver abaixo.
 *   log          obrigatorio quando o log existir. E um comando
 *                destrutivo; sem registro, "sumiu uma chave" vira
 *                arqueologia.
 *
 * ⚠ DESVIO DO CHECKLIST ORIGINAL, e vale explicar. Ele dizia que apagar
 * um handle inexistente e um existente deviam devolver o MESMO codigo,
 * "senao e um mapa do key store".
 *
 * Esse mapa JA EXISTE: o KEY_INFO responde para todo handle de 1 a 16, e
 * quem esta em OPERATIONAL enumera o store inteiro em dezesseis
 * comandos. Esconder a distincao aqui nao fecha nada -- e custa ao
 * operador saber se apagou algo ou digitou o handle errado, num comando
 * DESTRUTIVO. Entao slot vazio devolve BAD_PARAM.
 *
 * A regra que continua valendo e a outra: nao inventar codigo novo para
 * cada causa. "Handle fora da faixa" e "slot vazio" sao o mesmo
 * BAD_PARAM, porque a diferenca entre os dois nao ajuda ninguem. */
#define CMD_DELETE_KEY          0x2Bu

/* Transicao de estado operada por gente. Exige dual control.
 *   pedido    estado_alvo(1)
 *   resposta  estado_atual(1)
 * A unica transicao aceita e AUTHORIZED -> OPERATIONAL. Voltar para
 * UNINITIALIZED e trabalho do ZEROIZE, que apaga; um SET_STATE que
 * "desinicializasse" deixaria a chave viva com o estado mentindo. */
#define CMD_SET_STATE           0x26u

/* ZEROIZE -- apaga TODA chave, e prova que apagou. Exige dual control.
 *   pedido    vazio
 *   resposta  estado_atual(1)
 *
 * Permitido em TODOS os estados, TAMPERED inclusive. Um dispositivo que
 * nao se deixa apagar e pior que um que se deixa: a unica coisa que ele
 * garante e que a chave continua la.
 *
 * De TAMPERED nao se SAI -- a chave e apagada e o estado permanece. A
 * maquina de estados ja e absorvente ali (state.h), entao isso sai de
 * graca e nao precisa de caso especial.
 *
 * O status distingue "apagou" de "nao consegui provar que apagou". Nao e
 * excesso de zelo: um zeroize que reporta sucesso sem ter apagado e pior
 * que um que falha, porque o operador acredita nele. */
#define CMD_ZEROIZE             0x2Fu

/* AUDIT_READ -- le o log de auditoria (fase 4).
 *   pedido    seq_inicial(4)
 *   resposta  proximo(4) || continuar(4) || ate 16 registros de 16 bytes
 *
 * `proximo` e o numero do proximo registro a ser gravado -- ou seja,
 * quantos ja houve. `continuar` e o seq a pedir na chamada seguinte;
 * quando ele chega em `proximo`, acabou. Registros sobrescritos pelo anel
 * sao pulados. Formato do registro em fw/include/audit_log.h.
 *
 * Checklist:
 *   estados      ST_NORMAL. O log e uma das coisas que podem sair
 *                (CLAUDE.md, regra 3). Em TAMPERED, nao: o dispositivo
 *                comprometido responde o minimo, e o log continua na
 *                flash para quem religar.
 *   dual control nao. Ler nao muda nada.
 *   vazamento    o historico de operacoes: comando, estado, primeiro byte
 *                do payload (um handle, um indice) e resultado. Nunca
 *                chave, nunca payload inteiro.
 *   exportability nao se aplica.
 *   log          nao -- ler o log nao entra nele, ou cada leitura
 *                empurraria o que se quer ler para fora do anel. */
#define CMD_AUDIT_READ          0x2Du
#define CMD_AUDIT_MAX_REG       16u

/* ENV_READ -- le os sensores de ambiente. Fase 6.
 *
 * Payload: vazio. Resposta: retido(1) agora(1) valido(1), e temp, VCCINT,
 * VCCAUX, VCCBRAM em 2 bytes big-endian cada, codigos de 12 bits do XADC.
 * O host converte; ver host/hsmtool.py.
 *
 * Checklist:
 *   estados      TODOS, TAMPERED inclusive: e la que se quer saber por que.
 *   dual control nao. Ler nao muda nada.
 *   vazamento    temperatura e tensao, com media de 16 e a poucas centenas
 *                de leituras por segundo pela UART. Nao e um canal de
 *                potencia util, mas e o motivo de a resposta ser so esta.
 *   exportability nao se aplica.
 *   log          nao, como os demais comandos de leitura. */
#define CMD_ENV_READ            0x2Eu

/* TABELA_AUTORIZA -- autoriza uma tabela de decimalizacao para UMA chave de
 * verificacao. Fase 8, etapa 8.5.
 *
 *   pedido    tabela(16) || kcv(3)        16 caracteres de '0' a '9', e o KCV
 *                                         da chave de verificacao V1
 *   resposta  tabela(16) || kcv(3) || mac(8)
 *
 * A porta host so aceita, nos comandos V0 e V2, tabela com este MAC, e so com
 * a chave V1 deste KCV. O MAC e calculado sob uma chave derivada da LMK so
 * para isto. O operador le o KCV da chave com o K2 da porta host.
 *
 * Por que existe: a tabela de decimalizacao e o parametro do ataque de Bond
 * e Zielinski (2003). Com a tabela a escolha do host, a verificacao de PIN
 * entrega um PIN de 4 digitos em 15 pedidos em media. Conferir a forma da
 * tabela nao fecha o ataque; so tabela autorizada fecha. E o KCV fecha a
 * combinacao de duas tabelas autorizadas: uma tabela vale para uma chave, e
 * revogar a tabela e trocar a chave.
 *
 * Checklist:
 *   estados      ST_OPER: precisa da LMK.
 *   dual control SIM, com aperto novo. E decisao de politica do emissor,
 *                como uma cerimonia: quem autoriza uma tabela ruim abre o
 *                ataque. O equipamento NAO julga a tabela; so exige a forma.
 *   vazamento    um MAC de 64 bits por par (tabela, KCV). Em laco, com os
 *                botoes, sai o MAC de quantos pares os custodiantes quiserem
 *                assinar: o controle sao eles. O MAC nao e segredo, e o KCV
 *                ja e publico.
 *   exportability nao se aplica.
 *   log          sim, antes.
 *
 * ⚠ O opcode fica fora de 0x30..0x7E, que e a faixa do protocolo ASCII. */
#define CMD_TABELA_AUTORIZA     0x80u
#define CMD_TABELA_LEN          16u

/* NET_SET -- grava a configuracao de rede. Fase 9, D5.
 *
 *   pedido    ip(4) || mascara(4) || gateway(4) || porta(2)   big-endian
 *   resposta  vazia
 *
 * Vale no PROXIMO boot: a pilha nao troca de endereco com uma conexao
 * aberta. NET_READ mostra as duas, a que vale e a gravada. Valores
 * impossiveis sao BAD_PARAM (regras em redecfg.h); gateway 0.0.0.0 e "sem
 * gateway". A gravacao fica num par A/B proprio da flash (0x402000), e o
 * ZEROIZE nao a apaga: nao e segredo, como o log.
 *
 * Por que so pelo console: quem muda a rede pela propria rede pode se
 * trancar fora ou desviar o trafego. E a pratica da categoria.
 *
 * Checklist:
 *   estados      UNINITIALIZED e OPERATIONAL. Em TAMPERED nao: o
 *                dispositivo violado so responde ao que diz por que.
 *                AUTHORIZED e o meio da cerimonia; nao e hora.
 *   dual control nao. E administracao, nao cerimonia.
 *   vazamento    nada: nao toca chave, e a resposta e vazia.
 *   exportability nao se aplica.
 *   log          sim, antes, inclusive recusado.
 *
 * ⚠ Opcode fora de 0x30..0x7E, a faixa do ASCII. */
#define CMD_NET_SET             0x81u

/* NET_READ -- le a configuracao de rede. Fase 9, D5.
 *
 *   pedido    vazio
 *   resposta  fonte(1) || vigor(14) || gravada(14) || mac(6)
 *
 * fonte: 1 se a que vale veio da flash, 0 se e a de fabrica. vigor: a
 * carregada no boot. gravada: a que vale no proximo boot. Mesmo formato de
 * 14 bytes do NET_SET.
 *
 * Checklist:
 *   estados      TODOS, TAMPERED inclusive, como o ENV_READ.
 *   dual control nao. Ler nao muda nada.
 *   vazamento    nada que a rede ja nao mostre.
 *   exportability nao se aplica.
 *   log          nao, como os demais comandos de leitura. */
#define CMD_NET_READ            0x82u

/* GEN_COMPONENT -- o HSM sorteia um componente e o entrega ao custodiante.
 * Item 9 de doc/ideia-console-comercial.md (decisao do usuario, 2026-12-14).
 *
 *   pedido    algoritmo(1) || tamanho(1)
 *   resposta  componente(tamanho) || kcv_do_componente(3)
 *
 * E a metade "gerar" da cerimonia por componentes. A metade "formar" ja
 * existia: LMK_LOAD_COMPONENT (0x20) e KEY_FROM_COMPONENTS (0x2C). O
 * custodiante anota o componente e o KCV, e o carrega depois por um
 * daqueles dois; o KCV que o 0x20/0x2C devolve tem de ser o mesmo.
 *
 * O que pode ser pedido depende do estado:
 *   UNINITIALIZED  'A' 32: componente da LMK.
 *   OPERATIONAL    'A' 32 (AES-256), 'A' 16 (AES-128, so serve para a BDK
 *                  do DUKPT AES), 'T' 16 e 'T' 24 (3DES duplo e triplo):
 *                  os mesmos do KEY_FROM_COMPONENTS.
 * Outro par: BAD_PARAM, ANTES do dual control.
 *
 * O componente 3DES sai com paridade impar, e e sorteado de novo se cair
 * numa chave fraca ou com partes iguais, como a chave do K0.
 *
 * Checklist:
 *   estados      UNINITIALIZED e OPERATIONAL. AUTHORIZED e o meio da
 *                ativacao: a LMK ja esta completa, e nao ha o que gerar.
 *                TAMPERED nao.
 *   dual control SIM, a cada componente, com aperto NOVO. E cerimonia,
 *                como o 0x20 e o 0x2C. A validacao vem antes, e a recusa
 *                nao gasta o aperto.
 *   vazamento    o componente sai em claro pelo console, de proposito: e
 *                a funcao do comando. O dispositivo nao guarda o que
 *                gerou, e nao sabe depois se o componente carregado e um
 *                que ele gerou. Em laco, com os botoes, sai um componente
 *                novo a cada aperto, independente dos outros; o controle
 *                sao os custodiantes. Nada sobre a LMK nem sobre chave
 *                guardada.
 *   exportability nao se aplica: o componente nao e chave guardada.
 *   log          sim, antes. O argumento do registro e o algoritmo; o
 *                componente nunca entra no log.
 *
 * ⚠ O componente atravessa a UART em claro, como na carga pelo 0x20.
 * Mesma ressalva: ha um console so, e a cerimonia acontece em ambiente
 * controlado.
 *
 * ⚠ Opcode fora de 0x30..0x7E, a faixa do ASCII. */
#define CMD_GEN_COMPONENT       0x83u


void         cmd_init(void);
void         cmd_poll(void);
uint32_t     crc32_hsm(const uint8_t *data, uint32_t len);

#endif /* CMD_H */
