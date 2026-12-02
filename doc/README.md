# Documentação — roteiro de leitura

Este é um projeto **didático**: o objetivo é entender como um HSM funciona
construindo um de brinquedo.

> **Este dispositivo não é um HSM.** Não há PUF, malha antitamper, invólucro
> com detecção de violação, RNG certificado nem validação FIPS/PCI. Nenhuma chave de produção
> entra aqui. O valor está em entender a arquitetura de dentro para fora.

## O manual

**[`hsm-a7-manual.pdf`](hsm-a7-manual.pdf)** — 228 páginas, o documento
principal. Fonte em [`manual/`](manual/), legível como Markdown; o PDF é
gerado por `./scripts/mkpdf.sh`.

| Parte | Assunto |
|---|---|
| **I — O que é um HSM** | O problema que resolve, modelo de ameaça (da máquina na mesma rede ao laboratório), as três propriedades, onde HSMs são usados |
| **II — Arquitetura interna** | Fronteira criptográfica, hierarquia de chaves, cerimônia de LMK, key blocks TR-31, CMAC e HMAC, máquina de estados, aleatoriedade, self-test, zeroização, log, ciclo de vida |
| **III — Como HSMs são atacados** | Ataques de API (tabela de decimalização, confusão de tipo, PIN blocks), canais laterais, injeção de falha, ataques físicos |
| **IV — Certificação** | FIPS 140-3 e seus quatro níveis, PCI, Common Criteria, e o que "certificado" não significa |
| **V — O equipamento hsm-a7** | Objetivo, plataforma, restrições, e cada peça da plataforma ligada ao que ela é num HSM real |
| **VI — As funções, fase a fase** | O que cada fase acrescentou, e o conceito por trás: fases 2 a 9. A seção 32 é a porta Ethernet: PHY, MII e MAC, o MAC no barramento sem DMA, a pilha TCP/IP e os defeitos de uma pilha embarcada, a configuração de rede só pelo console, e o risco da pilha ao lado das chaves |
| **VII — Criptografia de pagamento** | PIN blocks ISO 9564, tradução de PIN, PVV e IBM 3624, decimalização, CVV, DUKPT, DES e 3DES, ARQC — e o que deste domínio dá para ensinar aqui |
| **VIII — Como o equipamento é testado** | O que um teste pode provar, vetores oficiais, testes de formato e de protocolo (a pilha TCP/IP com fuzzing, na 43.13), do gerador aleatório, de propriedade de segurança, de canal lateral e de falha, o autoteste, os testes na placa, e o que não é testado |
| **Apêndices** | Glossário, especificação do protocolo, pinagem, como reproduzir, **como operar o dispositivo**, **os programas e seus parâmetros**, leitura |

As Partes I a IV valem por si e não dependem deste projeto. Quem quer só
entender o assunto pode parar na IV; quem quer reproduzir o trabalho começa
na V. Quem tem a placa na mão e quer operá-la vai direto ao **apêndice E**; a referência dos programas está no **apêndice F**.

O manual tem só conceitos e uso. O histórico da construção, as medidas e os
testes ficam nas notas de fase, abaixo.

## Registro técnico

O registro de engenharia de cada fase: números, decisões de implementação,
testes e atritos de ferramenta. É o que se lê para **continuar o trabalho**,
não para entender o assunto.

| Arquivo | Assunto |
|---|---|
| [`fase1-notas.md`](fase1-notas.md) | MMCM, configuração do NEORV32, síntese e timing, toolchain, bring-up em hardware |
| [`fase2-notas.md`](fase2-notas.md) | Vetores KAT e procedência, cores de cripto, CFS, TRNG, CTR_DRBG, POST e CMAC |
| [`fase3-notas.md`](fase3-notas.md) | Hierarquia de chaves: key store, cerimônia, key block, zeroize, comandos de chave |
| [`fase4-notas.md`](fase4-notas.md) | Flash como memória segura, registro persistente, log de auditoria |
| [`fase5-notas.md`](fase5-notas.md) | Porta host ASCII, troca de chaves sob KEK, checagem de uso |
| [`fase6-notas.md`](fase6-notas.md) | Sensores, perda de lock, resposta a violação, glitch, dupla execução, BBRAM |
| [`fase7-notas.md`](fase7-notas.md) | RSA-2048 e ECDSA P-256: Montgomery no CFS, CRT, geração de chave, comandos `R0`/`R2`/`R4` e `E0`/`E2`/`E4` |
| [`fase8-notas.md`](fase8-notas.md) | Criptografia de pagamento: 3DES, PIN blocks e tradução, verificação de PIN, CVV, troca de chaves 3DES, DUKPT, MAC de pagamento, ARQC; fechamento da fase |
| [`fase9-notas.md`](fase9-notas.md) | Porta Ethernet: pinagem do PHY e diagnóstico, o MAC no SoC pelo XBUS, a pilha uIP com nove patches, fuzzing, configuração de rede, testes e bancada |

## Criptografia de pagamento

A **Parte VII** do manual ([`manual/07-pagamento.md`](manual/07-pagamento.md))
cobre o domínio para o qual o projeto passou a apontar: PIN blocks ISO 9564
(formatos 0, 1, 3 e 4), tradução de PIN, verificação por PVV e IBM 3624, a
tabela de decimalização, e DUKPT nas variantes TDES e AES.

A seção 38 diz o que deste domínio o equipamento faz, o que está planejado
e como o 3DES entra. A seção 39 explica o DES e o 3DES.

## Referência

| Arquivo | Assunto |
|---|---|
| [`bancada.md`](bancada.md) | Gravação, diagnóstico de hardware e discriminadores de falha física. **Leia antes de depurar a placa** |
| [`pinout.md`](pinout.md) | Pinagem com procedência: verificado em hardware, no esquemático, ou ainda `[TBD]` |
| [`submodulos.md`](submodulos.md) | Política de código de terceiros e a escada de decisão para modificá-lo |
| [`../patches/`](../patches/) | Modificações em código de terceiros, com a justificativa junto do diff |
| [`puf-experimento.md`](puf-experimento.md) | Experimento de RO-PUF da Fase 6 — mede por que um PUF de FPGA é ruim |
| [`puf_resultados.md`](puf_resultados.md) | O que o RO-PUF mediu nesta placa |
| [`ideia-lmk-em-cartao.md`](ideia-lmk-em-cartao.md) | Ideia registrada, não implementada: componentes da LMK e autorização em smartcards, e onde fica o leitor |
| [`ideia-cartao-emv.md`](ideia-cartao-emv.md) | Ideia registrada, não implementada: cartão EMV de teste num Java Card, para o ARQC de ponta a ponta |
| [`ideia-ethernet.md`](ideia-ethernet.md) | A análise que virou a fase 9: porta host em Ethernet, com TCP/IP na placa; recursos e pilha |
| [`ideia-processador-rede.md`](ideia-processador-rede.md) | Ideia registrada, não implementada: a pilha TCP/IP num processador separado das chaves |
| `utilization_fase9_2.txt`, `timing_fase9_2.txt` | Recursos e timing com o MAC Ethernet no SoC |
| `utilization_fase8.txt`, `timing_fase8.txt` | Recursos e timing no fechamento da fase 8 |
| `utilization_fase7.txt`, `timing_fase7.txt` | Recursos e timing com o RSA dentro do SoC |
| `utilization_fase6.txt`, `timing_fase6.txt` | Recursos e timing com o XADC e a perda de lock |
| `utilization_fase3.txt`, `timing_fase3.txt` | Recursos e timing com o key store dentro |
| `utilization_fase1.txt` | Relatório de utilização (linha base de recursos) |
| `timing_fase1.txt` | Relatório de timing |
| `utilization_fase2.txt` | Utilização com o CFS (AES, SHA, DNA) |
| `timing_fase2.txt` | Timing com o CFS, incluindo a retimagem do SHA |
| `datasheets/` | Esquemáticos e manuais QMTECH |
| `qmtech_official_xdc/` | XDCs oficiais de exemplo — cuidado, alguns são do core board **sem** daughterboard |

## Fora de `doc/`

- [`../PLANO.md`](../PLANO.md) — plano das fases, com entregáveis e
  critérios de aceitação. A seção 0 (restrições invioláveis) vem primeiro por
  um motivo.
- [`../CLAUDE.md`](../CLAUDE.md) — resumo operacional e regras de trabalho.
- [`../README.md`](../README.md) — instalação e comandos.

## Estado

O estado de cada fase está no início da nota da fase e em `../CLAUDE.md`.
