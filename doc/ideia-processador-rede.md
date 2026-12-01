# Ideia: a pilha TCP/IP fora da memória das chaves

*Ideia registrada em 2026-11-30, a pedido do usuário. **Não implementada.** O
manual descreve o que existe; este texto descreve uma possibilidade. Decisão
do usuário: neste hardware não vale a pena. Fica para uma placa maior.*

## O problema

Na fase 9 a pilha TCP/IP (uIP 1.0, com os patches de `patches/uip/`) roda na
mesma CPU e na mesma DMEM que as chaves. A pilha não chama o key store, e a
busca de instrução fora da ROM é bloqueada (`rtl/soc/xbus_dec.v`). Mas um
defeito de memória na pilha que ninguém achou ainda (os patches e o fuzzing
reduzem a chance, não a zeram) pode ler ou escrever a DMEM inteira, chaves
inclusive.

No equipamento comercial, a interface de rede é separada do módulo
criptográfico. Um defeito na rede fica do lado de fora da fronteira.

## Opção A: um segundo processador só para a rede

Um NEORV32 pequeno lê o MAC, roda a pilha e troca pedidos e respostas com a
CPU principal por uma caixa de correio (um buffer de 4 KB e dois sinais). A
CPU principal não vê a rede: vê só mensagens prontas.

| Recurso | Hoje (9.2) | Acréscimo | Total | De |
|---|---|---|---|---|
| LUTs | 8 759 | ~2 300 | ~11 100 (53%) | 20 800 |
| FF | 8 881 | ~1 100 | ~10 000 (24%) | 41 600 |
| BRAM | 44,5 | 6 a 7 | 50,5 a 51,5 | **50** |

As 2 300 LUTs vêm da documentação do NEORV32 (`rv32imc` com periféricos,
medido numa FPGA de LUT4). As BRAM: código da CPU de rede (~16 KB, 4), dados
(~8 KB, 2), caixa de correio (1).

**Não cabe.** Faltam de 1 a 2 BRAM. Saídas possíveis:

1. Firmware principal abaixo de 64 KB (hoje 73 KB): o NEORV32 arredonda a ROM
   para a potência de 2 de cima, e a ROM cairia de 128 KB para 64 KB, liberando
   16 BRAM. Exige cortar cerca de 9 KB. Não medido.
2. Tirar os buffers de 2 KB do MAC do lado da CPU principal.
3. DDR3 para a memória da CPU de rede: o controlador custa milhares de LUTs e
   semanas.

Custo: 3 a 4 semanas, com suíte e placa.

## Opção B: proteção de memória (PMP) na mesma CPU

A pilha roda no modo usuário do RISC-V, e a PMP nega a esse modo a região da
DMEM onde ficam as chaves. Custa pouca lógica e nenhuma BRAM. Mas o firmware
passa a ter dois modos, com chamadas de sistema entre eles, e a separação é
mais fraca que a física: um defeito no código de modo máquina, ou na
configuração da PMP, desfaz tudo.

## Por que não agora

BRAM no limite, 3 a 4 semanas, e um ganho pequeno num equipamento em que a
flash com a LMK já é legível por quem tiver um gravador (limitação aceita na
fase 4). O risco fica aceito e registrado em `doc/fase9-notas.md`, etapa 9.3.

## Quando reabrir

Numa placa com mais BRAM, ou se o firmware principal cair abaixo de 64 KB.
