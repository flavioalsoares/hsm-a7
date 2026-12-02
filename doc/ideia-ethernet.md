# Ideia: porta host em Ethernet, com TCP/IP na placa

*Ideia registrada em 2026-11-25, a pedido do usuário. **Virou a fase 9**, em
2026-11-30, no branch `ethernet`: o que já existe está no `PLANO.md` (fase 9),
em `doc/fase9-notas.md` e no manual, seção 32. Este texto fica como a análise
que levou à decisão; as tabelas de recursos e de pinagem abaixo são de antes
da implementação.*

## A pergunta

> O hardware e o software são suficientes para Ethernet com TCP/IP?

Sim. O limite é a BRAM, não os LUTs, o clock ou a CPU.

## O que a placa tem

| Peça | Situação |
|---|---|
| PHY RTL8211EG, na daughterboard | existe; GMII (1 Gbit/s) e MII (10/100) |
| Pinagem do PHY | **não está no projeto**: não há XDC oficial de Ethernet. Sai do esquemático (`doc/datasheets/DB-FPGA-XC7A35T-DDR3-V03.pdf`) e se confere na placa |
| MAC Ethernet | **não existe**: o NEORV32 não tem. Core aberto de terceiros (pela escada de submódulo do `CLAUDE.md`) ou próprio |

## Recursos (medidos em 2026-11-24)

| Recurso | Livre | O que o Ethernet usaria |
|---|---|---|
| LUTs | ~12 700 (61%) | MAC a 100 Mbit/s: ~1 000 a 2 000 |
| Clock | — | MII a 100 Mbit/s: 25 MHz vindos do PHY. GMII exige 125 MHz e aperta o timing; 100 Mbit/s basta |
| **BRAM** | 24,5 blocos hoje; **8,5 depois da 8.9b** (o firmware passa de 64 KB e a ROM vai a 128 KB) | FIFOs do MAC, 2 a 4 blocos; buffers da pilha na DMEM |

## A pilha TCP/IP

| Pilha | Código | RAM | Comentário |
|---|---|---|---|
| uIP | ~5 KB | ~2 a 4 KB | uma conexão por vez. Cabe hoje |
| lwIP (BSD) | ~20 a 40 KB | ~15 a 30 KB | várias conexões. Cabe na IMEM; precisa de DMEM maior, isto é, BRAM |

Saída para a falta de BRAM: buffers de rede na DDR3, com o controlador MIG
(5 000 a 8 000 LUTs). Só mensagens do host poderiam ir para lá, nunca chave em
claro (regra nº 2).

## Concorrência sem sistema operacional

*Pergunta do usuário em 2026-11-27: o firmware, sem S.O. multitarefa, trata as
requisições de rede? Uso didático, um usuário, poucos pedidos em paralelo.*

Sim. O firmware atende um pedido por vez, e os outros esperam.

**Como é hoje.** O `main.c` é um laço único, sem interrupção: `cmd_poll()` lê
um pedido, executa o comando inteiro e responde; depois vêm `ambiente_poll()`,
`dualctl_poll()` e `painel_atualiza()`. Com Ethernet, muda só a origem dos
bytes do `cmd_poll()`.

**Por que basta:**

1. O MAC guarda os pacotes nas FIFOs dele enquanto a CPU executa um comando.
2. Se a FIFO enche, o TCP do PC retransmite. Uma conexão só cai depois de
   minutos sem resposta.
3. A lwIP tem um modo sem S.O. (`NO_SYS=1`, API "raw"), feito para laço de
   polling. A uIP é menor e atende uma conexão por vez.
4. A CPU sobra. O gargalo hoje é a UART: um key block RSA de 2 512 caracteres
   leva cerca de 0,22 s a 115 200 baud; na Ethernet, microssegundos.

**O limite são os comandos longos, não a rede.** Durante um comando o laço não
volta ao `cmd_poll()`:

| Comando | Duração | Um segundo pedido |
|---|---|---|
| A maioria (`C0`, `M0`, `P0`, `A0`…) | milissegundos | espera, sem perceber |
| `E0` | 0,53 s | espera meio segundo |
| `R0` | 13 a 44 s | espera; o TCP retransmite, sem cair |

É o que já acontece na UART, e o que faz um HSM de uma porta: comandos em
série.

**Não fazer:** chamar a pilha de rede de dentro dos laços longos de cripto (a
escada de Montgomery) para "responder durante". Isso mistura código de rede e
operação privada, e a auditoria passa a considerar os dois juntos.

**Na bancada:** cabo direto ou switch pequeno. Broadcast de rede doméstica (ARP,
mDNS) enche a FIFO e gasta CPU descartando. Com uIP, a segunda conexão espera
ou é recusada até a primeira fechar; com lwIP, as duas ficam abertas e os
comandos continuam em série. Para um usuário, uIP basta.

## O que pesa na decisão

1. **A pilha de rede fica dentro da fronteira.** Hoje o `hsm_ponte.py`, no PC,
   interpreta o TCP. Na placa, um bug no parser de IP ou TCP é um bug do HSM.
   Precisa de testbench próprio, com modelo de PHY (regra nº 4).
2. **O objetivo é separar console e host**: host na Ethernet, console sozinho
   na UART. Uma conexão TCP (uIP) já fecha o desvio; é o primeiro degrau.

## Esforço

3 a 5 semanas: MAC e pinagem, ~1 semana; pilha e integração com o despachante
ASCII, 1 a 2 semanas; testbench com modelo de PHY e suíte, ~1 semana.

## Plano proposto

*Escrito em 2026-11-29, a pedido do usuário, para o tempo em que os smartcards
não chegam. **Proposta, ainda não aprovada.** As quatro decisões abaixo são do
usuário; com elas, o plano vai para o `PLANO.md` como fase 9.*

### Situação de partida (2026-11-29)

| Item | Valor |
|---|---|
| LUTs | 8 086 de 20 800 (38,9%) |
| BRAM | 41,5 de 50: **sobram 8,5** |
| IMEM | 71 816 de 131 072 bytes |
| DMEM | 19 840 bytes de `data` + `bss`, de 32 768: sobram cerca de 12 KB, com a pilha |
| Barramento externo | `XBUS_EN => false`, de propósito (`neorv32_wrapper.vhd`) |
| ASCII hoje | pela UART, no mesmo `cmd_poll()` do console; o primeiro byte separa |

A uIP cabe na DMEM que sobra. A lwIP não cabe sem aumentar a DMEM, e a BRAM
livre não dá para as duas coisas (DMEM maior e FIFOs do MAC).

### Decisões que são do usuário

**D1. Como o MAC se liga à CPU.**

| Opção | A favor | Contra |
|---|---|---|
| **XBUS ligado, com decodificador que só mapeia o MAC** (recomendada) | é o caminho previsto pelo NEORV32 para periférico externo; o MAC fica separado da cripto | desfaz o "sem XBUS" do wrapper; o argumento precisa ser reescrito: o caminho para fora passa a existir de propósito, como a UART |
| MAC dentro do CFS | não liga o XBUS | mistura rede e cripto no mesmo periférico, e a fronteira fica mais difícil de explicar |

A DDR3 continua inacessível nas duas opções.

**D2. A pilha TCP/IP.**

| Opção | Comentário |
|---|---|
| **uIP** (recomendada) | ~5 KB de código, ~2 a 4 KB de RAM, uma conexão por vez. Cabe hoje. Um usuário só |
| lwIP, `NO_SYS=1` | várias conexões abertas, comandos ainda em série. Exige DMEM maior, isto é, BRAM que não sobra |

**D3. O MAC.**

| Opção | Comentário |
|---|---|
| **Core aberto de terceiros** (recomendada) | por exemplo o `verilog-ethernet`, que tem MAC MII com FIFO. Submódulo fixado em tag, sem editar `third_party/` |
| MAC próprio | ensina mais sobre o quadro Ethernet; mais 1 a 2 semanas, e mais um modelo próprio que pode concordar no erro com o código |

**D4. O que acontece com o ASCII na UART.** É a decisão que mais pesa.

| Opção | Consequência |
|---|---|
| **A. O ASCII sai da UART** (é o que o equipamento comercial faz) | fecha o desvio de vez: o console fica sozinho na UART. Mas **quase todos os testbenches** mandam ASCII pela UART: eles passam a falar pela Ethernet, com um cliente TCP no testbench. É o maior trabalho do plano. Ganho possível: a UART simulada domina o tempo da suíte (26 h 55), e a Ethernet transmite um key block em microssegundos em vez de dezenas de milissegundos. Medir antes de prometer |
| B. O ASCII fica nas duas portas | menos trabalho, e os testbenches continuam iguais. O desvio fica só meio fechado: o host pode continuar a falar pela porta do console |
| C. Variante de firmware só para simulação | **não recomendada**: o firmware testado deixa de ser o gravado, e o `hsmtool build` perde o sentido |

### Etapas

| Etapa | Conteúdo | Prova | Estimativa |
|---|---|---|---|
| 9.1 Pinagem e bancada | os pinos MII, MDC/MDIO e reset do RTL8211EG, do esquemático, em `doc/pinout.md`; banco e tensão de I/O; bitstream de diagnóstico **sem CPU** que ecoa quadros Ethernet, como o `rtl/diag/` faz com a UART | o PC manda quadros brutos e recebe o eco; o LED de link do conector acende | 2 a 3 dias |
| 9.2 MAC no SoC | o core escolhido (D3), ligado como D1; FIFOs; reset do PHY; modelo de PHY MII próprio, escrito do datasheet, para `sim/models/`; utilização e timing arquivados | `tb_eth_mac`: quadro entra pelo modelo, a CPU lê; a CPU escreve, o quadro sai | 1 semana |
| 9.3 Pilha | driver do MAC e a pilha (D2): ARP, IPv4, ICMP eco, TCP numa porta só (1500), IP fixo, sem DHCP. Tudo o que não for isso é descartado sem resposta | a pilha primeiro **no PC**, contra o TCP do Linux (como o `test_ecc.py` faz com o ECDSA); depois `tb_eth_tcp`, com um cliente TCP no testbench | 1 a 2 semanas |
| 9.4 Porta host na Ethernet | o `cmd_poll()` lê das duas origens; o ASCII conforme D4; o `hsmhost.py` conecta direto ao IP da placa; o `hsm_ponte.py` deixa de ser necessário; `regressao.py` | `hsmhost.py confere` e os outros testes de conferência pela rede; o console pela UART ao mesmo tempo | 1 semana (opção B) a 2 a 3 semanas (opção A) |
| 9.5 Robustez | quadros malformados, IP e TCP com campos impossíveis, SYN em outra porta, segunda conexão, rajada de broadcast, conexão que morre no meio de um pedido | testbench de recusas; na placa, a rede de bancada com tráfego e um `confere` longo sem erro | 1 semana |
| Fechamento | suíte completa, `hsmtool build`, regressão na placa; manual (24.14 e figura 24.7, 24.15, apêndice F) | o mesmo de toda fase | 2 a 3 dias, mais a suíte |

**Total: 4 a 7 semanas**, conforme D4. A nota de 2026-11-25 dizia 3 a 5; a
diferença é a etapa 9.5 e o custo dos testbenches na opção A.

### Checklist de comando novo, aplicado à porta

- **Estados:** a rede aceita conexão em todos os estados; o despachante ASCII
  continua a recusar o que o estado não permite.
- **Dual control:** nenhum comando novo. A cerimônia continua só no console.
- **O que vaza em laço:** a pilha responde a ARP e a eco. Os tempos de resposta
  da pilha não podem depender de chave: a pilha não toca em chave nenhuma.
- **Log:** abrir e fechar conexão entram no log de auditoria? Decidir na 9.4.
  O equipamento comercial registra.

### Riscos

1. **Pinagem errada.** Sem XDC oficial. A etapa 9.1 existe para isso, antes de
   qualquer CPU.
2. **Timing.** O MII tem clock próprio de 25 MHz vindo do PHY: mais um domínio
   de clock, com cruzamento pelas FIFOs. A folga hoje é +0,280 ns.
3. **BRAM.** 8,5 blocos livres. FIFOs do MAC, 2 a 4. Se a IMEM precisar crescer
   de novo, não há para onde.
4. **A pilha é código de terceiros dentro da fronteira.** Um defeito no parser
   de TCP é um defeito do HSM. Por isso a pilha mínima e a etapa 9.5.

### Relação com os smartcards

Independente. O cartão da LMK (`doc/ideia-lmk-em-cartao.md`) mexe na
cerimônia, pelo console; a Ethernet mexe na porta host. Uma pode parar na
metade quando os cartões chegarem, e a outra começa. Os pontos de parada bons
são o fim de cada etapa: 9.1 e 9.2 deixam o MAC provado e sem uso; 9.3 deixa a
pilha provada no PC.

## Quando reabrir

Ao fechar a fase 8, na decisão sobre uma fase 9. **Fase 8 fechada em
2026-11-28; plano proposto acima, aguardando D1 a D4.**
