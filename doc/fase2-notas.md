# Fase 2 — notas de implementação

Objetivo da fase (`PLANO.md` §3): primitivas corretas e verificáveis.
**Correção antes de desempenho.**

Estado: **em andamento.** Vetores, cores e o coprocessador (CFS) estão
prontos e verificados. Falta o TRNG, o DRBG e o POST.

---

## Concluído

### Vetores KAT (`vectors/`)

Baixados das fontes oficiais em 2026-07-31, com hash registrado em
`vectors/MANIFEST.txt`. Nada foi escrito de memória.

| Diretório | Origem | Conteúdo |
|---|---|---|
| `aes/` | NIST CAVP (AESAVS) | AES-256 ECB e CBC, os 4 tipos de vetor |
| `sha/` | NIST CAVP (SHAVS) | SHA-256, mensagens curtas e longas |
| `hmac/` | IETF RFC 4231 | HMAC-SHA-256 |
| `drbg/` | NIST CAVP (SP 800-90A) | CTR_DRBG AES-256 |

```bash
./scripts/fetch-vectors.sh --check   # confere o repositório
./scripts/fetch-vectors.sh           # rebaixa e reextrai
```

Rodar o segundo sobre um repositório limpo termina **sem nenhuma
diferença** — verificado. Isso é o que sustenta a regra inviolável nº 5: "se
um KAT falha, o bug está no código, não no vetor" só vale se a procedência
do vetor for verificável por terceiros.

Os vetores são versionados, ao contrário dos outros derivados do projeto.
Dois motivos: um POST que depende de rede não é um POST, e o NIST reorganiza
URLs.

### Cores criptográficos

| Submódulo | Origem | Commit |
|---|---|---|
| `third_party/aes` | secworks/aes | `80dc471` |
| `third_party/sha256` | secworks/sha256 | `837c5cc` |

Fixados por **SHA de commit**, não por tag: o `aes` não tem tag nenhuma e a
única do `sha256` é de 2023, dois anos e meio atrás. SHA de commit é
igualmente imutável, que era o motivo de evitar branch (`doc/submodulos.md`).

### Testbenches

```
tb_aes_kat     405 × 4 (ECB/CBC, cifra/decifra) = 1620 vetores   PASS
tb_sha256_kat  65 mensagens, 74 blocos                            PASS
```

**Por que os quatro tipos do AESAVS, e não só um:**

- `GFSbox` — textos escolhidos, chave zero
- `KeySbox` — chaves escolhidas, texto zero
- `VarKey` — cada bit da chave ligado isoladamente, 256 vetores. Pega
  indexação errada na expansão de chave.
- `VarTxt` — cada bit do bloco ligado isoladamente, 128 vetores. Pega ordem
  de byte, rotação e permutação trocadas.

Um core que passa só no `GFSbox` pode estar inteiro errado.

### Divisão de responsabilidade, registrada nos testbenches

Importa porque o firmware vai precisar fazer a mesma coisa:

- **`aes_core` faz ECB.** O encadeamento de CBC é do chamador — o testbench
  faz o XOR com o IV do lado de fora.
- **`sha256_core` recebe blocos de 512 bits já preenchidos.** O padding
  (FIPS 180-4) é do chamador — aqui, `scripts/mkvectors.py`; no dispositivo,
  o firmware.

Testar o core com o padding embutido misturaria duas coisas que falham por
motivos diferentes.

### Ferramentas novas

| Script | O que faz |
|---|---|
| `scripts/fetch-vectors.sh` | baixa das fontes oficiais, confere hash, extrai |
| `scripts/mkvectors.py` | converte `.rsp` → hex para `$readmemh`, e emite `counts.vh` |

`mkvectors.py` **não calcula nada**: chave, entrada e saída esperada são
copiadas literalmente do arquivo do NIST. A única coisa derivada é o padding
do SHA, e é deliberado.

O `counts.vh` existe para o testbench não hardcodar o número de vetores —
um número desatualizado lá faria o teste rodar sobre lixo em silêncio.

`scripts/sim.sh` agora regenera os vetores antes de cada rodada e compila os
cores de cripto junto.

### Bug que o próprio teste encontrou

`tb_sha256_kat` reprovou com sintoma característico: digests **corretos, mas
deslocados de um** — a mensagem 1 devolvia o digest da 0.

Causa: esperar apenas `ready` alto depois do comando termina de imediato,
porque o core ainda não baixou `ready`. Lê-se o resultado da operação
anterior.

Correção: esperar a operação **começar** (`ready` cair) e só então
**terminar** (`ready` subir).

O `tb_aes_kat` passava com o handshake fraco, por sorte de temporização.
Recebeu a mesma correção e os 1620 vetores foram reconfirmados. Teste que
passa por sorte é dívida, não aprovação.

### CFS — AES e SHA como coprocessadores

O `neorv32_cfs.vhd` do upstream é um template feito para ser substituído.
A troca **não exigiu patch nem tocar no submódulo**: o build filtra o
arquivo do upstream da lista e compila o nosso na mesma biblioteca. É o
grau 2 da escada do `doc/submodulos.md`, e é o caso de uso para o qual
aquela escada foi escrita.

Dois arquivos, por motivos diferentes:

| Arquivo | Papel |
|---|---|
| `rtl/crypto/neorv32_cfs.vhd` | shim VHDL. Existe só porque `bus_req_t`/`bus_rsp_t` são *records* e não atravessam a fronteira VHDL→Verilog |
| `rtl/crypto/hsm_cfs.v` | a lógica: mapa de registradores, AES-256, SHA-256, `DNA_PORT`, wipe |

`IO_CFS_EN => true` no wrapper.

#### Mapa de registradores (base `0xFFEB0000`)

```
0x000  ID       r   "HSM1"
0x004  STATUS   r   [0]AES_BUSY [1]AES_VALID [2]SHA_BUSY
                    [3]SHA_VALID [4]DNA_VALID [5]WIPE_BUSY
0x008  CTRL     w   [0]AES_INIT [1]AES_NEXT [2]AES_ENCDEC
                    [3]SHA_INIT [4]SHA_NEXT [5]WIPE
0x020  AES_KEY[8]     w      0x040  AES_BLOCK[4]  w
0x050  AES_RESULT[4]  r      0x080  SHA_BLOCK[16] w
0x0C0  SHA_DIGEST[8]  r      0x100  DNA_LO/HI     r
```

Palavra mais significativa primeiro, como nos vetores do NIST. A CPU é
little-endian, então o firmware **tem** de montar cada palavra byte a byte
(`fw/src/hsm_cfs.c`). Um `memcpy` compilaria e reprovaria em todos os KAT —
que é o melhor desfecho possível para esse tipo de erro.

#### Decisões que valem registro

**`cfs_out_o` amarrado em zero.** É o único fio do CFS que chega ao toplevel.
Com ele em zero não existe caminho físico do bloco que guarda a chave até
fora do die — mesma lógica de `XBUS_EN => false`. Regra 2 do `CLAUDE.md`
deixa de ser promessa de firmware e vira topologia.

**Chave e blocos são escrita-somente.** Ler devolve zero. Não protege contra
a CPU, que acabou de escrever a chave; evita criar um caminho de leitura que
um bug de firmware use por acidente ao varrer o espaço de IO.

**`keylen` fixo em AES-256.** Não há caminho para AES-128. A hierarquia da
fase 3 é toda de 256 bits e um modo mais fraco alcançável por escrita em
registrador é um *downgrade* de graça.

**Sem interrupção.** `irq_o` em zero: o caminho de comando é síncrono e de
passo único, e um handler de IRQ mexendo nos mesmos buffers de chave é mais
difícil de auditar do que uma espera ocupada.

**O bit de BUSY não é o `ready` do core.** Esperar por `ready` logo depois do
comando não funciona — o core ainda não o baixou, a espera termina de
imediato e lê-se o resultado anterior. Foi assim que o `tb_sha256_kat`
reprovou. Lá o conserto foi no testbench; aqui é em hardware, e some para
todos os clientes futuros: `BUSY` sobe junto com o comando e só cai depois
que o core começou **e** terminou.

#### WIPE, e por que ele mexe nos cores

Zerar o registrador de chave não zeroiza nada: a chave **expandida** vive no
`aes_key_mem`, o resultado no bloco do cifrador, o digest no `sha256_core`.
Então `CTRL.WIPE` dispara uma sequência — zera os registradores, roda um
`AES_INIT` com chave zero (reescreve a expansão), um `AES_NEXT` (reescreve o
resultado) e um `SHA_INIT` (reescreve o digest).

O teste correspondente em `tb_cfs` é o que separa zeroização de teatro de
zeroização: **depois do wipe, cifrar sem carregar chave nenhuma tem de
produzir o resultado sob a chave zero.** Se a expansão anterior tivesse
sobrevivido, sairia outra coisa. O vetor de referência é do próprio AESAVS —
o `GFSbox` usa chave zero.

Isso é infraestrutura da fase 3 entrando junto com o bloco que guarda a
chave. Deixar para depois significaria um período com material de chave sem
caminho de apagar.

#### `GET_DNA` — a sobra da Fase 1, fechada

Respondia `STATUS_NOT_IMPLEMENTED` porque o `DNA_PORT` é primitiva Xilinx e
precisava de um caminho até a CPU, e o XBUS está desligado por decisão de
segurança. O registrador do CFS é esse caminho.

São 57 bits, entregues em 8 bytes big-endian. `tb_uart_frame` cobre a cadeia
inteira contra o `SIM_DNA_VALUE`: UART → parser → tabela de comandos →
driver → registrador → primitivo.

> **O DNA não é segredo.** É legível por JTAG em qualquer placa e não muda
> nunca. Serve para identificar a placa em log e inventário. Derivar chave
> dele é um erro clássico: público e constante são exatamente as duas
> propriedades que uma chave não pode ter.

⚠ **Não conferido:** o limite de frequência do `CLK` do `DNA_PORT` na UG470.
O bloco roda a 100 MHz, no mesmo domínio do resto. Se a leitura vier
inconsistente em hardware, o conserto é local — dividir o clock deste bloco.

#### `tb_cfs` — por que existe, se os cores já passavam

`tb_aes_kat` e `tb_sha256_kat` provam que os **cores** estão certos.
`tb_cfs` prova outra coisa: que o **caminho** entre a CPU e os cores está
certo. Um core correto atrás de um mapa de registradores com a ordem das
palavras invertida produz resultados perfeitamente errados, e nenhum KAT de
core pega isso.

Por isso os mesmos vetores do NIST são replicados **através do barramento**:

```
tb_cfs   ID, DNA_PORT, 405 AES-ECB cifra, 405 decifra,
         65 mensagens SHA (74 blocos), escrita-somente, WIPE   PASS
```

#### Timing: o CFS não fechou, e o que foi preciso fazer

Este foi o trabalho de verdade da integração. Relatórios completos em
`doc/utilization_fase2.txt` e `doc/timing_fase2.txt`.

| Ponto | WNS | Endpoints falhando |
|---|---|---|
| Fase 1, sem criptografia | +0,637 ns | 0 |
| CFS integrado, fluxo normal | **−2,388 ns** | 58 |
| CFS, esforço máximo de implementação | −1,215 ns | 53 |
| \+ patch 0001 (W registrado) e `phys_opt_design` | +0,014 ns | 0 |
| \+ patch 0002 (K registrado) | **+0,487 ns** | 0 |

O diagnóstico separou culpa antes de qualquer conserto: dos 58 endpoints,
**49 estavam no `sha256_core` e 9 no `aes_core`**. Pior slack do AES:
−0,087 ns — praticamente nada, coberto pelo `phys_opt_design`. Pior slack do
SHA: −2,388 ns. Um único bloco respondia por tudo.

E dentro dele, um único caminho:

```
w_mem[1] → σ0 → w_new (3 somas) → w (combinacional)
         → t1 (4 somas) → a_new (1 soma) → a_reg
```

**Oito somas de 32 bits encadeadas num ciclo só** — 19 níveis de lógica, 10
`CARRY4`. A causa é a expansão da mensagem e a rodada de compressão
dividirem o mesmo ciclo.

Os dois patches em `patches/sha256/` cortam isso registrando as duas
entradas combinacionais da rodada — `W` e `K`. A rodada passa a começar em
registradores. **Sem estágio de pipeline novo e sem ciclo a mais:** ainda
são 64 rodadas por bloco. O truque do 0001 é deslizar a janela uma rodada
mais cedo, o que faz os quatro *taps* andarem junto e a mesma expressão de
`w_new` passar a produzir `W[t+1]`.

Onde a folga está agora, e ela está distribuída:

```
+0,487  SHA  w_reg → a_reg        (a rodada, agora saindo de registrador)
+0,554  AES  FSM → key_mem
+0,592  barramento de IO → aes_key_reg
```

Nada mais domina. O `phys_opt_design` entrou no `build.tcl` junto: até a
Fase 1 o fluxo simples bastava, e agora vale quase 1 ns.

> **Por que patch e não fork nem core próprio.** Grau 3 da escada
> (`doc/submodulos.md`): não há generic que resolva, não há ponto de
> extensão, e um fork criaria obrigação de rebase sobre um core parado
> desde 2023.
>
> E não se reescreve implementação de criptografia por conta própria
> quando existe uma conhecida e testada. **O que torna este patch
> aceitável é a rede de vetores oficiais** — dá para provar que a
> modificação não mudou o resultado. As 65 mensagens do SHAVS passam nos
> cores e através do barramento, sem um vetor tocado e sem um assert
> relaxado. Sem essa rede, mexer aqui seria irresponsável, e é essa a
> lição — não a retimagem.

`scripts/apply-patches.sh` aplica os patches sobre uma **cópia** em
`build/patched/`. Aplicar dentro de `third_party/` deixaria o submódulo
sujo, e isso quebraria três coisas de uma vez: `git submodule update`
descartaria a mudança em silêncio, `mirror-deps.sh` se recusaria a rodar, e
o pin continuaria dizendo `837c5cc3` enquanto o bitstream conteria outra
coisa. O script confere que os submódulos seguem limpos e falha se não
estiverem.

#### Recursos

| Recurso | Fase 1 | Com o CFS | Disponível |
|---|---|---|---|
| Slice LUTs | 2240 | **7035** (33,8%) | 20800 |
| Flip-flops | 1633 | **6235** (15,0%) | 41600 |
| Block RAM | 3,5 | **3,5** (7%) | 50 |
| DSP48E1 | 0 | **0** | 90 |

Os cores custaram ~4800 LUTs e ~4600 FFs. A BRAM não mexeu: as S-boxes do
AES são lógica distribuída, não memória. Os 90 DSP seguem intactos,
reservados para o RSA de Montgomery da Fase 7.

#### Dois erros encontrados aqui

**1. Corrida de borda no testbench.** A primeira versão de `tb_cfs` dirigia
o barramento na borda de subida — a mesma em que o DUT amostra. O xsim
resolveu a favor do testbench, o DUT viu `stb` um ciclo cedo e **todas** as
leituras chegaram sem ACK. Estímulo na descida, amostragem na subida, e a
corrida some.

**2. Caixa preta silenciosa.** O `xelab` não conseguiu ligar o componente
VHDL `hsm_cfs` (biblioteca `neorv32`, obrigatória) ao módulo Verilog de
mesmo nome (biblioteca padrão). Deixou-o como **caixa preta** e seguiu em
frente com um `WARNING`. Resultado: o firmware não encontrou o
coprocessador, recusou-se a subir, e o sintoma apareceu a três camadas de
distância da causa.

Correção em duas partes, e a segunda importa mais que a primeira:

- `-L work` no `xelab`;
- `scripts/sim.sh` agora **falha** se aparecer `remains a black box`. Um
  aviso que ninguém lê é um aviso que não existe.

---

## Bancada

As notas de bancada saíram daqui: gravação, diagnóstico de hardware e os
discriminadores de falha física estão em **[`doc/bancada.md`](bancada.md)**.

O achado que importa para esta fase: **a configuração por JTAG não aplica a
inicialização das Block RAMs nesta bancada**, e é dela que a IMEM do NEORV32
tira o código. Sintoma: `Done = 1`, MMCM travado, e CPU sem executar uma
instrução. **Gravar pela flash** (`./scripts/program.sh flash`) resolve e
passou a ser o modo padrão de bring-up.

---

## O que falta, na ordem

### 1. neoTRNG e os health tests — RTL pronto, falta ligar no boot

**O plano dizia "RCT e APT em firmware, sobre a fonte bruta". Não dá, e o
motivo é aritmético.** A SP 800-90B §4.4 exige que os testes *contínuos*
vejam **toda** amostra produzida pela fonte. A fonte digitaliza uma amostra
por ciclo de 100 MHz. Uma CPU RISC-V a 100 MHz não lê, compara e conta 10⁸
amostras por segundo — ela veria uma em cada mil, e um teste que amostra
esparsamente não detecta a falha que a norma quer detectar: a fonte que
travou *entre* duas leituras do firmware.

Divisão adotada, que preserva a intenção do plano:

| onde | o quê | por quê |
|---|---|---|
| hardware | RCT e APT **contínuos**, toda amostra | só ele vê todas |
| hardware | congela 1024 amostras brutas consecutivas | firmware não consegue amostrar consecutivo |
| firmware | testes de **partida** (§4.3) sobre o retrato | onde está o aprendizado |
| firmware | **política**: falha → `TAMPERED`, DRBG parado, LED vermelho | a decisão continua sendo do firmware |

Os dois testes ficam implementados **duas vezes**, independentes — Verilog
em `rtl/crypto/hsm_health.v` e C em `fw/src/hsm_cfs.c`. Não é redundância
inútil: são duas leituras da mesma norma, e discordância entre elas denuncia
erro de interpretação, que é o erro mais provável e o que passa mais calado.

#### Por que não `IO_TRNG_EN => true`

Bastaria ligar o periférico do NEORV32. Duas razões para não:

1. **O neoTRNG só expõe bytes já condicionados** (von Neumann + mistura
   CRC-8). Testar essa saída testa o *condicionador*, não a fonte — e um
   condicionador é bom justamente em fazer entrada ruim parecer boa. Fonte
   travada é detectável (o von Neumann simplesmente para de emitir); fonte
   apenas **enviesada** passa parecendo ótima, e é essa que interessa pegar.
2. Como periférico de IO, a entropia viveria **fora** do bloco que guarda
   chave.

`rtl/crypto/hsm_entropy.vhd` instancia a **célula** `neoTRNG_cell` — entidade
do upstream, sem patch e sem fork, `third_party/` intocado — e escreve só o
amostrador, que é onde fica a derivação do sinal bruto. A cadeia:

```
células em anel --> XOR --> raw --+--> health tests (antes de condicionar)
                                  |
                                  +--> von Neumann --> 8 bits --> byte
```

Sem mistura CRC-8: quem condiciona de verdade é o **CTR_DRBG**, que é o
condicionador aprovado pela SP 800-90A. Duas camadas ad-hoc antes dele só
dificultariam estimar quanta entropia entra na semente.

#### Os cutoffs, e a hipótese que eles escondem

Calculados, não lembrados de tabela — `scripts/health-cutoffs.py`:

```
alpha = 2^-20,  H = 0,5 bit/amostra
RCT C = 41       APT W = 1024, C = 793
```

⚠ **H = 0,5 é HIPÓTESE, não medida.** Uma validação 90B de verdade *estima*
H a partir de 1.000.000 de amostras brutas coletadas do hardware real, pelo
track não-IID (ferramenta `ea_non_iid` do NIST). Enquanto H for chute, os
cutoffs são chute — e cutoff frouxo deixa passar fonte degradada, cutoff
apertado desliga o HSM por acaso. É para isso que existe o registrador de
retrato: ele é o caminho para coletar as amostras e um dia trocar a
hipótese por um número.

#### Estado

`hsm_health.v`, `hsm_entropy.vhd`, os registradores no CFS e o driver em C
estão prontos e verificados:

```
tb_trng_health  fonte travada, borda exata do RCT (41 e não 40),
                viés que só o APT pega, fonte equilibrada, reset      PASS
tb_cfs          retrato de 1024 brutas pelo barramento,
                fonte travada -> RCT_FAIL visível pela CPU            PASS
```

Falta: chamar `hsm_trng_startup()` no boot e ligar a falha ao `TAMPERED`.
Isso entra junto com o POST, porque as duas coisas são a mesma decisão —
o dispositivo não entra em operação com fonte reprovada.

**Manter `NUM_CELLS` pequeno** — meia dúzia de anéis. Centenas geram calor e
ruído de alimentação localizados, e anéis vizinhos iguais **travam por
injeção**, o que *reduz* a entropia independente em vez de aumentar
(`PLANO.md` §3). Por isso os comprimentos são ímpares e crescentes.

### 2. CTR_DRBG em firmware

AES-256, resemeadura por política. Os vetores já estão em
`vectors/drbg/CTR_DRBG_AES256.rsp` — falta o conversor em `mkvectors.py` e o
KAT correspondente.

### 3. POST e comandos

KAT de AES, SHA, HMAC e DRBG no boot, **antes** de aceitar qualquer comando.
Falhou um vetor → o dispositivo não entra em operação.

Comandos `0x10 AES_ENC` · `0x11 AES_DEC` · `0x12 SHA256` · `0x13 HMAC` ·
`0x14 RANDOM` · `0x15 SELFTEST`.

Cada um passa pelo checklist do `CLAUDE.md` antes de ser escrito — em
especial: *o que vaza se for chamado em laço com entradas escolhidas?*

### Critérios de aceitação da fase (`PLANO.md` §3)

- [x] KAT de AES e SHA passam em simulação — nos cores e através do CFS
- [x] KAT passam também no POST — AES, SHA, HMAC e CTR_DRBG, **em hardware**
- [x] `RANDOM` de 1 MB passa em `ent` — passa nas cinco medidas. O
      `dieharder -a` saiu do critério em 2026-11-27: é inviável pela UART
      (ver "`dieharder -a`: inviável pela UART", abaixo); no lugar dele, a
      SP 800-22 do NIST passa
- [x] Forçar falha artificial no RCT leva o dispositivo a `TAMPERED`
- [x] Utilização e timing arquivados — `doc/utilization_fase2.txt`,
      `doc/timing_fase2.txt`

---

## Retomando o trabalho

```bash
git submodule update --init --recursive   # agora são três submódulos
source /opt/AMD/2026.1/Vivado/settings64.sh

./scripts/fetch-vectors.sh --check        # vetores íntegros?
./scripts/apply-patches.sh                # cores de terceiros -> build/patched/
make -C fw image
./scripts/sim.sh                          # 8 testbenches devem passar
```

`sim.sh` e `build.tcl` já chamam o `apply-patches.sh` sozinhos; a linha
acima serve para conferir à mão que os patches ainda aplicam. Se o
submódulo do SHA for atualizado algum dia, é ali que o build vai falhar —
e falhar é o comportamento certo.

**A placa não guarda nada.** A gravação da Fase 1 foi em RAM de configuração
(volátil) e se perdeu no desligamento. Para voltar ao ponto:

```bash
make -C fw image
vivado -mode batch -source scripts/build.tcl
./scripts/program.sh
python3 host/hsmtool.py ping
```

Se `--detect` do JTAG ficar intermitente, olhar o número do Device em
`lsusb` antes de suspeitar do bitstream: número mudando é conexão física
re-enumerando.

### Validação em hardware — e a caçada que ela custou

**Resolvido em 2026-08-07. Causa: oxidação nos contatos do cabo flat do
JTAG.** Depois de limpar e lixar os conectores, tudo passou de primeira:

```
ping     PONG  (4,13 ms)
version  v0.1.0, estado UNINITIALIZED
dna      06CA58966E4285C   (57 bits)
```

O `GET_DNA` fechou a última sobra da Fase 1, **em hardware**, com um valor
real e não trivial — nem zeros, nem `F`s. E o limite de frequência do
`DNA_PORT` que ficara registrado como não conferido não deu problema a
100 MHz. Segue valendo a ressalva: não foi verificado contra a UG470, só
observado funcionando.

Vale o registro de quanto o link degradado enganou, porque o padrão se
repete em qualquer bancada:

| Frequência do JTAG | Antes de limpar | Depois |
|---|---|---|
| 6 MHz, leitura de IDCODE | intermitente | 10/10 |
| 6 MHz, gravar 1,25 MB | `CRC Error`, FPGA em branco | `Done 0x1`, sem erro |
| 1 MHz, gravar 1,25 MB | passava | passava |

#### A parte que enganou de verdade

Numa das tentativas o bitstream gravou com **`Done 0x1` e `No CRC error`**
— e o dispositivo ficou mudo, com só o `D1` piscando. Ou seja: **o registro
de status disse que a configuração estava boa e ela não estava.**

Isso mandou o diagnóstico para o lugar errado. Foram construídas e
descartadas, nesta ordem:

1. **A leitura do registrador de ID do CFS trava o barramento.** Refutada
   por um firmware de diagnóstico com marcos por LED: nem `D2` nem `D3`
   acendiam, e os dois vêm *antes* de qualquer acesso ao CFS.
2. **Margem de hold** (`WHS +0,030 ns` contra `WNS +0,487`). Era o suspeito
   seguinte, e é uma hipótese razoável — violação de hold é a causa
   clássica de "funciona em simulação, morre em hardware". **Também
   refutada:** o mesmo bitstream, sem uma linha alterada, funciona
   perfeitamente com os contatos limpos.

**A lição prática:** `Done = 1` prova que a sequência de configuração
terminou, não que o dispositivo está funcionando. Antes de suspeitar do
RTL, da síntese ou do timing, vale gastar cinco minutos garantindo que o
elo físico é bom — porque contato ruim produz sintomas que imitam
perfeitamente defeitos de projeto, e caros de investigar.

Um segundo enganador, e este era código nosso: **duas verificações do
`program.sh` estavam quebradas** e produziam falsos negativos que reforçavam
o diagnóstico errado. O `grep` sobre saída com bytes NUL (o `grep` desta
máquina é o `ugrep`, que trata entrada binária diferente do GNU grep) e um
padrão de CRC que casava com o rótulo `CRC Error` e disparava mesmo em
`No CRC error`. Ambos corrigidos.

#### Sinais que valem para a próxima vez

- **Cadeia JTAG vazia que não melhora baixando a frequência** não é
  integridade de sinal — é conexão ausente. Sinal ruim melhora com clock
  menor; fio solto, não.
- **Precisar baixar para 1 MHz é sintoma, não configuração.** 6 MHz é
  modesto; o projeto irmão `msxinart` grava assim na mesma placa. Se só
  funciona devagar, o elo físico está ruim.
- **Mexer no cabo com a mão mudar o LED do adaptador** é diagnóstico
  fechado.

#### O que ficou de ferramenta

`scripts/program.sh` agora, antes de gravar, exige 5 leituras de IDCODE
consecutivas; e depois de gravar, confere `DONE` e `CRC Error` no registro
`STAT`. Começar e falhar no meio apaga a configuração e deixa o FPGA em
branco — falhar antes de começar é melhor.

```bash
CABLE_FREQ=6000000 ./scripts/program.sh   # cabo bom
./scripts/program.sh                       # padrao 1 MHz, conservador
openFPGALoader -c digilent_hs2 --read-register STAT   # diagnostico
```

---

<details>
<summary>Registro histórico: o quadro enquanto a falha estava aberta</summary>

O que estava provado na época:

| Fato | Prova |
|---|---|
| Bitstream íntegro na placa | `Done 0x1`, `No CRC error`, `EOS 0x1` |
| Clock de 100 MHz vivo, MMCM travado | `MMCM lock 0x1`, e `D1` piscando a 1 Hz |
| SoC fora de reset | `D1` é zerado pelo reset; piscando ⟹ reset liberado |
| Porta serial correta | `hsmtool` escolheu o CP2102 por VID:PID, conferido |
| Firmware não chega ao laço de comandos | `D2` apagado |
| Nem chega às paradas controladas | `D5` apagado — as duas paradas do `main()` acendem `D5` antes de travar |

O firmware congela nas primeiras linhas do `main()`, **antes** de acender
LED nenhum.

#### O diagnóstico já foi feito, e refutou a primeira hipótese

A hipótese era: a leitura do registrador de ID do CFS não retorna, a CPU
trava esperando ACK, e como o firmware nunca chamou `neorv32_rte_setup()`
uma eventual exceção salta para vetor indefinido.

Foi construído e gravado um firmware de diagnóstico que acende LEDs como
marcos e **não trava** na verificação:

```c
/* depois de cmd_init(), ANTES de qualquer coisa tocar no CFS */
neorv32_gpio_pin_set(LED_ALIVE, 1);      /* D2 */
neorv32_gpio_pin_set(LED_CMD, 1);        /* D3 */
{
    volatile uint32_t *cfs = (volatile uint32_t *)0xFFEB0000u;
    uint32_t id = *cfs;                  /* o suspeito */
    neorv32_gpio_pin_set(LED_STATE, 1);  /* D4: a leitura RETORNOU */
    if (id != HSM_CFS_ID_MAGIC) neorv32_gpio_pin_set(LED_TAMPER, 1);
}
/* segue para o laço de comandos, sem travar */
```

**Resultado medido: só o `D1` piscando.** `D2` e `D3` apagados.

Esses dois são acesos **antes** de qualquer acesso ao CFS. Apagados
significa que a CPU **não está executando o programa** — e portanto o CFS
não é o culpado. A hipótese está morta.

#### Onde procurar ao retomar

O quadro é: FPGA configurado, clock e MMCM bons, SoC fora de reset, e o
processador não roda o firmware. A Fase 1 rodava, na mesma placa, com o
mesmo fluxo. A diferença é o CFS ocupando o fabric.

**Suspeito principal: margem de hold.** O timing fecha em setup com
`+0,487 ns`, mas o **hold está em `+0,030 ns`** — trinta picossegundos.
Formalmente atendido, na prática nenhuma margem. Violação de hold é a causa
clássica de "funciona em simulação, morre em hardware": corrompe
registradores em silêncio, e simulação funcional não tem como enxergar,
porque não modela picossegundos. Na Fase 1 esse número não era vigiado.

**Experimento decisivo, e é uma bisseção:** regerar o bitstream com
`IO_CFS_EN => false` e o firmware sem a verificação do CFS.

- Se **bootar**, o problema é a presença do CFS no fabric — congestionamento
  e margem, não lógica. Aí a resposta é atacar o hold e/ou reduzir o clock.
- Se **não bootar**, algo mais básico quebrou entre a Fase 1 e agora
  (`phys_opt_design` no fluxo, os cores no build, a lista de arquivos) e a
  bisseção continua por aí.

**Independente do resultado, fazer:** `neorv32_rte_setup()` no boot. Com
tratador de exceção instalado, falha de barramento vira mensagem pela UART
em vez de congelamento mudo. Um HSM que congela em vez de reportar é pior
que um que reporta — e teria encurtado esta sessão inteira.

Hipóteses já eliminadas, para não repetir trabalho:

- **O CFS** — refutado pelo diagnóstico acima.

- **Caixa preta na síntese** — o log diz `Synth 8-3491 ... 'hsm_cfs' bound
  to instance 'u_core'`. Ligou. (Na *simulação* isso chegou a acontecer e
  foi corrigido com `-L work`.)
- **Roteamento de IO** — `DEV_11_EN bound to: 1`, base `0xFFEB0000`.
- **Imagem da IMEM desatualizada** — MD5 confere após rebuild.
- **Porta serial errada** — conferido por VID:PID.
- **Timing** — fecha com `+0,487 ns`, 0 endpoints falhando.

Nenhuma delas era a causa. Era contato oxidado.

</details>

### Bancada: hub USB, e uma atribuição de causa que estava errada

Registrado em 2026-08-06, depois de custar uma sessão inteira.

Com o adaptador JTAG e a USB da placa **no mesmo hub** (e ainda com outro
hub encadeado), a gravação falhou de um jeito que não parece falha de
gravação:

```
CRC Error       CRC error      bitstream corrompido em transito
Done            0x0            configuracao nao completou
```

O `openFPGALoader` **terminou com status 0** e o script disse "Pronto". Mas
a sequência JTAG apaga a memória de configuração antes de carregar, então
a falha no meio deixou o FPGA **em branco** — menos do que havia antes.

O sintoma na bancada engana: todos os LEDs apagados (são ativos em nível
baixo, e pino sem projeto fica em pull-up) e o dispositivo mudo na serial.
Parece firmware travado. Não é — não há firmware.

Por que hub atrapalha aqui: o FT232H em modo MPSSE faz milhares de
transferências pequenas para empurrar 1,25 MB. Hub encadeado acrescenta
latência, e dividir o upstream com o consumo da placa dá queda de corrente.
No log do kernel aparece como `error -71` (`EPROTO`) e re-enumeração.

**Correção posterior, e ela importa mais que o parágrafo acima.** Tirar o
JTAG do hub **não resolveu** — continuou dando cadeia vazia. O que resolveu
foi limpar a oxidação dos contatos do cabo flat. A explicação pelo hub era
hipótese promovida a fato cedo demais.

E ela é tecnicamente fraca: **o USB tem CRC e retransmissão próprios**. Um
hub não entrega bytes errados em silêncio — ele erra a transferência ou
fica lento. O `CRC Error` observado é do **FPGA**, calculado sobre o
bitstream recebido: os bytes saíram corretos do adaptador e chegaram
corrompidos ao chip. A corrupção aconteceu **depois** do USB, no cabo flat
— sinais single-ended a 6 MHz numa fita sem blindagem e com retorno de
terra pobre, que é o único trecho sem proteção do caminho.

O que continua valendo sobre hubs, mais modesto: dividem corrente (importa
se a placa também se alimenta dali), acrescentam latência ao vaivém do
MPSSE (deixa a gravação lenta, não errada), e hub marginal derruba
dispositivos. Porta direta é boa prática — não é lei, e **não é o primeiro
lugar para olhar** quando um bitstream chega corrompido.

`scripts/program.sh` agora lê o registro `STAT` depois de gravar e recusa
terminar com "Pronto" se o `DONE` não subir ou se houver `CRC Error`.
Diagnóstico útil quando isso acontecer:

```bash
openFPGALoader -c digilent_hs2 --read-register STAT
```

Sintoma correlato, e vale saber distinguir: se `--detect` devolve **cadeia
vazia** e baixar a frequência (`--freq 500000`) não muda nada, não é
integridade de sinal — é o cabo flat de 6 pinos ou o driver `ftdi_sio`
preso na interface. Integridade de sinal melhora com clock menor;
ausência de conexão, não.

E lembrar que existem **duas** `/dev/ttyUSB*` com o gravador ligado — o
`hsmtool` escolhe por VID:PID, mas `--port` na mão pode acertar o cabo
errado.

---

## CTR_DRBG e POST — implementados

### CTR_DRBG AES-256 com derivation function

`fw/src/drbg.c`, SP 800-90A §10.2. Todas as cifragens passam pelo CFS —
**não há AES em software neste firmware**, e isso é deliberado: uma segunda
implementação seria uma segunda chance de errar, e ainda por cima uma que
roda com a chave na RAM da CPU.

Consequência prática: o CFS guarda **uma** chave expandida por vez. O `df`
usa uma chave fixa e o gerador usa a chave do estado, então alternar entre
as duas exige recarregar e reexpandir. Custa ciclos e não importa —
correção antes de desempenho, que é o objetivo declarado da fase.

**Por que `use df` e não `no df`:** a semente crua não entra direto. O
`Block_Cipher_df` (§10.3.2) a comprime para exatamente seedlen = 384 bits
espalhando a entropia por todo o bloco. Sem ele, uma fonte que entregue
256 bits com a entropia concentrada nos primeiros bytes semearia um estado
parcialmente previsível. São **algoritmos diferentes** e um não passa nos
vetores do outro — daí o CAVP trazer as duas famílias.

**O update depois de cada geração** é o que dá *backtracking resistance*:
quem capturar o estado agora não reconstrói a saída já entregue. Pulá-lo
quando não há dado adicional é um erro comum, e a norma manda rodar sempre.

**Reseed:** intervalo de 1024 gerações, muito abaixo do limite teórico de
2^48. O custo aqui é baixo (a fonte está no mesmo die) e o valor didático
está em ter a política implementada e visível. Não há caminho que entregue
bytes sem resemear quando o intervalo estoura — `drbg_generate` devolve −2 e
**não gera nada**. Devolver bytes junto com "eu deveria ter resemeado" seria
inútil: quem chamou já usou.

### POST

`fw/src/kat.c`, roda antes de aceitar qualquer comando. Cobre AES-256 ECB
(cifra e decifra), SHA-256, HMAC-SHA-256 e CTR_DRBG contra vetores oficiais,
mais os testes de partida da fonte de entropia.

Os vetores vêm de `fw/include/kat_vectors.h`, **gerado** por
`scripts/mkkat.py` a partir de `vectors/`. Nenhum número foi digitado à
mão: é a única coisa que sustenta a regra inviolável nº 5.

Poucos vetores, de propósito. A cobertura exaustiva — 1620 de AES, 65 de
SHA, 480 de DRBG — roda em **simulação**, onde custa segundos e não ocupa
IMEM. O POST prova integridade do **caminho** neste boot, não corretude do
algoritmo, que já foi provada antes de o bitstream existir. Se um KAT passa
no testbench e falha no POST, o problema está no barramento ou no silício.

Escolhas que valem registro:

- **Não para no primeiro erro.** Roda tudo e reporta a máscara. Parar cedo
  economiza microssegundos e esconde diagnóstico numa situação em que o
  dispositivo não vai operar de qualquer forma.
- **Falha → `TAMPERED`, e o dispositivo continua atendendo.** Não trava. O
  único comando que responde em `TAMPERED` é `SELFTEST` — sem ele o
  operador teria apenas um LED vermelho e nenhuma informação.
- **O fluxo do teste do CAVP não é óbvio a partir do `.rsp`:** instancia,
  gera uma vez **descartando**, gera de novo e compara. Comparar a primeira
  saída reprova uma implementação correta.
- **Wipe no fim.** Os KAT deixam a chave expandida do último vetor no
  `aes_key_mem`. Limpar antes de operar é higiene de fronteira.

**Custo medido: 5,94 ms** de boot (tb_soc_silent reporta a cada rodada, para
o número não crescer sem ninguém ver).

### Comandos `0x10`–`0x15`

⚠ **`AES_ENC`, `AES_DEC` e `HMAC` recebem a chave no payload** e por isso
são permitidos **apenas em `UNINITIALIZED`**. Não é convenção: é a máscara
de estados na tabela de comandos. Um comando que aceita chave em claro não
pode coexistir com chave de verdade no mesmo dispositivo. Na fase 3 eles são
**substituídos** — não estendidos — por versões que falam por handle de slot.

`RANDOM` devolve saída do DRBG. A amostra bruta da fonte **nunca** sai, em
nenhum comando.

`SELFTEST` responde até em `TAMPERED`, e é a única exceção ao "um
dispositivo comprometido responde o mínimo possível".

### Simulação do TRNG

`SIM_MODE` do `hsm_entropy` vem de `is_simulation_c`: `false` em síntese,
`true` em simulação. Não há escolha razoável — em simulação um anel de
inversores com latches **não oscila**, a fonte não produziria nada e o teste
de partida do POST reprovaria. Um POST que não roda em simulação não pode
ser testado em regressão nenhuma.

O preço, e ele precisa estar escrito: **em simulação o TRNG é
pseudoaleatório**. Nenhum testbench aqui mede qualidade de entropia, e nem
poderia. Quem exercita os health tests é `tb_trng_health`, direto sobre
`hsm_health`, com sequências construídas — fonte travada e fonte enviesada,
que é onde esses casos podem ser *reproduzidos*.


---

## Validação em hardware — 2026-08-08

Bitstream na flash, POST rodando a cada boot:

```
POST no dispositivo
  AES-256                ok
  SHA-256                ok
  HMAC-SHA-256           ok      <- inclui chave maior que o bloco (RFC 4231 caso 6)
  CTR_DRBG               ok      <- vetores do CAVP, no silicio
  TRNG / health tests    ok      <- aneis fisicos, SP 800-90B

AES-256 ECB (GFSbox, chave zero)   5c9d844ed46f9885085e5d6a4f94c7d7   confere
SHA-256 de mensagem vazia          e3b0c442...7852b855                confere
HMAC-SHA-256 RFC 4231 caso 1       b0344c61...2e32cff7                confere

RANDOM 1 MB em 2 min:
  entropia (bits/byte)   7.999806    [7.99 .. 8.01]
  qui-quadrado (gl=255)    281.93    [180 .. 340]
  media aritmetica        127.3839   [127 .. 128]
  Monte Carlo pi          3.143818   [3.10 .. 3.18]
  correlacao serial       0.000121   [-0.01 .. 0.01]
```

Recursos: 7392 LUT (35,5%), 7475 FF (18,0%), 5 BRAM, 0 DSP.
Timing: **WNS +0,356 ns**, WHS +0,025, 0 erros, 0 critical warnings.

Os 48 latches `LDCE` conferem com 3+5+7+9+11+13 inversores dos seis anéis —
nenhum oscilador foi otimizado para fora, que era o risco real.

### Sobre `scripts/entstat.py`

Reimplementa as cinco medidas do `ent` para o critério não depender de um
pacote instalado. **Não valida o gerador**, e o cabeçalho do arquivo diz
isso: um contador de 32 bits cifrado com AES passa em todas elas, e um DRBG
semeado com quatro bits de entropia também. Nenhuma estatística sobre a
*saída* detecta entropia insuficiente na *semente* — é exatamente por isso
que a SP 800-90B estima entropia sobre a amostra **bruta**.

As faixas foram verificadas contra fontes sabidamente ruins: um contador
cifrado e uma fonte com 60% de zeros reprovam em 4 das 5 medidas.

### `dieharder -a`: inviável pela UART

*Medido em 2026-11-27, com o `dieharder` 3.31.1.* O critério da fase pedia
`dieharder -a` sobre o mesmo 1 MB do `ent`. Não serve, e a medida mostra por
quê.

O `dieharder -a` roda os testes com o tamanho de amostra padrão de cada um.
Somados, eles consomem cerca de 250 GB. Sobre um arquivo menor, ele relê o
arquivo do começo, e a repetição tem estrutura que os testes acham, qualquer
que seja a fonte. Para separar o efeito do arquivo do efeito do gerador, a
mesma bateria rodou sobre um controle de 1 MB do `/dev/urandom`:

| `dieharder -a`, arquivo de 1 MB | Placa (`RANDOM`) | `/dev/urandom` |
|---|---|---|
| Releituras do arquivo | 235 030 | 235 034 |
| PASSED / WEAK / FAILED | 30 / 13 / 71 | 18 / 20 / 76 |

O controle reprova tanto quanto a placa. As falhas vêm do tamanho da amostra,
não do gerador. O `RANDOM` sai pela UART a 8,4 KB/s, e 250 GB levariam quase
um ano. Por isso o `dieharder -a` saiu do critério.

O que vale para o `ent` vale aqui: nenhuma bateria sobre a saída do CTR_DRBG
valida a fonte. Quem valida a fonte são os health tests e o retrato de amostras
brutas, da SP 800-90B.

### H medido: a estimativa da SP 800-90B na placa (2026-12-05)

*Motivo:* um `SELFTEST` reprovou o TRNG (máscara `0x010`) depois de a placa
ficar muito tempo ligada, e o seguinte passou. O RCT e o APT do hardware são
retidos desde que a fonte liga, e a fonte dá uma amostra por ciclo de 100 MHz.

**A coleta.** Firmware de teste `make -C fw HSM_TESTE_TRNG=1000 image`
(`fw/src/trng_coleta.c`, nunca na produção: a amostra bruta sai pela UART),
`tb_trng_coleta` (cada linha igual, bit a bit, ao retrato do hardware) e
`scripts/trng_coleta.py`. Na placa, 50 s:

```
seq.bin  1 024 000 amostras, 1000 retratos de 1024   SHA-256 c2ba2438...0682498
rst.bin  1000 reinícios x 1000 amostras               SHA-256 142657ef...a085816
```

A norma pede 1 000 000 de amostras SEGUIDAS; aqui são 1000 retratos de 1024
seguidas, emendados (o RTL não guarda mais que 1024). O reinício é desligar e
religar a fonte, não desligar a placa.

**A estimativa.** `ea_non_iid` e `ea_restart` do NIST
(`usnistgov/SP800-90B_EntropyAssessment`, commit `87c104d`), 1 bit por
amostra:

| Estimador | Placa | `/dev/urandom` (controle, 1 Mbit) |
|---|---|---|
| Colisão | 0,807 | 0,913 |
| Markov | 0,976 | 0,997 |
| Compressão | **0,739** | **0,865** |
| t-tupla | 0,916 | 0,942 |
| LRS | 0,920 | 0,996 |
| Previsores (4) | 0,959 a 0,993 | 0,994 a 0,996 |
| **H (o mínimo)** | **0,739** | **0,865** |

**H = 0,739 bit por amostra**, acima da hipótese de projeto (0,5). O controle
mostra o teto do método com 1 Mbit: nem o `/dev/urandom` passa de 0,865.

**O teste de reinício reprovou** (`X_max` 840, corte 666). Logo depois de a
fonte ligar, as amostras se repetem de um reinício para o outro: os anéis
partem da mesma fase. O efeito some em cerca de 2 µs:

| Posição depois de ligar | Maior coluna (de 1000) | Colunas acima de 666 |
|---|---|---|
| 0 a 49 | 840 | 14 |
| 50 a 99 | 751 | 9 |
| 100 a 199 | 688 | 2 |
| 200 a 399 | 650 | 0 |
| 700 a 999 | 559 | 0 |

**A taxa de alarme falso do RCT.** A fonte repete a amostra anterior em
50,84% das vezes (correlação de uma amostra para a seguinte). A maior
corrida na coleta é de 20. Extrapolando a corrida geométrica:

| Corte do RCT | Um disparo falso a cada |
|---|---|
| 41 (até 2026-12-05) | cerca de 3 h ligada |
| 61 | cerca de 270 anos |
| 81 | mais de 10⁸ anos |

O modelo geométrico superestima as corridas medidas de 10 e de 15 amostras,
então a taxa real do corte 41 é um pouco menor. A ordem de grandeza é de
horas, e explica a reprovação depois de muito tempo ligada. A causa é o
α = 2⁻²⁰ **por amostra**: a 10⁸ amostras por segundo, ele é pequeno demais
para um teste que acumula o dia inteiro.

### Cortes novos: α = 2⁻⁴⁰ e o H medido (2026-12-06)

*Decisão do usuário (opção B), 2026-12-06.* Os cortes passaram de 41/793
para **56/723**. A teoria (o que são `H` e `α`, e a conta) está no manual,
seção 10; os casos de teste, na seção 44.

| | Antes | Agora |
|---|---|---|
| `H` | 0,5 (hipótese) | 0,739 (`ea_non_iid`, seção anterior) |
| `α` por amostra | `2⁻²⁰` | `2⁻⁴⁰` |
| RCT | 41 | 56 |
| APT (W = 1024) | 793 | 723 |
| RCT falso, fonte medida | ~3,2 h | ~9,3 anos |
| APT falso, fonte medida | ~10⁵⁹ anos | ~10²⁷ anos |

**Procedência.** SP 800-90B, seção 4.4, item 3: o `α` é "recomendado entre
2⁻²⁰ e 2⁻⁴⁰", valores menores são aceitos, e o valor ótimo "pode depender
da taxa" da fonte. Fórmula do RCT na 4.4.1; do APT na 4.4.2, nota 10
(`1 + CRITBINOM(W, 2^−H, 1 − α)`). `scripts/health-cutoffs.py` confere a sua
cauda binomial contra a Tabela 2 da norma (5 valores) antes de imprimir.

**Ressalva.** Pela 3.1.4.2, com o teste de reinício reprovado "nenhuma
estimativa de entropia é concedida". O 0,739 vale para a fonte depois do
transitório de ~2 µs. O autoteste de partida examina as 1024 primeiras
amostras, com o transitório; o DRBG colhe a semente depois, porque o
registrador de byte do CFS guarda sempre o byte mais recente
(`rtl/crypto/hsm_cfs.v`, `trng_byte`).

**Por que `α = 2⁻⁴⁰` e não um corte maior.** A norma não recomenda abaixo de
`2⁻⁴⁰`. O corte maior só atrasa a detecção da fonte travada (0,56 µs com 56;
0,81 µs com 81). Com 56 o alarme falso, com a fonte medida, é raro o
bastante para um equipamento ligado o tempo todo.

**O que mudou.** `rtl/crypto/hsm_health.v` (defaults), `fw/include/hsm_cfs.h`
(o teste de partida em C), `sim/tb/tb_trng_health.v`, o script, e o
firmware `0.9.4`.

**Validação (2026-12-07).**

- Suíte completa sem `FAIL`, 4 simulações por vez, em 23 h 03 (1383 min).
  Os mais lentos: `tb_ecdsa` 9 h 59, `tb_kek3` 9 h 07, `tb_arqc` 5 h 08,
  `tb_dukpt` 5 h 04. Os de firmware de teste, um por vez: `tb_rsa_mr` 2 h 31,
  `tb_eth_tcp` 1 h 29, `tb_trng_coleta` 25 min. `tb_trng_health` reprova o
  RCT exatamente na amostra 56.
- Bitstream: timing +0,444 ns, 0 critical warnings, 8760 LUTs, 8881 FF,
  BRAM 44,5 (`doc/timing_trng_cortes.txt`,
  `doc/utilization_trng_cortes.txt`).
- Placa: `hsmtool build` CONFERE (firmware `0.9.4`, SHA-256 `82be6330…`),
  `post` com `TRNG / health tests` ok, `regressao.py` PASS com 23 passos em
  540 s.

### NIST SP 800-22 (STS) no lugar do `dieharder -a`

*Medido em 2026-11-27.* A bateria da SP 800-22 cabe no que a UART entrega: 100
sequências de 1 Mbit são 12,5 MB, cerca de 25 min de coleta. O código é o
oficial do NIST, `sts-2_1_2.zip` (csrc.nist.gov, SHA-256
`0238d2f1d26e120e3cc748ed2d4c674cdc636de37fc4027c76cc2a394fff9157`), sem
alteração: os 15 testes, parâmetros padrão, 188 resultados por rodada.

O critério da norma (seção 4.2): cada teste aprovado em pelo menos 96 de 100
sequências (64 de 68 nas excursões aleatórias, com o mínimo proporcional ao
número de sequências que entram nelas), e p-valor de uniformidade acima de
0,0001.

| Amostra | Aprovados | Abaixo do mínimo |
|---|---|---|
| `/dev/urandom`, controle | 188 de 188 | nenhum |
| Placa, amostra 1 | 187 de 188 | `NonOverlappingTemplate` modelo 65 (`010110011`): 95/100 |
| Placa, amostra 2 | 188 de 188 | nenhum; o modelo 65 deu 97/100 |

O resultado da amostra 1 está dentro do acaso: com α = 0,01, um teste fica em
95/100 ou menos cerca de 0,4% das vezes, e uma rodada tem 188 testes, de modo
que se espera perto de 0,7 resultado assim por rodada com um gerador perfeito.
O procedimento foi o da norma: amostra nova, e não descartar o resultado. O
mesmo modelo passou na amostra 2.

O limite do `entstat.py` vale aqui também: a saída é a de um CTR_DRBG, e
passaria nestes testes com uma semente fraca.

### O que `tb_post_tamper` prova, e o que não prova

A injeção ideal seria travar a amostra bruta. **O xsim não permite**: não
suporta `force` atravessando a fronteira VHDL/Verilog, nem sobre o sinal
VHDL nem sobre a porta Verilog ligada a ele.

Então força-se o **veredito** do RCT, que é registrador puramente Verilog.
O teste prova `RCT reprovado → status → firmware → TAMPERED → comando
recusado`. O elo que ele *não* prova — fonte travada produz RCT reprovado —
está em `tb_trng_health` (na amostra exata) e em `tb_cfs` (através do
barramento). Os três juntos cobrem a corrente; nenhum sozinho cobre.

Registrar essa costura importa: um teste que se descreve como "fonte
travada" quando na verdade força o resultado mente sobre a própria
cobertura.

---

## `tb_hmac_kat` — o último placeholder, e provavelmente um que não deve existir

*Registrado em 2026-08-30, durante uma revisão de documentação.*

É o único testbench da suíte ainda por implementar. Ao olhar **o que ele
testaria**, a resposta incomoda: nada que já não esteja testado, e nada que
seja RTL.

Não há HMAC em hardware. `hsm_hmac_sha256()` é firmware puro
(`fw/src/sha.c`) encadeando o core de SHA-256 com os dois passos de
`ipad`/`opad` do RFC 2104. A cobertura existente:

| Onde | O quê |
|---|---|
| `tb_sha256_kat` | o core de compressão, 65 mensagens do CAVP |
| POST | `hsm_hmac_sha256()` contra o RFC 4231, **no silício**, a cada boot — inclusive o caso 6, com chave maior que o bloco |

Um `tb_hmac_kat` em Verilog só poderia fazer uma terceira coisa: rodar o
mesmo firmware pela UART e conferir o mesmo resultado. Seria uma cópia mais
lenta do POST.

**Duas saídas honestas**, e nenhuma delas é deixar como está:

1. **Apagar o arquivo** e registrar aqui por quê. O nome na lista de
   testbenches sugere uma lacuna que não existe, e uma lacuna imaginária
   custa atenção toda vez que alguém lê a suíte.
2. **Transformá-lo em outra coisa** — por exemplo, exercitar o comando
   `0x13 HMAC` pela UART com o caso de chave longa, que é o ramo mais
   esquecido de qualquer HMAC caseiro. Isso testaria o *comando*, não o
   algoritmo, e aí teria conteúdo próprio.

Fica em aberto de propósito: apagar um teste é a espécie de decisão que não
se toma sozinho, e a regra nº 5 do projeto existe justamente para tornar
isso desconfortável.

## CMAC-AES-256 — primeira peça da fase 3, já no POST

`fw/src/cmac.c`, NIST SP 800-38B. Entrou aqui porque é a base da fase 3 e
porque, existindo, tem de estar no POST como todo o resto.

**Ele faz duas coisas, e é a mesma função nas duas:** deriva KBEK e KBAK a
partir da LMK *por propósito*, e autentica o key block (CMAC sobre header
**mais** corpo). É por isso que um byte trocado no header em ASCII invalida
o bloco inteiro — sem isso, um atacante edita `exportabilidade: não` para
`sim` num blob que nem consegue decifrar.

**Por que não CBC-MAC puro:** CBC-MAC com IV zero só é seguro para
mensagens de tamanho **fixo**. Com tamanho variável, dado `MAC(m)` dá para
construir uma mensagem de duas partes cujo MAC é previsível, sem a chave.
Os dois subkeys (K1 e K2) existem para fechar isso. Um "MAC" caseiro que é
só CBC-MAC parece funcionar em todo teste que se escreve sem má-fé.

O `0x87` do `dobra()` não é mágico: é o polinômio irredutível
x¹²⁸+x⁷+x²+x+1 que define GF(2^128). Multiplicar por x é deslocar; se
transbordar o grau 128, subtrai-se o polinômio — e em GF(2) subtrair é XOR.

### Três vetores, porque o algoritmo tem três caminhos

```
Mlen = 0          vazia      -> usa K2   (o caso que mais falha)
Mlen % 16 == 0    alinhada   -> usa K1
Mlen % 16 != 0    padding    -> usa K2
```

Um vetor só não distingue K1 de K2: uma implementação que use sempre o
mesmo subkey passa em metade dos casos.

⚠ **Os vetores do CAVS 11.0 só trazem tags TRUNCADAS** — `Tlen` 5 e 10,
nenhuma de 16 bytes, nem no arquivo de geração nem no de verificação.
Truncar é o comportamento normatizado (SP 800-38B §6.2: os bytes mais à
esquerda), então o KAT compara os primeiros `Tlen` bytes e é legítimo. Mas
fica registrado: **ele não verifica os últimos 6 bytes da tag.** Um erro
que afete só o fim do último bloco passaria, e não há vetor público de tag
cheia para fechar isso.

Verificado em hardware em 2026-08-09: `CMAC-AES-256 ok` no POST.
Timing **WNS +0,359 ns**, WHS +0,026, utilização inalterada (7392 LUT) —
CMAC é firmware, não custa fabric.
