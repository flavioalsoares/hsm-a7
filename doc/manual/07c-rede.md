# Parte IX — O HSM numa rede de pagamentos

As Partes VI e VII descrevem cada comando sozinho. Esta parte mostra os
comandos **em uso**, do jeito que um banco os usa: cada instituição guarda as
suas chaves, as chaves nascem em cerimônias, e o cartão é emitido por uma
sequência de chamadas ao HSM.

O equipamento não ganhou nenhum comando para isso. Tudo o que esta parte
descreve usa os comandos das Partes VI e VII. Esse é também o teste da parte:
se um procedimento real precisar de um comando que não existe, a falta aparece
aqui.

Os personagens são programas Python, no diretório `app/`. A placa é o HSM.
Os programas estão no apêndice F.8.

## 50. A rede, as instituições e os equipamentos

Uma compra com cartão envolve três instituições:

- o **emissor** é o banco do cliente: emite o cartão e autoriza a compra;
- o **adquirente** atende a loja: dá o terminal e recebe a transação;
- a **bandeira** liga os adquirentes aos emissores.

Cada instituição tem o seu HSM e a sua LMK. As chaves que duas instituições
precisam ter iguais (as **chaves de zona**) são trocadas entre elas, e nenhuma
vê a LMK da outra.

Além das instituições, há equipamentos que não são HSM, mas guardam chave:

- o **terminal** da loja, que cifra o PIN digitado;
- o **personalizador**, que grava o chip do cartão;
- o **PIN pad da agência**, onde o cliente escolhe o PIN na emissão;
- o **chip** do cartão.

<figure class="fig">
<svg viewBox="0 0 680 270" xmlns="http://www.w3.org/2000/svg">
<rect class="cxa" x="20" y="30" width="120" height="44"/><text x="80" y="50" text-anchor="middle" class="tb">terminal T1</text><text x="80" y="64" text-anchor="middle" class="ts">IPEK (DUKPT)</text>
<rect class="cx" x="190" y="30" width="130" height="58"/><text x="255" y="50" text-anchor="middle" class="tb">adquirente</text><text x="255" y="64" text-anchor="middle" class="ts">BDK, KIK</text><text x="255" y="77" text-anchor="middle" class="ts">ZMK_AB, ZPK_AB</text>
<rect class="cx" x="370" y="30" width="130" height="58"/><text x="435" y="50" text-anchor="middle" class="tb">bandeira</text><text x="435" y="64" text-anchor="middle" class="ts">ZMK_AB, ZPK_AB</text><text x="435" y="77" text-anchor="middle" class="ts">ZMK_BE, ZPK_BE</text>
<rect class="cx" x="550" y="30" width="120" height="58"/><text x="610" y="50" text-anchor="middle" class="tb">emissor</text><text x="610" y="64" text-anchor="middle" class="ts">PVK, CVK, IMK, KEKs</text><text x="610" y="77" text-anchor="middle" class="ts">base de cartões</text>
<line class="ln" x1="140" y1="52" x2="188" y2="52" marker-end="url(#seta)"/>
<line class="ln" x1="320" y1="52" x2="368" y2="52" marker-end="url(#seta)"/>
<line class="ln" x1="500" y1="52" x2="548" y2="52" marker-end="url(#seta)"/>
<rect class="cxv" x="190" y="150" width="310" height="56" rx="6"/><text x="345" y="173" text-anchor="middle" class="tb">HSM (a placa): uma LMK</text><text x="345" y="191" text-anchor="middle" class="ts">porta host 1500 para as três instituições; console para as cerimônias</text>
<line class="lnt" x1="255" y1="88" x2="255" y2="148"/>
<line class="lnt" x1="435" y1="88" x2="435" y2="148"/>
<line class="lnt" x1="590" y1="88" x2="480" y2="148"/>
<rect class="cxa" x="550" y="112" width="120" height="36"/><text x="610" y="128" text-anchor="middle" class="tb">PIN pad da agência</text><text x="610" y="141" text-anchor="middle" class="ts">TPK_AG</text>
<rect class="cxa" x="550" y="220" width="120" height="40"/><text x="610" y="238" text-anchor="middle" class="tb">personalizador</text><text x="610" y="252" text-anchor="middle" class="ts">KEK_PERSO → chip</text>
<line class="ln" x1="630" y1="88" x2="630" y2="110" marker-end="url(#seta)"/>
<line class="ln" x1="500" y1="200" x2="548" y2="232" marker-end="url(#seta)"/>
<text x="20" y="120" class="ts">— serviço: cada instituição</text><text x="20" y="134" class="ts">chama o HSM com os seus</text><text x="20" y="148" class="ts">key blocks</text>
</svg>
<figcaption>Figura 50.1 — As instituições e os equipamentos. Nesta bancada as três instituições dividem uma placa.</figcaption>
</figure>

**Uma placa só, uma LMK só.** Nesta bancada as três instituições dividem o
HSM ("on-us geral"). Mesmo assim, cada par de instituições tem a sua chave de
zona, trocada como seria entre instituições separadas, e cada instituição
guarda os seus key blocks no arquivo dela (`app/dados/<instituição>.json`).
O caso particular não deve ser lido como o geral: numa rede real, um key
block do adquirente não abre no HSM da bandeira, porque as LMKs são
diferentes.

**Quem guarda o quê.** Uma instituição não guarda chave em claro. Ela guarda
**key blocks sob a LMK** e os manda ao HSM a cada comando (seção 28). Um
equipamento, ao contrário, guarda as chaves dele em claro, na memória segura
dele. É por isso que a chave chega ao equipamento de outro jeito: por
componentes, ou embrulhada sob uma chave que ele já tem.

## 51. As chaves e as cerimônias

### 51.1 O inventário

Antes de emitir o primeiro cartão, cada instituição precisa das chaves dela.
A tabela é o inventário completo desta rede.

| Chave | Quem guarda | Uso | Algoritmo | Modo | Exp. | Como nasce |
|---|---|---|---|---|---|---|
| ZMK_AB | adquirente, bandeira | K0 | 3DES duplo | B | E | componentes |
| ZMK_BE | bandeira, emissor | K0 | 3DES duplo | B | E | componentes |
| BDK | adquirente | B0 | 3DES duplo | X | E | componentes |
| KIK | adquirente | K0 | 3DES duplo | E | E | componentes |
| KEK_PERSO | emissor | K0 | 3DES duplo | E | E | componentes |
| KEK_AG | emissor | K0 | 3DES duplo | E | E | componentes |
| ZPK_AB | adquirente, bandeira | P0 | 3DES duplo | B | E | trocada sob a ZMK_AB |
| ZPK_BE | bandeira, emissor | P0 | 3DES duplo | B | E | trocada sob a ZMK_BE |
| TPK_AG | emissor | P0 | 3DES duplo | B | E | enviada ao PIN pad sob a KEK_AG |
| PVK | emissor | V2 | 3DES duplo | C | N | gerada no HSM |
| CVK | emissor | C0 | 3DES duplo | C | N | gerada no HSM |
| IMK | emissor | E0 | 3DES duplo | X | N | gerada no HSM |
| IDX_BASE | emissor | M0 | AES-256 | C | N | gerada no HSM |
| DEK_BASE | emissor | D0 | AES-256 | B | N | gerada no HSM |

Tudo o que passa por terminal, zona ou cartão é 3DES, como na maior parte do
mercado (seção 39). A base de dados do emissor fica em AES.

A coluna "Exp." é a exportabilidade do key block (seção 26). As chaves que
ficam só com o emissor saem com `N`: o HSM nunca as exporta, nem embrulhadas.
As chaves que precisam viajar saem com `E`.

### 51.2 Três jeitos de uma chave nascer

<figure class="fig">
<svg viewBox="0 0 680 250" xmlns="http://www.w3.org/2000/svg">
<rect class="cxd" x="10" y="20" width="200" height="200" rx="6"/>
<text x="110" y="42" text-anchor="middle" class="tb">por componentes</text>
<text x="110" y="64" text-anchor="middle" class="ts">custodiante A: componente A</text>
<text x="110" y="78" text-anchor="middle" class="ts">custodiante B: componente B</text>
<text x="110" y="100" text-anchor="middle" class="ts">dual control a cada um</text>
<text x="110" y="122" text-anchor="middle" class="ts">o HSM monta A ⊕ B</text>
<text x="110" y="144" text-anchor="middle" class="ts">KCV de cada parte e da chave</text>
<text x="110" y="176" text-anchor="middle" class="ts">ZMKs, BDK, KIK,</text>
<text x="110" y="190" text-anchor="middle" class="ts">KEK_PERSO, KEK_AG</text>
<rect class="cxv" x="240" y="20" width="200" height="200" rx="6"/>
<text x="340" y="42" text-anchor="middle" class="tb">gerada no HSM (K0)</text>
<text x="340" y="64" text-anchor="middle" class="ts">o gerador aleatório do HSM</text>
<text x="340" y="78" text-anchor="middle" class="ts">sai só o key block sob a LMK</text>
<text x="340" y="100" text-anchor="middle" class="ts">ninguém vê a chave</text>
<text x="340" y="176" text-anchor="middle" class="ts">PVK, CVK, IMK,</text>
<text x="340" y="190" text-anchor="middle" class="ts">IDX_BASE, DEK_BASE</text>
<rect class="cxa" x="470" y="20" width="200" height="200" rx="6"/>
<text x="570" y="42" text-anchor="middle" class="tb">gerada e enviada (K4)</text>
<text x="570" y="64" text-anchor="middle" class="ts">um lado gera (K0)</text>
<text x="570" y="78" text-anchor="middle" class="ts">e exporta sob a KEK (K4)</text>
<text x="570" y="100" text-anchor="middle" class="ts">o outro lado importa (K6)</text>
<text x="570" y="114" text-anchor="middle" class="ts">ou o equipamento abre</text>
<text x="570" y="136" text-anchor="middle" class="ts">o KCV é o mesmo nos dois lados</text>
<text x="570" y="176" text-anchor="middle" class="ts">ZPK_AB, ZPK_BE,</text>
<text x="570" y="190" text-anchor="middle" class="ts">TPK_AG</text>
<text x="340" y="243" text-anchor="middle" class="ts">a escolha depende de quem precisa da chave, e não do algoritmo</text>
</svg>
<figcaption>Figura 51.1 — Como cada chave nasce.</figcaption>
</figure>

- **Por componentes**, quando duas partes precisam da mesma chave e nenhuma
  pessoa pode ver a chave inteira. É o caso das chaves de zona (as duas
  instituições recebem os mesmos componentes), da BDK, e das chaves de
  transporte para equipamentos (o terminal, o personalizador e o PIN pad
  recebem os mesmos componentes que o HSM).
- **Gerada no HSM**, quando a chave fica só com uma instituição. O emissor
  não tem por que conhecer a PVK, a CVK ou a IMK: ele só pede ao HSM que as
  use.
- **Gerada e enviada**, quando um lado precisa mandar uma chave a outro que já
  tem uma KEK em comum com ele. A chave viaja embrulhada sob a KEK, em key
  block versão B (porque a KEK é 3DES, seção 39.9).

### 51.3 A cerimônia por componentes

Cada chave por componentes nasce assim, pelo console (`comp-load`, seção 26):

1. O programa sorteia dois componentes de 16 bytes, com paridade ímpar, e
   mostra cada um com o seu KCV. Cada componente vai para um custodiante.
2. O custodiante A entrega o componente A. Os dois botões de dual control são
   apertados juntos. O HSM devolve o KCV **do componente**, e o custodiante
   confere com o do envelope.
3. O custodiante B faz o mesmo com o componente B. O HSM monta a chave (A ⊕ B)
   num slot.
4. O console exporta o slot como key block sob a LMK e apaga o slot. O key
   block é a cópia que fica.
5. A porta host confere o bloco (`K2`): uso, algoritmo, modo, exportabilidade
   e o KCV da chave montada, que o programa previu antes de o HSM a montar.

Se um KCV não confere, o programa apaga o slot e para: uma chave montada sem
dono não fica no HSM.

> **Durante a cerimônia, ninguém mais usa o equipamento.** O console é uma
> serial; dois programas lendo a mesma serial misturam as respostas, e um KCV
> ilegível derruba a cerimônia. Num banco a cerimônia acontece numa sala
> fechada, e esta regra é a mesma.

### 51.4 A troca de uma chave de zona

A ZPK_AB leva o PIN do adquirente à bandeira. O adquirente a gera e a manda à
bandeira:

```
adquirente:  K0 P0 B E T2                 -> ZPK_AB sob a LMK        KCV D7A7E1
adquirente:  K4 (ZMK_AB, ZPK_AB)          -> ZPK_AB sob a ZMK_AB     (versão B)
             ... o bloco viaja até a bandeira ...
bandeira:    K6 (ZMK_AB, bloco recebido)  -> ZPK_AB sob a LMK        KCV D7A7E1
```

O KCV igual nos dois lados prova que as duas instituições têm a mesma chave,
sem que nenhuma a tenha visto. O que viaja entre elas é um key block sob a
ZMK: quem o intercepta não tem a ZMK, e a ZMK só existe em envelopes e dentro
dos HSMs.

### 51.5 A injeção da chave no terminal

O terminal T1 recebe a IPEK do DUKPT (seção 37). O adquirente pede ao HSM a
IPEK do terminal (`I0`, com a BDK, a KIK e o KSN inicial
`FFFF9999990000200000`), e ela sai embrulhada sob a KIK. O terminal tem a KIK,
porque os custodiantes digitaram nele os mesmos componentes. Ele abre o
bloco e confere o KCV.

A BDK nunca sai do HSM do adquirente. O terminal só conhece a IPEK dele, e a
IPEK de um terminal não revela a de outro.

## 52. A emissão do cartão

### 52.1 O procedimento

O emissor emite um cartão em cinco passos. Cada um é uma chamada ao HSM:

<figure class="fig">
<svg viewBox="0 0 680 300" xmlns="http://www.w3.org/2000/svg">
<rect class="cxa" x="10" y="20" width="150" height="50"/><text x="85" y="40" text-anchor="middle" class="tb">PIN pad da agência</text><text x="85" y="56" text-anchor="middle" class="ts">o cliente escolhe o PIN</text>
<rect class="cx" x="230" y="20" width="200" height="260" rx="6"/><text x="330" y="40" text-anchor="middle" class="tb">emissor + HSM</text>
<text x="245" y="68" class="ts">1. PAN 999999…, validade, serviço</text>
<text x="245" y="96" class="ts">2. V4: PIN block → PVV</text>
<text x="245" y="124" class="ts">3. W0: CVV, CVV2, iCVV</text>
<text x="245" y="152" class="ts">4. A2: MK do chip sob KEK_PERSO</text>
<text x="245" y="180" class="ts">5. C0: PAN cifrado</text>
<text x="245" y="194" class="ts">    M0: índice do PAN</text>
<line class="ln" x1="160" y1="45" x2="228" y2="92" marker-end="url(#seta)"/>
<text x="85" y="88" text-anchor="middle" class="ts">PIN block formato 0,</text><text x="85" y="101" text-anchor="middle" class="ts">sob a TPK_AG</text>
<rect class="cxd" x="500" y="20" width="170" height="60"/><text x="585" y="40" text-anchor="middle" class="tb">base do emissor</text><text x="585" y="56" text-anchor="middle" class="ts">PAN cifrado, índice, PVV</text><text x="585" y="70" text-anchor="middle" class="ts">nenhum PIN, nenhum CVV</text>
<rect class="cxa" x="500" y="130" width="170" height="44"/><text x="585" y="150" text-anchor="middle" class="tb">personalizador</text><text x="585" y="164" text-anchor="middle" class="ts">abre a MK com a KEK_PERSO</text>
<rect class="cxv" x="500" y="220" width="170" height="60" rx="8"/><text x="585" y="240" text-anchor="middle" class="tb">cartão</text><text x="585" y="256" text-anchor="middle" class="ts">plástico: PAN, validade, CVV2</text><text x="585" y="270" text-anchor="middle" class="ts">tarja: CVV · chip: MK, iCVV</text>
<line class="ln" x1="430" y1="186" x2="498" y2="60" marker-end="url(#seta)"/>
<line class="ln" x1="430" y1="150" x2="498" y2="152" marker-end="url(#seta)"/>
<line class="ln" x1="585" y1="174" x2="585" y2="218" marker-end="url(#seta)"/>
<line class="ln" x1="430" y1="124" x2="498" y2="240" marker-end="url(#seta)"/>
</svg>
<figcaption>Figura 52.1 — A emissão. O PIN em claro só existe no PIN pad e dentro do HSM; a MK em claro, só no personalizador e no chip.</figcaption>
</figure>

1. **O número do cartão.** O PAN começa com o prefixo inventado `999999`,
   recebe 9 dígitos aleatórios e o dígito verificador de Luhn. A validade é de
   4 anos e o código de serviço é `201`: uso internacional, cartão com chip.
   O PSN (número de sequência do cartão) é `00`.
2. **O PIN.** O cliente escolhe o PIN no PIN pad da agência. O PIN pad o cifra
   em PIN block formato 0 sob a TPK_AG (seção 33). O emissor manda o bloco ao
   HSM com a PVK (`V4`) e recebe o PVV (seção 35). O PIN não volta.
3. **Os códigos de verificação.** O HSM calcula, com a CVK (`W0`, seção 36), o
   CVV com o código de serviço do cartão (vai para a tarja), o CVV2 com `000`
   (vai para o plástico) e o iCVV com `999` (vai para o chip).
4. **A chave do chip.** O HSM deriva a MK do cartão a partir da IMK e do PAN
   (opção A, seção 40) e a entrega sob a KEK_PERSO (`A2`). O personalizador
   abre o bloco e grava a MK no chip.
5. **A base.** O HSM cifra o PAN sob a DEK_BASE (`C0`, AES-CBC com um IV por
   cartão) e calcula o índice: o CMAC do PAN sob a IDX_BASE (`M0`).

Este equipamento **não gera PIN**: o cliente sempre escolhe o dele. A outra
forma comum no mercado, o HSM sortear o PIN e imprimir a carta-senha sem que
ninguém o veja, não existe aqui.

### 52.2 O que a base guarda

| A base guarda | A base não guarda |
|---|---|
| o PAN cifrado e o índice | o PAN em claro |
| o PVV e o índice da PVK (PVKI) | o PIN |
| a validade, o código de serviço, o PSN | o CVV, o CVV2 e o iCVV |
| o último ATC aceito do chip | a MK do chip |
| o contador de PIN errado e o bloqueio | |
| a conta e o saldo | |

Cada linha da coluna da direita tem um motivo:

- **O PIN** não existe em lugar nenhum. O PVV é uma função de mão única do
  PIN e da PVK: com a base inteira e sem a PVK, ninguém calcula um PIN.
- **O CVV, o CVV2 e o iCVV** se recalculam com a CVK, e o HSM confere o que o
  cliente informa (`W2`). A regra geral do PCI DSS proíbe guardar os códigos
  de verificação depois da autorização. O emissor tem uma exceção, com
  justificativa de negócio; aqui ele não precisa dela.
- **A MK do chip** se deriva da IMK quando é preciso conferir um ARQC (`A0`).
  Guardá-la seria guardar a chave de cada cartão.

**Por que o índice.** A transação chega com o PAN, e o emissor precisa achar
o cartão. Com o PAN cifrado sob um IV aleatório, dois cifrados do mesmo PAN
são diferentes, e não dá para buscar por eles. O índice resolve isso: o CMAC
do PAN sob uma chave que só o HSM usa é sempre o mesmo para o mesmo PAN, e
não revela o PAN. Sem a IDX_BASE, quem tem a base não consegue nem testar
PANs candidatos, porque não consegue calcular o CMAC.

<figure class="fig">
<svg viewBox="0 0 680 150" xmlns="http://www.w3.org/2000/svg">
<rect class="cxa" x="10" y="50" width="150" height="40"/><text x="85" y="75" text-anchor="middle" class="tm">9999990623859010</text>
<rect class="cxv" x="230" y="15" width="200" height="40"/><text x="330" y="32" text-anchor="middle" class="tb">M0 (IDX_BASE)</text><text x="330" y="47" text-anchor="middle" class="ts">sempre igual: serve para buscar</text>
<rect class="cxd" x="230" y="85" width="200" height="40"/><text x="330" y="102" text-anchor="middle" class="tb">C0 (DEK_BASE, IV novo)</text><text x="330" y="117" text-anchor="middle" class="ts">muda a cada cifra: só abre</text>
<line class="ln" x1="160" y1="65" x2="228" y2="38" marker-end="url(#seta)"/>
<line class="ln" x1="160" y1="75" x2="228" y2="102" marker-end="url(#seta)"/>
<rect class="cx" x="500" y="15" width="170" height="40"/><text x="585" y="40" text-anchor="middle" class="ts">coluna idx (única)</text>
<rect class="cx" x="500" y="85" width="170" height="40"/><text x="585" y="102" text-anchor="middle" class="ts">colunas pan_cif e iv</text><text x="585" y="116" text-anchor="middle" class="ts">C2 devolve o PAN</text>
<line class="ln" x1="430" y1="35" x2="498" y2="35" marker-end="url(#seta)"/>
<line class="ln" x1="430" y1="105" x2="498" y2="105" marker-end="url(#seta)"/>
</svg>
<figcaption>Figura 52.2 — O PAN entra na base duas vezes: um CMAC para achar, um cifrado para abrir.</figcaption>
</figure>

### 52.3 O que o cliente leva

| Onde | O que tem | Quem confere, e com quê |
|---|---|---|
| plástico | PAN, validade, nome, CVV2 | o emissor, com a CVK (`W2`, serviço `000`) |
| tarja | PAN, validade, serviço, PVKI, PVV, CVV | o emissor, com a CVK (`W2`, serviço do cartão) |
| chip | MK, ATC, iCVV | o emissor, com a IMK (`A0`) |
| memória do cliente | o PIN | o emissor, com a PVK (`V6`) |

O chip só tem a MK dele. A cada transação ele aumenta o contador (ATC), deriva
a chave de sessão comum e calcula o ARQC (seção 40). O emissor confere com a
IMK, sem nunca ter guardado a MK.

### 52.4 Como a emissão é conferida

Logo depois de emitir, o programa confere o cartão pelos mesmos comandos que
uma compra vai usar, e exige também a recusa de cada valor errado:

| Confere | Comando | Valor errado, recusado |
|---|---|---|
| o índice acha o cartão, e o PAN abre | `M0`, `C2` | — |
| o CVV2 | `W2` | CVV2 + 1 |
| o PIN, digitado no PIN pad | `V6` | PIN + 1 |
| o ARQC do chip | `A0` | ARQC com um bit trocado |

Uma segunda conferência não depende do HSM: com a LMK de desenvolvimento
desta bancada, que não é segredo, o Python abre a IMK e a CVK e recalcula a MK
gravada no chip e o CVV2. Os dois têm de ser iguais aos do HSM.
