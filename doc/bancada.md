# Bancada — hardware, gravação e diagnóstico

Notas de **operação da bancada**: falhas físicas, gravação, e como decidir
onde está um defeito. Nada disto entra no manual — o manual é sobre como um
HSM funciona, não sobre manutenção eletrônica. Ver `doc/manual/`.

---

## A regra que vale mais que todas as outras

**`Done = 1` prova que a sequência de configuração terminou. Não prova que
o dispositivo funciona.**

Já custou duas sessões neste projeto, por dois motivos diferentes: uma vez
contato oxidado no cabo flat do JTAG, outra vez inicialização de Block RAM
não aplicada. Nos dois casos: `Done = 0x1`, `No CRC error`, `EOS = 1`, MMCM
travado — e dispositivo mudo.

---

## Gravar na flash, não na SRAM

```bash
./scripts/program.sh flash     # persistente, sobe sozinho no power-on
./scripts/program.sh           # SRAM, volátil
```

**Prefira a flash.** Não é só conveniência de não perder no desligamento:
nesta bancada a configuração por JTAG demonstrou **não aplicar a
inicialização das Block RAMs**, e a inicialização de BRAM é de onde a IMEM
do NEORV32 tira o código. O sintoma é devastador e não se parece com o que
é:

| carregado por | teste de ROM | teste de RAM | dispositivo |
|---|---|---|---|
| JTAG | **512 de 512 erradas** | 0 erros | mudo, D1 piscando |
| flash SPI | 0 erros | 0 erros | responde `ping`, `version`, `dna` |

Mesmo bitstream, mesmo dispositivo, mesma sessão. Só muda o caminho de
configuração.

Por que o resto do design funciona: LUT e flip-flop são configurados
corretamente pelos dois caminhos. Por isso o heartbeat pisca, os LEDs
acendem e uma UART em hardware puro fala — enquanto a CPU, que busca
instrução da BRAM, não executa uma instrução sequer.

Nada de eFUSE, nunca — `PLANO.md` §0. Flash é regravável; eFUSE é OTP e o
erro é permanente.

---

## Bitstream de diagnóstico — `rtl/diag/`

Um design **sem CPU, sem NEORV32, sem firmware**. Só contadores, um par de
UART de trinta linhas e um teste de Block RAM. Existe para reprovar a
camada física inteira sem nenhuma ajuda de software.

```bash
vivado -mode batch -source scripts/build-diag.tcl
BIT=build/hsm_diag.bit ./scripts/program.sh flash
```

O que observar:

```
D1              pisca a 1 Hz            MMCM travado, 100 MHz vivo
D2..D5          luz corrida, ~4 Hz      cada pino de LED, um a um
UART 115200     "HSM-DIAG nnnn Rrrrr Wwwww Zzzzzzzzz Bab"
eco de qualquer byte recebido           T15, o sentido de entrada
```

- `Rrrrr` erros na BRAM **inicializada pelo bitstream** (o caso da IMEM)
- `Wwwww` erros de escrita/leitura em BRAM
- `Zzzzzzzzz` a quinta palavra lida da ROM. Deve ser `2345678B`

A luz corrida acende os LEDs **separados no tempo** de propósito: pino
morto vira buraco na sequência, e buraco se vê de longe. O contador na
mensagem prova que a UART está viva *agora*, não que sobrou lixo num
buffer.

`Z` não é decoração: é a medida que **não depende de hipótese de latência**.
Se a memória tiver um ciclo a mais que o esperado, um placar de erros alto
e uma memória zerada dão o mesmo número — mas dão valores diferentes em `Z`.

**Controle direto do display de 7 segmentos.** A UART aceita três bytes
`0xAA <seg> <an>` e aplica os valores **crus** nos pinos:

```bash
python3 -c "
import serial,time,serial.tools.list_ports as lp
p=next(x.device for x in lp.comports() if x.vid==0x10c4)
s=serial.Serial(p,115200); time.sleep(0.15)
s.write(bytes([0xAA, 0xA4, 0b111])); s.close()"     # desenha '222'
```

**Estado dos botões de dual control.** A mensagem periódica traz o campo
`Bab` no fim, com `1 = pressionado` para `M6`/`btn_a` e `P6`/`btn_b`. Foi
com ele que a ordem física no silk foi fechada.

⚠ A mensagem sai a cada **500 ms**: um toque curto cai entre duas amostras e
some. **Segure** o botão por mais de um segundo, ou repita. Duas tentativas
pareceram negativas por causa disso, e a conclusão apressada teria sido
"este botão não está neste pino".

Truque que resolveu: em vez de pedir "aperte o SW2" e torcer para a janela
coincidir, usar um **padrão codificado** — uma pressão isolada num botão,
pausa, três no outro. O padrão se identifica sozinho, sem sincronizar nada.

Foi assim que a polaridade e o mapeamento do display foram determinados
(`doc/pinout.md`). A alternativa — varredura fixa em RTL — custaria um
bitstream por hipótese; aqui o ciclo de experimento é de dois segundos.
Qualquer byte que não seja `0xAA` continua ecoando normalmente, então o
teste de eco não é afetado.


---

## Sessão de bancada da Fase 3 — a cerimônia e os comandos de chave

⚠ **Desde a Fase 4 a LMK sobrevive ao desligamento**: ela fica na flash, que
o projeto trata como memória segura (`doc/fase4-notas.md`). A cerimônia só é
necessária na primeira vez e depois de um `zeroize`. Para recomeçar do zero
numa sessão, é `zeroize` com os dois botões.

**Os botões: SW2 e SW5**, o 2º e o 5º da fileira (o 1º é o reset). O ponto
decimal do display acende enquanto os dois estão pressionados — é a
confirmação de que o dispositivo concorda, antes de gastar o comando.

⚠ **Cada autorização exige um aperto NOVO.** Entre um componente e o
seguinte, os dois botões têm de ser vistos **soltos**. Segurar os dois
durante a cerimônia inteira não funciona, e é de propósito: sem essa regra,
fita adesiva carregaria a LMK sozinha.

```bash
# 0. estado inicial
python3 host/hsmtool.py version        # UNINITIALIZED, display mostra Uni
python3 host/hsmtool.py post           # os oito testes

# 1. cerimônia -- CADA UM pede soltar e apertar de novo
python3 host/hsmtool.py lmk-load 0 --random
python3 host/hsmtool.py lmk-load 1 --random
python3 host/hsmtool.py lmk-load 2 --random
#    anote os três componentes: sem eles não dá para conferir nada depois
python3 host/hsmtool.py lmk-status     # 3 de 3, com KCV

# 2. ativar -- mais um aperto novo
python3 host/hsmtool.py activate       # display passa a OPE

# 3. daqui em diante, NENHUM botão. É o ponto da fase.
python3 host/hsmtool.py gen-key --uso D0 --modo B --exp E
python3 host/hsmtool.py key-info 1
python3 host/hsmtool.py export-key 1 -o /tmp/kb.txt
python3 host/hsmtool.py import-key -f /tmp/kb.txt   # mesmo KCV, outro handle

#    a chave que não sai, por caminho nenhum
python3 host/hsmtool.py gen-key --exp N
python3 host/hsmtool.py export-key 3   # -> NOT_EXPORTABLE

# 4. as duas implementações concordando sobre blocos de verdade
#    LMK = XOR dos três componentes anotados no passo 1
python3 host/hsmtool.py keycycle --lmk <64 hex> -n 100

# 5. MAC por handle -- grupo de modo DIFERENTE do encrypt
python3 host/hsmtool.py gen-key --uso M0 --modo C --exp E
python3 host/hsmtool.py mac 5 00112233445566778899AABBCCDDEEFF
python3 host/hsmtool.py mac-verify 5 <tag> 00112233445566778899AABBCCDDEEFF
python3 host/hsmtool.py mac 1          # -> BAD_KEY_USE (chave de cifra)

# 6. devolver um slot -- sem botão nenhum
python3 host/hsmtool.py delete-key 5

# 7. chave montada a várias mãos -- dual control A CADA componente
python3 host/hsmtool.py comp-load 0 2 --random --uso K0 --modo B --exp E
python3 host/hsmtool.py comp-load 1 2 --random --uso K0 --modo B --exp E
#    o KCV que volta é o DO COMPONENTE; o handle só aparece no último

# 8. apagar tudo -- com os dois botões
python3 host/hsmtool.py zeroize        # volta a UNINITIALIZED, display Uni
```

⚠ **O `comp-load` é o único comando de operação que pede os dois botões.**
Os demais da fase 3 não pedem — dual control é para cerimônia, e montar uma
chave a partir de partes é cerimônia.

⚠ **Começar pelo componente 0 reinicia a montagem**, o que é como se
abandona uma cerimônia começada errado. Um `total` diferente do anunciado
num componente que não seja o 0 é recusado **sem destruir o acumulado** —
um host que erre a sequência não pode estragar a cerimônia de quem está na
frente da placa.

`hsmtool post` zera a BRAM (o autoteste exercita o key store de verdade) e,
desde a Fase 4, restaura LMK, estado e chaves da flash em seguida. Até a Fase
3 ele apagava a LMK.

⚠ **`keycycle` precisa da LMK em claro no host**, o que um HSM de verdade
nunca permitiria. É a maior distância entre este projeto e o modelo, e está
escrita em vez de escondida.

⚠ **O key store tem 16 slots e não há comando para apagar um.** A direção
`Python -> C` do `keycycle` para quando encher. Descer disso exige
`zeroize`, que pede os dois botões.

## Discriminadores

| sintoma | causa provável |
|---|---|
| cadeia JTAG `empty` **sempre**, em todas as frequências | FPGA sem alimentação, ou JTAG fisicamente aberto |
| `empty` **às vezes**, IDCODE ora sim ora não | mau contato de sinal |
| IDCODE OK, gravação com `CRC Error` | integridade do cabo sob volume de dados |
| IDCODE OK, gravação ora com `CRC Error`, ora sem erro e com `Done=0`; a produção sobe da flash normal | mau contato no plug de alimentação: mexer na placa durante a gravação a desliga por instantes (2026-11-30) |
| `Done=1` + `EOS=1` + MMCM travado, e mudo | **não é a camada física** — grave o `hsm_diag` |
| adaptador USB enumera e cai em < 1 s | contato ou entrega de corrente |
| CPU parada, fabric vivo, mesmo bitstream que já funcionou | inicialização de BRAM — grave pela flash |

⚠ **Cabo USB "só de carga" NUNCA enumera.** Se o `dmesg` mostra o
dispositivo aparecendo, o par de dados existe; o problema é contato ou
corrente. Confirmado numa sessão em que o FT232H enumerava e caía em
0,2–0,8 s.

⚠ **O CP2102 aparecer no `lsusb` não prova nada sobre a alimentação da
placa** — ele vive da própria USB e enumera com o trilho principal
desligado. Duas `/dev/ttyUSB*` com o gravador ligado é o normal: o FT232H
também cria porta serial. O `hsmtool.py` escolhe por VID:PID
(CP2102 = `10c4:ea60`).

⚠ **Hub USB não é causa provável de gravação corrompida** — e esta entrada
existe porque a afirmação contrária já foi documentada aqui como se fosse
fato, e estava errada. O USB tem CRC e retransmissão próprios: um hub não
entrega bytes errados em silêncio, ele erra ou fica lento. O `CRC Error` que
aparece é do **FPGA**, sobre o bitstream recebido — ou seja, os bytes saíram
bons do adaptador e chegaram ruins ao chip, e a corrupção é no **cabo flat**,
que é o trecho sem proteção nenhuma. Porta direta ajuda em latência e
corrente; suspeitar do hub antes do cabo já custou tempo aqui.

⚠ **`grep` sobre a saída do `openFPGALoader`**: ela contém bytes NUL, e o
`ugrep` desta máquina trata entrada com NUL como binária — `-q` devolve
"não encontrei" mesmo havendo casamento. Sempre `| tr -d '\0'` antes. Já
produziu falsos "nenhum FPGA na cadeia" com o link perfeito.

---

## Ethernet (fase 9)

A rede de bancada é `10.10.10.0/24`. O cabo vai direto da placa à placa de
rede `enp3s0` do PC, que fica em `10.10.10.1/24`. O equipamento, sem
configuração gravada, fica em `10.10.10.10/24`, porta 1500, MAC
`02:48:53:4D:00:01`.

**Dois instrumentos, do mais baixo para o mais alto:**

| Instrumento | Grava | O que prova |
|---|---|---|
| `build/eth_diag.bit` (`scripts/build-eth-diag.tcl`) | na SRAM, pelo JTAG: não tem CPU, então a armadilha da BRAM não se aplica | PHY, MII e MAC, sem firmware. A UART mostra `ETH-DIAG ... L1 ...`; `sudo python3 scripts/eth_diag.py enp3s0` manda 100 quadros e confere o eco |
| firmware de teste (`make -C fw HSM_TESTE_ETH=1 image` + `scripts/build.tcl`) | na flash | o MAC pela CPU, o decodificador e a pilha: `ping 10.10.10.10` e o eco TCP na porta 1500 |

O firmware de teste escreve na UART, depois do boot:

```
[eth] id ok        o MAC responde com o ID certo
[eth] dec ok       o decodificador recusa leitura, escrita e busca fora da janela
[eth] link ok      link a 100 Mbit/s em até 5 s  (ou "link FALHA")
[eth] rede ok      a pilha está ligada
```

Para ver essas linhas, abra a serial **antes** de apertar o SW1: elas saem
uma vez só, no boot.

⚠ **O PHY real leva de 2 a 3 s para negociar o link; o modelo da simulação,
cerca de 140 ms.** O PHY anuncia 1000 Mbit/s pelos resistores da placa, e o
FPGA o reconfigura para 100 e reinicia a negociação. Uma espera calibrada na
simulação é curta demais na placa. O firmware de teste espera 5 s e liga a
pilha mesmo sem link: um link que sobe depois serve.

**Discriminadores:**

| sintoma | causa provável |
|---|---|
| `ping` responde `Destination Host Unreachable`, e `ip neigh` mostra `10.10.10.10 FAILED` | ninguém respondeu ao ARP: a pilha não está ligada. Veja as linhas `[eth]` na UART |
| `[eth] link FALHA` | o cabo, a placa de rede do PC desligada, ou o link mais lento que a espera |
| `[eth] id ok` não aparece | o firmware não é o de teste, ou o bitstream não tem o MAC: confira com `hsmtool build` |
| a placa de rede do PC diz 1000 Mbit/s | o GBCR não foi escrito: o link sobe e nenhum quadro passa |
| o display apagado | normal com o `eth_diag.bit`: ele não tem firmware |

⚠ **`sudo` não funciona pelo `!` do Claude Code**: ele não tem terminal para
pedir a senha. `eth_diag.py` e `pilha_tap.py` rodam num terminal comum.

---

## Voltagens e temperatura, sem instanciar nada

O XADC é legível por JTAG pelo hardware manager do Vivado, sem o design
precisar instanciar o SYSMON:

```tcl
open_hw_manager; connect_hw_server
current_hw_target [lindex [get_hw_targets] 0]; open_hw_target
current_hw_device [lindex [get_hw_devices] 0]
refresh_hw_device -update_hw_probes false [current_hw_device]
set sm [lindex [get_hw_sysmons] 0]; refresh_hw_sysmon $sm
foreach p {TEMPERATURE VCCINT VCCAUX VCCBRAM} { puts "$p [get_property $p $sm]" }
```

Medido nesta placa: `VCCINT 0,987 V`, `VCCAUX 1,774 V`, `VCCBRAM 0,987 V`,
`36,7 °C`. Todos dentro da faixa, um pouco no lado baixo.

---

Com o design da fase 6, `python3 host/hsmtool.py env` mostra as mesmas
grandezas. Medido em 2026-11-05, antes de ligar os alarmes, com `confere`
rodando: VCCINT de 0,977 a 0,993 V, VCCAUX de 1,768 a 1,779 V, VCCBRAM de 0,977
a 0,992 V, e 38,8 a 41,3 °C. O menor VCCINT fica 27 mV acima do piso de 0,95 V.

## Provar o tamper na placa

⚠ **Destrói a LMK da placa.** Refazer a cerimônia exige os botões.

Aquecer o chip a 85 °C não é prático. O JTAG alcança o DRP do XADC mesmo sem
caminho de escrita pelo fabric, então dá para baixar o limite. Baixe o rearme
primeiro, para o alarme não ficar com o rearme acima do limite:

```tcl
open_hw_manager; connect_hw_server -allow_non_jtag; open_hw_target
set d [lindex [get_hw_devices xc7a35t*] 0]; current_hw_device $d
set sm [lindex [get_hw_sysmons -of_objects $d] 0]
set_hw_sysmon_reg $sm 0x54 0x9800   ;# rearme em 26 C
set_hw_sysmon_reg $sm 0x50 0x9A00   ;# limite em 30 C
```

`ALM[0]` sobe e o resto é o caminho real. Confira: D5 aceso, display em `tPr`,
`hsmtool env` com a causa, `hsmtool audit` com o registro `TAMPER`, e comandos
recusados com `STATUS_WRONG_STATE`. `boot_hw_device $d` recarrega da flash e faz
o papel do religamento: `UNINITIALIZED`, log intacto, retenção limpa e limites de
volta ao `INIT`. Feito em 2026-11-05; resultado em `doc/fase6-notas.md`.

## Um instrumento errado é pior que nenhum instrumento

Duas vezes nesta bancada o **teste** é que estava errado, e nas duas o
resultado tinha cara de defeito de hardware:

1. **ROM otimizada para fora.** O teste de Block RAM preenchia a memória
   com `f(endereço)`. O Vivado percebeu que era uma função calculável,
   jogou a memória fora e passou a computar o valor com um DSP, que
   absorveu um registrador e desalinhou a comparação. Resultado: 512 erros
   de 512 com a BRAM sadia. Conserto: preencher com sequência de LFSR, que
   não tem forma fechada em função do índice.

2. **Bit de start com largura arbitrária.** O contador de baud corria livre
   e não realinhava no carregamento do byte. Em simulação passava porque
   `MSG_DIV` era múltiplo de `BAUD_DIV` e a fase caía certa *por acidente*.

3. **Um teste que afirmava um palpite.** `tb_hsm_top` conferia que o display
   estava apagado com `seg_an_o = 111` — valor que vinha de
   `AN_ACTIVE_LOW = 1` no toplevel, que era **chute**. A medida em hardware
   mostrou o contrário: o dígito habilita com `1`, então desabilitado é
   `000`. O teste passou meses verde afirmando algo falso.

   Este caso é diferente dos outros dois e por isso merece nota: corrigir o
   valor esperado **não** é enfraquecer teste. O teste conferia contra uma
   *suposição*; a suposição foi refutada por experimento, e o valor esperado
   passou a ter procedência. A regra nº 5 proíbe ajustar o vetor para o
   código passar — não proíbe substituir palpite por medida.

Nos três casos o defeito só apareceu em hardware, e o teste **não era capaz
de reprová-lo**. Depois de consertar, verificar revertendo o conserto: se o
teste não falha, ele não testa nada.
