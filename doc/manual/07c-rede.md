# Parte IX — O HSM numa rede de pagamentos

As Partes VI e VII descrevem cada comando sozinho. Esta parte mostra os
comandos **em uso**, do jeito que um banco os usa: cada instituição guarda as
suas chaves, as chaves nascem em cerimônias, o cartão é emitido por uma
sequência de chamadas ao HSM, uma compra passa por quatro participantes, e
os ataques param em lugares diferentes.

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

## 53. A compra

### 53.1 O caminho

Uma compra é um pedido (mensagem `0200`) que vai do terminal até o emissor,
e uma resposta (`0210`) que faz o caminho de volta. O formato das mensagens é
deste projeto, simplificado, com os números de campo e os códigos de resposta
da ISO 8583.

<figure class="fig">
<svg viewBox="0 0 680 300" xmlns="http://www.w3.org/2000/svg">
<rect class="cxa" x="10" y="20" width="140" height="120"/><text x="80" y="40" text-anchor="middle" class="tb">terminal T1</text>
<text x="20" y="60" class="ts">chip: ARQC</text><text x="20" y="76" class="ts">PIN → bloco DUKPT</text><text x="20" y="92" class="ts">MAC DUKPT</text><text x="20" y="118" class="ts">volta: confere MAC</text><text x="20" y="132" class="ts">chip: confere ARPC</text>
<rect class="cx" x="185" y="20" width="140" height="120"/><text x="255" y="40" text-anchor="middle" class="tb">adquirente</text>
<text x="195" y="60" class="ts">M4: MAC do terminal</text><text x="195" y="76" class="ts">P2: PIN → ZPK_AB</text><text x="195" y="118" class="ts">volta: M6, MAC</text><text x="195" y="132" class="ts">para o terminal</text>
<rect class="cx" x="360" y="20" width="140" height="120"/><text x="430" y="40" text-anchor="middle" class="tb">bandeira</text>
<text x="370" y="60" class="ts">escolhe o emissor</text><text x="370" y="74" class="ts">pelo BIN (999999)</text><text x="370" y="92" class="ts">P0: ZPK_AB → ZPK_BE</text>
<rect class="cx" x="535" y="20" width="135" height="120"/><text x="602" y="40" text-anchor="middle" class="tb">emissor</text>
<text x="545" y="60" class="ts">M0: acha o cartão</text><text x="545" y="74" class="ts">A0: ARQC e ATC</text><text x="545" y="88" class="ts">V6: PIN pelo PVV</text><text x="545" y="102" class="ts">saldo, débito</text><text x="545" y="118" class="ts">A0: ARPC com o</text><text x="545" y="132" class="ts">código de resposta</text>
<line class="ln" x1="150" y1="55" x2="183" y2="55" marker-end="url(#seta)"/>
<line class="ln" x1="325" y1="55" x2="358" y2="55" marker-end="url(#seta)"/>
<line class="ln" x1="500" y1="55" x2="533" y2="55" marker-end="url(#seta)"/>
<line class="ln" x1="533" y1="125" x2="502" y2="125" marker-end="url(#seta)"/>
<line class="ln" x1="358" y1="125" x2="327" y2="125" marker-end="url(#seta)"/>
<line class="ln" x1="183" y1="125" x2="152" y2="125" marker-end="url(#seta)"/>
<text x="340" y="170" text-anchor="middle" class="tb">o PIN block em cada salto</text>
<rect class="cxd" x="10" y="185" width="200" height="34"/><text x="110" y="206" text-anchor="middle" class="ts">sob a chave DUKPT da transação</text>
<rect class="cxd" x="240" y="185" width="200" height="34"/><text x="340" y="206" text-anchor="middle" class="ts">sob a ZPK_AB</text>
<rect class="cxd" x="470" y="185" width="200" height="34"/><text x="570" y="206" text-anchor="middle" class="ts">sob a ZPK_BE</text>
<line class="ln" x1="210" y1="202" x2="238" y2="202" marker-end="url(#seta)"/><text x="224" y="235" text-anchor="middle" class="ts">P2</text>
<line class="ln" x1="440" y1="202" x2="468" y2="202" marker-end="url(#seta)"/><text x="454" y="235" text-anchor="middle" class="ts">P0</text>
<text x="340" y="270" text-anchor="middle" class="ts">entre um salto e outro, o PIN só existe em claro dentro do HSM, durante a tradução</text>
</svg>
<figcaption>Figura 53.1 — A compra. Em cima, o que cada participante faz; embaixo, o PIN block trocando de chave.</figcaption>
</figure>

O que cada participante faz:

1. **No terminal.** O chip aumenta o ATC e calcula o ARQC sobre os dados da
   transação (valor, moeda, data e um número imprevisível). O terminal avança
   o contador do KSN, cifra o PIN digitado em formato 0 sob a chave de PIN da
   transação (DUKPT, seção 37) e faz o MAC do pedido com a chave de MAC da
   transação.
2. **No adquirente.** O HSM confere o MAC do terminal (`M4`): a partir da BDK
   e do KSN, ele refaz a chave do terminal, sem que o adquirente a veja. Depois
   traduz o PIN block para a ZPK_AB (`P2`). O KSN e o MAC do terminal ficam
   no adquirente.
3. **Na bandeira.** O prefixo do PAN (o BIN) diz qual é o emissor. O HSM
   traduz o PIN block da ZPK_AB para a ZPK_BE (`P0`).
4. **No emissor.** Ele acha o cartão pelo índice (`M0`), confere o bloqueio e
   a validade, confere o ARQC (`A0`) e se o ATC é maior que o último visto,
   confere o PIN pelo PVV (`V6`) e o saldo, e debita. Por fim, o HSM calcula
   o ARPC com o código de resposta (`A0`, método 1, seção 40).
5. **Na volta.** O adquirente faz o MAC da resposta para o terminal (`M6`). O
   terminal confere o MAC, e o chip confere o ARPC: só a chave do cartão faz
   aquele ARPC, então ele prova que a resposta veio do emissor.

### 53.2 O que viaja cifrado

| Campo | O que é | Como viaja |
|---|---|---|
| 2 | PAN | claro; na rede real, dentro de um canal protegido |
| 4 | valor | claro, coberto pelo MAC |
| 52 | PIN block | cifrado, sob uma chave diferente em cada salto |
| 53 | KSN | claro: diz qual chave DUKPT o terminal usou, e não é segredo |
| 55 | dados do chip: ATC, dados, ARQC; na volta, ARPC | claro; o ARQC e o ARPC são eles próprios a proteção |
| 39 | código de resposta | claro, coberto pelo MAC e pelo ARPC |
| 64 | MAC | entre o terminal e o adquirente |

**O MAC cobre uma lista de campos**, e não a mensagem inteira: no pedido, o
PAN, o processamento, o valor, o número da transação, o modo de entrada, o
terminal, o PIN block e o KSN; na resposta, o número da transação, o código
de resposta, o terminal e o ARPC. Muitas redes fazem assim. Neste equipamento
há também um motivo prático: o `M4` e o `M6` aceitam até 160 bytes de dados.

**O MAC fica só no salto do terminal.** Entre as instituições, esta rede não
tem chave de MAC de zona; o PIN block é o único campo protegido por chave
nesses saltos.

### 53.3 As chamadas ao HSM de uma compra aprovada

Medido na placa, numa compra aprovada:

| Quem | Comando | Para quê | Tempo |
|---|---|---|---|
| adquirente | `M4` | confere o MAC do terminal | 161 ms |
| adquirente | `P2` | PIN do terminal para a ZPK_AB | 78 ms |
| bandeira | `P0` | PIN da ZPK_AB para a ZPK_BE | 36 ms |
| emissor | `M0` | índice do PAN | 3 ms |
| emissor | `A0` | confere o ARQC | 71 ms |
| emissor | `V6` | confere o PIN | 35 ms |
| emissor | `A0` | ARPC com o código de resposta | 81 ms |
| adquirente | `M6` | MAC da resposta | 98 ms |

O tempo inclui abrir e fechar a conexão TCP a cada comando. O HSM atende um
comando por vez: as três instituições fazem fila na mesma placa.

### 53.4 As recusas

| Código | Quando | Quem decide |
|---|---|---|
| `00` | aprovada | emissor |
| `05` | o ARQC não confere, ou o ATC não é maior que o último visto (repetição) | emissor, com o `A0` |
| `14` | o cartão não está na base, ou o BIN não tem emissor | emissor ou bandeira |
| `51` | o saldo não cobre o valor | emissor |
| `54` | o cartão venceu | emissor |
| `55` | PIN errado | emissor, com o `V6` |
| `63` | o MAC do terminal não confere | adquirente, com o `M4` |
| `75` | terceiro PIN errado seguido; o cartão fica bloqueado | emissor |
| `62` | terceiro CVV2 errado; a venda digitada fica bloqueada no cartão | emissor |
| `94` | pedido repetido | adquirente ou emissor (seção 54) |

O contador de PIN errado fica na base do emissor. Um PIN certo o zera. No
terceiro erro seguido o cartão fica bloqueado, e mesmo o PIN certo recebe
`75` até a retaguarda do emissor desbloquear o cartão.

As decisões tomadas depois de o ARQC conferir (`00`, `51`, `55` e o `75` do
terceiro erro) levam o ARPC, mesmo numa recusa: o chip precisa saber que a
recusa também veio do emissor. As recusas anteriores ao ARQC (`14`, `54`, e
o `75` de um cartão já bloqueado) e o ARQC que não confere (`05`) saem sem
ARPC.

### 53.5 A compra na página

`app/web.py` mostra a mesma compra numa página local
(`http://127.0.0.1:8010`). A transação acontece inteira na placa primeiro;
depois a página a repete passo a passo, com os valores reais:

- o desenho da rede, com cada salto e cada chamada ao HSM acendendo;
- a mensagem de cada salto, campo por campo, com o que viaja em claro, o que
  viaja cifrado e o que o MAC cobre; o PIN block muda de valor a cada salto;
- cada chamada ao HSM, com quem chamou, os campos, a resposta, o código e o
  tempo;
- o fim do log de auditoria, lido pelo console.

O log mostra uma coisa que a página não esconde: **o HSM não sabe qual
instituição chamou.** Ele registra o comando e o IP da conexão. Com um HSM por
instituição, cada log seria de uma só; aqui as três saem do mesmo PC.

## 54. Recusas e ataques

Uma rede de pagamentos se prova também pelo que ela recusa. Esta seção roda
a compra com uma mudança de cada vez: um erro do portador, um cartão falso,
uma mensagem alterada no caminho, uma chave alterada, um funcionário
desonesto. Para cada caso, diz quem recusa, com que comando do HSM e por quê.

### 54.1 Os cenários

| Cenário | O que muda | Quem recusa | HSM | Resposta |
|---|---|---|---|---|
| compra normal | nada | ninguém | — | `00` |
| PIN errado | o portador digita outro PIN | emissor | `V6` → `01` | `55` |
| ARQC forjado | um cartão clonado manda um ARQC que não sabe calcular | emissor | `A0` → `01` | `05` |
| MAC adulterado | o valor muda no caminho, depois do MAC | adquirente | `M4` → `01` | `63` |
| repetido no terminal | um pedido aprovado é gravado entre o terminal e o adquirente e reenviado igual | adquirente, pelo KSN | `M4` → `00` | `94` |
| digitada repetida no terminal | o mesmo, numa venda digitada | adquirente, pelo KSN | `M4` → `00` | `94` |
| repetido dentro da rede | gravado entre o adquirente e a bandeira | emissor, pelo ATC | `A0` → `00` | `05` |
| digitada repetida dentro da rede | o mesmo, numa venda digitada | emissor, pelo pedido já atendido | `W2` → `00` | `94` |
| venda digitada | sem cartão presente, com o CVV2 certo | ninguém | `W2` → `00` | `00` |
| CVV2 errado | venda digitada com outro CVV2 | emissor | `W2` → `01` | `05` |
| CVV2 por tentativa | três CVV2 errados, depois o certo | emissor, pelo contador | `W2` → `01` três vezes | `62` |
| key block alterado | o uso da ZPK_AB muda de `P0` para `D0` no cabeçalho | bandeira | `P0` → `10` | `96` |
| chave de PIN usada para decifrar dados | um funcionário do adquirente pede `C2` sobre o PIN block | o HSM | `C2` → `11` | `00` |

<figure class="fig">
<svg viewBox="0 0 680 250" xmlns="http://www.w3.org/2000/svg">
<rect class="cxa" x="10" y="20" width="130" height="44"/><text x="75" y="47" text-anchor="middle" class="tb">terminal</text>
<rect class="cx" x="190" y="20" width="130" height="44"/><text x="255" y="47" text-anchor="middle" class="tb">adquirente</text>
<rect class="cx" x="370" y="20" width="130" height="44"/><text x="435" y="47" text-anchor="middle" class="tb">bandeira</text>
<rect class="cx" x="550" y="20" width="120" height="44"/><text x="610" y="47" text-anchor="middle" class="tb">emissor</text>
<line class="ln" x1="140" y1="42" x2="188" y2="42" marker-end="url(#seta)"/>
<line class="ln" x1="320" y1="42" x2="368" y2="42" marker-end="url(#seta)"/>
<line class="ln" x1="500" y1="42" x2="548" y2="42" marker-end="url(#seta)"/>
<text x="164" y="88" text-anchor="middle" class="ts">valor alterado</text><text x="164" y="101" text-anchor="middle" class="ts">aqui</text>
<line class="lnt" x1="164" y1="44" x2="164" y2="78"/>
<rect class="cxd" x="190" y="120" width="130" height="34"/><text x="255" y="134" text-anchor="middle" class="ts">M4 → 01: MAC</text><text x="255" y="147" text-anchor="middle" class="ts">C2 → 11: uso P0</text>
<rect class="cxd" x="370" y="120" width="130" height="34"/><text x="435" y="134" text-anchor="middle" class="ts">P0 → 10: o key block</text><text x="435" y="147" text-anchor="middle" class="ts">não abre</text>
<rect class="cxd" x="550" y="120" width="120" height="86"/><text x="610" y="136" text-anchor="middle" class="ts">A0 → 01: ARQC</text><text x="610" y="152" text-anchor="middle" class="ts">ATC repetido</text><text x="610" y="168" text-anchor="middle" class="ts">V6 → 01: PIN</text><text x="610" y="184" text-anchor="middle" class="ts">W2 → 01: CVV2</text><text x="610" y="200" text-anchor="middle" class="ts">saldo</text>
<line class="lnt" x1="255" y1="64" x2="255" y2="120"/>
<line class="lnt" x1="435" y1="64" x2="435" y2="120"/>
<line class="lnt" x1="610" y1="64" x2="610" y2="120"/>
<text x="340" y="235" text-anchor="middle" class="ts">cada recusa acontece no primeiro lugar que tem a chave para perceber</text>
</svg>
<figcaption>Figura 54.1 — Onde cada ataque é recusado.</figcaption>
</figure>

### 54.2 Por que cada um falha

**PIN errado.** O emissor não guarda o PIN: guarda o PVV, que só sai do PIN
certo com a PVK (seção 35.2). O HSM abre o PIN block, calcula o PVV e compara,
tudo do lado de dentro; para fora sai um bit. No terceiro erro seguido o
cartão fica bloqueado (seção 53.4).

**ARQC forjado.** Quem copia a tarja copia o PAN, a validade e o CVV, mas não
a MK do chip: ela nunca saiu do personalizador para o cartão por outro
caminho, e não está na tarja. Sem a MK, o ARQC de um cartão clonado é um
número qualquer. O emissor deriva a MK da IMK e recalcula; não confere.

**MAC adulterado.** O MAC do terminal cobre o valor, o cartão e o PIN block.
Quem muda o valor no caminho não tem a chave de MAC da transação: ela se
deriva da IPEK, que só o terminal tem, e da BDK, que só o HSM do adquirente
tem. O `M4` recusa antes de qualquer outra conta.

**Pedido repetido.** Aqui o MAC confere e o ARQC também, porque os dois são
verdadeiros: são os do pedido original. A criptografia não pega a
repetição; o que pega é **memória**, em três lugares:

- o **adquirente** guarda o último contador de KSN de cada terminal e recusa
  um contador que não cresce. Ele só grava o contador depois de o MAC
  conferir: um pedido forjado não gasta o contador do terminal verdadeiro;
- o **emissor** recusa um ATC que não é maior que o último visto. Isso pega a
  repetição gravada depois do adquirente, dentro da rede;
- o **emissor** guarda os pedidos atendidos (terminal, número da transação,
  data) e recusa um repetido. Sem chip não há ATC, e esta é a barreira da
  venda digitada.

`94` é "transmissão duplicada" na ISO 8583.

**Venda digitada e CVV2 errado.** Sem cartão presente não há chip nem PIN. O
que prova que o comprador viu o cartão é o CVV2, impresso no verso e
calculado com a CVK (seção 36). Ele tem só três dígitos: mil tentativas
acham qualquer um. Por isso o emissor conta os CVV2 errados de cada cartão.
No terceiro, a venda digitada fica bloqueada naquele cartão (`62`, cartão
restrito), mesmo com o CVV2 certo, até a retaguarda desbloquear. Um CVV2
certo antes disso zera o contador.

**Key block alterado.** O cabeçalho do key block (uso, algoritmo, modo,
exportabilidade) entra no MAC do bloco, junto com a chave cifrada (seção
8). Mudar `P0` para `D0` invalida o MAC, e o HSM recusa o bloco inteiro com
`10`, sem dizer o que mudou.

**Chave de PIN usada para decifrar dados.** Com o bloco legítimo, o
funcionário pede ao HSM para decifrar o PIN block como se fosse dado comum.
O uso `P0` está no cabeçalho autenticado, e o `C2` exige uso `D0`: o HSM
recusa com `11`. É o mesmo ataque do key block alterado, feito pelo outro
lado: um quer mudar o rótulo, o outro quer ignorá-lo, e os dois param no
mesmo lugar.

### 54.3 O que o HSM não faz sozinho

Das treze recusas, oito são do HSM: um comando que devolve `01`, `10` ou
`11`. As outras cinco são das instituições: o contador de KSN, o ATC, os
pedidos atendidos, o contador de CVV2 e o saldo. O HSM confere o que lhe
pedem, e cada conferência é de um pedido só. **Contar e lembrar são papéis
das instituições.**

A primeira versão desta rede não tinha o contador de KSN, nem os pedidos
atendidos, nem o contador de CVV2. Uma venda digitada de R$ 1,00 reenviada
igual custou R$ 2,00 na placa, e o HSM conferiu tudo certo duas vezes.

### 54.4 Como rodar

```bash
python3 app/cenarios.py                  # os treze, na placa, com conferência
python3 app/cenarios.py kb_alterado      # um só
python3 app/compra.py --cartao 9010 --valor 1 --cenario arqc_forjado
```

Na página (seção 53.5), o campo "Cenário" escolhe um deles. A nota do
atacante aparece em vermelho na trilha, e o resultado diz se veio a resposta
esperada.
