/* fw/src/rede_eco.c -- servico de eco na porta TCP (fase 9, etapa 9.3)
 *
 * NAO E BUILD DE PRODUCAO: so compila com HSM_TESTE_ETH (o firmware de
 * teste e o teste do PC, host/test_pilha.py). Devolve pela conexao cada byte
 * que chega. Prova a pilha de ponta a ponta antes de a porta host (etapa
 * 9.4) usa-la.
 *
 * FRONTEIRA: na borda. Nao toca chave.
 */
#ifdef HSM_TESTE_ETH

#include <stdint.h>

#include "rede.h"
#include "rede_eco.h"

static void eco_recebeu(const uint8_t *dados, uint16_t n)
{
    /* rede.c para de aceitar dados quando a fila nao tem espaco para um
     * segmento cheio: aqui sempre cabe. */
    (void)rede_envia(dados, n);
}

const rede_servico_t rede_eco = {
    0,              /* conectou */
    eco_recebeu,
    0,              /* fechou */
    0,              /* outro_quadro: quem usa preenche uma copia */
    0               /* ocupado: o eco sempre aceita */
};

#endif /* HSM_TESTE_ETH */
