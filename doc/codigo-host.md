# O código do lado do host (Python)

Guia de leitura de `host/`, para quem quer entender como o computador conversa
com o HSM. Atualizado na fase 5 (2026-11-02).

```
host/
  hsmtool.py       o CONSOLE: protocolo binário, transporte e um subcomando
                   para cada comando do dispositivo
  hsmhost.py       a porta HOST (fase 5): command set ASCII, key block no
                   comando
  hsm_ponte.py     ponte TCP <-> UART da porta host; repassa sem entender
  tr31.py          key block ANSI X9.143 (TR-31 versões D e B), segunda implementação
  test_hsmtool.py  testes do transporte, sem placa (pty + dispositivo falso)
  test_tr31.py     testes do key block, sem placa
  audit.py         placeholder; a leitura do log está em `hsmtool.py audit`
```

Dependências: `pyserial` para falar com a placa e `cryptography` para o
`tr31.py`. Nada mais.

---

## 1. A regra que organiza tudo: o host está FORA

O host fica **fora da fronteira criptográfica**. Ele nunca deveria ver chave
em claro: recebe handles, KCVs, criptogramas, key blocks embrulhados e o log.
Se um subcomando do `hsmtool` imprimir material de chave, o defeito está no
comando, não no script.

O projeto é um brinquedo de bancada, e há **três exceções conscientes**, todas
marcadas no código:

| Exceção | Por que existe |
|---|---|
| `lmk-load --random` e `comp-load --random` | geram o componente no host e o mostram na tela. Num HSM comercial cada custodiante traz o seu; aqui não há custodiante. |
| `keycycle --lmk` | precisa da LMK para que o Python **confira** o firmware com uma implementação independente. |
| `tr31.py` inteiro | sabe embrulhar e desembrulhar, e para isso recebe a chave que embrulha. Existe para validar o C, não para produção. |

---

## 2. `hsmtool.py`, de baixo para cima

O arquivo tem quatro camadas, nesta ordem.

### 2.1 Codec: montar e validar frames, sem porta serial

```
pedido    LEN(2) | CMD(1)    | PAYLOAD | CRC32(4)
resposta  LEN(2) | STATUS(1) | PAYLOAD | CRC32(4)
```

Tudo big-endian. `LEN` conta só `CMD`/`STATUS` + payload. O CRC32 cobre todos
os bytes menos os quatro dele, com o polinômio IEEE 802.3 refletido, que é
exatamente o `zlib.crc32`.

- `build_request(opcode, payload)` monta um pedido e recusa payload acima de
  512 bytes.
- `parse_response(frame)` valida comprimento e CRC e devolve
  `(status, payload)`. Levanta `CrcError` ou `ProtocolError`.

Essa camada não importa `serial`, e é de propósito: assim ela pode ser testada
sozinha. O `hsmtool.py selftest` a confere contra **vetores fixos**, bytes
que bateram com três implementações independentes (o firmware em C, o
testbench em Verilog e o `zlib`). Se os vetores fossem gerados pelo próprio
módulo, o teste só provaria que o código concorda consigo mesmo.

### 2.2 Transporte: a porta serial

- `default_port()` escolhe a porta **pelo VID:PID** do CP2102 (`10c4:ea60`),
  não pela ordem alfabética. Com o gravador ligado existem duas
  `/dev/ttyUSB*`, e a primeira costuma ser o FT232H do JTAG. Escolher pelo
  nome acerta o cabo errado e dá um timeout sem explicação.
- `HsmClient` abre a porta a 115200 baud. O dispositivo de produção é **mudo
  até ser perguntado**, então não há banner a descartar; mesmo assim a
  entrada é limpa uma vez, por causa de sobras de sessões interrompidas.
- `transact(opcode, payload)` envia, lê os 2 bytes de `LEN`, lê o resto e
  devolve `(status, payload)`. **Não limpa a entrada antes de enviar**: byte
  inesperado na linha é sintoma de dessincronização, e escondê-lo tornaria
  sem valor o teste de 10 000 pings.
- `command(...)` faz o mesmo, mas levanta `HsmError` se o status não for OK.
  Quase todos os subcomandos usam este.
- `resync()` espera mais que o timeout entre bytes do firmware (250 ms), para
  que **os dois lados** abandonem o frame parcial, e só então descarta a
  entrada.

### 2.3 Os subcomandos

Cada subcomando é uma função `cmd_<nome>(client, args)`, registrada no
dicionário `handlers` dentro de `main()`. Os grupos:

| Grupo | Subcomandos | Comandos do dispositivo |
|---|---|---|
| Identidade e diagnóstico | `ping`, `version`, `dna`, `bench`, `post` | `0x01`, `0x02`, `0x03`, `0x15` |
| Funções públicas | `sha256`, `random` | `0x12`, `0x14` |
| Cerimônia da LMK | `lmk-status`, `lmk-load`, `activate` | `0x21`, `0x20`, `0x26` |
| Chaves | `gen-key`, `export-key`, `import-key`, `key-info`, `delete-key`, `comp-load` | `0x22`–`0x25`, `0x2B`, `0x2C` |
| Uso de chave | `encrypt`, `decrypt`, `mac`, `mac-verify` | `0x27`–`0x2A` |
| Fase 4 | `audit` | `0x2D` |
| Fase 6 | `env` | `0x2E` |
| Fase 9 | `net-set`, `net-show` | `0x81`, `0x82` |
| Destruição | `zeroize` | `0x2F` |
| Bancada | `keycycle`, `raw` | vários |
| Sem placa | `selftest`, `kcv` | nenhum |

Pontos que valem uma leitura no código:

- **`_pede_dual_control()`** não autoriza nada. Ela só pede ao operador que
  segure os dois botões e tecle Enter. **O host não tem como provar dual
  control**: quem decide é o firmware, que lê os botões. Se eles não estiverem
  apertados quando o frame chegar, a resposta é `NOT_AUTHORIZED`, e essa
  recusa é a única prova de que o dual control existe de verdade.
- **`kcv`** é a conta do custodiante, feita no PC e sem placa: o KCV de
  cada componente e o do XOR deles (`--mostra` imprime a chave montada).
  Serve para conferir o que `lmk-load`/`comp-load` e `lmk-status`
  mostraram, e para obter a LMK que o `hsmhost.py confere --lmk` pede.
- **`lmk-load --random`** usa `os.urandom` e não o `RANDOM` do dispositivo.
  Um componente gerado pelo próprio módulo que vai guardá-lo não é split
  knowledge: o módulo saberia os três.
- **`mac-verify`** não recebe a tag de volta. O dispositivo compara em tempo
  constante e devolve um bit, no status `MAC_INVALID`.
- **`audit`** pede o log em blocos de até 16 registros e segue o campo
  `continuar` até alcançar `proximo`. Um resultado `PENDENTE` é um comando
  que começou e não terminou. Os registros de boot (`BOOT`) mostram se o
  POST passou, se a flash respondeu e se o registro persistente foi
  restaurado.
- **`net-set`** monta os 14 bytes (`net_empacota()`) e só confere a forma:
  a regra de quais endereços são possíveis é do firmware (`redecfg_valida()`).
  Ele mostra o `net-show` em seguida, e o `net-show` avisa quando a
  configuração gravada difere da que está em vigor, porque a nova só vale no
  próximo boot.
- **`bench`** é o critério de aceitação da fase 1: 10 000 pings, nenhum erro,
  nenhum acima de 50 ms.

### 2.4 `keycycle`: o Python conferindo o C

É o teste mais importante que roda contra a placa. Com a LMK em mãos (só num
brinquedo), ele:

1. manda o dispositivo gerar uma chave e a exporta **N vezes**. O Python
   desembrulha cada bloco com o `tr31.py`, confere que a chave dentro tem o
   KCV do slot e que os N blocos são todos diferentes (o enchimento é
   aleatório; blocos repetidos denunciariam a mesma chave);
2. embrulha no Python N chaves que ele mesmo escolheu, importa no
   dispositivo e exige o KCV que o Python calculou;
3. troca um bit de cada bloco e exige recusa;
4. apaga o slot a cada volta, e por isso chega aos 100.

Sem a etapa 2, o acordo seria de mão única: o C poderia errar do mesmo jeito
nas duas direções e ainda concordar consigo mesmo.

O KCV do lado do host vem de `_kcv_local()`, com o AES da biblioteca
`cryptography`. Comparar o KCV do dispositivo com outro KCV do dispositivo não
provaria nada.

---

## 3. `tr31.py`: a segunda implementação do key block

O formato X9.143 versão D está escrito **duas vezes**: em C, em
`fw/src/tr31.c`, dentro da fronteira, e aqui. A menor divergência na leitura
da norma aparece como MAC inválido, que é a forma mais barata de aprender um
formato binário.

```
cabeçalho(16 ASCII) || hex(corpo cifrado) || hex(MAC de 16 bytes)

corpo em claro = comprimento da chave em bits (2) || chave || enchimento aleatório
```

As funções, na ordem em que um bloco é feito:

- `deriva_subchaves(kbpk)` gera **KBEK** (cifra) e **KBAK** (MAC) por CMAC,
  com propósitos diferentes (`0x0000` e `0x0001`). Com a mesma chave para as
  duas funções, um oráculo de MAC seria um oráculo de cifra.
- `monta_cabecalho(...)` e `_valida_campos(...)` cuidam dos 16 caracteres do
  cabeçalho. ⚠ Os modos de uso aceitos têm de ser **os mesmos do C**; se só um
  lado aceitar um valor, um bloco legítimo é recusado de um lado e aceito do
  outro.
- `embrulha(kbpk, chave, ...)`: o MAC é calculado sobre **cabeçalho + corpo
  em claro**, e **o próprio MAC vira o IV** do AES-CBC que cifra o corpo.
- `desembrulha(kbpk, bloco)` decifra, recalcula o MAC e compara em tempo
  constante (`_iguais`). Em qualquer erro levanta **uma única** exceção,
  `Tr31Erro`; distinguir "MAC errado" de "enchimento errado" seria o oráculo
  de padding clássico.

A biblioteca `cryptography` é usada **de propósito**, em vez de reaproveitar
algo do firmware: se as duas implementações compartilhassem o AES,
concordariam num erro do AES sem nunca discordar.

---

## 4. Os testes que rodam sem placa

```bash
python3 host/hsmtool.py selftest    # codec: vetores fixos, CRC e LEN recusados
python3 host/test_hsmtool.py        # transporte
python3 host/test_tr31.py           # key block
python3 host/test_tr31b.py          # key block versão B (KEK 3DES)
python3 host/test_cmac_tdes.py      # CMAC-TDES, vetores do NIST
python3 host/test_dukpt.py          # DUKPT TDES e AES, valores publicados
python3 host/test_retail_mac.py     # retail MAC e 3DES-CBC, duas fontes e o NIST
python3 host/test_emv.py            # ARQC e ARPC, duas fontes
python3 host/test_log.py            # log de auditoria: anel de 8 MB, boot, migração
python3 host/test_pilha.py          # pilha TCP/IP do firmware, contra o scapy
python3 host/test_pilha.py --sem-patch   # a uIP original: os ataques TEM de pegar
python3 host/fuzz_pilha.py -t 600   # fuzzing da pilha (clang, libFuzzer)
```

- **`test_pilha.py`** compila `fw/src/rede.c`, `rede_eco.c`, `redecfg.c` e a
  uIP com os patches para o PC (`host/pilha/pc.c`), com AddressSanitizer e
  UBSan, e conduz a pilha quadro a quadro. O `scapy` monta os quadros e
  confere as respostas. Também roda `host/pilha/test_redecfg.c`, as regras
  do `NET_SET`. Com `--sem-patch`, os casos de ataque têm de falhar: um caso
  que passa sem o patch não testa nada. Desde a etapa 9.4, roda também a
  porta host (`fw/src/porta_host.c`) sobre a mesma pilha, com um despachante
  ASCII de mentira em `pc.c`: 10 casos de enquadramento, recusa, prazo e log.
- **`test_log.py`** compila `fw/src/audit_log.c` com `host/log/test_log.c`,
  uma flash de mentira com as regras da NOR (gravar só desce bits, apagar
  volta a `0xFF`), e conta os apagamentos por setor. Prova o que a simulação
  não alcança: uma volta e meia do anel de 8 MB com boots no caminho, as
  bordas dos setores, a energia caindo depois de apagar o setor 0 na
  virada, e a migração do anel antigo. Leva cerca de 1 s.
- **`fuzz_pilha.py`** compila `host/pilha/fuzz.c` com o libFuzzer. Cada
  entrada é uma sessão de vários quadros. Corpus em `build/fuzz_pilha/corpus`,
  achados em `build/fuzz_pilha/achados/`. Defeito achado vira patch em
  `patches/uip/` e caso fixo no `test_pilha.py`.
- **`scripts/pilha_tap.py`** (com `sudo`) liga a mesma pilha a uma interface
  tap e a confere contra o TCP do Linux.
- **`porta_rede.py [--tcp IP:PORTA]`** confere, na placa, o que fecha a
  conexão da porta host (opcode de console, LEN impossível) e o prazo de 5 s
  do pedido incompleto, que a simulação não alcança. Leva cerca de 6 s.

- **`test_hsmtool.py`** liga o cliente a um **pty** e põe do outro lado um
  `FakeDevice`, um dispositivo mínimo em Python que responde certo ou com
  defeitos escolhidos: mudo, CRC errado ou frame cortado. Ele prova que o
  cliente se comporta quando a linha se comporta mal. **Não** prova acordo
  com o firmware; quem prova isso é o `tb_uart_frame`, que roda o firmware de
  verdade em simulação.
- **`test_tr31.py`** prova quatro coisas:
  1. um bloco de **terceiros** (procedência em `vectors/MANIFEST.txt`; não é
     do CAVP) desembrulha na chave certa;
  2. ida e volta;
  3. um bit trocado em **qualquer** das posições do bloco é recusado. É este
     teste que pega uma implementação que esqueceu de pôr o cabeçalho no MAC;
  4. KBEK ≠ KBAK.

---

## 5. A porta host: `hsmhost.py` e `hsm_ponte.py` (fase 5)

Desde a fase 5 o dispositivo tem dois papéis na mesma UART:

| | Ferramenta | Protocolo | Para quê |
|---|---|---|---|
| **console** | `hsmtool.py` | binário com CRC | cerimônia, estado, diagnóstico, log, slots |
| **host** | `hsmhost.py` | ASCII, sem sessão | gerar chave, cifrar, MAC — com o **key block no comando** |

Na porta host o dispositivo não guarda a chave de ninguém. O `gen` devolve o
key block sob a LMK, e é o **host** que o guarda (aqui, quem chamou o script)
e o manda de volta em cada `encrypt`, `mac` etc. Formato e erros:
`doc/fase5-notas.md`.

- **`hsm_ponte.py`** escuta em TCP (`127.0.0.1:1500`) e repassa cada mensagem
  à UART com o mesmo `LEN` de 2 bytes. **Não interpreta nada**: quem entende o
  ASCII é o firmware, dentro da fronteira. A única coisa que ela recusa é uma
  mensagem cujo primeiro byte faria o dispositivo lê-la como frame binário do
  console — a ponte é a porta host e não deixa o console passar por ela.
- **`hsmhost.py`** fala com a ponte (`--tcp`, o padrão) ou direto com a serial
  (`--serial`, com `--porta` opcional). As camadas são as mesmas do `hsmtool`: codec (`monta`,
  `analisa`), transporte (`Tcp`, `Serial`) e os comandos (`Host`).
- **`hsmhost.py export KEK BLOCO`** / **`import KEK BLOCO`** são o `K4` e o
  `K6`: a troca de chave com outra instituição sob uma KEK de uso `K0`.
- **`hsmhost.py confere --lmk`** é o equivalente do `keycycle` para a porta
  host: gera blocos pelo dispositivo, abre-os com o `tr31.py` e refaz AES-CBC
  e CMAC com a biblioteca `cryptography`, e também manda blocos feitos pelo
  **Python** para o dispositivo usar. Desde o `K4`/`K6` o Python também faz
  o papel da **outra instituição**: abre a KEK com a LMK, abre o que o `K4`
  exportou e embrulha uma chave sob a KEK para o `K6` importar, e cobra as
  recusas (`10`, `11`, `12`, `13`), inclusive as do `uso`: KEK que não cifra
  nem autentica, `D0` que não autentica, `M0` que não cifra. Precisa da LMK — o brinquedo aparecendo,
  como no `keycycle`.
- **`hsmhost.py rsa-verify N E DIGEST S`** é o `R4` (fase 7): verificar uma
  assinatura RSA-2048 PKCS#1 v1.5. Só dados públicos, sem key block, e a
  resposta é o código de erro. **`rsa-cavp`** lê os vetores SHA-256 de
  `vectors/rsa/SigGen15_186-3.rsp` e cobra, para cada um, que a assinatura
  válida seja aceita e a mesma com um bit trocado, recusada.
- **`hsmhost.py rsa-gen [--exp E|N|S]`** é o `R0`: o dispositivo gera um par
  RSA-2048 e devolve o key block da chave privada, o `n` e o `e`. Espera até
  120 s, porque a busca de primos leva dezenas de segundos.
- **`hsmhost.py rsa-sign BLOCO DIGEST`** é o `R2`: assina o digest SHA-256 com
  a chave do bloco e devolve a assinatura.
- **`hsmhost.py rsa-confere [-n N]`** gera `N` pares com `R0` (padrão 3). Para
  cada par, assina três digests com `R2`, confere cada assinatura no Python
  com o `n` e o `e` devolvidos, e confere no `R4`.
- **`rsa-cavp --lmk LMK`** também embrulha a chave do KeyGen do CAVP sob a LMK
  e cobra o `R2` contra a assinatura calculada no Python. Precisa da LMK.

- **`hsmhost.py ecdsa-gen`**, **`ecdsa-sign BLOCO DIGEST`** e
  **`ecdsa-verify QX QY DIGEST R S`** são o `E0`, o `E2` e o `E4`: ECDSA sobre
  a curva P-256.
- **`hsmhost.py ecdsa-confere [-n N]`** gera `N` pares com `E0`. Para cada
  par, assina três digests com `E2`, confere cada assinatura no Python só com
  a chave pública, cobra que o `r` não se repita, e confere no `E4` que a
  assinatura vale e que a adulterada não vale.
- **`hsmhost.py ecdsa-cavp`** roda no `E4` os vetores de SigVer e de PKV do
  CAVP. Com `--lmk LMK`, embrulha chaves do SigGen do CAVP sob a LMK e cobra
  o `E2`.
- A conferência de ECDSA no `hsmhost.py` é feita com inteiros do Python
  (`ec_soma`, `ec_mult`, `ecdsa_confere_py`). É a segunda implementação, e não
  usa nada do firmware.
- **`host/test_ecc.py`** não fala com a placa. Ele compila o `ecc.c` do
  firmware com `gcc`, liga a um modelo em C do coprocessador e roda os 52
  vetores de P-256 do CAVP, os escalares de borda e os casos de exceção.
  Precisa de `gcc`; com a biblioteca `cryptography`, faz também a conferência
  cruzada.

- **`host/des.py`** é o DES e o 3DES em Python, com as tabelas da FIPS 46-3:
  ECB, CBC, paridade e KCV. É a segunda implementação; a primeira é
  `fw/src/des.c`.
- **`host/test_des.py`** roda os 1000 vetores do NIST em `vectors/tdes/` e
  compara o `des.py` com a biblioteca `cryptography`.
- **`hsmhost.py gen --alg T2`** (ou `T3`) gera uma chave 3DES com o `K0`.
- **`hsmhost.py tdes-confere --lmk LMK [-n N]`** gera chaves 3DES duplas e
  triplas, abre os blocos com a LMK e confere tamanho, paridade e KCV, a
  exportação sob uma KEK AES e as recusas.
- **`hsmtool.py build`** identifica o firmware gravado: mostra a versão e o
  SHA-256 da memória de código que o equipamento calcula, e o compara com o de
  `fw/elf.bin`. Sai com erro se não conferir.
- **`host/pkcs8.py`** monta e lê a chave privada em PKCS#8 com a biblioteca
  `cryptography`. É o conteúdo do key block de chave RSA e de ECDSA.
- **`host/test_pkcs8.py`** compila `fw/src/pkcs8.c` com `gcc` e o confronta com
  a biblioteca, nos dois sentidos.
- **`hsmhost.py pkcs8-confere --lmk LMK [-n N]`** prova a interoperabilidade na
  placa: chave gerada no equipamento e usada pela biblioteca, e o contrário.
- **`host/pinblock.py`** é o PIN block em Python, nos formatos 4 (AES) e 0
  (3DES, com o `host/des.py`): os campos, a cifra e a decifração. Faz o papel
  do terminal e o do destino nos testes.
- **`hsmhost.py pin-traduz ORIGEM DESTINO PAN BLOCO [--formatos XY]`** manda um
  `P0`. `XY` é o formato de origem e o de destino, `4` ou `0`; o padrão é `44`.
- **`hsmhost.py pin-confere --lmk LMK [-n N]`** gera chaves de PIN AES e 3DES,
  cifra um PIN no Python, traduz com `P0` e abre o resultado no Python. No
  formato 0 o bloco de saída é previsível, e o teste o compara inteiro. Cobra
  também as recusas: bloco, PAN e chave trocados, chave que não é de PIN, e
  chave de algoritmo diferente do formato.
- **`host/test_pinblock.py`** não fala com a placa. Confere o Python contra os
  valores de terceiros dos dois formatos, compila `fw/src/pinblock.c` com
  `gcc` para comparar a forma dos campos e as conversões, e mede o que o
  veredito do formato 0 revela a quem altera o PAN (manual, seção 34.3).

- **`host/pinverif.py`** é a verificação de PIN em Python: o método do offset,
  o PVV e o MAC da tabela de decimalização autorizada. Faz o papel do emissor
  nos testes. Calcula com a chave de verificação e com a LMK em claro.
- **`hsmtool.py tabela-autoriza TABELA KCV`** pede ao console o MAC de uma
  tabela de decimalização para a chave de verificação `V1` daquele KCV. Exige
  os dois botões. Mostra o bloco de 32 caracteres que os comandos `V0` e `V2`
  pedem, e que só vale com aquela chave.
- **`hsmhost.py pinv-confere --lmk LMK [-n N] [--tabela BLOCO --kcv KCV]`** gera chaves
  de PIN e de verificação, cifra um PIN no Python e pede `V0`, `V2`, `V4` e
  `V6`. Confere o offset e o PVV com o `pinverif.py`, troca cada dígito para
  cobrar a recusa, e cobra os erros `17`, `11` e `14`, inclusive a tabela
  autorizada para outra chave. O MAC da tabela é calculado no Python, com a
  LMK e o KCV.
- **`host/test_pinverif.py`** não fala com a placa. Confere o Python contra os
  24 valores de terceiros e compila `fw/src/pinverif.c` com `gcc` para
  comparar as contas (manual, seção 43.3).

- **`host/cvv.py`** é o CVV em Python: monta a entrada, faz a cifra (DES sob
  `A`, XOR, 3DES sob `A` e `B`) e extrai os 3 dígitos. O mesmo método dá o
  CVV, o CVV2 (`000`) e o iCVV (`999`). Calcula com a chave em claro.
- **`hsmhost.py cvv-confere --lmk LMK [-n N]`** gera uma chave `C0` por volta,
  pede `W0` nos três códigos de um cartão inventado e confere com o `cvv.py`,
  troca cada dígito para cobrar a recusa do `W2`, e cobra os erros `11` e `16`.
- **`host/test_cvv.py`** não fala com a placa. Confere o Python contra os 7
  valores de terceiros, e o KCV das chaves do jPOS; compila `fw/src/cvv.c` com
  `gcc` para comparar a montagem da entrada e a extração (manual, seção 43.4).

- **`host/tr31.py`, versão B** (etapa 8.7): o key block sob uma KBPK 3DES,
  com o 3DES e o CMAC da biblioteca `cryptography` (não o `des.py`, para a
  conferência valer contra o `des.c`). `embrulha(..., versao="B")`;
  `desembrulha()` lê a versão do bloco.
- **`hsmtool.py comp-load --alg T2|T3`** monta uma chave 3DES por componentes
  de 16 ou 24 bytes, e **`hsmtool.py kcv --tdes`** faz no PC a conta do KCV
  3DES de cada componente e da chave montada.
- **`hsmhost.py tdes-confere`** passou a conferir a KEK 3DES: `K4` e `K6` em
  bloco versão B, abertos e fechados pelo Python, e as recusas da regra de
  força nos dois sentidos.
- **`host/test_cmac_tdes.py`** e **`host/test_tr31b.py`** não falam com a
  placa. O primeiro confere o CMAC-TDES do firmware (compilado com `gcc`) e o
  da `cryptography` contra os 192 vetores do NIST. O segundo confere a versão
  B: os 6 blocos de terceiros, o C contra o Python com o mesmo enchimento, e
  um bit trocado em cada posição (manual, seção 43.7).

- **`host/dukpt.py`** (etapa 8.8a) é o DUKPT TDES em Python: `ipek()`,
  `chave_transacao()`, `chave_pin()`, `cifra_pin()` e `ksn_valido()`. O DES é
  o da biblioteca `cryptography`, e não o `des.py`, para a conferência valer
  contra o `des.c`. Faz o papel do terminal: o HSM só faz o lado do
  adquirente. Desde a etapa 8.8b tem também o DUKPT AES (X9.24-3):
  `aes_ik()`, `aes_chave_transacao()`, `aes_chave_pin()` e
  `aes_ksn_valido()`, com a função de derivação única da norma.
  Desde a etapa 8.9b, o MAC e os dados: `chave_uso()`, `mac()` e `dados()`
  no TDES, `aes_chave_uso()`, `aes_mac()` e `aes_dados()` no AES, com as
  constantes `MAC_PEDIDO`, `MAC_RESPOSTA`, `DADOS_PEDIDO` e `DADOS_RESPOSTA`.
- **`hsmhost.py dukpt-confere --lmk LMK [-n N]`** leva a BDK do anexo A.4 da
  X9.24-1 ao equipamento por `K6` e exige o PIN e a IPEK publicados. Depois,
  a cada volta, gera uma BDK, simula um terminal, pede o `P2` para chaves de
  zona 3DES e AES e o `I0` sob KEKs AES e 3DES, e cobra as recusas `11`,
  `13`, `14` e `16`. `--modo X` entrou no `hsmtool.py comp-load`. A parte AES
  (etapa 8.8b) leva as BDKs AES-128 e AES-256 publicadas por `K6`, exige a IK
  e o PIN dos PIN blocks publicados, e a cada volta usa uma das quatro
  combinações de BDK e chave de trabalho (16 ou 32 bytes). Cobra também a
  recusa de uma chave AES-128 que não é BDK. `--alg A128` entrou no
  `comp-load`. Desde a etapa 8.9b, o `dukpt-confere` exige os MACs e os dados
  publicados das duas fontes no `M4`, `M6`, `C4` e `C6`, e os confere a
  cada volta, em TDES e em AES, contra o `dukpt.py`.
- **`host/test_dukpt.py`** não fala com a placa. Confere o Python e o C do
  firmware (compilado com `gcc`) contra a IPEK e as 34 transações do anexo,
  e os dois entre si em 300 casos ao acaso (manual, seção 43.8). Na parte
  AES, confere o `aes128.c` contra os 568 vetores ECB de 128 bits do CAVP, e
  o Python e o C contra os valores publicados da X9.24-3 e entre si em 400
  casos (seção 43.9). No PC, o coprocessador é trocado pela OpenSSL; o teste
  precisa da `libcrypto`. Desde a etapa 8.9b, confere também os 63 valores de MAC e de
  dados das duas fontes, e o C contra o Python ao acaso (seção 43.11).

- **`host/mac_tdes.py`** (etapa 8.9a) é o retail MAC (ISO/IEC 9797-1,
  algoritmo 3) e o 3DES-CBC de dados em Python: `retail_mac()`, `preenche()`
  e `cbc()`. O DES é o da biblioteca `cryptography`, pela mesma razão do
  `dukpt.py`. O `hsmhost.py` ganhou `rmac=(preenchimento, tamanho)` em
  `mac()` e `mac_verifica()`, e o `tdes-confere` passou a conferir, com
  chave 3DES, o `C0`/`C2` e o retail MAC do `M0`/`M2` contra este módulo, e
  as recusas: chave tripla, mensagem vazia, preenchimento 3, tamanho 5,
  modo `G` no `M2`, chave `D0` no `M0` e chave `M` no `C0`.
- **`host/test_retail_mac.py`** não fala com a placa. Confere o Python contra
  os 6 valores de terceiros e o 3DES-CBC contra os MMT do NIST, e o C do
  firmware (`mac_tdes.c` com o `des.c`, compilados com `gcc`) contra os
  valores e contra o Python em 2 000 casos ao acaso e em todo tamanho de 1 a
  40 bytes (manual, seção 43.10). Leva menos de 1 s.

- **`host/emv.py`** (etapa 8.10) é o ARQC e o ARPC do EMV em Python:
  `mk_opcao_a()`, `csk()`, `chave_ac()`, `criptograma()`, `arpc1()` e
  `arpc2()`. Faz também o papel do CHIP de teste (`gera_arqc()`): nos testes,
  o cartão é este programa, com uma MK derivada de uma IMK de teste. O DES é
  o da biblioteca `cryptography`, e o retail MAC é o de `mac_tdes.py`.
- **`hsmhost.py arqc-confere --lmk LMK [-n N]`** leva ao equipamento, por
  `K6`, as IMKs das duas fontes e exige o veredito e o ARPC publicados nos
  casos que trazem o ATC. Em cada volta, gera uma IMK no HSM, abre-a com a
  LMK, calcula o ARQC em Python e o confere no `A0`, nos dois esquemas e nos
  dois preenchimentos, com os métodos 0, 1 e 2; troca um bit do ARQC, do ATC
  e dos dados; e confere a MK do `A2` sob uma KEK AES e uma 3DES. No fim, as
  recusas.
- **`host/test_emv.py`** não fala com a placa. Confere o Python e o C do
  firmware (`emv.c` com `des.c` e `mac_tdes.c`, compilados com `gcc`)
  contra os 18 casos de terceiros, e os dois entre si em 500 casos ao acaso
  (manual, seção 43.12). Leva cerca de 3 s.

- **`host/regressao.py --lmk LMK [--rapido] [--rede [IP:PORTA]]`** é a
  regressão na placa. Com `--rede` (etapa 9.4), os comandos ASCII vão pela
  Ethernet direto à placa, o `porta_rede.py` entra como passo, e o console
  fica na serial. Roda o
  `ping`, o `post`, os sensores, todos os `confere`, os vetores do CAVP e o
  log, e dá um veredito. Leva cerca de 5 minutos; com `--rapido`, menos de 1.
  Exige a placa em `OPERATIONAL`. Não substitui a simulação: ver "Quanto
  simular antes de gravar a placa", no `CLAUDE.md`.

⚠ **Só um processo abre a serial.** Com a ponte rodando, o `hsmtool` não
consegue falar com o console. É a consequência prática de console e host
dividirem a UART; para a cerimônia, pare a ponte.

---

## 6. `glitch.py`: varredura do injetor de falha (fase 6)

Só funciona com o bitstream de ataque na placa, e só se fala com ele pela serial
comum. Para cada atraso, arma o injetor com um frame `0xF7` (que o firmware recusa
com `UNKNOWN_CMD`, e quem lê é o injetor), manda o comando alvo e classifica a
resposta. Os alvos são `selftest`, `encrypt` e `mac-verify`.

| Classe | Significado |
|---|---|
| `ok` | respondeu certo |
| `detectou` | o dispositivo recusou; o detalhe traz o status |
| `ERRADO` | sucesso com resultado errado: a falha passou |
| `ERRADO-crc` | idem, com CRC errado |
| `crc-so` | só o CRC saiu errado, com os dados certos |
| `mudo` | não respondeu; a placa é reconfigurada da flash |
| `lixo` | frame inválido |

No alvo `encrypt` a resposta é lida crua: o CRC é do transporte, não controle de
segurança, e um frame com CRC errado também precisa ser classificado. A referência
vem do próprio dispositivo, numa execução sem pulso armado.

---

## 7. `puf.py`: medidas do RO-PUF (fase 6)

Só funciona com `build/puf/hsm_puf.bit` na placa. O hardware só conta: `ler` e
`termica` gravam as contagens em CSV, e `analisa`, `deriva`, `compara` e `corretor`
trabalham sobre os arquivos, sem placa. Formar bits é conta sobre a mesma medida, e
por isso três pareamentos saem de uma varredura. Resultados em
`doc/puf_resultados.md`.

---

## 8. Como acrescentar um subcomando

1. a constante `CMD_<NOME>`, copiando o valor de `fw/include/cmd.h`;
2. o nome do status novo em `STATUS_NAMES`, se houver;
3. `cmd_<nome>(client, args)`, conferindo o **comprimento** do payload de
   resposta antes de interpretá-lo;
4. o `sub.add_parser(...)` em `main()` e a entrada no dicionário `handlers`;
5. uma linha no docstring do topo do arquivo, que serve de ajuda rápida.

E a pergunta de sempre: **isto faz chave em claro aparecer aqui?** Se fizer, o
comando está errado.
