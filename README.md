# hsm-a7

HSM educacional em FPGA (Artix-7 XC7A35T, QMTECH). Projeto **didatico**:
o objetivo e entender como um HSM funciona construindo um de brinquedo.

**Este dispositivo nao e um HSM.** Sem malha antitamper, sem involucro com
deteccao de violacao, sem RNG certificado, sem validacao FIPS/PCI. Nenhuma chave de
producao entra aqui.

## Para aprender o assunto

**[`doc/hsm-a7-manual.pdf`](doc/hsm-a7-manual.pdf)**.

  I-II   como um HSM funciona: fronteira, hierarquia de chaves, cerimonia
         de LMK, key blocks, maquina de estados, aleatoriedade, self-test
  III    como HSMs sao atacados: ataques de API, canais laterais, injecao
         de falha, antitamper
  IV     certificacao: FIPS 140-3, PCI, Common Criteria
  V      cada peca deste projeto e o que ela e num HSM real
  VI     as funcoes, fase a fase, ate a fase 9 (a porta Ethernet)
  VII    criptografia de pagamento: PIN blocks ISO 9564 (formatos 0, 1, 3
         e 4), traducao de PIN, PVV e IBM 3624, decimalizacao, DUKPT TDES
         e AES, DES e 3DES -- e o que o equipamento faz deste dominio
  VIII   como o equipamento e testado: o que cada teste prova, o que nao
         prova, e a matematica por tras

Fonte do manual em [`doc/manual/`](doc/manual/) (Markdown); o PDF sai de
`./scripts/mkpdf.sh`. Roteiro de leitura completo em
[`doc/README.md`](doc/README.md).

Antes de mexer no codigo, leia **PLANO.md** -- em especial a secao 0
(restricoes invioláveis: nada de eFUSE, nunca).

Estado, por fase (detalhes em `doc/faseN-notas.md`):

| Fase | Conteudo | Estado |
|---|---|---|
| 1 | SoC NEORV32, UART, protocolo de frames | validada em hardware |
| 2 | AES, SHA, TRNG com health tests, CTR_DRBG, POST | validada em hardware |
| 3 | key store, cerimonia de LMK, key block X9.143, zeroize | validada em hardware |
| 4 | flash como memoria segura, log de auditoria | validada em hardware |
| 5 | porta host ASCII, troca de chaves sob KEK | validada em hardware |
| 6 | sensores, perda de lock, glitch, dupla execucao, BBRAM | validada em hardware |
| 7 | RSA-2048 e ECDSA P-256 | validada em hardware |
| 8 | criptografia de pagamento: 3DES, PIN, CVV, DUKPT, ARQC | fechada em 2026-11-28 |
| 9 | porta Ethernet: MAC no SoC, pilha uIP, configuracao de rede | em andamento, no branch `ethernet` |

O POST roda a cada boot; falha leva o dispositivo a `TAMPERED`, e a partir
dai ele so responde ao que explica por que. Nenhum comando aceita chave em
claro: as chaves de trabalho viajam como key blocks sob a LMK.

Documentacao do codigo: `doc/codigo-host.md` (Python) e
`doc/codigo-firmware.md` (C).

⚠ **Grave na flash, nao na SRAM** -- `./scripts/program.sh flash`. Nesta
bancada a configuracao por JTAG **nao aplica a inicializacao das Block
RAMs**, e e dela que a IMEM tira o codigo. Ver `doc/bancada.md`.

## Dependencias

O core NEORV32 e um submodulo fixado na tag v1.13.3:

```bash
git clone --recurse-submodules <url>
# ou, num clone que ja existe:
git submodule update --init --recursive
```

Toolchain do firmware (Debian/Ubuntu) -- sao dois pacotes, o compilador
sozinho nao traz biblioteca C:

```bash
sudo apt install -y gcc-riscv64-unknown-elf picolibc-riscv64-unknown-elf
sudo apt install -y python3-serial          # CLI do host
sudo apt install -y python3-scapy clang     # testes da pilha TCP/IP (fase 9)
```

Vivado 2026.1 (o xsim tambem e usado na simulacao, por causa das unisims e
do VHDL do NEORV32).

## Construindo

```bash
source /opt/AMD/2026.1/Vivado/settings64.sh

./scripts/sim.sh                 # todos os testbenches implementados
./scripts/sim.sh tb_uart_frame   # um so

make -C fw image                 # o build da FPGA depende desta imagem
vivado -mode batch -source scripts/build.tcl
```

⚠ **`sim.sh` recompila o firmware sozinho** quando o C esta mais novo que
`fw/neorv32_imem_image.vhd`. Ate isso existir, editar C e simular validava o
binario ANTERIOR -- descoberto quando uma sabotagem deliberada do codigo
passou na simulacao, porque o codigo sabotado nunca chegou a ser compilado.

⚠ **A suite completa passa de 24 h**, com 3 testbenches por vez. A UART
simulada ciclo a ciclo domina o tempo: cada frame de key block custa ~13 ms
de tempo simulado. Os tempos de cada um ficam em `build/sim/tempos.csv`.

## Host

```bash
python3 host/hsmtool.py selftest        # sem placa: codec do protocolo
python3 host/test_hsmtool.py            # sem placa: transporte
python3 host/test_tr31.py               # sem placa: key block X9.143

python3 host/hsmtool.py ping            # com placa (115200 8N1)
python3 host/hsmtool.py version
python3 host/hsmtool.py dna             # identidade do die (57 bits)
python3 host/hsmtool.py bench -n 10000  # criterio de aceitacao da fase 1

python3 host/hsmtool.py lmk-status      # cerimonia de LMK (fase 3)
python3 host/hsmtool.py lmk-load 0 --random
python3 host/hsmtool.py activate
python3 host/hsmtool.py kcv C0 C1 C2  # confere os KCVs no PC, sem placa

# depois de OPERATIONAL, nenhum destes pede botao -- e esse e o ponto
python3 host/hsmtool.py gen-key --uso D0 --modo B --exp E
python3 host/hsmtool.py export-key 1
python3 host/hsmtool.py import-key <bloco>
python3 host/hsmtool.py key-info 1
python3 host/hsmtool.py keycycle --lmk <hex>   # o Python confere o firmware
python3 host/hsmtool.py zeroize         # APAGA tudo (dual control)

python3 host/hsmtool.py net-show        # configuracao de rede (fase 9)
python3 host/hsmtool.py net-set --ip 10.10.10.20 --porta 1600
python3 host/test_pilha.py              # sem placa: a pilha TCP/IP
```

⚠ **Aperte os dois botoes e olhe o display**: o ponto decimal acende
enquanto o dual control esta satisfeito. E o jeito mais rapido de saber
quais sao os botoes, e de conferir que o proximo comando sera autorizado
antes de gasta-lo.

⚠ A cerimonia exige **dual control**: os dois botoes (o 2o e o 5o) segurados
no instante em que o comando chega, e um aperto **novo** a cada componente
-- segurar os dois o tempo todo carrega um, nao tres. O `hsmtool.py` pede o
gesto e espera o Enter; se vier `STATUS_NOT_AUTHORIZED`, e porque os botoes
nao estavam apertados, e essa recusa e a prova de que o mecanismo existe.

Desde a fase 4 a LMK **sobrevive ao desligamento**: fica na flash, tratada
como memoria segura por decisao didatica (`doc/fase4-notas.md`). Ligou, o
dispositivo volta ao estado em que estava.

O dispositivo e mudo ate ser perguntado: terminal aberto nao mostra nada, e
isso e o comportamento correto.

Nada vai para a placa sem passar antes no testbench. Ver `CLAUDE.md`.

## Licenca

Codigo e documentacao deste projeto: **Apache License 2.0** (ver `LICENSE`).

Escolhida pela concessao expressa de patente da secao 3 -- nao porque haja
patente envolvida (nao ha: AES, SHA-256, HMAC, CMAC e CTR_DRBG sao normas
livres de royalties, e as patentes de DES expiraram nos anos 1990), mas
porque deixar isso por escrito custa nada.

**Codigo de terceiros nao e redistribuido aqui.** NEORV32, AES, SHA-256,
verilog-ethernet e uIP entram como submodulos apontando para o upstream, sob
BSD-3, BSD-2 e MIT. Ver
`NOTICE` e **[`THIRD-PARTY.md`](THIRD-PARTY.md)**, que tambem registra a
situacao de patente de cada algoritmo e por que implementar uma norma nao
infringe o direito autoral do documento dela.
