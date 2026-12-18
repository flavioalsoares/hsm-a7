# CLAUDE.md

Instruções para agentes de codificação trabalhando neste repositório.
Leia `PLANO.md` para o contexto completo. Este arquivo é o resumo operacional.

## O que é este projeto

HSM educacional em FPGA Artix-7 XC7A35T (QMTECH, FTG256). SoC NEORV32 + cores
cripto no fabric, hierarquia de chaves, cerimônia de LMK, key blocks TR-31, API
de host. Objetivo é **aprender arquitetura de HSM**, não proteger nada.

Nenhuma chave de produção entra aqui. Nunca.

## Rumo — aderência antes de variação

*Decidido em 2026-08-31. Ver `PLANO.md`, "Alvo declarado".*

O objetivo é **aprender a usar um HSM comercial**. Diante de uma escolha de
comando ou de experiência de uso, a pergunta não é "o que seria melhor" — é
**"o que um HSM comercial faz"**. Divergências viram ideia registrada, não
implementação.

Um projeto didático que "melhora" o modelo enquanto o ensina produz alguém
que aprendeu o projeto, não o assunto.

⚠ **Não propor design novo sem ser pedido.** E não confundir pergunta com
decisão: se o usuário questiona algo, ele está questionando — perguntar
antes de mexer.

## Regras invioláveis

Estas não são preferências. Se uma tarefa pedir qualquer coisa desta lista,
**pare e avise em vez de executar.**

1. **Nada de eFUSE.** Não gerar, sugerir ou executar `program_efuse`,
   `CFG_AES_ONLY`, `W_DIS`/`R_DIS`, ou qualquer flag `-efuse`. É OTP: brick
   permanente. Chave de bitstream só em BBRAM.
2. **Chaves só em BRAM — e na região segura da flash.** LMK e chaves em
   claro nunca vão para DDR3 nem para um registrador exposto no toplevel.
   *Mudada em 2026-10-15 por decisão explícita do usuário:* a região da SPI
   flash a partir de `0x400000` é tratada como **memória segura** do
   dispositivo — faz o papel da memória com bateria de um HSM comercial — e
   a LMK persiste nela em claro. As chaves de trabalho vão para lá
   **embrulhadas sob a LMK** (key block X9.143). Abaixo de `0x400000` está o
   bitstream, e o firmware recusa escrever ali. As limitações (a flash é um
   chip comum na placa, legível por quem tiver um gravador) estão em
   `doc/fase4-notas.md` e são aceitas, não mitigadas — o projeto é
   didático.
3. **Nada atravessa a fronteira criptográfica em claro.** Saem apenas: key
   blocks wrapped, KCVs, criptogramas, handles, log. Ver `PLANO.md` §1.
4. **Simulação antes de hardware.** Nenhum módulo vai para a placa sem
   testbench passando. Depurar cripto por UART é a forma mais lenta de
   descobrir um erro de padding.
5. **Não enfraquecer testes para fazer algo passar.** Se um KAT falha, o bug
   está no código, não no vetor. Não ajustar vetor, não relaxar assert, não
   marcar teste como skip. Reportar e parar.

## Fluxo de trabalho

```bash
# simulacao -- xsim, obrigatorio para qualquer coisa que toque no MMCM ou em
# outra primitiva Xilinx (precisa das unisims). Aplica os patches de
# patches/ sozinho, em build/patched/, e RECOMPILA o firmware se o C estiver
# mais novo que fw/neorv32_imem_image.vhd (ate 2026-08-29 nao recompilava, e
# editar C + simular validava o binario anterior -- ver doc/fase3-notas.md).
./scripts/sim.sh tb_clk_rst     # um testbench
./scripts/sim.sh                # todos, 3 por vez (SIM_JOBS=n muda)
./scripts/sim.sh tb_a tb_b      # estes, em paralelo
# cada testbench roda em build/sim/<tb>/; duracoes em build/sim/tempos.csv

# iverilog serviria para cores puros, sem primitivas Xilinx -- mas NAO esta
# instalado nesta maquina. Use o sim.sh para tudo.

# vetores embutidos no firmware (POST). Regenerar apos mexer em vectors/:
python3 scripts/mkkat.py            # -> fw/include/kat_vectors.h
python3 scripts/health-cutoffs.py   # cutoffs da SP 800-90B, com a derivacao

# sanidade estatistica sobre saida do RANDOM (NAO valida o gerador):
python3 host/hsmtool.py random -n 1048576 -o /tmp/r.bin
python3 scripts/entstat.py /tmp/r.bin

# sintese + bitstream (Vivado 2026.1 em /opt/AMD)
source /opt/AMD/2026.1/Vivado/settings64.sh
vivado -mode batch -source scripts/build.tcl

# host -- os dois primeiros rodam sem placa
python3 host/hsmtool.py selftest    # codec do protocolo
python3 host/test_hsmtool.py        # transporte (pty + modelo do dispositivo)
python3 host/test_tr31.py           # key block X9.143 (precisa de `cryptography`)
python3 host/hsmtool.py ping
python3 host/hsmtool.py post        # reroda o POST no dispositivo
python3 host/regressao.py --lmk <hex>   # regressao na PLACA, cerca de 5 min
```

### Quanto simular antes de gravar a placa

*Decidido pelo usuário em 2026-11-14.* A suíte completa leva cerca de 12 horas, e a
placa roda os mesmos comandos em minutos. A regra nº 4 continua valendo: código novo
passa pela simulação antes da placa. O que muda é quanto da suíte roda a cada vez.

| Mudança | Antes de gravar a placa | Regressão |
|---|---|---|
| RTL novo ou alterado | suíte completa (`./scripts/sim.sh`) | `host/regressao.py` |
| Só firmware | o testbench novo, e os que cobrem o código alterado | `host/regressao.py` |
| Fim de fase | suíte completa, **só se o RTL ou o firmware mudou** desde a última suíte completa | `host/regressao.py` |
| Nada de RTL nem de firmware (só PC, documentação) | **nenhuma simulação**, nem no fim de fase | `host/regressao.py` |

*Decidido pelo usuário em 2026-12-03:* sem mudança de hardware nem de firmware,
a suíte não roda, nem no fim de fase — repetiria o teste sobre os mesmos bits.
Conferir pelo `git diff` de `rtl/`, `fw/` e `sim/` desde a última suíte completa,
e pelo SHA-256 do `hsmtool build`.

⚠ **`host/regressao.py` não substitui a simulação.** Ele não provoca falhas (fonte
travada, tensão, perda de lock, flash corrompida, POST reprovado), não vê sinais
internos e não aperta os botões: exige a placa já em `OPERATIONAL`. Comando novo
entra nele junto com o testbench.

Após qualquer mudança de RTL, arquivar utilização e timing em `doc/`. Regressão
de recursos é sinal de alerta num projeto com orçamento apertado de fabric.

## Convenções

- **RTL:** Verilog-2001 no código próprio; cores externos ficam como estão, sem
  reformatação. Sinais `_i`/`_o`/`_n`. Reset síncrono, ativo baixo.
- **Firmware:** C99, sem alocação dinâmica. `uint8_t` para material de chave,
  nunca `char`. Toda função que toca chave leva comentário dizendo em qual lado
  da fronteira ela opera.
- **Wipe:** limpar buffers sensíveis com uma função de zeroização que o
  compilador não possa otimizar (`volatile` ou barreira de memória). Um `memset`
  simples no fim do escopo pode ser eliminado.
- **Comandos novos:** todo opcode novo precisa de entrada na tabela de comandos,
  verificação de estado, e um teste. Nesta ordem.

## Checklist para qualquer comando novo

Antes de implementar, responder no PR/commit:

- [ ] Em quais estados ele é permitido? (`UNINITIALIZED`/`AUTHORIZED`/`OPERATIONAL`)
- [ ] Exige dual control?
- [ ] O que ele pode fazer vazar se for chamado em loop com entradas escolhidas?
- [ ] Respeita `exportability` do slot?
- [ ] Entra no log de auditoria **antes** da execução?

## Estado atual (atualizado 2026-08-26)

**Fase 2 em andamento. O CFS está pronto.** AES-256, SHA-256 e o `DNA_PORT`
são coprocessadores dentro da fronteira criptográfica, verificados contra os
vetores oficiais do NIST — nos cores **e** através do mapa de registradores:

```
tb_aes_kat     405 x 4 (ECB/CBC, cifra/decifra) = 1620 vetores   PASS
tb_sha256_kat  65 mensagens, 74 blocos                            PASS
tb_cfs         ID, DNA, 810 AES-ECB, 65 SHA, escrita-so, WIPE     PASS
tb_uart_frame  agora inclui GET_DNA ponta a ponta                 PASS
```

`GET_DNA`, última sobra da Fase 1, está fechado.

**O TRNG e os health tests estão em RTL e verificados** (2026-08-08):

```
tb_trng_health  fonte travada, borda exata do RCT (56 e nao 55),
                vies que so o APT pega, fonte equilibrada       PASS
tb_cfs          retrato de 1024 amostras brutas pelo barramento,
                fonte travada -> RCT_FAIL visivel pela CPU      PASS
tb_diag         instrumento de bancada, 8N1 + eco + Block RAM   PASS
```

⚠ **O plano dizia "RCT e APT em firmware". Não dá, e a divisão mudou.** A
SP 800-90B exige que os testes *contínuos* vejam **toda** amostra, e a fonte
produz uma por ciclo de 100 MHz — a CPU veria uma em mil. Então: **hardware**
faz os testes contínuos e congela 1024 amostras brutas consecutivas;
**firmware** faz os testes de partida sobre esse retrato e é dono da política
(falha → `TAMPERED`). Os dois testes ficam implementados duas vezes, de forma
independente, e discordância entre eles denuncia erro de interpretação da
norma. Ver `doc/fase2-notas.md`.

⚠ **Cutoffs vêm de `scripts/health-cutoffs.py`, não de tabela lembrada.**
Desde 2026-12-06 (decisão do usuário): **RCT 56, APT 723**, com o `H`
medido (0,739) e `α = 2⁻⁴⁰` por amostra. Até lá eram 41/793 (`H = 0,5`
hipótese, `α = 2⁻²⁰`). O script confere o APT contra a Tabela 2 da norma. ✅ Validado em
2026-12-07: suíte completa sem `FAIL` em 23 h 03; firmware `0.9.4` na placa,
`hsmtool build` CONFERE, `regressao.py` PASS (23 passos, 540 s).
O valor mora em três lugares que têm de casar: `rtl/crypto/hsm_health.v`,
`fw/include/hsm_cfs.h` e `sim/tb/tb_trng_health.v`. Teoria: manual, seção 10.

⚠ **H medido na placa em 2026-12-05: 0,739** (`ea_non_iid` do NIST, 1 024 000
amostras, `make -C fw HSM_TESTE_TRNG=1000 image` + `scripts/trng_coleta.py`).
O teste de reinício reprovou: as primeiras ~200 amostras depois de ligar a
fonte se repetem entre reinícios (pela norma, isso impede conceder um H). Com
o corte antigo, 41, o RCT retido disparava por acaso cerca de uma vez a cada
3 h ligada; com 56, cerca de uma vez a cada 9 anos. Ver `doc/fase2-notas.md`,
"H medido" e "Cortes novos".

**CTR_DRBG e POST estão implementados** (2026-08-08). O POST roda antes de
aceitar qualquer comando e cobre AES-256, SHA-256, HMAC-SHA-256 e CTR_DRBG
contra vetores oficiais, mais os testes de partida da fonte. Falha leva a
`TAMPERED`, e o dispositivo continua atendendo **só** ao `SELFTEST`. Custo
medido: **10,19 ms** de boot. A série, toda medida na simulação (o
`tb_tr31_block` reporta a cada rodada): 5,94 ms ao fim da fase 2 → 8,31 com
o key block no POST → 9,09 com a prova de zeroização → 9,25 → 10,19 na fase 6 → 28,27 com o RSA na fase 7. **Cada
propriedade que o dispositivo garante sobre si mesmo cobra milissegundos de
todo boot, para sempre.**

⚠ **Vetores do POST vêm de `scripts/mkkat.py`**, que gera
`fw/include/kat_vectors.h` a partir de `vectors/`. **Nunca editar esse
header à mão** — ele é a única coisa que sustenta a regra nº 5.

⚠ **`AES_ENC` (`0x10`), `AES_DEC` (`0x11`) e `HMAC` (`0x13`) FORAM
REMOVIDOS.** Recebiam a chave no payload — material de chave atravessando a
fronteira na direção de **entrada**, o que é errado em `UNINITIALIZED`
tanto quanto em `OPERATIONAL`. Defeito que não é de estado não se conserta
com máscara de estado.

**Hoje nenhum comando deste dispositivo aceita chave em claro.** Cada
remoção só aconteceu depois de o substituto existir:

```
0x10 / 0x11  ->  0x27 ENCRYPT / 0x28 DECRYPT
0x13         ->  0x29 MAC_GENERATE / 0x2A MAC_VERIFY
```

Os opcodes ficam **reservados**: não reaproveitar, para que um host antigo
receba `UNKNOWN_CMD` em vez de acertar outro comando por acidente.

**Fase 3 em andamento.** Prontos:

- `CMAC-AES-256` (`fw/src/cmac.c`, SP 800-38B) — deriva KBEK/KBAK da LMK e
  autentica o key block X9.143. Vetores do CAVP em `vectors/cmac/`.
- **Key store em BRAM** (`fw/src/keystore.c`) — 16 slots com os campos do
  header X9.143, mais a LMK em região separada.
- **Cerimônia de LMK** (`fw/src/dualctl.c`, comandos `0x20`/`0x21`/`0x26`) —
  três componentes por XOR, KCV a cada passo, dual control pelos dois botões
  e a escada `UNINITIALIZED → AUTHORIZED → OPERATIONAL`.
- **Display de 7 segmentos** (`rtl/top/seg_display.v`) — soletra
  `Uni`/`Aut`/`OPE`/`tPr`, e o ponto decimal acende enquanto o dual control
  está satisfeito. ✅ **Validado em hardware 2026-08-26**: mostra `Uni` na
  ordem certa e o ponto responde aos botões.
- **Key block ANSI X9.143 / TR-31 versão D** (`fw/src/tr31.c` +
  `host/tr31.py`) — o formato escrito **duas vezes**, em C e em Python, para
  as duas implementações discordarem quando alguém ler a norma errado.
  KBEK/KBAK por CMAC, corpo em AES-CBC com o MAC como IV, cabeçalho ASCII
  contado no MAC. No POST a cada boot. ✅ **Validado em hardware 2026-08-29**:
  `post` responde com os oito testes verdes, `key block X9.143` entre eles.

```
tb_tr31_block   o C rodando no NEORV32 real, mascara do POST cobrada
                pela UART                                          PASS
host/test_tr31  vetor externo, ida e volta, bit trocado nas 112
                posicoes do bloco, 12 blocos malformados           PASS
tb_zeroize      apaga, e prova pelo KCV que apagou; ZEROIZE em
                TAMPERED; o autoteste destrutivo                   PASS
tb_keystore     gerar -> exportar -> reimportar = mesmo KCV;
                'N' recusa sair; bit trocado no cabecalho e no
                corpo recusado; duas exportacoes diferem           PASS
```

⚠ **`tb_keystore` e o terceiro testbench mais LENTO da suite** (1 h 22 min
medidos em 2026-11-04, 460 ms simulados; `tb_tamper` e `tb_ascii` vem antes): ele manda
key blocks de 144 caracteres a 115200 baud, e cada frame custa ~13 ms de
tempo simulado. Nao da para acelerar encolhendo o clock nominal como se faz
com o debounce -- o baud rate sai da frequencia real do dominio.

⚠ **A API do key store é assimétrica de propósito, e não é para
"simplificar".** `keystore_usa_aes()` carrega a chave no coprocessador e
**não a devolve**; `keystore_exporta()` é a **única** função que devolve
bytes, checa `exportabilidade` e existe só para a camada de key block. Um
`keystore_get_key()` genérico transformaria a checagem em convenção. O tipo
que contém chave nem aparece no header.

⚠ **O vetor do key block NÃO é do CAVP, e não há como ser.** O CAVP valida
**algoritmo**; X9.143 é **formato**, e a norma que traz o exemplo é paga. O
vetor em `vectors/tr31/` é valor conhecido de **terceiros**, fixado por
commit e por hash em `vectors/MANIFEST.txt`. Ele cobre **desembrulhar**;
embrulhar não tem KAT possível, porque o enchimento é aleatório por norma.
Ler `doc/fase3-notas.md` antes de tratá-lo como os demais.

⚠ **`tr31_embrulha()` e `tr31_desembrulha()` recebem KBEK e KBAK, nunca a
KBPK.** A KBPK deste dispositivo é a LMK, e a LMK não sai do keystore.
`tr31_deriva()` existe só para o KAT; um segundo chamador dela no firmware
é sinal de que a pergunta certa é "por que este código tem a chave mestra?".

⚠ **Os oito bits da máscara do POST acabaram** — e na fase 7 o `SELFTEST` passou a
devolver dois bytes, para o RSA (`0x100`). Registro da fase 3: `KAT_FALHA_TR31 = 0x80` é o
último, e o `SELFTEST` devolve a máscara em **um byte** — um nono teste
sumiria na conversão e o dispositivo reportaria `KAT_OK` sobre um teste que
reprovou. `fw/include/kat.h` tem um `typedef` que quebra o build em vez
disso.

⚠ **Fase 4: a IMEM passou a 32 KB. Na fase 6 o firmware ocupa 23 700 bytes (72%).**
O que segue é o registro da fase 3, quando o teto era 16 KB.

⚠ **IMEM em 14 856 de 16 384 bytes (90,7%), com 1 528 livres.** A conta
que faltava está feita: **o log de auditoria não cabe**, e foi movido para
a Fase 4 — onde ele sempre pertenceu tecnicamente, porque um log que não
sobrevive ao desligamento não é log de auditoria.

A série: 10 444 (cerimônia) → 12 700 (key block) → 12 860
(zeroize) → 13 768 (comandos de chave) → 13 984 (usar por handle) →
13 816 (AES em claro removido, `HMAC` mantido) → 14 292 (MAC por handle)
→ 14 192 (`HMAC` removido) → 14 276 (`DELETE_KEY`) → 14 856
(componentes).

⚠ **Sobram 1 528 bytes.** Não há mais candidato de Fase 3 esperando:
`DELETE_KEY` e a formação por componentes entraram, e o log foi para a
Fase 4. O que restar de espaço é margem para a Fase 4, não folga.

- **Comandos de chave** (`0x22 GEN_KEY` · `0x23 EXPORT_KEY`
  · `0x24 IMPORT_KEY` · `0x25 KEY_INFO`) — os quatro em `ST_OPER`, e
  **nenhum com dual control**: dual control é para *cerimônia*, não para
  operação. O que os protege é o embrulho e a `exportabilidade`.
- **Usar a chave guardada** (`0x27 ENCRYPT` · `0x28 DECRYPT`) — AES-CBC com
  IV explícito, chave referida por **handle**. Fecha o critério "gerar →
  exportar → reimportar → **usar em AES**". ✅ **Validado em hardware
  2026-09-25**: os dois handles cifram idêntico, `'E'` recusa decifrar com
  `BAD_KEY_USE`, e `'N'` recusa sair mas cifra normalmente.
- **MAC por handle** (`0x29 MAC_GENERATE` · `0x2A MAC_VERIFY`) — CMAC-AES,
  e não HMAC: os slots guardam chaves AES, e usá-las para HMAC seria a
  confusão de tipo que o projeto inteiro evita. Foi o que permitiu remover
  o `HMAC` com chave em claro.
- **`DELETE_KEY`** (`0x2B`) — apaga UM slot, **sem dual control**. A
  assimetria com o `ZEROIZE` é o ponto: apagar um é reversível (o key block
  daquela chave existe fora), apagar tudo não é. Slot vazio devolve
  `BAD_PARAM` — o `KEY_INFO` já permite mapear o store, então esconder a
  distinção não fecharia nada e custaria ao operador saber se apagou algo.
- **Chave de trabalho por componentes** (`0x2C KEY_FROM_COMPONENTS`) — o
  split knowledge da cerimônia de LMK, um nível abaixo. **Único comando de
  `ST_OPER` com dual control**, porque é cerimônia e não operação.

✅ **`DELETE_KEY` e componentes validados em hardware 2026-09-27.** A chave
montada a partir de duas partes deu KCV `46F2FB` (vetor do NIST) e cifrou
idêntico a um AES independente; o `keycycle` fechou **100 de 100 nas duas
direções** pela primeira vez. O MAC por handle (`0x29`/`0x2A`) também:
tag igual a um CMAC independente, e os dois grupos de modo não se cruzam.

⚠ **O KCV que o `0x2C` devolve é o do COMPONENTE, nunca o do acumulado** —
é o que permite ao custodiante conferir o dele. E a resposta tem
comprimento fixo, com `handle = 0` enquanto incompleta: resposta curta e
longa distinguíveis de fora são um canal.

⚠ **`n == 0` reinicia a montagem** — é como se abandona uma cerimônia
começada errado, sem opcode de cancelar. `total` inconsistente num `n > 0`
é recusado **sem tocar no acumulado**.

⚠ **`g_comp` (o acumulador) é material de chave**, e entra no
`keystore_init()` *e* na `keystore_prova_zeroizacao()`. Uma montagem
interrompida deixaria partes de uma chave vivas na BRAM depois de um
zeroize, e a varredura não veria.

⚠ **Os modos de uso da X9.143 estavam INCOMPLETOS, e isso era a lacuna de
verdade.** O keystore só aceitava `'E'`/`'D'`/`'B'`/`'N'` — todos do grupo
de cifra. Entraram `'G'` (gerar MAC), `'V'` (verificar) e `'C'` (ambos), que
são da norma. **Os dois grupos não se cruzam**: `'B'` não autentica, `'C'`
não cifra, e `'G'` gera mas não verifica. É isso que fecha a confusão de
tipo de chave, e a checagem vive dentro do keystore — num lugar só.

⚠ **Mexer em modo de uso exige mexer nos DOIS parsers de X9.143** —
`fw/src/tr31.c` e `host/tr31.py`. Se só um aceitar um valor, um key block
legítimo é recusado de um lado e aceito do outro.

⚠ **`MAC_VERIFY` devolve UM BIT, no status.** O dispositivo compara em
tempo constante dentro da fronteira. Devolver a tag calculada para o host
comparar entregaria 128 bits e reintroduziria o canal lateral que
`cmac_aes256_verifica()` existe para fechar. Vazar um bit é inerente ao
serviço de verificação e está certo.

⚠ **`aes_cbc()` NÃO tem parâmetro de chave** (`fw/src/aes_modos.c`). Ela
opera sobre a chave já carregada no coprocessador, então não há como a
função de modo ver material de chave nem deixá-lo num buffer. Quem carrega é
quem tem direito: `keystore_usa_aes()` para slots (checando o `modo`), ou
`hsm_cfs_aes_key()` para quem já tem os bytes legitimamente — hoje só o
`tr31.c`, com as subchaves derivadas da LMK.

⚠ **`ENCRYPT`/`DECRYPT` são um oráculo de cifragem, e isso está escrito no
handler.** Quem tem o handle cifra e decifra o que quiser sob aquela chave,
em laço. Não há como não ser — é o serviço que um HSM presta. O que ele não
entrega é a chave. O controle real é o `modo` do slot e o log de auditoria,
que ainda não existe.

⚠ **`exportabilidade='N'` NÃO impede usar** — impede sair. Quem restringe o
que a chave pode fazer são o `uso` e o `modo`.

⚠ **`'S'` é o valor MAIS PERMISSIVO, não o mais estrito** (corrigido
2026-10-18): libera exportação também em formatos legados, além de key
block. Como aqui só existe exportação em key block, `'S'` se comportar como
`'E'` está **certo**. Não recusar `'S'`. Até 2026-10-18 a documentação
dizia o contrário (`doc/fase3-notas.md` §6a).

⚠ **Duas funções PADRÃO da categoria não estavam no plano, e as duas
apareceram USANDO o dispositivo, não planejando-o**: apagar uma chave
individual (`0x2B`) e formar chave de trabalho por componentes (`0x2C`).
As duas estão implementadas. Vale como método: a lista de comandos de um
plano é uma hipótese, e usar o equipamento em laço é o que a corrige.

⚠ **A LMK não aparece em handler nenhum.** `lmk_deriva_kb()` devolve KBEK e
KBAK derivadas por CMAC; a chave mestra não sai de `keystore.c`. Se um
handler precisasse dela, existiria um `lmk_exporta()` — e a promessa vira
convenção.

⚠ **`IMPORT_KEY` devolve UM código para toda recusa.** Bloco malformado,
hex inválido, MAC errado e comprimento impossível são todos `BAD_PARAM`.
É o comando mais exposto: distinguir em qual etapa parou é o oráculo de
padding clássico.

✅ **Fase 3 validada em hardware 2026-08-30, sessão completa de bancada.**
Cerimônia (KCV da LMK **previsto** pelo host antes de perguntar: `7B1D2F`),
`activate`, os quatro comandos de chave, `keycycle` com **100 blocos**
abertos pelo Python, e `ZEROIZE` com os dois botões. Os três estados
operacionais lidos no display: `Uni`, `Aut`, `OPE`.

⚠ **`ZEROIZE` (`0x2F`) é o único comando permitido em TODOS os estados**,
`TAMPERED` inclusive — e de `TAMPERED` **não se sai**: apaga a chave e
continua comprometido. Exige dual control; o gatilho automático (autoteste
reprovado) **não exige nada**. A assimetria é o ponto: pessoas precisam de
duas pessoas, um dispositivo que se descobre comprometido não precisa de
ninguém.

⚠ **`SELFTEST` zera a BRAM — e desde a fase 4 restaura da flash em
seguida**, voltando ao estado em que estava. O texto abaixo é o histórico
da fase 3, quando ele era destrutivo de fato. O teste de função crítica do key store
instala e apaga chaves de verdade e termina com o store vazio, LMK
inclusive — então `hsmtool post` num dispositivo carregado **apaga a chave
mestra** e o dispositivo volta a `UNINITIALIZED`. Isso sempre foi verdade;
até 2026-08-29 o estado **não acompanhava** e o dispositivo continuava
dizendo `OPERATIONAL` sobre um key store vazio. Não tornar o autoteste
inofensivo é deliberado: um que poupasse a LMK exercitaria um caminho
diferente do que roda no boot.

⚠ **A prova de zeroização tem duas camadas, e a segunda não confia na
primeira.** `keystore_prova_zeroizacao()` varre byte a byte (com
`volatile` — sem ele o compilador dobra o laço em `return 1`);
`tb_zeroize` prova pelo **KCV**, refazendo a cerimônia e exigindo o mesmo
vetor do CAVP. Um bit sobrevivente na LMK mudaria o KCV. Ver
`doc/fase3-notas.md`.

⚠ **A LMK fica FORA do vetor de slots** — sem handle, e zeroizá-la apaga
todos os slots junto. Chave derivada não sobrevive à chave que a protege.

⚠ **Dual control exige um aperto NOVO a cada autorização.** Não basta que os
dois botões estejam pressionados: entre duas autorizações eles têm de ser
vistos **soltos** (`fw/src/dualctl.c`). Sem isso, fita adesiva sobre os dois
carregaria a LMK inteira sozinha. Por isso o rearme mora no laço principal de
`main.c`, não no handler — o evento acontece *entre* comandos, e um handler
só enxerga o instante em que foi chamado.

⚠ **O display recebe DOIS BITS pelo GPIO, não lê a máquina de estados.**
`gpio_out[5:4]` = estado, `gpio_out[6]` = dual control satisfeito. Um caminho
de hardware até a estrutura de estado seria caminho de hardware até o que
está ao lado dela na DMEM. E o display nunca pode mostrar KCV ou handle:
ótico é o único canal que não aparece numa captura de UART.

⚠ **`dualctl_pronto()` NÃO autoriza.** É consulta pura, existe só para o
ponto decimal. Usar o resultado dela para decidir se um comando pode rodar
abriria uma janela entre a pergunta e a ação — TOCTOU. Quem autoriza é
`dualctl_autoriza()`, que consome.

⚠ **Dual control não está na tabela de comandos, de propósito.** A máscara de
estados responde "em que estado", não "quem autoriza". A checagem fica dentro
do handler, onde pode recusar **sem gastar o rearme** — se a recusa
consumisse, um host hostil negaria a cerimônia chamando o comando em laço.

⚠ **A cerimônia passa pela mesma porta que o host, e o defeito NÃO é a
chave viajar em claro.** Num equipamento comercial o console também é uma
serial comum — o controle é ambiental e procedimental, e este projeto
assume a mesma premissa: a cerimônia acontece em ambiente controlado. O que
falta é **console e host em portas separadas**: aqui os componentes passam
pela máquina do host. Dual control impede *carregar*, não impede
*observar*. Ver `PLANO.md`, "Aderência antes de variação".

⚠ **LMK zerada é recusada** (2026-10-18): no terceiro componente,
`BAD_PARAM`, e a cerimônia recomeça em 0 de 3. LMK *fraca* **não** é
checada, por decisão do usuário — a qualidade do componente é do
custodiante. `tb_zeroize` passo 3b.

⚠ **Desde a fase 4 a LMK sobrevive a um desligamento** — fica na flash,
tratada como memória segura (regra nº 2, decisão de 2026-10-15). A cerimônia
só é necessária na primeira vez e depois de um `ZEROIZE`.

⚠ **Os vetores de CMAC do CAVS 11.0 só têm tags truncadas** (Tlen 5 e 10).
O KAT compara os primeiros Tlen bytes, o que é normatizado — mas **não
verifica os últimos 6 bytes da tag**. Não há vetor público de tag cheia.

Da fase 2 não falta nada: o `dieharder -a` saiu do critério em 2026-11-27,
porque consome cerca de 250 GB, inviáveis pela UART (`doc/fase2-notas.md`).
Detalhes em `doc/fase2-notas.md`; **o próximo passo e como retomar estão em
`doc/fase3-notas.md`** — o próximo é o **`ZEROIZE`**, com teste que *prove*
que a BRAM foi sobrescrita, e depois os comandos `GEN_KEY`/`EXPORT_KEY`/
`IMPORT_KEY`/`KEY_INFO`. São eles que fecham o critério de aceitação que
ainda falta: Python e firmware concordando em 100 blocos aleatórios.

**Timing fecha em +0,247 ns** (Fmax ≈ 102 MHz), 0 erros e 0 critical
warnings. Já foi +0,637 (fase 1), +0,487 e +0,380 — a folga **cai a cada
fase**, e o assimétrico da fase 7 é o que vai apertar de verdade. Não fechava: o CFS entrou com **−2,388 ns**, e 49 dos 58 endpoints
falhando estavam no `sha256_core`. Resolvido com dois patches de retimagem
em `patches/sha256/` (registrar `W` e `K`) mais `phys_opt_design` no fluxo.
Recursos: 7427 LUTs (35,7%), 7495 FF (18,0%), BRAM 7, DSP 0.

⚠ **Cores de terceiros agora passam por `scripts/apply-patches.sh`**, que
aplica os patches sobre uma **cópia** em `build/patched/`. `third_party/`
continua byte a byte igual ao upstream — o script falha se não estiver.
Nunca aplicar patch dentro do submódulo.

⚠ **Limite de frequência do `CLK` do `DNA_PORT` não conferido** contra a
UG470. Roda a 100 MHz junto com o resto. Se a leitura vier inconsistente em
hardware, dividir o clock daquele bloco — o conserto é local.

✅ **A placa agora guarda o bitstream**: `./scripts/program.sh flash` grava
na SPI flash e a placa sobe sozinha no power-on. Passou a ser o modo padrão
— e não só por conveniência, ver a seção de bancada abaixo.

✅ **Validado em hardware (2026-08-07, reconfirmado 2026-08-08 pela flash).**
Os tres comandos respondem na placa:

```
ping     PONG  (4,25 ms)
version  v0.1.0, estado UNINITIALIZED
dna      06CA58966E4285C   (57 bits)
```

O `GET_DNA` fecha a ultima sobra da Fase 1 **em hardware**. E o firmware de
producao se recusa a subir se o CFS nao responder com o ID certo: ele subiu,
entao o coprocessador esta integro ponta a ponta.

## Fase 4 — armazenamento persistente e log (em andamento, 2026-10-15)

Tudo em `doc/fase4-notas.md`, que **abre com a justificativa de a LMK ficar
em claro na flash**: decisão didática do usuário, diante de uma placa sem
lugar seguro para ela (sem eFUSE, BBRAM sem bateria, sem invólucro com
detecção de violação). Documentar, **não mitigar** — pedido explícito: "não
crie soluções além do normal".

```
0x000000  bitstream                intocável -- fw/src/flash.c recusa
0x400000  registro persistente, A  LMK + estado + slots embrulhados
0x401000  registro persistente, B  (cópia; o contador escolhe)
0x410000  log de auditoria         64 KB, 4096 registros em anel
```

*Desde a etapa 9.4 o log está em `0x800000`, com 8 MB (ver Fase 9).*

- **Hardware:** SPI do NEORV32 ligado, CCLK pela `STARTUPE2`, pinos
  L12/J13/J14/K15/K16. IMEM 32 KB, DMEM 16 KB. Timing **+0,258 ns**, 0
  critical warnings; 7510 LUTs, 7574 FF, **BRAM 13**. Arquivado em
  `doc/timing_fase4.txt` e `doc/utilization_fase4.txt`.
- **Firmware:** `flash.c` (driver + guarda), `persist.c` (registro A/B),
  `audit_log.c` (log), `keystore_registro_monta/_carrega()` em `keystore.c`
  — os bytes de chave continuam sem sair de `keystore.c`.
- **Boot:** POST → restaura da flash → registro de boot no log. O dispositivo
  volta no estado em que estava.
- **Persistência:** 3º componente da LMK, `SET_STATE`, `GEN_KEY`,
  `IMPORT_KEY`, componentes e `DELETE_KEY` gravam; falha → `STORE_FAIL` e
  a operação é desfeita quando dá. `ZEROIZE` apaga as duas cópias, o log fica.
- **Log:** gravado ANTES de executar, resultado programado depois por cima
  do `0xFF`. Sem log, sem execução (`LOG_FAIL`), exceto `ZEROIZE`. Entram os
  comandos recusados também. Comando novo `0x2D AUDIT_READ`; `hsmtool audit`.
- **Testes:** todos os testbenches que instanciam o `hsm_top` têm o modelo
  `sim/models/spi_flash_model.v`, que conta escritas abaixo de 4 MB.
  `tb_persist` prova religar sem cerimônia, mesmos handles e KCVs, LMK na
  flash e chave de trabalho só embrulhada, log contínuo, fallback para a
  cópia anterior, ZEROIZE apagando a flash e mantendo o log.

✅ **Flash validada em hardware 2026-10-16, sem botões**: log gravado e lido,
recusa registrada, e o FPGA se reconfigurou da flash depois das gravações (a
guarda do bitstream segurou). Suíte: 17 testbenches passam.

✅ **Persistência validada em hardware 2026-10-18, com os botões.**
Cerimônia (KCV `374575`, previsto pelo host), `activate`, duas chaves,
desligar e religar: `OPERATIONAL` sem cerimônia, mesmos KCVs e handles, e
a **mesma cifragem e o mesmo MAC** de antes. `post` restaurou da flash;
`zeroize` + religar voltou em `UNINITIALIZED` com o log intacto.

⚠ **Observação em aberto, sem conserto por decisão do usuário:** um de três
religamentos completos não deixou registro de boot — não reproduzido. O
registro de boot é o único que falha sem aviso (`main.c` ignora o retorno).
Comandos que gravam conferem por leitura e devolvem `STORE_FAIL`/`LOG_FAIL`.
Ver `doc/fase4-notas.md`.

⚠ **Na bancada, comandos com dual control rodam num terminal de verdade.**
Pelo `!` do Claude Code não há TTY, o `hsmtool` envia sem esperar o Enter
e o dispositivo recusa com `NOT_AUTHORIZED`.

⚠ **O modelo da flash é próprio, escrito do datasheet.** Se o datasheet foi
lido errado, modelo e driver concordam no erro. A placa é a prova.

⚠ **Mexer na flash é mexer na mesma peça do bitstream.** A guarda de 4 MB
mora em `flash.c`, num lugar só. Não criar outro caminho de escrita.

Documentação do código para leitura humana: `doc/codigo-host.md` (Python) e
`doc/codigo-firmware.md` (C).

## Fase 5 — porta host: command set ASCII (em andamento, 2026-11-02)

Tudo em `doc/fase5-notas.md`. Três decisões do usuário (2026-11-02):

- **O firmware interpreta o ASCII.** A API é a superfície de ataque, e fica
  dentro da fronteira. Até a fase 9 o PC tinha uma ponte TCP↔UART; desde a
  D4 da fase 9 o ASCII chega pela Ethernet, direto na placa.
- **Console × host separados.** O binário (`hsmtool.py`) é o **console**:
  cerimônia, estado, diagnóstico, log. O ASCII (`hsmhost.py`) é o **host** e
  não tem comando de cerimônia nenhum. Até a 9.4 dividiam a UART; desde a D4
  o console é só a UART e o host é só a rede.
- **Key block no comando.** Na porta host o dispositivo não guarda a chave
  de trabalho de ninguém: o host a mantém como key block sob a LMK e a manda
  a cada comando. É o modelo da categoria.

```
D0 diagnostico   K0 gerar chave   K2 conferir bloco
K4 exportar sob KEK               K6 importar sob KEK
C0 cifrar        C2 decifrar      M0 gerar MAC      M2 verificar MAC
```

⚠ **`K4`/`K6` (2026-11-03) trocam chave com outra instituição sob uma KEK**
de uso `K0` — que é como a exportação deixa de ser "sempre sob a LMK". A
KEK nasce por componentes no console (`comp-load --uso K0`). `K4` é
exportar e recusa `'N'` (`12`) pela MESMA função estática `exportavel()`
de `keystore_exporta()`; `K6` guarda sob a LMK e aceita `'N'`. A KEK e a
chave nunca estão juntas no slot efêmero: `keystore_kek_deriva()` devolve
KBEK/KBAK e o slot é apagado antes de a chave entrar. Ver
`doc/fase5-notas.md`. ✅ Validado em hardware 2026-11-03: `confere` com
100 de 100 voltas, o Python no papel da outra instituição.

⚠ **Os códigos de comando e de erro são DESTE projeto.** Da categoria vem só
a forma geral (dois caracteres, resposta = comando + 1, erro em dois
dígitos). Nunca copiar tabela de comandos de manual de fabricante.

⚠ **O primeiro byte do corpo separa os protocolos**: `'0'`..`'~'` é ASCII,
qualquer outro valor é opcode binário. **Nenhum opcode binário novo pode
cair em `0x30`–`0x7E`.** Desde a D4 da fase 9 a UART recusa o ASCII com
`UNKNOWN_CMD`, e a rede fecha a conexão diante de um opcode binário.

⚠ **A chave do comando ASCII vive no slot efêmero** (handle 17, último
elemento de `g_slots`), usada pelas mesmas funções do console, e
`ascii_despacha()` o apaga no fim de TODO comando. `keystore_exporta()` o
recusa; a restauração da flash nunca escreve nele. `tb_ascii` prova pelo
`KEY_INFO(17)` do console que ele está vazio entre comandos.

✅ **Validado em hardware 2026-11-03**: KCV da LMK `6935C4` igual no console,
no `D0` e no Python; `hsmhost.py confere` com **100 de 100** voltas pela
ponte TCP da época (`K0`/`K2`/`C0`/`C2`/`M0`/`M2` contra AES e CMAC independentes);
log mostra os comandos como `HOST xy`.

⚠ **Os testbenches mandam o ASCII pela rede** desde a D4 da fase 9:
`sim/tb/inc/rede_fios.vh` (fios e modelo do PHY) e `sim/tb/inc/rede_host.vh`
(a `ascii_troca` sobre TCP). Até lá a UART simulada a 115200 baud dominava o
tempo dos testbenches de porta host.

⚠ **O `uso` manda junto com o `modo`** (2026-11-04). Cifrar/decifrar exige
`D0`, MAC exige a família `M` (sem conferir o código exato, por decisão do
usuário), nas duas portas, em `keystore.c`; recusa `11`/`BAD_KEY_USE`. KEK,
chave de PIN e BDK não cifram dados, qualquer que seja o modo. Gerar
continua livre: quem barra é o uso da chave. Chave de MAC é `M0`, não `D0`.
Ver `doc/fase5-notas.md`. ✅ Validado em hardware 2026-11-04: `confere`
com 100 de 100 voltas, e `BAD_KEY_USE` no console. Próximo passo: Fase 6.

## Fase 6 — tamper e ataques (em andamento, 2026-11-04)

Tudo em `doc/fase6-notas.md`. Feitos: sensores do XADC, perda de lock, glitch de
clock, dupla execução, as medidas do RO-PUF (`doc/puf_resultados.md`) e o bitstream
cifrado com chave em BBRAM, provado na SRAM.

- **`rtl/crypto/hsm_xadc.v`** detecta e retém; `fw/src/ambiente.c` responde.
  Limites do DS181 como `INIT` do primitivo, `DWE` em zero.
- **Retenção sem reset**, em `hsm_xadc.v` e `clk_rst_gen.v`: o SW1 não apaga a
  prova. Exceção deliberada à convenção de reset síncrono.
- **Comando novo `0x2E ENV_READ`**, todos os estados; registro `0x0F` no log.

⚠ **O MMCM não volta sozinho depois de perder o lock** (UG953):
`clk_rst_gen.v` pulsa o `RST` por conta própria (`religa`). Sem isso a CPU fica
presa em reset e a resposta não roda.

⚠ **Testbench que instancia o CFS sem o `hsm_top` precisa segurar o reset além
dos 100 ns do GSR**, senão o primeiro pedido ao DRP se perde e a varredura do
XADC espera para sempre. A varredura não tem timeout.

✅ **Validado em hardware 2026-11-05.** Sem falso disparo sob `confere` (100 de
100), e o tamper disparado pelo JTAG: `TAMPERED`, causa no `env`, `TAMPER` no
log, e `UNINITIALIZED` com log intacto depois de reconfigurar. Perda de lock e
alarmes de tensão só em simulação. Timing **+0,471 ns**, 0 critical warnings,
7699 LUTs, 7698 FF, BRAM 13. Suíte: 19 testbenches; `tb_tamper` leva 3 h 15 e é
o mais lento, seguido do `tb_ascii` (2 h 26).

Suíte em 2026-11-06: 21 testbenches, 8 h 41, com `tb_glitch` e `tb_confere`.
Depois entrou o `tb_puf`, que leva cerca de 10 min.

⚠ **O injetor de glitch nunca entra no bitstream de produção** (`HSM_ATAQUE`, ver
`rtl/soc/glitch_inj.v`). Ele escuta a linha RX e não fala com a CPU, para o
firmware atacado ser o de produção. Mudar isso invalida o que se mede.

⚠ **O que sai ao host é calculado duas vezes** (`keystore_cbc_confere()`,
`keystore_cmac()`, `keystore_cmac_verifica()`), **e a chave é carregada antes de
cada execução.** Carregar uma vez só é falha de modo comum: a placa mostrou
resultados errados com CRC válido e nenhuma discordância. Não "otimizar" isso.
Discordou: `CRYPTO_FAIL` (`0x32`, `91` no ASCII), nada sai, e o erro grave fica
marcado até o próximo boot (`0x80` no `retido`, D5 aceso). Chave nenhuma é apagada,
por decisão do usuário. ✅ Validado na placa 2026-11-06: 0 resultados errados em
13 506 tentativas, e `CRYPTO_FAIL` visto nas duas cargas. `tb_confere` cobra as
duas cargas por pedido.

⚠ **`glitch.py` reconfigura a placa depois de qualquer classe diferente de `ok`,**
o que limpa o erro grave. O flag se lê sem reiniciar.

⚠ **O bitstream do RO-PUF não tem CPU, então carrega por JTAG, na SRAM**, sem tocar
a flash: `BIT=build/puf/hsm_puf.bit ./scripts/program.sh`, e `openFPGALoader -r`
volta à produção. Build: `scripts/build-puf.tcl`. Conferir `build/puf/rotas.txt`:
os 64 anéis têm de sair com uma rota só, ou se mede o roteador. A carga térmica e o
limite de 70 °C ficam no hardware.

⚠ **A resposta apaga a BRAM ANTES de gravar o log**: exceção declarada à regra
de log antes de executar, decidida pelo usuário.

⚠ **Todo testbench que instancia o CFS precisa de curva do XADC.** `sim.sh`
copia `sim/stim/<tb>.txt`, ou `nominal.txt`, para `xadc_stim.txt`. Sensor sem
estímulo lê zero, e o dispositivo se daria por violado.

⚠ **Gravar um bitstream com alarme ligado pode apagar a LMK da placa** se o
limite estiver errado. Provar o tamper na placa também apaga, e refazer a
cerimônia exige os botões: só com autorização do usuário. Ver `doc/bancada.md`.

⚠ **BBRAM muda a rotina de bancada**: sem bateria, a placa não sobe sozinha
depois de desligar se a flash tiver bitstream cifrado. A produção segue sem cifra.
Mexer nisso só com o usuário presente.

⚠ **A licença BASIC do Vivado não cifra bitstream**: quem cifra é
`scripts/cifra_bitstream.py`. Chave só por `scripts/bbram.tcl`, com destino fixo
`bbr`, e carga pelo mesmo script: pelo `openFPGALoader` falha com `DEC Error`.

## Fase 7 — assimétrico (em andamento, 2026-11-06)

Tudo em `doc/fase7-notas.md`; a teoria está no manual, seção 30. Feito: a
**verificação** RSA-2048. Produto de Montgomery no CFS (`rtl/crypto/rsa_mont.v`,
página `0x200`), exponenciação pública em `fw/src/rsa.c`, KAT no POST e o comando
ASCII `R4` (n · e · digest · S → `00`/`01`). Feita também a **metade privada**: chave
RSA em key block (`S0`/`R`/`S`, layout próprio), assinatura por CRT com escada de
Montgomery, verificada antes de sair, geração de chave pela FIPS 186-5, A.1.3, e os
comandos `R0` (gerar) e `R2` (assinar). Feito o **ECDSA P-256** (2026-11-14):
`fw/src/ecc.c` sobre o mesmo coprocessador, com `len` = 16; chave em key block
(`S0`/`E`/`S`, `d Qx Qy`, 96 bytes); comandos `E0` (gerar), `E2` (assinar) e `E4`
(verificar). ECDH ficou fora, por decisão do usuário.

✅ **Validado em hardware 2026-11-08**: `post` com `RSA-2048` verde e
`hsmhost.py rsa-cavp` com os 10 vetores do CAVP aceitos e recusados com um bit
trocado. Timing **+0,337 ns** (com o `WIPE` da interface RSA, 2026-11-09), 0 critical
warnings, 8079 LUTs, 7915 FF, BRAM 13,5,
DSP 4. Suíte: 24 testbenches.

✅ **Metade privada validada em hardware 2026-11-09**: `rsa-confere` gerou três pares
na placa (13 s a 44 s cada, em seis amostras), e o Python conferiu as assinaturas do `R2`. Suíte: 25
testbenches. IMEM em 30 052 de 32 768 bytes.

✅ **ECDSA validado em hardware 2026-11-14**: `ecdsa-cavp` com 15 vetores de SigVer
e 12 de PKV, e `ecdsa-confere` com 20 pares e 60 assinaturas. `E0` em 0,53 s. Timing
**+0,369 ns**, 0 critical warnings, 8078 LUTs, 7915 FF, **BRAM 21,5**, DSP 4. Suíte:
26 testbenches, 11 h 07; o `tb_ecdsa` leva 8 h 46 e é o mais lento.

⚠ **A IMEM passou a 64 KB** (decisão do usuário, 2026-11-13; a 128 KB na fase 8); o firmware ocupava 37 668
bytes. A DMEM segue em 16 KB, e sobram cerca de 2,4 KB para a pilha: buffer novo
grande vai para `static`, com conta.

⚠ **Os KATs da assinatura RSA e do ECDSA rodam no PRIMEIRO USO, não no boot**
(decisão do usuário, 2026-11-13; FIPS 140-3 permite). `kat_primeiro_uso()` é chamada
pelos handlers `R0`/`R2` e `E0`/`E2`/`E4`. Falha: zeroiza, `TAMPERED`, `91`. Pôr um
deles no POST custa cerca de 31 min de simulação por 0,2 s, em cada testbench do SoC.

⚠ **O `k` do ECDSA sai do DRBG a cada assinatura, por rejeição, e nunca se repete.**
`ecdsa_assina_k()` recebe o `k` de fora e existe só para o KAT. Um segundo chamador
dela é defeito: `k` repetido ou previsível entrega a chave privada.

⚠ **A escada de ponto não serve para os escalares 1, n−1 e n−2**, e a soma da
verificação tem casos de exceção (pontos iguais, opostos, `u1 = 0`). `ponto_mult()` e
`ecdsa_verifica()` tratam cada um. Mexeu em `ecc.c`: rode `host/test_ecc.py` (4 s, no
PC, 52 vetores do CAVP e os casos de borda) antes de simular. Ele não substitui o
`tb_ecdsa`: o coprocessador ali é um modelo em C.

⚠ **`mont.c` e `bn.c` são comuns ao RSA e ao ECDSA** (exponenciação na escada e
aritmética de bytes). A chave RSA e a de ECDSA ocupam a mesma área do key store, uma
por comando; `g_rsa_ok` guarda o algoritmo, e `R2` com chave de curva responde `11`.

⚠ **O `E4` valida a chave pública antes de qualquer conta** (coordenadas menores que
`p`, ponto na curva). Não remover: ponto fora da curva é ataque conhecido.

⚠ **A assinatura é verificada com `e` antes de sair** (Bellcore). Reprovou: `91`,
nada sai, erro grave marcado. Não remover: a conferência pega também erro de software.

⚠ **`metade()` em `rsa.c` usa `g_a` e `g_b` como rascunho.** Valor que precisa
sobreviver a ela fica em `g_sq`.

⚠ **A chave RSA e a de ECDSA vão no key block em PKCS#8, DER** (decisão do usuário,
2026-11-14; antes era um layout próprio). `fw/src/pkcs8.c` monta e lê; do lado do
host é a biblioteca `cryptography` (`host/pkcs8.py`). O layout `e(4) p q dp dq qinv`
(644 bytes) e `d Qx Qy` (96) é só o formato INTERNO de `rsa.c` e `ecc.c`. Bloco RSA
de até 2512 caracteres; de ECDSA, 336. Ver `doc/fase8-notas.md`.

⚠ **O leitor de PKCS#8 é estrito, e não é para "tolerar".** Só DER, só a estrutura
exata, só RSA-2048 de dois primos e P-256. Mexeu em `pkcs8.c`: rode
`host/test_pkcs8.py`, que o confronta com a biblioteca.

⚠ **A geração de ponta a ponta só se prova na placa.** Na simulação ela é provada por
partes: `tb_rsa_mr` roda o Miller-Rabin no firmware de teste (`HSM_TESTE_MR=1`), e
`tb_rsa` assina com a chave do KeyGen do CAVP. `sim.sh` escolhe o firmware pela
diretiva `sim-firmware:` do testbench, roda esse testbench sozinho e restaura a
produção depois.

⚠ **A suíte roda 3 testbenches por vez** (2026-11-09). O `xsim` usa um core por
simulação; o limite desta máquina é a RAM (7 GB). Cada testbench tem o próprio
diretório; só a biblioteca `neorv32` é compartilhada, compilada antes de começar.
Nada pode recompilá-la com a suíte rodando. **A máquina tem 4 núcleos físicos** (8
threads): mais de 4 simulações não ganham nada, e com 7 a 9 (2026-12-03) cada
uma andou a menos da metade e três estouraram o limite de tempo.

⚠ **O POST passou a 28,27 ms** (duas exponenciações com o `e` de 22 bits do vetor).
`tb_soc_silent` observa 32 ms e `tb_post_tamper` tem 80 ms: as janelas existem para
acusar o POST crescendo.

⚠ **`SELFTEST` devolve a máscara em DOIS bytes** desde a fase 7 (RSA = `0x100`), e o
limite de mensagem é **3072 bytes** (2048 até 2026-11-14). Os botões nos testbenches ficam 1 ms soltos e
apertados: com 100 µs o firmware, ainda apagando os buffers, não os via soltos.

⚠ **`rsa_publica()` desvia pelos bits de `e`**, que é público. A operação privada não
pode: escada de Montgomery.

⚠ **A verificação monta o EM esperado e compara inteiro.** Não escrever parser de
PKCS#1 v1.5 (Bleichenbacher 2006).

⚠ **O produto de Montgomery tem tempo constante**: a subtração final sempre acontece.
Não trocar por desvio condicional.

## Fase 8 — criptografia de pagamento (fechada em 2026-11-28)

Tudo em `doc/fase8-notas.md`; a teoria está no manual, Parte VII. O plano em vigor
está no `PLANO.md`, Fase 8: 8.1 formato 4 e tradução de PIN (**feita**), 8.2 motor
DES/3DES (**feita**), 8.3 chave 3DES no key store (**feita**), 8.4 formato 0 e tradução entre formatos (**feita**), 8.5
verificação de PIN e o ataque de decimalização (**feita**), 8.6 CVV (**feita**), 8.7 troca de chaves 3DES (**feita**),
8.8 DUKPT (8.8a TDES: **feita**; 8.8b AES: **feita**), 8.9 MAC e dados com 3DES (8.9a 3DES: **feita**; 8.9b DUKPT: **feita**), 8.10 ARQC (**feita**).

⚠ **O 3DES entra, por decisão do usuário (2026-11-14), e o critério é o mercado de
meios de pagamento**: "o objetivo não é ser o melhor, o objetivo é aprender como o
mercado trabalha". Em escolha de escopo, sugerir o que o mercado faz, e não o mais
seguro. O motor é em C; a LMK continua AES-256; uma chave nunca sai embrulhada por
outra mais fraca.

✅ **Etapas 8.2 e 8.3 (motor 3DES e chave 3DES), PKCS#8, DMEM de 32 KB e `GET_BUILD`:
validados em hardware 2026-11-15.** Suíte de 28 testbenches em 11 h 46 (`tb_ecdsa`
9 h 15, `tb_rsa` 4 h 19, `tb_tdes` 1 h 08); `regressao.py` com 17 passos em 219 s.
Timing **+0,572 ns**, 0 critical warnings, 8081 LUTs, 7914 FF, BRAM 25,5, DSP 4.
Firmware `0.8.3`, 46 944 bytes.

⚠ **O coprocessador só faz AES-256, e lê 32 bytes de chave.** Uma chave 3DES tem 16
ou 24. A checagem de algoritmo mora em `uso_dados()`, `uso_mac()` e `uso_pin()`, em
`keystore.c`. Estender uma função ao 3DES é mexer na função de uso correspondente, e
nunca tirar a checagem.

⚠ **Chave 3DES em qualquer slot desde a etapa 8.7** (antes, só no slot efêmero
da porta host). O que a impede de cifrar dado ou fazer MAC AES são
`uso_dados()` e `uso_mac()`, que exigem AES.

⚠ **Um contexto 3DES para o firmware inteiro**: `tdes_ctx_comum()`. Não declarar
outro `tdes_ctx_t`: são 288 bytes de `static`, e um segundo contexto não traz nada.

⚠ **Mexer no DES exige mexer nos dois**: `fw/src/des.c` e `host/des.py`. Os dois
passam nos 1000 vetores de `vectors/tdes/` (`host/test_des.py`).

⚠ **O KAT do 3DES roda no primeiro uso** (`KAT_FALHA_TDES = 0x800`), chamado por
`abre_sob()` e pelo `K0` em `cmd_ascii.c`, antes de a chave 3DES ser instalada.

⚠ **A versão do firmware mora em `fw/include/versao.h`, e só lá.** Toda etapa que vai
para a placa muda o `PATCH`. `hsmtool build` (`0x04 GET_BUILD`) devolve o SHA-256 da
memória de código e o compara com `fw/elf.bin`: use-o antes de testar na placa, para
saber que o firmware gravado é o que você compilou. Não pôr data nem commit dentro
do firmware: o hash deixaria de ser comparável.

⚠ **A DMEM tem 32 KB** (2026-11-14, com o PKCS#8), e os três buffers de mensagem
têm 3072 bytes cada.

⚠ **`wipe()` escreve uma palavra de 32 bits por vez.** O despachante apaga 9 KB de
buffers depois de cada resposta, e nesse tempo o laço principal não olha os botões.
Byte a byte, isso passava de 1 ms, que é o tempo dos botões nos testbenches. Não
voltar ao laço de bytes.

⚠ **Revisão do fim do DUKPT feita em 2026-11-23** (`PLANO.md`, Fase 8): IMEM de 128 KB;
o ARQC entra como 8.10; da 8.9 em diante, vetor de terceiros exige **pelo menos duas
fontes independentes** (com uma só, a decisão volta ao usuário); o `program.sh` não
examina a saída do gravador, e quem confere a gravação é o `hsmtool build`.

Feito: `fw/src/pinblock.c` (a forma do formato 4, sem chave), `keystore_pin_abre()` e
`keystore_pin_fecha()` em `keystore.c`, e o comando ASCII `P0` (bloco de origem ·
bloco de destino · formatos · PAN · PIN block → PIN block). As chaves têm uso `P0`.

✅ **Validado em hardware 2026-11-14**: `hsmhost.py pin-confere` com 100 de 100
voltas. `tb_pin` leva 1 h 22. Firmware em 39 172 bytes.

⚠ **O PIN em claro só existe em `g_pin`, dentro de `keystore.c`.** Nenhum handler o
recebe. `keystore_efemera_apaga()` NÃO o apaga, de propósito: ela roda quando a
segunda chave entra no slot efêmero, no meio da tradução. Quem apaga é
`keystore_pin_apaga()`, chamada pelo despachante no fim de todo comando, e
`g_pin` entra no `keystore_init()` e na prova de zeroização.

⚠ **O vetor do formato 4 é de terceiros e usa AES-128**, que o coprocessador não faz.
Ele valida `host/pinblock.py`; o firmware é conferido contra o Python (`tb_pin`, e
`host/test_pinblock.py` para a forma dos campos). Mexer no formato exige mexer nos
dois: `fw/src/pinblock.c` e `host/pinblock.py`.

⚠ **Nenhum PAN real, nunca.** Os testes usam o prefixo inventado `999999`.

⚠ **O erro `14` do `P0` é um oráculo de formato, e está escrito no handler.** Com o
formato 4 ele revela pouco. Com o formato 0 (etapa 8.4) ele revela o tamanho do PIN
e parte de cada dígito, do terceiro em diante, a quem informa um PAN alterado: é
ataque publicado, e a conta está em `host/test_pinblock.py` e no manual, seção 34.3.
Não há conserto dentro do formato, e não é para tentar um (fundir códigos de erro
não fecha nada): o controle é o log. Entrou outro formato: refazer o item de
vazamento do checklist.

**Etapa 8.4 (formato 0 e tradução entre formatos): ✅ validada em hardware 2026-11-15.** `tb_pin0` 2 h 21, `tb_pin` 1 h 27, `tb_tdes` 1 h 08; `regressao.py` com 17 passos em 232 s. Firmware `0.8.4`, 47 916 bytes. Próxima: etapa 8.5. O `P0` aceita os
formatos `0` (3DES, PIN block de 16 caracteres) e `4` (AES, 32), nas quatro
combinações.

⚠ **Dentro do key store o PIN tem uma forma só, a do campo do formato 4**, qualquer
que seja o formato de fora. `pinblock_f0_para_f4()` e `pinblock_f4_para_f0()`
convertem. O algoritmo da chave tem de ser o do formato (`uso_pin()`).

⚠ **O `P0` leva UM PAN, para a origem e para o destino.** Não acrescentar um
segundo: traduzir trocando o PAN amarra o PIN de uma conta a outra. Os formatos 1 e
3 ficaram fora; o 1 não leva o PAN, e a tradução para ele é a que a norma restringe.

⚠ **O formato 0 não tem aleatório**: o bloco de saída é previsível, e o `tb_pin0` o
compara inteiro com o do Python. Mexer no formato 0 exige mexer nos dois:
`fw/src/pinblock.c` e `host/pinblock.py`.

**Etapa 8.5 (verificação de PIN, offset e PVV): ✅ validada em hardware 2026-11-15.** `tb_pinv` 3 h 21, `tb_pin0` 2 h 26, `tb_pin` 1 h 27; `regressao.py` com 18 passos em 311 s, `pinv-confere` em 46,5 s. Firmware `0.8.5`, 51 336 bytes. `TABELA_AUTORIZA` com os botões na placa: MAC igual ao do Python e `pinv-confere --tabela` com 10 de 10 voltas. Próxima: etapa 8.6. Comandos ASCII
`V0` (gerar offset), `V2` (verificar offset), `V4` (gerar PVV) e `V6` (verificar
PVV); comando de console `0x80 TABELA_AUTORIZA`, com dual control. As contas sem
chave estão em `fw/src/pinverif.c`; a cifra e o PIN, em `keystore.c`.

⚠ **A tabela de decimalização só vale com MAC** (decisão do usuário, 2026-11-15).
O MAC sai do console, sob chave derivada da LMK, e `V0`/`V2` recusam tabela sem ele
(`17`). Conferir só a forma da tabela NÃO fecha o ataque de Bond e Zieliński: a
variante do offset usa a tabela legítima com uma entrada alterada (relatório
UCAM-CL-TR-560, seção 6). Não trocar o MAC por uma checagem de forma, e não
acrescentar comando que aceite tabela em claro.

⚠ **O MAC da tabela cobre o KCV da chave `V1`**, e `keystore_pin_offset()` o confere
contra o KCV da chave do SLOT, nunca contra um KCV vindo do host (decisão do
usuário, 2026-11-15, depois da revisão de código). Sem isso, duas tabelas
autorizadas sob a mesma LMK se combinam na variante 3 do ataque. Não tirar o KCV
do MAC, e não mover a conferência para fora do key store.

⚠ **Os vereditos de `V2`, `V6` e da tabela são calculados duas vezes**, como o do
`M2`: a revisão de código achou a primeira versão com comparação única. Não
"simplificar" para uma comparação. O `P0` e os `V*` abrem o PIN pela mesma função,
`abre_pin()`: o `14` tem de ser o mesmo nos dois.

⚠ **Não há comando que receba PIN em claro**, e não é para criar um. O PIN chega em
PIN block. Um comando de cifrar PIN em claro entrega ao host PIN blocks de PIN
conhecido, que é o insumo dos ataques.

⚠ **`V0` e `V4` são funções de emissão**: quem as chama com um PIN block de PIN
conhecido aprende o PIN natural. O controle é o modo da chave de verificação (`G`
gera, `V` verifica, `C` os dois), conferido em `pvk_pode()`. Uma chave `V1` não
calcula PVV, e uma `V2` não calcula offset.

⚠ **O PIN natural e o resultado da cifra do PVV são segredo.** `pinverif.c` escolhe
por máscara e não indexa a tabela pelo valor secreto. Mexer nele exige mexer em
`host/pinverif.py`, e rodar `host/test_pinverif.py` (2 s).

⚠ **Os valores de offset e de PVV são de terceiros**, e não cobrem PIN com mais de
4 dígitos nem a segunda passada do PVV. Esses casos são conferidos entre o C e o
Python.

**Etapa 8.6 (CVV, CVV2 e iCVV): ✅ validada em hardware 2026-11-21.** `tb_cvv` 2 h 36, `tb_ascii` 2 h 38; `regressao.py` com 19 passos em 353 s, `cvv-confere` em 16,5 s. Firmware `0.8.6`, 52 772 bytes. Próxima: etapa 8.7. Comandos ASCII `W0` (gerar o
código) e `W2` (verificar). O código de serviço escolhe qual: o da tarja (CVV),
`000` (CVV2), `999` (iCVV). As contas sem chave estão em `fw/src/cvv.c`; a cifra,
em `keystore_cvv()`.

⚠ **A chave de CVV é uso `C0`, 3DES de comprimento DUPLO** (o par CVK A, CVK B).
O método usa a metade `A` sozinha: chave tripla responde `11`. O DES de `A` sai
do motor de 3DES com a chave `A ‖ A`, no único contexto (`tdes_ctx_comum()`).

⚠ **`W0` é função de emissão**: dá o CVV2 de qualquer cartão de que se tenha o
número e a validade. O controle é o modo da chave (`G`/`V`/`C`), conferido em
`cvk_pode()`. Não afrouxar.

⚠ **O veredito do `W2` é calculado duas vezes**, como o do `V2`/`V6`. Não
"simplificar".

⚠ **Os vetores de CVV são de TRÊS fontes de terceiros** (`psec`, jPOS,
`jmeter-iso8583`; decisão do usuário, 2026-11-21), fixados por commit e hash no
`MANIFEST.txt`. O `tb_cvv` leva as chaves das fontes para dentro de key blocks e
exige o código publicado. Nenhum cobre a extração com menos de 3 decimais (1 em
18 113): esse caso é conferido entre o C e o Python. Mexer no método exige mexer
em `fw/src/cvv.c` e `host/cvv.py`, e rodar `host/test_cvv.py` (0,3 s).

**Etapa 8.7 (troca de chaves 3DES): ✅ validada em hardware 2026-11-22.** `tb_kek3` 5 h 52 (sozinho; `sim-timeout` de 36 000 s), `tb_ascii` 2 h 52; `regressao.py` com 19 passos em 398 s, `tdes-confere` em 27,4 s. Na bancada, com os botões: KEK 3DES por componentes, KCV `F7BAA8` antes e depois de religar. Firmware `0.8.7`, 56 104 bytes. Próxima: etapa 8.8. Uma KEK (`K0`) pode ser 3DES
dupla ou tripla. `K4`/`K6` com ela trocam chave em key block X9.143 **versão B**
(`tr31b_*()` em `fw/src/tr31.c`, CMAC-TDES em `fw/src/cmac_tdes.c`). A KEK 3DES
nasce por componentes no console (`comp-load --alg T2/T3`) e persiste na flash.

⚠ **A versão do bloco vem de quem chama, nunca do bloco.** Sob a LMK, sempre D;
sob uma KEK 3DES, sempre B (`cab_le()` recebe a versão). Não aceitar "a que o
bloco declarar": o host escolheria a primitiva.

⚠ **Regra de força, em `keystore_kek_transporta()`, num lugar só**: KEK AES leva
tudo; KEK 3DES tripla leva 3DES dupla e tripla; dupla só leva dupla. Recusa
`13` no `K4` e `10` no `K6`. É a decisão "nunca sob chave mais fraca"; não
afrouxar.

⚠ **A versão B não aceita DES simples nem blocos opcionais**, como a D. Três dos
seis blocos de terceiros são recusados por isso, de propósito, e o teste exige a
recusa. Mexer na versão B exige mexer nos dois: `fw/src/tr31.c` e
`host/tr31.py`, e rodar `host/test_tr31b.py` e `host/test_cmac_tdes.py`.

⚠ **No registro da flash a entrada continua com 144 caracteres**; o bloco 3DES
tem 112 e o resto vai com `'0'`. A carga lê o tamanho do cabeçalho do bloco.

⚠ **O autoteste do 3DES (`kat_tdes()`) inclui o CMAC-TDES e a versão B**, e roda
também na restauração do boot com chave 3DES e no primeiro componente 3DES.
Reprovado no boot: zeroiza e `TAMPERED` (`main.c`).

**Etapa 8.8a (DUKPT TDES): ✅ validada em hardware 2026-11-23.** `tb_dukpt` 3 h 53, `tb_pin0` 3 h 15 (2 simulações por vez); `regressao.py` com 20 passos em 368 s, `dukpt-confere` em 14,9 s. Firmware `0.8.8`, 58 892 bytes. Próxima: etapa 8.8b. Comandos ASCII `P2` (traduzir o PIN de um
terminal DUKPT para uma chave de zona) e `I0` (gerar a IPEK de um terminal, sob KEK).
As contas sem política estão em `fw/src/dukpt.c`; a BDK e o PIN, em `keystore.c`
(`keystore_dukpt_pin_abre()`, `keystore_dukpt_ipek()`). A 8.8b é o DUKPT AES, com BDK
e chave de trabalho AES-128 ou AES-256 (decisão do usuário, 2026-11-22, no
`PLANO.md`): o AES-128 entra como motor em C, só para o DUKPT.

⚠ **A BDK é uso `B0`, 3DES duplo, modo `X`** ("só deriva", da X9.143). O modo `X`
existe nos três validadores (`header_valido()`, `tr31.c`, `tr31.py`); mexer nele
exige mexer nos três. Só `P2` e `I0` usam chave `B0`.

⚠ **O que se deriva da BDK nunca entra em slot.** A IPEK e a chave de PIN da
transação vivem em variável local, dentro de `keystore.c`, e saem apagadas. Não
criar função que devolva a chave da transação: `dukpt_tdes_chave_transacao()`
existe para o KAT e o teste no PC.

⚠ **KSN com contador zero ou com mais de 10 bits 1 é `16`**, antes de qualquer
conta. O `P2` repete o `P0` (mesmo `14`, mesmo oráculo do formato 0, mesmo
fechamento): corrigir um exige olhar o outro.

⚠ **A IPEK é derivada duas vezes e comparada antes de sair**, e sai com uso `B1`,
modo `X` e exportabilidade `N`. Não "simplificar".

⚠ **Os vetores do DUKPT são de terceiros** (`openemv/dukpt`, que transcreve a
X9.24-1:2009 A.4), fixados por commit e hash. Mexer no DUKPT exige mexer em
`fw/src/dukpt.c` e `host/dukpt.py` (e o `aes128.c`, no AES), e rodar `host/test_dukpt.py` (0,9 s; precisa da `libcrypto`).

**Etapa 8.8b (DUKPT AES): ✅ validada em hardware 2026-11-23.** `tb_dukpt_aes` 2 h 44, `tb_dukpt` 4 h 06, `tb_kek3` 7 h 16 (2 simulações por vez); `regressao.py` com 20 passos em 376 s, o passo do DUKPT em 22,0 s. Firmware `0.8.9`, 62 784 bytes. Próxima: etapa 8.9.** Os mesmos `P2` e `I0`: o algoritmo no
cabeçalho da BDK diz qual DUKPT. Com BDK AES, o KSN tem 24 caracteres e o `P2` leva o
tipo da chave de trabalho (`2` AES-128, `4` AES-256) e o PIN block formato 4. O `I0`
devolve a IK, só sob KEK AES (`13` sob KEK 3DES). O AES-128 é o motor em C
`fw/src/aes128.c`.

⚠ **Chave AES-128 só como BDK** (uso `B0`, modo `X`), regra em `instala_em()`. O
coprocessador só faz AES-256: uma chave de dados AES-128 pareceria instalada e não
cifraria certo. Não afrouxar. O KCV dela é o do AES-128, por `kcv_aes128()`.

⚠ **O autoteste do AES-128 e do DUKPT AES roda no primeiro uso** (`KAT_FALHA_DUKPT_AES =
0x1000`): antes de abrir uma BDK AES no `P2`/`I0`, e antes de calcular o KCV de uma
chave AES-128 (porta host, componentes, restauração do boot). Lugar novo que instale
chave AES-128: chamar o autoteste antes.

⚠ **A IMEM tem 128 KB desde 2026-11-23** (decisão do usuário; antes, 64 KB, com o firmware
em 62 784 bytes, 95,8%). ✅ Validada na placa em 2026-11-24: firmware `0.8.10`, `hsmtool build` CONFERE, regressão com 20 passos em 391 s, timing +0,434 ns. **O NEORV32 arredonda `IMEM_SIZE` para a
potência de 2 de cima** (`imem_size_c` em `neorv32_top.vhd`): 96 KB daria 128 KB no
hardware e 96 KB no linker. O tamanho mora em quatro lugares, que têm de casar: o
wrapper, `__neorv32_rom_size` no `fw/Makefile`, `HSM_IMEM_BYTES` em `versao.h` e
`IMEM_BYTES` em `scripts/mkfwhash.py` (que o `hsmtool build` também usa).

⚠ **A ROM física tem o tamanho da IMAGEM, não da IMEM** (`neorv32_imem_rom.vhd`):
a imagem arredondada para a potência de 2 de cima, e o resto do espaço da IMEM a
espelha. Com o firmware abaixo de 64 KB, a ROM tem 64 KB, a BRAM fica em 25,5, e o
`GET_BUILD` lê a imagem duas vezes. `mkfwhash.py` modela o espelho; não trocar por
"imagem + zeros". **Desde a 8.9b o firmware passa de 64 KB**: a ROM tem 128 KB, sem
espelho, a BRAM está em **41,5 de 50** e o timing em +0,280 ns.

**Etapa 8.9a (dados e MAC com chave 3DES): ✅ validada em hardware 2026-11-25.** `tb_kek3` 8 h 00, `tb_mac3` 3 h 40, `tb_cvv` 3 h 34, `tb_ascii` 2 h 59, `tb_tdes` 2 h 40; `regressao.py` com 20 passos em 388 s. Firmware `0.8.11`, 64 544 bytes (ROM ainda de 64 KB). Os mesmos `C0`/`C2`/`M0`/`M2`: o algoritmo no cabeçalho do bloco escolhe a conta. Com chave 3DES, `C0`/`C2` fazem 3DES-CBC com IV de 8 bytes (IV de 16 é `22`), e `M0`/`M2` fazem o retail MAC (ISO/IEC 9797-1 algoritmo 3), com preenchimento `1`/`2` e MAC de 4 ou 8 bytes. A conta sem política está em `fw/src/mac_tdes.c`; a chave, em `keystore_tdes_cbc_confere()` e `keystore_retail_mac()`.

⚠ **Chave de retail MAC é 3DES DUPLA**: chave tripla responde `11`, como no CVV. Mensagem vazia é `15`. O MAC e o veredito do `M2` são calculados duas vezes; não "simplificar".

⚠ **Os valores do retail MAC são de duas fontes** (`psec` e o crate `retail-mac` do RustCrypto, que transcreve a ISO/IEC 9797-1 B.4), em `vectors/mac/retail_mac.rsp`. Mexer no retail MAC exige mexer em `fw/src/mac_tdes.c` e `host/mac_tdes.py`, e rodar `host/test_retail_mac.py` (0,8 s).

**Etapa 8.9b (MAC e dados com DUKPT): ✅ validada em hardware 2026-11-26.** `tb_dukpt_mac` 4 h 58, `tb_dukpt` 4 h 51, `tb_dukpt_aes` 3 h 31, `tb_ascii` 2 h 42 (3 simulações por vez); `regressao.py` com 20 passos em 426 s, o passo do DUKPT em 43,5 s. Firmware `0.8.12`, 68 028 bytes. Comandos ASCII `M4` (conferir o MAC de pedido), `M6` (fazer o MAC de resposta), `C4` (decifrar os dados de pedido) e `C6` (cifrar os dados de resposta). A BDK é a do `P2`: com BDK TDES, retail MAC e 3DES-CBC sob as variantes da X9.24-1 (função de mão única nas chaves de dados); com BDK AES, CMAC e AES-CBC sob as chaves de uso `2000`/`2001`/`3000`/`3001`. As contas sem política estão em `fw/src/dukpt.c`; a BDK, em `keystore_dukpt_mac()` e `keystore_dukpt_dados()`.

⚠ **Só o lado do adquirente.** Não criar comando que faça o MAC de um pedido ou cifre um pedido: é papel do terminal, e um HSM que fizesse os dois lados permitiria forjar mensagens de terminal. A chave de uso nunca entra em slot, como a chave de PIN da transação.

⚠ **Os valores de MAC e dados DUKPT são de duas fontes** (`openemv/dukpt` e `moov-io/dukpt`), em `vectors/dukpt/dukpt_mac_dados.rsp`; os de resposta têm uma fonte só, por decisão do usuário. Mexer exige mexer em `fw/src/dukpt.c` e `host/dukpt.py`, e rodar `host/test_dukpt.py`.

**Etapa 8.10 (ARQC e ARPC): ✅ validada em hardware 2026-11-26.** `tb_kek3` 8 h 25, `tb_arqc` 4 h 45, `tb_tdes` 3 h 07, `tb_ascii` 2 h 46 (3 simulações por vez); `regressao.py` com 21 passos em 454 s, o passo do ARQC em 28,8 s. Firmware `0.8.13`, 71 824 bytes; timing +0,280 ns, BRAM 41,5. Comandos ASCII `A0` (conferir o ARQC e, se conferir, devolver o ARPC) e `A2` (a MK de um cartão sob KEK). A IMK é uso `E0`, modo `X`, 3DES duplo. Opção A só (PAN de até 16 dígitos; maior é `15`); esquemas CSK (EMV Book 2 A1.3) e CVN 10 (a MK direto); ARPC métodos 1 e 2 (CVN 10 com método 2 é `16`). As contas sem política estão em `fw/src/emv.c`; a IMK, em `keystore_emv_arqc()` e `keystore_emv_mk()`. Teoria no manual, seção 40.

✅ **Fase 8 fechada em 2026-11-28.** Suíte de 36 testbenches em 26 h 55 (3 por vez), sem `FAIL`; `tb_ecdsa` 8 h 57, `tb_kek3` 8 h 37, `tb_arqc` 5 h 10. `tb_cvv` e `tb_pin0` passaram dos 14 400 s no último passo, sem falha: aprovados por decisão do usuário (timeout sem `FAIL` conta como OK; registrar o passo que não rodou). `hsmtool build` CONFERE; `regressao.py` com 21 passos em 433 s. Ver `doc/fase8-notas.md`, "Fechamento da fase 8".

⚠ **A suíte completa passa de 24 h** com 36 testbenches e 3 por vez. Estimar pela soma de `build/sim/tempos.csv` dividida por 3, e não pôr outra carga na máquina enquanto ela roda.

⚠ **O HSM não gera ARQC**: isso é do chip. Não criar comando que gere ARQC; o chip de teste é o Python (`host/emv.py`, `gera_arqc()`), com PAN `999999`.

⚠ **O ARPC só sai se o ARQC conferiu**, e o ARQC calculado nunca sai: o `A0` vaza um bit. Um ARPC para um ARQC falso ajudaria quem o forjou. A MK e a chave de sessão nunca entram em slot.

⚠ **A MK sai do `A2` com uso `E0`, modo `X` e exportabilidade `N`**, derivada duas vezes e comparada. O `A0` calcula a chave, o ARQC, o ARPC e o veredito duas vezes, com a derivação refeita. Não "simplificar".

⚠ **Os valores de ARQC são de duas fontes** (`pyemv` e jPOS, sem entradas em comum), em `vectors/emv/arqc.rsp`. Mexer em `fw/src/emv.c` exige mexer em `host/emv.py` e rodar `host/test_emv.py` (3,5 s).

⚠ **A 8.10 renumerou a Parte VIII do manual** (40–48 viraram 41–49), e o capítulo 8 ganhou a seção do CMAC e do HMAC (figuras 8.2 e 8.3; as antigas 8.2–8.4 são 8.4–8.6). O apêndice F é a referência dos programas: comando ou parâmetro novo num programa do usuário entra lá.

⚠ **A extração do CVV repete a do PVV** (`cvv_extrai()` e `pinv_pvv_extrai()`), de
propósito: generalizar mudaria código validado. Corrigir uma exige olhar a outra.

## Fase 9 — porta Ethernet (fechada em 2026-12-04)

Tudo em `doc/fase9-notas.md`; teoria no manual, seção 32; plano e decisões D1–D5
no `PLANO.md`. O `master` só recebe a fase por merge, se ela der certo.

- **9.1** PHY e diagnóstico sem CPU (`eth_diag.bit`): validada na placa.
- **9.2** MAC no SoC pelo XBUS: suíte completa sem `FAIL` (2026-12-01). Timing
  +0,400 ns, BRAM 44,5 de 50 (`doc/timing_fase9_2.txt`).
- **9.3** pilha uIP com 9 patches, `NET_SET`/`NET_READ` (`0x81`/`0x82`):
  provada no PC, por fuzzing, no `tb_eth_tcp` e ✅ na placa em 2026-12-02
  (`ping`, eco TCP até 64 KB, 50 conexões, regressão com eco em paralelo).
  Produção `0.9.0` na placa (2026-12-02): `hsmtool build` CONFERE,
  `regressao.py` com 22 passos em 482 s. `scripts/pilha_tap.py`: PASS.
  ✅ Etapa completa.
- **9.4** ASCII pela rede (`fw/src/porta_host.c`), na produção: `tb_eth_host`
  PASS, e na placa `porta_rede.py` e `regressao.py --rede` PASS (2026-12-02).
  Log de 8 MB e firmware `0.9.1` na placa em 2026-12-03: `hsmtool build`
  CONFERE, `regressao.py --rede` PASS (295 s), timing +0,400 ns, BRAM 44,5.
  D4 (2026-12-03): o ASCII saiu da UART, que o recusa com `UNKNOWN_CMD`; os
  14 testbenches de porta host foram para a rede; `hsm_ponte.py` e
  `hsmhost.py --serial` saíram, e a rede é o padrão do `regressao.py`.
  Firmware `0.9.2` na placa: `hsmtool build` CONFERE, a UART recusa o `D0`
  em 3,7 ms, `regressao.py` PASS (23 passos, 306 s). O `tb_pin` caiu de 93
  para 26 min.
- **9.5** robustez: prazo de inatividade de 60 s na porta host (motivo 4,
  `, ociosa`), `tb_eth_robusto` (forjados, curtos, gigantes, rajada) e casos
  novos no `test_pilha.py` e no `porta_rede.py`. Firmware `0.9.3` na placa
  (2026-12-03): `hsmtool build` CONFERE, `porta_rede.py` e `regressao.py`
  PASS (407 s). ✅ Etapa completa.

✅ **Fase 9 fechada em 2026-12-04.** Suíte de 40 testbenches, 4 por vez, em
21 h 34, sem `FAIL`; `tb_ecdsa` 10 h 03, `tb_kek3` 9 h 49. `hsmtool build`
CONFERE; `regressao.py` com 23 passos em 429 s. Ver `doc/fase9-notas.md`,
"Fechamento da fase 9".

⚠ **O firmware de teste da rede ficou sem compilar da 9.4 ao fechamento**
(faltava o inicializador de `ocupado` em `fw/src/rede_eco.c`), porque só a
suíte completa o compila. Mexeu numa estrutura de `fw/include/`: compile
também as variantes, `make -C fw HSM_TESTE_ETH=1 image` e
`make -C fw HSM_TESTE_MR=1 image`, e depois a produção de novo.

⚠ **A porta host só aceita ASCII.** Opcode de console, LEN impossível, pedido
que não termina em 5 s, pedidos seguidos que não cabem e 60 s sem pedido
(com resposta pendente o relógio para) fecham a conexão. Abrir
e fechar entram no log (`0x0D`/`0x0E`, IP nos bytes 8 a 11, motivo no
argumento). Não afrouxar: a cerimônia e o `NET_SET` são só do console.

⚠ **Os prazos de 5 s e 60 s não se provam na simulação** (5 s simulados = cerca de 30 h):
`host/test_pilha.py` e `host/porta_rede.py` na placa. Mexeu em
`porta_host.c`: rode `host/test_pilha.py`.

⚠ **O log tem 8 MB, em `0x800000`, desde a 9.4** (decisão do usuário,
2026-12-02): com 64 KB, um comando em laço pela rede gastaria os setores do
log em cerca de 9 dias. O anel antigo (`0x410000`) só é lido no boot, para
continuar a numeração. O boot acha o fim por busca binária. Mexeu em
`audit_log.c`: rode `host/test_log.py` (1 s). O modelo de flash da
simulação cobre de 4 MB a 16 MB.

⚠ **DMEM: sobram cerca de 4,9 KB para a pilha de chamadas** desde a 9.4
(`bss` de 27 720 bytes). Buffer estático novo grande precisa de conta.

⚠ **O XBUS leva ao MAC e só a ele** (`rtl/soc/xbus_dec.v`): uma janela de 8 KB,
erro fora dela e em toda busca de instrução. O MAC não tem DMA: a CPU copia
cada quadro. Não afrouxar nenhuma das três: são o que impede a rede de alcançar
a DMEM ou de executar código. A DDR3 continua sem ligação.

⚠ **`third_party/uip` fica igual ao upstream.** Os patches estão em
`patches/uip/` e `scripts/uip-prep.sh` os aplica em `build/uip/`. Defeito novo
na pilha: patch novo, mais um caso em `host/test_pilha.py` que **falhe** com
`--sem-patch`. Mexeu na pilha: rode `host/test_pilha.py` e
`host/test_pilha.py --sem-patch` (2 s cada) antes de simular.

⚠ **A pilha só roda no firmware de teste** (`make -C fw HSM_TESTE_ETH=1
image`). O de produção carrega a configuração de rede no boot e não liga a
pilha. `sim.sh` escolhe a variante pela diretiva `sim-firmware:` e restaura a
produção depois: antes de um build de teste para a placa, gere a imagem de
teste de novo.

⚠ **Configuração de rede só pelo console**, e vale no próximo boot. Par A/B em
`0x402000`/`0x403000`; o `ZEROIZE` não a apaga. Não criar comando de rede pela
rede. Padrão: `10.10.10.10/24`, porta 1500, MAC `02:48:53:4D:00:01`; o PC de
bancada é `10.10.10.1` na `enp3s0`.

⚠ **O PHY real leva de 2 a 3 s para dar link; o modelo da simulação, ~140 ms.**
Espera calibrada na simulação fica curta na placa. Ver `doc/bancada.md`,
"Ethernet".

⚠ **Comando longo para a rede**: o laço principal atende um comando por vez, e
um `R0` (até 44 s) segura a pilha junto. Na placa, o eco em paralelo à
regressão estourou o prazo 11 vezes em 3 018, sem resposta errada.

⚠ **A pilha divide a CPU e a DMEM com as chaves**: risco aceito pelo usuário
(2026-11-30). Separar exige outro processador ou PMP
(`doc/ideia-processador-rede.md`).

## Fase 10 — rede de pagamentos (fechada em 2026-12-07)

✅ **Fase 10 fechada em 2026-12-07**, com o firmware `0.9.4`: suíte completa
sem `FAIL` (23 h 03), `regressao.py` PASS (540 s), inventário conferido e 21
de 21 cenários na placa. **Decisão do usuário:** o projeto, como está, serve
para estudar e treinar o funcionamento de um HSM. As falhas conhecidas (teste
de reinício do TRNG, registro de boot que faltou) ficam sem conserto. As
ideias de `doc/ideia-*.md` ficam para depois, só por decisão do usuário. Ver
`doc/fase10-notas.md`, "Fechamento da fase 10".

Tudo em `doc/fase10-notas.md`; teoria no manual, Parte IX (seções 50 a 55).
Nenhum firmware novo: a fase é Python em `app/`, com a placa como HSM das
três instituições ("on-us geral") e do servidor biométrico.

```bash
python3 app/cerimonia.py --confere      # o inventário, conferido pelo K2
python3 app/compra.py --cartao 9010 --valor 25.90
python3 app/saque.py --cartao 9010 --valor 20
python3 app/cenarios.py                 # 21 cenários na placa, ~5 min
python3 app/web.py                      # http://127.0.0.1:8010
```

⚠ **Não usar a placa (console nem porta host) enquanto o usuário faz uma
cerimônia.** Um `hsmtool audit` no meio de uma cerimônia misturou as respostas
na serial (2026-12-05). Cerimônia com botões é do usuário, num terminal de
verdade; `--refaz --so CHAVE...` refaz só as chaves listadas.

⚠ **`app/dados/` não vai para o repositório**: key blocks, componentes dos
envelopes, bases SQLite, carteira. Ela só vale sob a LMK em que foi feita
(`cerimonia.py` confere o KCV).

⚠ **Contar e lembrar são papéis das instituições, não do HSM**: contador de
KSN no adquirente, ATC, pedidos atendidos e contadores de PIN, CVV2 e
biometria no emissor. A primeira versão sem eles debitou duas vezes uma venda
digitada repetida.

⚠ **Os comandos de dados e de MAC aceitam até 160 bytes**
(`ASCII_DADOS_MAX`). Por isso o MAC das mensagens cobre uma lista de campos
(`MAC_CAMPOS`) e o resumo SHA-256 da captura, e não a mensagem inteira.
Aumentar o limite é mudança de firmware: decisão do usuário.

⚠ **A resposta do `C2` (dados em claro) não vai para a trilha nem para a
página** (`app/hsm.py`). O HSM não compara biometria, e não é para criar
comando que compare.

✅ **Etapa 10.7 (2026-12-09, depois do fechamento, pedido do usuário): o
concentrador dos ATMs e a troca de zona.** Comando ASCII novo **`C8`**
(tradução de dados: dois key blocks `D0`, AES ou 3DES, IV de cada lado),
firmware `0.9.5`. `tb_traduz` PASS (195 min); na placa `build` CONFERE,
`regressao.py` PASS (24 passos, 492 s), 21 de 21 cenários. No saque, o
concentrador (`app/concentrador.py`) faz `M2` (TAK), `P0` (TPK → ZPK_CE),
`C8` (TEK → ZEK_CE) e `M0` (ZAK_CE); o emissor faz `V6` com a ZPK_CE e `C8`
(ZEK_CE → ZEK_EB, AES). Manual seção 55.3; teste seção 43.14.

⚠ **O claro do `C8` só existe em `g_dclaro`, dentro de `keystore.c`**, como o
PIN do `P0` em `g_pin`. O tratador `h_c8()` nunca o recebe. `g_dclaro` entra
no `keystore_init()` e na prova de zeroização, e o despachante o apaga no fim
de todo comando (`keystore_dados_apaga()`). Não trocar por um `C2` + `C0` no
app: o claro passaria pelo programa do concentrador.

⚠ **O ATM completa a captura até múltiplo de 16 bytes**: o `C8` não muda o
tamanho, e a ZEK_EB é AES. `ASCII_DADOS_MAX` (160) não pode passar de
`KS_TRADUZ_MAX`: um `typedef` em `cmd_ascii.c` quebra o build.

## Depois da fase 10 — gerar componente (2026-12-14, branch `gera-componente`)

Item 9 de `doc/ideia-console-comercial.md`, a pedido do usuário. Comando de
console **`0x83 GEN_COMPONENT`** (`hsmtool comp-gen`): o HSM sorteia o
componente e devolve o componente e o KCV. Firmware `0.9.6`. Decisões do
usuário: saída pelo console, dual control a cada geração, componente de LMK
em `UNINITIALIZED` (`A` 32) e de chave de trabalho em `OPERATIONAL` (os
pares do `0x2C`). Teste: `tb_gera_comp`; na placa, duas recusas na
`regressao.py` e o `comp-gen` com os botões. `tb_gera_comp` PASS (3 h 19;
prazo interno de 3 s simulados: com 1 s, o autoteste de primeiro uso do 3DES
e do AES-128 esgotava o tempo). Na placa (2026-12-14): `build` CONFERE,
`regressao.py` PASS (26 passos, 494 s). Timing **+0,444 ns**, 0 critical
warnings. `comp-gen` com os botões, pelo usuário (2026-12-15): AES-256 e
3DES duplo gerados, KCV conferido no PC.

Desde 2026-12-18, a cerimônia da fase 10 (`app/cerimonia.py`) usa o `0x83`:
o HSM gera os dois componentes de cada chave, e cada chave pede quatro
autorizações (gerar e carregar, para cada custodiante). O `--laboratorio`,
sem botões, continua a sortear no PC. `--componentes CHAVE A B` forma a
chave com componentes de fora (outra instituição, gerador próprio): o HSM só
forma, com duas autorizações. Manual seção 51.3 e apêndice F.
✅ Na placa (2026-12-18, pelo usuário): `--refaz --so ZMK_AB ZPK_AB` com os
componentes gerados pelo HSM, KCV da ZMK_AB previsto e conferido (`30B00C`);
21 de 21 cenários.

⚠ **O dispositivo não guarda o componente que gerou.** Não acrescentar
memória de "componentes gerados" nem amarrar a carga à geração: o
custodiante carrega pelo `0x20`/`0x2C` como qualquer componente, e o KCV
igual é a conferência. O componente nunca entra no log (só o algoritmo).

## Bancada — leia `doc/bancada.md` antes de depurar hardware

**Grave na flash, não na SRAM:**

```bash
./scripts/program.sh flash     # persistente, e o modo certo aqui
```

⚠ **A configuração por JTAG NÃO aplica a inicialização das Block RAMs nesta
bancada.** É de lá que a IMEM do NEORV32 tira o código. Carregado por JTAG:
`Done = 1`, MMCM travado, e a CPU não executa uma instrução — GPIO mudo,
UART muda, heartbeat piscando (porque flip-flop é configurado certo).
Carregado pela flash: `ping`, `version` e `dna` respondem. Mesmo bitstream,
medido nos dois caminhos com `rtl/diag/`.

⚠ **`Done = 1` prova que a sequência de configuração terminou, NÃO que o
dispositivo funciona.** Já custou duas sessões, por duas causas diferentes.

**Existe um bitstream de diagnóstico sem CPU nenhuma** — use-o *antes* de
suspeitar de RTL, síntese ou timing:

```bash
vivado -mode batch -source scripts/build-diag.tcl
BIT=build/hsm_diag.bit ./scripts/program.sh flash
```

Ele pisca D1, faz luz corrida em D2–D5, transmite
`HSM-DIAG nnnn Rrrrr Wwwww Zzzzzzzzz` e ecoa o que receber. `R`/`W` são os
placares do teste de Block RAM e `Z` deve ser `2345678B`.

Firmware que anuncia o boot: `make -C fw HSM_DIAG=1 image`. **Não é build de
produção** — o dispositivo de produção é mudo até ser perguntado.

Discriminadores de falha, medição de VCCINT/temperatura pelo XADC e as
armadilhas de `grep` sobre `openFPGALoader`: `doc/bancada.md`.

## Fase 1 — concluída

**Fase 1: os cinco entregáveis estão prontos e verificados.** MMCM 50→100 MHz,
reset síncrono, XDC com pinagem resolvida, SoC NEORV32 (submódulo v1.13.3)
com UART0/GPIO/debounce, firmware C com o protocolo de frames, e
`host/hsmtool.py`. Cinco testbenches RTL passam, incluindo `tb_uart_frame`
(PING→PONG a 115200 contra o firmware real na IMEM); no host, o selftest do
codec e o teste de transporte também. Síntese com 0 erros e 0 critical
warnings.

**Validado em hardware (2026-07-31).** Bitstream gravado por JTAG, D1 a 1 Hz,
D2 aceso, `ping` → `PONG` em 4,4 ms. Critério de aceitação fechado: 10.000
pings, **0 erros**, mediana 4,36 ms e máximo 6,50 ms contra o limite de 50 ms.

Sobra da Fase 1 apenas `GET_DNA`, que depende do CFS e chega com a Fase 2.

⚠ **Duas `/dev/ttyUSB*` com o gravador ligado.** O adaptador JTAG é um FT232H
e também cria porta serial, normalmente em `ttyUSB0` — *antes* da placa. O
`hsmtool.py` escolhe por VID:PID (CP2102 = `10c4:ea60`); ao usar `--port` na
mão, conferir qual é qual.

**Pontos de atenção** — detalhes em `doc/fase1-notas.md`:

- Folga de timing em **+0,637 ns** (Fmax ≈ 107 MHz). Já caiu duas vezes; os
  cores de cripto da Fase 2 vão apertar mais.
- `BOOT_MODE_SELECT = 2`: a IMEM é **ROM**, então trocar firmware exige
  regerar o bitstream. Em compensação a memória de código não é gravável em
  tempo de execução.
- `GET_DNA` responde `STATUS_NOT_IMPLEMENTED`: o `DNA_PORT` precisa de um
  registrador no CFS, que só chega na Fase 2.

Toolchain do firmware (Debian/Ubuntu) — **dois** pacotes, o compilador
sozinho não basta:

```bash
sudo apt install -y gcc-riscv64-unknown-elf picolibc-riscv64-unknown-elf
make -C fw image        # -> fw/neorv32_imem_image.vhd, exigido pelo build
```

Ver `PLANO.md` §2 para os critérios de aceitação restantes.

## Cores externos

NEORV32 é submódulo em `third_party/neorv32`, **fixado na tag v1.13.3**.
Configuração do processador toda em `rtl/soc/neorv32_wrapper.vhd`, que é
código nosso — inclusive a lista do que está deliberadamente desligado (OCD,
caches, XBUS) e por quê.

Clone novo precisa de `git submodule update --init --recursive`.

**Nunca editar `third_party/` direto.** Uma edição lá não é guardada em lugar
nenhum deste repositório, é descartada em silêncio por `git submodule update`,
e quebra a procedência: o pin continua dizendo `v1.13.3` enquanto o bitstream
contém outra coisa. Ordem para mudar código de terceiros:

1. Configuração (generic no wrapper) — resolve quase sempre
2. Ponto de extensão projetado — **usado**: `rtl/crypto/neorv32_cfs.vhd`
   substitui o CFS do NEORV32 pela lista de arquivos do build, sem patch
3. Patch em `patches/`, aplicado pelo build — **usado**: dois patches de
   retimagem no `sha256_core` (`patches/sha256/`), sem os quais o design não
   fecha 100 MHz. Aplicados por `scripts/apply-patches.sh` sobre uma cópia
   em `build/patched/`, nunca dentro do submódulo
4. Fork + repontar o submódulo — **só** com patch que precise persistir ou
   rebase recorrente. Não forkar por precaução: fork cria obrigação de rebase
   e apodrece

Espelho offline dos cores: `./scripts/mirror-deps.sh` (tarball reproduzível +
SHA-256). Cobre disponibilidade, que é o que o pin por SHA não garante.

## Pinagem — resolvida, com fonte

Os pinos do XDC **não são mais TODO**. Vieram do projeto irmão
`~/Projetos/MSXInArt/msxinart`, que roda na mesma placa, e boa parte foi
verificada em hardware lá. Esquemáticos em `doc/datasheets/`, XDCs oficiais da
QMTECH em `doc/qmtech_official_xdc/`, decisões e procedência em `doc/pinout.md`.

Resumo: clock N11 · reset B7 (SW1) · UART T15/T14 (CP2102, mesma USB) · dual
control M6/P6 (SW2/SW5) · LEDs R6/T5/R7/T7/R8 · 7-seg 3 dígitos.
**Botões e LEDs são ativos em nível baixo.**

Cuidado herdado: `LED.xdc` e `key.xdc` oficiais são do core board **sem**
daughterboard — usam E6/K5, que com a daughterboard montada são CLK e MOSI do
microSD. Não copiar sem ler `doc/pinout.md`.

## Coisas que faltam e que você não deve inventar

Nada de pinagem: LEDs, 7 segmentos e ordem dos botões foram todos
verificados em hardware. Ver `doc/pinout.md`.

- Vetores KAT **já estão em `vectors/`**, com URL e SHA-256 em
  `vectors/MANIFEST.txt` — AES, SHA-256, HMAC, CMAC e CTR_DRBG. Para
  qualquer algoritmo novo, buscar na fonte oficial e registrar o hash.
  Nunca escrever vetor "de memória": é o que sustenta a regra nº 5.
