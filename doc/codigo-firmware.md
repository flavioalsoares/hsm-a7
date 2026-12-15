# O código do firmware (C)

Guia de leitura de `fw/`, o programa que roda no processador NEORV32 dentro do
FPGA. Atualizado na fase 5 (2026-11-02).

O firmware é **C99, sem alocação dinâmica e sem libc de verdade**. Tudo é
estático e cabe em duas memórias internas do FPGA: 32 KB de código (IMEM) e
16 KB de dados (DMEM). As duas são Block RAM, e é isso que a regra nº 2 do
projeto chama de "chaves só em BRAM".

```
fw/
  Makefile            usa a infraestrutura do NEORV32; `make image` gera a IMEM
  include/            um .h por módulo, com o contrato e as decisões de projeto
  src/                a implementação
  neorv32_imem_image.vhd   o binário, em VHDL, embutido no bitstream
```

⚠ **O firmware é ROM.** `BOOT_MODE_SELECT = 2`: o código vai dentro do
bitstream, e trocar o firmware exige regerar o bitstream. É o que impede
alguém com acesso à UART de reprogramar o dispositivo e contornar a fronteira
inteira.

---

## 1. Como ler este código

**Os comentários dos `.h` são a documentação principal.** Cada arquivo abre
com o bloco `FRONTEIRA:`, dizendo se ele está dentro ou fora da fronteira
criptográfica e se toca material de chave. As decisões de projeto, com o
porquê, estão nos cabeçalhos, não neste guia. Este guia é o mapa.

A convenção mais importante: **toda função que toca chave diz de que lado
da fronteira opera**, e buffers sensíveis são limpos com `wipe()`, que o
compilador não consegue eliminar (ver §6).

---

## 2. O caminho de um comando, do pino ao handler

```
UART -> cmd_poll() -> rx_byte() -> dispatch() -> log -> estado -> handler -> log -> send_frame()
```

1. **`main.c`** prepara o hardware, roda o POST, restaura o estado da flash e
   entra no laço principal: `cmd_poll()`, `dualctl_poll()`,
   `painel_atualiza()`. Não há interrupção. O caminho de comando é síncrono e
   de passo único, mais fácil de auditar que um handler de IRQ mexendo nos
   mesmos buffers.
2. **`cmd.c`, `rx_byte()`** monta o frame byte a byte numa máquina de
   estados. Se passarem 250 ms sem byte novo, abandona o frame parcial. Sem
   isso, um único byte perdido deixaria o dispositivo mudo para sempre.
3. **`dispatch()`** confere o CRC32 e procura o opcode na tabela `g_cmds[]`.
   Cada linha tem quatro campos:

   ```c
   { CMD_GEN_KEY, ST_OPER, h_gen_key, L },
   //  opcode     estados  handler    entra no log?
   ```

4. **Log de auditoria (fase 4)**: se a linha é `L`, o registro vai para a
   flash **antes** de qualquer outra coisa, inclusive antes de checar o
   estado, porque a tentativa fora de hora também é evento. Se não der para
   gravar, o comando não executa (`LOG_FAIL`), com a exceção do `ZEROIZE`.
5. **Máscara de estados**: se o estado atual não está na máscara, a resposta
   é `WRONG_STATE` e o handler nem é chamado.
6. **O handler** recebe `(in, in_len, out, &out_len)` e devolve um status.
7. O **resultado** é programado no registro do log, a resposta sai, e os três
   buffers (`g_rx`, `g_tx`, `g_out`) são zerados. Eles carregam componentes
   de LMK e key blocks.

⚠ **Dual control não está na tabela.** A máscara responde "em que estado";
quem autoriza é checado **dentro** do handler, que pode recusar sem gastar o
aperto do botão.

### Fase 5: a mesma UART, dois protocolos

```
rx_byte() -- corpo completo -- 1º byte '0'..'~' ? --> dispatch_ascii() -> ascii_despacha()
                                     senão      --> RX_CRC -> dispatch()
```

O protocolo binário acima é o **console**. A partir da fase 5 a UART também
recebe mensagens **ASCII da porta host** (`doc/fase5-notas.md`). As duas
começam com o mesmo `LEN` de 2 bytes; o que as separa é o primeiro byte do
corpo: imprimível de `'0'` a `'~'` é ASCII, e qualquer outro é opcode
binário. O ASCII não tem CRC, e a resposta volta com `LEN` e mais nada.

`cmd_ascii.c` tem a sua própria tabela e a mesma ordem: log antes, estado,
handler, resultado no log. Nenhum comando de cerimônia está nela.

---

## 3. Mapa dos módulos

### Infraestrutura

| Arquivo | O que faz |
|---|---|
| `main.c` | boot: UART, CFS presente, POST, flash, log, restauração, configuração de rede; o laço principal; o painel de 7 segmentos (2 bits de estado + 1 de dual control pelo GPIO). Com `HSM_TESTE_ETH`, chama `eth_teste_inicio()` antes do laço e `eth_teste_poll()` dentro dele |
| `cmd.c` / `cmd.h` | o protocolo de frames do **console**, a tabela de comandos e todos os handlers. `cmd.h` tem o formato de cada comando e o checklist de segurança dele |
| `cmd_ascii.c` / `cmd_ascii.h` | **fase 5**: a porta **host**, command set ASCII. Parser por cursor, tabela própria, e a chave de cada comando no slot efêmero |
| `state.c` | a máquina de estados `UNINITIALIZED → AUTHORIZED → OPERATIONAL`, mais `TAMPERED`, que é **absorvente**: de lá não se sai por software |
| `dualctl.c` | dual control pelos botões SW2 e SW5. `dualctl_autoriza()` **consome** a autorização; `dualctl_pronto()` é só consulta, para o ponto decimal |
| `wipe.c` | zeroização que o compilador não remove (§6) |

### Criptografia

| Arquivo | O que faz |
|---|---|
| `hsm_cfs.c` | driver do coprocessador no fabric. O hardware faz **um bloco** de AES-256 ECB e **um bloco** de compressão SHA-256; o resto é firmware |
| `aes_modos.c` | AES-CBC. **Não tem parâmetro de chave**: opera sobre a chave já carregada no coprocessador por quem tem direito a ela |
| `sha.c` | SHA-256 de mensagem (o padding do FIPS 180-4 é feito aqui) e HMAC-SHA-256, que hoje só o POST usa (o comando `HMAC` com chave em claro foi removido na fase 3) |
| `cmac.c` | CMAC-AES-256 (SP 800-38B), com verificação em tempo constante |
| `drbg.c` | CTR_DRBG com AES-256 (SP 800-90A), semeado pela fonte de entropia do fabric depois dos health tests. Toda chave gerada sai daqui |
| `kat.c` | o POST: vetores oficiais de AES, SHA, HMAC, CMAC e DRBG, testes de partida da fonte de entropia e testes de função crítica do key store e do key block. Devolve uma máscara de 16 bits, um bit por teste; o RSA é o nono (`0x100`) |

### Chaves

| Arquivo | O que faz |
|---|---|
| `keystore.c` | **o arquivo mais sensível.** Os 16 slots, o slot efêmero da porta host, a LMK, o acumulador de componentes, e as áreas de passagem: o PIN entre o `P0` abrir e fechar (`g_pin`) e os dados entre o `C8` abrir e fechar (`g_dclaro`, `keystore_dados_abre()`/`_fecha()`). O tipo que contém chave (`slot_t`) nem aparece no `.h`: nada fora deste arquivo consegue declarar uma variável com chave |
| `tr31.c` | key block X9.143 versão D: derivação de KBEK/KBAK por CMAC, embrulhar e desembrulhar. Desde a etapa 8.7, também a versão B (KBPK 3DES), em funções próprias: `tr31b_deriva()`, `tr31b_embrulha()`, `tr31b_desembrulha()` e o autoteste `tr31b_selftest()`. A versão esperada vem de quem chama. A segunda implementação está em `host/tr31.py` |

### Fase 4: persistência

| Arquivo | O que faz |
|---|---|
| `flash.c` | driver SPI da MT25QL128. **Recusa qualquer escrita abaixo de 4 MB**, onde está o bitstream |
| `persist.c` | o registro persistente: LMK, estado e slots embrulhados, em duas cópias (A/B) com contador e CRC |
| `audit_log.c` | o log de auditoria: registros de 16 bytes num anel de 8 MB (64 KB até a etapa 9.4), gravados antes de executar |

---

### Fase 6: ambiente

| Arquivo | O que faz |
|---|---|
| `ambiente.c` | responde a sensor fora da faixa e a perda de lock: apaga, registra, vai para `TAMPERED`. Chamado no boot, antes de restaurar da flash, e no laço principal |
| `state.c` | além da máquina de estados, guarda o flag de erro grave (`erro_grave_marca()`, `erro_grave_ativo()`): marcado quando a dupla execução discorda, vale até o próximo boot e não apaga chave nenhuma |

### Fase 8: criptografia de pagamento

| Arquivo | O que faz |
|---|---|
| `des.c` | DES e 3DES (TDEA) em software, direto da FIPS 46-3: uma rotina de permutação de bits, as tabelas da norma, o escalonamento de chave, a operação cifra-decifra-cifra e o CBC. Também a paridade das chaves e a recusa de chaves fracas. É o motor legado das funções de pagamento; o coprocessador continua só com AES-256. `tdes_ctx_comum()` é o único contexto do firmware |
| `pkcs8.c` | a chave privada RSA-2048 e a P-256 em PKCS#8, DER: é o conteúdo do key block de uma chave assimétrica. Um escritor e um leitor de DER mínimos, e estritos. Calcula o expoente privado `d` ao montar. Só bytes, sem coprocessador |
| `pinblock.c` | a forma do PIN block ISO 9564-1, formatos 0 e 4: monta o campo do PAN de cada formato, confere o campo do PIN e converte entre a forma do formato 0 e a do formato 4, sem desvio pelo valor. Não tem chave nem cifra. Dentro do key store o PIN fica sempre na forma do formato 4. A cifra e o campo do PIN em claro ficam em `keystore.c` (`keystore_pin_abre()`, `keystore_pin_fecha()`) |
| `pinverif.c` | as contas da verificação de PIN que não têm chave: decimalização, soma e subtração do offset módulo 10, montagem do bloco de entrada do PVV e extração do PVV. O PIN natural e o resultado da cifra são segredo, e as funções escolhem por máscara. A cifra fica em `keystore.c` (`keystore_pin_offset()`, `keystore_pin_pvv()`), junto com o MAC da tabela de decimalização, amarrado ao KCV da chave de verificação (`keystore_tabela_autoriza()`; a conferência fica dentro de `keystore_pin_offset()`, contra o KCV da chave do slot) |
| `cmac_tdes.c` | CMAC sobre 3DES (SP 800-38B, bloco de 64 bits): deriva as subchaves e autentica o key block versão B, sob uma KEK 3DES. Usa o motor de `des.c`, sem coprocessador, e por isso compila no PC (`host/test_cmac_tdes.py`). A KEK 3DES no key store: `keystore_kek_deriva()` devolve o tamanho das subchaves (32 = versão D, 16/24 = versão B), e `keystore_kek_transporta()` é a regra de força, usada pelo `K4` e pelo `K6` |
| `dukpt.c` | DUKPT TDES (ANSI X9.24-1, etapa 8.8a), sem política: a IPEK da BDK e do KSN, a chave de transação pelo processo não reversível, a variante de PIN, a validade do KSN (contador diferente de zero, no máximo 10 bits 1) e o autoteste `dukpt_selftest()`, que roda no KAT do 3DES. Usa o motor de `des.c` e compila no PC (`host/test_dukpt.py`). Só `keystore.c` o chama: `keystore_dukpt_pin_abre()` abre o PIN block do terminal e deixa o PIN em `g_pin`, como no `P0`; `keystore_dukpt_ipek()` deriva a IPEK duas vezes e a embrulha sob a KEK. Os comandos são o `P2` e o `I0`, em `cmd_ascii.c`. Desde a etapa 8.8b, também o DUKPT AES (X9.24-3): a IK, a chave de transação e a chave de PIN pela função de derivação da norma, com BDK e chave de trabalho de 16 ou 32 bytes, e o autoteste `dukpt_aes_selftest()` (bit `0x1000`, primeiro uso). Com chave de 16 bytes usa o `aes128.c`; com 32, o coprocessador. Desde a etapa 8.9b, as chaves de MAC e de dados da transação: `dukpt_tdes_chave_uso()` (a variante de cada uso e, nas de dados, a função de mão única) e `dukpt_aes_chave_uso()` (usos 2000, 2001, 3000, 3001), e o CMAC e o AES-CBC com chave de 16 ou 32 bytes (`dukpt_aes_cmac()`, `dukpt_aes_cbc()`). O key store as usa em `keystore_dukpt_mac()` e `keystore_dukpt_dados()`, com a conta feita duas vezes; os comandos são `M4`, `M6`, `C4` e `C6` |
| `mac_tdes.c` | retail MAC (ISO/IEC 9797-1, algoritmo 3; X9.19), etapa 8.9a, sem política: `retail_mac()` recebe a chave dupla, o preenchimento (1 ou 2) e a mensagem, e devolve os 8 bytes. A cadeia em DES de `K` (o motor de 3DES com `K ‖ K`), o último bloco em 3DES de `K ‖ K'`; usa o contexto comum e o apaga. Só `keystore.c` (`keystore_retail_mac()`, que confere uso, comprimento e modo, calcula duas vezes e compara) e o KAT do 3DES o chamam. O 3DES-CBC de dados é `keystore_tdes_cbc_confere()`, sobre o `tdes_cbc()` do `des.c`. Compila no PC (`host/test_retail_mac.py`) |
| `emv.c` | ARQC e ARPC do EMV (etapa 8.10), sem política: a MK do cartão pela Opção A (`emv_mk_opcao_a()`), a chave de sessão comum (`emv_csk()`), o criptograma pelo retail MAC (`emv_criptograma()`), o ARPC pelos métodos 1 e 2 (`emv_arpc1()`, `emv_arpc2()`) e o autoteste `emv_selftest()`, que roda no KAT do 3DES. Não há função que gere ARQC para um chip. Usa o motor de `des.c` e o `mac_tdes.c`, e compila no PC (`host/test_emv.py`). Só `keystore.c` o chama: `keystore_emv_arqc()` confere o ARQC e gera o ARPC, com tudo calculado duas vezes, e `keystore_emv_mk()` embrulha a MK do cartão sob a KEK. A IMK é uso `E0`, modo `X`, 3DES duplo. Os comandos são o `A0` e o `A2`, em `cmd_ascii.c` |
| `aes128.c` | AES-128 em software (FIPS 197), etapa 8.8b, só para o DUKPT AES: o coprocessador faz só AES-256. Caixas S calculadas da definição por um script. `aes128_ctx_comum()` é o único contexto (176 bytes), apagado depois de cada uso. O key store só aceita chave AES-128 como BDK (uso `B0`, modo `X`), e calcula o KCV dela com este motor. Conferido no PC contra os 568 vetores ECB de 128 bits do CAVP (`host/test_dukpt.py`) |
| `cvv.c` | as contas do CVV que não têm chave: a montagem dos 16 bytes de entrada (PAN, validade, código de serviço) e a extração dos 3 dígitos, por máscara, como a do PVV. A cifra fica em `keystore.c` (`keystore_cvv()`), que exige uso `C0`, 3DES duplo, e confere o modo |

### Fase 9: rede

| Arquivo | O que faz |
|---|---|
| `eth.c` | driver do MAC Ethernet, pelo XBUS em `0xF0000000`. Copia cada quadro com load e store: o MAC não tem DMA. `eth_envia()` espera a transmissão anterior com limite (`TX_ESPERA_MAX`), e não trava sem link. Só o firmware de teste o chama; o ligador o descarta da produção |
| `rede.c` | liga a uIP ao driver: lê o quadro, entrega à pilha, envia a resposta e roda os temporizadores (`rede_inicio()`, `rede_poll()`). Guarda a fila de saída até a confirmação, porque a uIP não guarda cópia do que enviou: quem retransmite é a aplicação |
| `rede_neorv32.c` | o que a pilha pede da plataforma: `clock_time()` em ms, do CLINT, e bytes aleatórios do DRBG (`rede_aleatorio()`), para o número de sequência inicial do TCP |
| `rede_eco.c` | o serviço de eco na porta TCP, só no firmware de teste |
| `porta_host.c` | a porta host (etapa 9.4), na produção: monta o pedido LEN(2) + mensagem a partir dos segmentos, entrega ao `ascii_despacha()` (por `porta_host_executa()`, em `cmd.c`) e põe a resposta inteira na fila. Só ASCII; opcode de console, LEN impossível, prazo de 5 s, excesso e 60 s sem pedido (etapa 9.5; o relógio para com resposta pendente) fecham a conexão. Abrir e fechar vão para o log com o IP. Não usa nada do NEORV32 |
| `redecfg.c` | a configuração de rede (D5): par A/B próprio em `0x402000` e `0x403000`, pela `flash.c`; `redecfg_valida()` tem as regras do `NET_SET`; `redecfg_vigor()` dá a configuração carregada no boot. O `ZEROIZE` não a apaga. Na produção, a configuração em vigor liga a porta host (`porta_host.c`) |
| `eth_teste.c` | o firmware de teste da rede (`make HSM_TESTE_ETH=1`): confere o ID do MAC e o decodificador pela CPU (exceção de leitura, de escrita e de busca), espera o link até 5 s e liga a pilha com o eco, mesmo sem link |
| `fw/include/uip-conf.h` | a configuração da uIP: uma conexão, uma porta, buffer de 1514 bytes, sem UDP, sem remontagem de fragmentos |

A uIP fica em `third_party/uip`, igual ao upstream. `scripts/uip-prep.sh`
copia para `build/uip/` e aplica os nove patches de `patches/uip/`. O
firmware compila a cópia, nunca o submódulo.

### Fase 7: assimétrico

| Arquivo | O que faz |
|---|---|
| `ecc.c` | ECDSA sobre a curva P-256, no mesmo coprocessador, com 256 bits. Multiplicação de ponto pela escada de Montgomery com Z comum, em tempo constante; assinatura com `k` do DRBG, verificada com `Q` antes de sair; verificação com validação da chave pública; geração de chave (FIPS 186-5, A.2.2). Os elementos do corpo ficam em C, em palavras de 32 bits |
| `mont.c` | o coprocessador de Montgomery visto do firmware: `mont_prepara()` programa o módulo e deixa `R²` e 1 nos registradores; `mont_escada()` é a exponenciação em tempo constante. Usado pelo RSA e pelo ECDSA |
| `bn.c` | aritmética de números grandes em bytes: soma, subtração, comparação e as versões modulares em tempo constante |
| `fw/teste/ecc_nativo.c` | **não é firmware**: liga `ecc.c`, `mont.c` e `bn.c` a um modelo em C do coprocessador, para o PC. Quem o usa é `host/test_ecc.py` |
| `rsa.c` | RSA-2048 sobre o produto de Montgomery do coprocessador. Verificação PKCS#1 v1.5, assinatura por CRT com a escada de Montgomery, e geração de chave (FIPS 186-5, A.1.3). Toda multiplicação modular é do coprocessador; em C ficam soma, subtração, comparação e enchimento. A assinatura é verificada antes de sair |

## 4. As portas do key store

A API de `keystore.h` é **assimétrica de propósito**, e é o desenho que mais
vale entender:

| Função | Devolve chave? | Quem chama |
|---|---|---|
| `keystore_usa_aes(h, modo)` | **não**: carrega no coprocessador, depois de checar `uso` (`D0`) e `modo` do slot | `ENCRYPT`, `DECRYPT` |
| `keystore_cbc_confere(h, ...)` | **não**: cifra ou decifra duas vezes, recarregando a chave antes de cada execução, e compara. Discordou: apaga a saída e marca erro grave | `ENCRYPT`, `DECRYPT`, `C0`, `C2` |
| `keystore_cmac(h, ...)` / `keystore_cmac_verifica(...)` | **não**: calcula dentro de `keystore.c`, duas vezes, depois de checar `uso` (família `M`) e `modo` | `MAC_GENERATE`, `MAC_VERIFY` |
| `lmk_deriva_kb(kbek, kbak)` | só as **subchaves derivadas**, nunca a LMK | `EXPORT_KEY`, `IMPORT_KEY` |
| `keystore_exporta(h, out)` | **sim**, e recusa `exportabilidade = 'N'` | só `EXPORT_KEY` |
| `keystore_registro_monta(...)` | o registro persistente, com a LMK em claro e os slots **embrulhados** | só `persist.c` (fase 4) |
| `keystore_efemera(...)` | **não**: instala a chave de um key block no slot efêmero, e ela é usada pelas funções acima com `KS_HANDLE_EFEMERA` | só `cmd_ascii.c` (fase 5) |
| `keystore_kek_deriva(h, modo, kbek, kbak)` | só as **subchaves derivadas** da KEK do slot, e só se o uso for `K0` e o `modo` permitir | `K4`, `K6` (fase 5) |
| `keystore_embrulha_kek(h, kbek, kbak, ...)` | **não**: devolve a chave **já embrulhada** sob a KEK, e recusa `'N'` pela mesma `exportavel()` de `keystore_exporta()` | só `K4` |
| `keystore_embrulha_lmk(h, ...)` | **não**: embrulha sob a LMK, derivando as subchaves por dentro; não é exportar, e não checa `'N'` | só `K6` |
| `keystore_rsa_abre(bloco, n)` | **não**: abre um key block RSA (`S0`/`R`/`S`) num buffer próprio de `keystore.c`, apagado com o slot efêmero | só `R2` (fase 7) |
| `keystore_rsa_assina(digest, sig)` | **não**: devolve a assinatura, já verificada com `e` | só `R2` |
| `keystore_rsa_gera(exp, ...)` | **não**: gera o par, faz o PCT e devolve a chave privada **já embrulhada** sob a LMK, mais o `n` | só `R0` |
| `keystore_ec_abre(bloco, n)` | **não**: abre um key block de ECDSA (`S0`/`E`/`S`) na mesma área da chave RSA | só `E2` |
| `keystore_ec_assina(digest, sig)` | **não**: devolve `r` e `s`, já verificados com `Q` | só `E2` |
| `keystore_ec_gera(exp, ...)` | **não**: gera o par, assina e verifica com ele, e devolve a chave privada **já embrulhada** sob a LMK, mais `Q` | só `E0` |
| `comp_gera(alg, n, comp, kcv)` | **sim, um componente novo**, e é a função do comando: o custodiante o recebe pelo console. Não é chave guardada: o acumulador e os slots não mudam, e o componente só existe no buffer de resposta, que o despachante apaga | só `GEN_COMPONENT` (`0x83`) |

Um `keystore_get_key()` genérico transformaria cada checagem em convenção, e
convenção é o que se esquece no caminho raro. **Se um código novo precisar
da chave em claro, a pergunta certa não é "como faço isso funcionar", é "por
que este código precisa da chave?".**

Outros pontos do key store:

- **Modos de uso em dois grupos que não se cruzam**: cifra (`E`, `D`, `B`) e
  MAC (`G`, `V`, `C`), mais o `N`. Uma chave de cifra não autentica, e uma de
  MAC não cifra. A checagem mora no key store, num lugar só.
- **Handle 0 é inválido.** Os válidos vão de 1 a 16, para que um campo
  esquecido em zero não caia num slot por acidente.
- **O slot efêmero (handle 17, fase 5)** é o último elemento de `g_slots`.
  Os laços que listam, contam e persistem vão só até 16 e não o veem; o
  `keystore_init()` e a prova de zeroização varrem o vetor inteiro e o
  cobrem sem código novo. Ele só está ocupado **durante** um comando da porta
  host: `ascii_despacha()` o apaga no fim de todo comando, em qualquer
  desfecho, e `keystore_exporta()` o recusa.
- **A LMK fica fora do vetor de slots**: sem handle, e zeroizá-la apaga todos
  os slots junto.
- **LMK zerada é recusada** no terceiro componente (`lmk_componente()`
  devolve -2, o handler responde `BAD_PARAM`) e a cerimônia recomeça em 0
  de 3. Acontece quando o último componente é o XOR dos anteriores. LMK
  *fraca* não é checada: a qualidade do componente é do custodiante.
- **O KCV** (3 bytes de `AES(chave, bloco de zeros)`) é o único dado derivado
  de uma chave que sai da fronteira. É curto de propósito: basta para pegar
  um erro de digitação e não serve para atacar.

---

## 5. Fase 4: o que acontece na flash

```
0x000000  bitstream                intocável (flash.c recusa)
0x400000  registro persistente, A  4 KB
0x401000  registro persistente, B  4 KB
0x410000  log de auditoria antigo  64 KB (até a etapa 9.4; só lido no boot)
0x800000  log de auditoria         8 MB
```

**Por que a LMK está em claro na flash:** decisão de projeto educacional,
tomada por falta de um lugar seguro para guardá-la nesta placa. A explicação
completa está em `doc/fase4-notas.md`, na seção de abertura, e a regra nº 2
do `CLAUDE.md` foi reescrita para refleti-la.

### Boot (`main.c`)

```
flash_init()  -> confere o JEDEC ID (20 BA 18); sem ele, nada de flash
log_init()    -> acha o fim do log lendo o 1º registro de cada subsetor
kat_post()    -> POST
persist_restaura() -> LMK + estado + slots, da cópia válida mais nova
log_registra(BOOT) -> registro de boot: POST, flash, restauração
```

### Gravar (`persist_salva`)

1. `keystore_registro_monta()` escreve num buffer estático a LMK, o KCV dela e
   cada slot ocupado como `índice || key block`.
2. `persist.c` acrescenta o cabeçalho (`"HSM4"`, versão, estado, comprimento,
   contador) e o CRC32.
3. Apaga a **cópia mais velha**, grava e **lê de volta para conferir**.
4. Zera o buffer, que continha a LMK.

Quem chama, e o que faz se falhar: ver a tabela em `doc/fase4-notas.md`. O
princípio: **chave que o dispositivo diz ter guardado tem de estar
guardada**, e por isso `GEN_KEY` e similares desfazem o slot quando a flash
falha.

### O log (`audit_log.c`)

O registro vai para a flash com o resultado em `0xFF` ("pendente"). Depois do
handler, **só aquele byte** é programado. Não precisa apagar, porque flash só
desce bits. Um registro que ficou em `0xFF` é um comando que começou e não
terminou.

O registro `seq` mora na posição `seq % 524288`, então achar um registro
antigo é conta, não busca.

No boot, `fim_anel()` acha o setor mais novo por busca binária sobre o
primeiro registro de cada setor: 11 leituras para 2048 setores. Com o anel
novo vazio, a numeração continua depois da do anel antigo (`0x410000`), no
próximo múltiplo de 524 288. `log_pula()` deixa o `AUDIT_READ` atravessar
um setor sem registros da volta pedida de uma vez, em vez de registro a
registro. O teste no PC é `host/test_log.py`.

---

## 6. Zeroização: por que existe `wipe()`

```c
void wipe(void *p, size_t n)
{
    volatile uint8_t *q = (volatile uint8_t *)p;
    while (n--) { *q++ = 0u; }
    __asm__ __volatile__("" ::: "memory");
}
```

Um `memset` no fim de uma função, sobre um buffer que ninguém lê depois, é
**eliminado pelo compilador**: para ele, é escrita morta. O `volatile` obriga
cada escrita a acontecer, e a barreira impede que ela seja movida.

`wipe_padrao()` faz duas passadas, `0xAA` (metade dos bits em 1) e depois
zeros, e é usada nas zeroizações de verdade (`keystore_init()`). Depois dela,
`keystore_prova_zeroizacao()` relê a região inteira, também com `volatile`,
e exige zero em todo byte. Sem o `volatile`, o compilador "provaria" que
acabou de zerar e trocaria a varredura por `return 1`.

---

## 7. Como acrescentar um comando

A ordem do `CLAUDE.md`: **entrada na tabela, verificação de estado, teste.**

1. O opcode em `cmd.h`, com o formato e o **checklist**: em que estados, se
   exige dual control, o que vaza se chamado em laço, se respeita
   `exportabilidade`, se entra no log.
2. O handler em `cmd.c`. Ele confere `in_len` **antes** de ler o payload e,
   se exigir dual control, valida tudo **antes** de chamar
   `dualctl_autoriza()`, para que um erro do host não gaste o aperto do
   operador.
3. A linha em `g_cmds[]`, com a máscara de estados e `L` ou `I`.
4. O subcomando no `host/hsmtool.py`.
5. Um testbench em `sim/tb/` que o exercite pelo firmware real. É a regra nº 4:
   nada vai para a placa sem testbench passando.

Se o comando mexe em slot, ele chama `persist_salva()` e desfaz a mudança
quando a flash falha.

---

## 8. Compilar e testar

```bash
make -C fw image          # -> fw/neorv32_imem_image.vhd (exigido pelo build)
./scripts/sim.sh          # recompila o firmware sozinho se o C for mais novo
```

`scripts/sim.sh` roda o firmware de verdade, dentro do SoC simulado, contra
os testbenches. ⚠ Até 2026-08-29 ele não recompilava o firmware, e uma
sabotagem deliberada no C **passou** na simulação, porque o código sabotado
nunca chegou a ser compilado.

Toolchain: `gcc-riscv64-unknown-elf` **e** `picolibc-riscv64-unknown-elf`.
