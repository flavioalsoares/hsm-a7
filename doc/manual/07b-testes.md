# Parte VIII — Como o equipamento é testado

Um equipamento criptográfico que calcula errado não avisa. Ele devolve
bytes com a mesma cara dos bytes certos. Por isso o teste, aqui, não é uma
etapa no fim: é a única forma de saber o que o equipamento faz.

Esta parte descreve cada tipo de teste do projeto, o que ele prova, o que
ele **não** prova, e a conta que sustenta a conclusão. As medidas de cada
rodada (tempos, datas, contagens por fase) estão nas notas de fase, em
`doc/faseN-notas.md`.

## 41. O que um teste pode provar

Três ideias organizam tudo o que vem depois.

**Um teste só vale o que vale a referência dele.** Comparar a saída do
equipamento com um valor esperado prova que os dois concordam. Se o valor
esperado saiu da mesma cabeça que escreveu o código, o teste prova só que a
pessoa é coerente consigo mesma. A referência tem de ser **independente**.
Este projeto usa quatro tipos, do mais forte ao mais fraco:

| Referência | Exemplo | O que garante |
|---|---|---|
| Vetor oficial | arquivos do CAVP, do NIST | o algoritmo é o da norma |
| Vetor de terceiros | o key block, o PIN block nos formatos 0 e 4, o offset e o PVV | uma implementação independente concorda |
| Segunda implementação | o Python do host contra o C do firmware | duas leituras da mesma norma concordam |
| Propriedade | ida e volta, um bit trocado tem de reprovar | o comportamento é coerente, sem dizer que é o da norma |

**Um teste que passa não prova ausência de erro.** Ele prova que os casos
testados funcionam. A pergunta útil é: qual erro escaparia? Se um defeito
afeta uma fração `f` das entradas, e o teste sorteia `n` entradas, a chance
de o defeito escapar é

```
    P(escapar) = (1 − f)^n
```

Com `n = 100`, um defeito que afeta 5% das entradas escapa com chance de
0,6%. Um defeito que afeta 1% das entradas escapa com chance de 37%. Sorteio
pega erro frequente. Erro raro, de borda, só é pego por um caso **escolhido**
para ele. Por isso os testes aqui têm as duas coisas: vetores escolhidos para
as bordas, e sorteio para o resto.


<figure class="fig">
<svg viewBox="0 0 680 240" xmlns="http://www.w3.org/2000/svg">
<line class="ln" x1="70" y1="190" x2="640" y2="190" marker-end="url(#seta)"/>
<line class="ln" x1="70" y1="190" x2="70" y2="20" marker-end="url(#seta)"/>
<g class="ts"><text x="70" y="206" text-anchor="middle">0</text><text x="180" y="206" text-anchor="middle">100</text><text x="290" y="206" text-anchor="middle">200</text><text x="400" y="206" text-anchor="middle">300</text><text x="510" y="206" text-anchor="middle">400</text><text x="620" y="206" text-anchor="middle">500</text>
<text x="62" y="194" text-anchor="end">0</text><text x="62" y="114" text-anchor="end">0,5</text><text x="62" y="34" text-anchor="end">1</text></g>
<line class="grade" x1="70" y1="110" x2="630" y2="110"/><line class="grade" x1="70" y1="30" x2="630" y2="30"/>
<polyline points="70.0,30.0 75.5,30.8 81.0,31.6 86.5,32.4 92.0,33.2 97.5,34.0 103.0,34.7 108.5,35.5 114.0,36.3 119.5,37.0 125.0,37.8 130.5,38.6 136.0,39.3 141.5,40.1 147.0,40.8 152.5,41.6 158.0,42.3 163.5,43.0 169.0,43.8 174.5,44.5 180.0,45.2 185.5,46.0 191.0,46.7 196.5,47.4 202.0,48.1 207.5,48.8 213.0,49.5 218.5,50.2 224.0,50.9 229.5,51.6 235.0,52.3 240.5,53.0 246.0,53.7 251.5,54.3 257.0,55.0 262.5,55.7 268.0,56.4 273.5,57.0 279.0,57.7 284.5,58.4 290.0,59.0 295.5,59.7 301.0,60.3 306.5,61.0 312.0,61.6 317.5,62.3 323.0,62.9 328.5,63.5 334.0,64.2 339.5,64.8 345.0,65.4 350.5,66.0 356.0,66.6 361.5,67.3 367.0,67.9 372.5,68.5 378.0,69.1 383.5,69.7 389.0,70.3 394.5,70.9 400.0,71.5 405.5,72.1 411.0,72.7 416.5,73.3 422.0,73.8 427.5,74.4 433.0,75.0 438.5,75.6 444.0,76.1 449.5,76.7 455.0,77.3 460.5,77.8 466.0,78.4 471.5,78.9 477.0,79.5 482.5,80.1 488.0,80.6 493.5,81.1 499.0,81.7 504.5,82.2 510.0,82.8 515.5,83.3 521.0,83.8 526.5,84.4 532.0,84.9 537.5,85.4 543.0,85.9 548.5,86.5 554.0,87.0 559.5,87.5 565.0,88.0 570.5,88.5 576.0,89.0 581.5,89.5 587.0,90.0 592.5,90.5 598.0,91.0 603.5,91.5 609.0,92.0 614.5,92.5 620.0,93.0" fill="none" stroke="#888" stroke-width="2"/><polyline points="70.0,30.0 75.5,37.8 81.0,45.3 86.5,52.4 92.0,59.1 97.5,65.5 103.0,71.6 108.5,77.4 114.0,83.0 119.5,88.2 125.0,93.2 130.5,97.9 136.0,102.5 141.5,106.7 147.0,110.8 152.5,114.7 158.0,118.4 163.5,121.9 169.0,125.2 174.5,128.4 180.0,131.4 185.5,134.3 191.0,137.0 196.5,139.6 202.0,142.1 207.5,144.4 213.0,146.7 218.5,148.8 224.0,150.8 229.5,152.7 235.0,154.6 240.5,156.3 246.0,158.0 251.5,159.5 257.0,161.0 262.5,162.4 268.0,163.8 273.5,165.1 279.0,166.3 284.5,167.5 290.0,168.6 295.5,169.6 301.0,170.6 306.5,171.6 312.0,172.5 317.5,173.3 323.0,174.1 328.5,174.9 334.0,175.7 339.5,176.4 345.0,177.0 350.5,177.7 356.0,178.3 361.5,178.8 367.0,179.4 372.5,179.9 378.0,180.4 383.5,180.9 389.0,181.3 394.5,181.7 400.0,182.2 405.5,182.5 411.0,182.9 416.5,183.3 422.0,183.6 427.5,183.9 433.0,184.2 438.5,184.5 444.0,184.8 449.5,185.0 455.0,185.3 460.5,185.5 466.0,185.7 471.5,185.9 477.0,186.1 482.5,186.3 488.0,186.5 493.5,186.7 499.0,186.8 504.5,187.0 510.0,187.1 515.5,187.3 521.0,187.4 526.5,187.5 532.0,187.7 537.5,187.8 543.0,187.9 548.5,188.0 554.0,188.1 559.5,188.2 565.0,188.3 570.5,188.3 576.0,188.4 581.5,188.5 587.0,188.6 592.5,188.6 598.0,188.7 603.5,188.8 609.0,188.8 614.5,188.9 620.0,188.9" fill="none" stroke="#2d4f73" stroke-width="2"/><polyline points="70.0,30.0 75.5,66.2 81.0,94.2 86.5,115.9 92.0,132.6 97.5,145.6 103.0,155.7 108.5,163.4 114.0,169.4 119.5,174.1 125.0,177.7 130.5,180.5 136.0,182.6 141.5,184.3 147.0,185.6 152.5,186.6 158.0,187.4 163.5,188.0 169.0,188.4 174.5,188.8 180.0,189.1 185.5,189.3 191.0,189.4 196.5,189.6 202.0,189.7 207.5,189.7 213.0,189.8 218.5,189.8 224.0,189.9 229.5,189.9 235.0,189.9 240.5,189.9 246.0,190.0 251.5,190.0 257.0,190.0 262.5,190.0 268.0,190.0 273.5,190.0 279.0,190.0 284.5,190.0 290.0,190.0 295.5,190.0 301.0,190.0 306.5,190.0 312.0,190.0 317.5,190.0 323.0,190.0 328.5,190.0 334.0,190.0 339.5,190.0 345.0,190.0 350.5,190.0 356.0,190.0 361.5,190.0 367.0,190.0 372.5,190.0 378.0,190.0 383.5,190.0 389.0,190.0 394.5,190.0 400.0,190.0 405.5,190.0 411.0,190.0 416.5,190.0 422.0,190.0 427.5,190.0 433.0,190.0 438.5,190.0 444.0,190.0 449.5,190.0 455.0,190.0 460.5,190.0 466.0,190.0 471.5,190.0 477.0,190.0 482.5,190.0 488.0,190.0 493.5,190.0 499.0,190.0 504.5,190.0 510.0,190.0 515.5,190.0 521.0,190.0 526.5,190.0 532.0,190.0 537.5,190.0 543.0,190.0 548.5,190.0 554.0,190.0 559.5,190.0 565.0,190.0 570.5,190.0 576.0,190.0 581.5,190.0 587.0,190.0 592.5,190.0 598.0,190.0 603.5,190.0 609.0,190.0 614.5,190.0 620.0,190.0" fill="none" stroke="#7a1f1f" stroke-width="2"/>
<line x1="180" y1="190" x2="180" y2="30" stroke="#555" stroke-dasharray="3 3"/>
<text x="186" y="127.4" class="ts" fill="#2d4f73">37%</text>
<text x="186" y="183.0" class="ts td">0,6%</text>
<text x="560" y="80.0" class="ts" fill="#888">f = 0,1%</text>
<text x="420" y="174.2" class="ts" fill="#2d4f73">f = 1%</text>
<text x="100" y="185.4" class="ts td">f = 5%</text>
<text x="355" y="230" text-anchor="middle" class="ts">n, entradas sorteadas</text>
<text x="20" y="105" class="ts" transform="rotate(-90 20 105)" text-anchor="middle">chance de o defeito escapar</text>
</svg>
<figcaption>Figura 41.1 — (1 − f)ⁿ: a chance de um defeito que afeta a fração f das entradas escapar de n sorteios. Erro raro pede caso escolhido.</figcaption>
</figure>

**Zero falhas em `n` tentativas é uma medida, e não uma garantia.** Se a
taxa real de falha fosse `p`, a chance de ver zero falhas em `n` tentativas
seria `(1 − p)^n`. Com 95% de confiança, a taxa real é menor que

```
    p < 3 / n            (a "regra de três")
```

Dez mil comandos sem erro dizem que a taxa de erro é menor que 3 em 10 000.
Não dizem que é zero.

### 41.1 A regra que protege os testes

A regra nº 5 do projeto diz: se um teste de resposta conhecida falha, o erro
está no código, e não no vetor. Ninguém ajusta o vetor, relaxa a comparação
ou pula o teste.

A regra só se sustenta com disciplina de procedência:

- Todo vetor externo tem a origem (URL) e o SHA-256 registrados em
  `vectors/MANIFEST.txt`. Um script confere os hashes.
- Nenhum vetor é escrito de memória. Os vetores embutidos no firmware são
  gerados por programa (`scripts/mkkat.py`) a partir dos arquivos oficiais.
- Onde não existe vetor oficial público, o projeto diz isso, e marca a fonte
  como secundária (seção 38.3).

### 41.2 Os quatro lugares onde se testa

| Lugar | O que roda | Velocidade | O que só ele vê |
|---|---|---|---|
| No PC | o C do firmware compilado com `gcc`, e o Python | segundos | a lógica, contra milhares de casos |
| Simulação do circuito | o hardware e o firmware reais, ciclo a ciclo | 12 s por milissegundo simulado | sinais internos, falhas provocadas, o tempo em ciclos |
| No boot | o autoteste do próprio equipamento | 28 ms | o equipamento **desta** placa, **agora** |
| Na placa | os comandos, pela serial e pela rede | tempo real | o silício: temperatura, ruído, o gerador aleatório de verdade |

Cada lugar cobre o que os outros não alcançam. O teste no PC não prova que o
firmware fala certo com o coprocessador. A simulação não prova nada sobre o
ruído físico. A placa não deixa ver por dentro.

A ordem é fixa: PC, simulação, placa. Um erro de enchimento que aparece na
placa aparece como "resposta errada", sem pista. Na simulação, o mesmo erro
aparece com todos os sinais à vista.


<figure class="fig">
<svg viewBox="0 0 680 190" xmlns="http://www.w3.org/2000/svg">
<rect class="cxv" x="10" y="40" width="150" height="70"/><text x="85" y="62" text-anchor="middle" class="tb">no PC</text><text x="85" y="80" text-anchor="middle" class="ts">C com gcc, e Python</text><text x="85" y="94" text-anchor="middle" class="ts">segundos</text>
<rect class="cxa" x="180" y="40" width="150" height="70"/><text x="255" y="62" text-anchor="middle" class="tb">simulação</text><text x="255" y="80" text-anchor="middle" class="ts">circuito e firmware reais</text><text x="255" y="94" text-anchor="middle" class="ts">horas</text>
<rect class="cx" x="350" y="40" width="150" height="70"/><text x="425" y="62" text-anchor="middle" class="tb">na placa</text><text x="425" y="80" text-anchor="middle" class="ts">o silício, serial e rede</text><text x="425" y="94" text-anchor="middle" class="ts">minutos</text>
<rect class="cxd" x="520" y="40" width="150" height="70"/><text x="595" y="62" text-anchor="middle" class="tb">no boot</text><text x="595" y="80" text-anchor="middle" class="ts">o autoteste</text><text x="595" y="94" text-anchor="middle" class="ts">28 ms, sempre</text>
<line class="ln" x1="160" y1="75" x2="178" y2="75" marker-end="url(#seta)"/>
<line class="ln" x1="330" y1="75" x2="348" y2="75" marker-end="url(#seta)"/>
<line class="ln" x1="500" y1="75" x2="518" y2="75" marker-end="url(#seta)"/>
<text x="85" y="130" text-anchor="middle" class="ts">milhares de casos</text><text x="85" y="144" text-anchor="middle" class="ts">e as bordas</text>
<text x="255" y="130" text-anchor="middle" class="ts">sinais internos,</text><text x="255" y="144" text-anchor="middle" class="ts">falhas provocadas</text>
<text x="425" y="130" text-anchor="middle" class="ts">ruído, temperatura,</text><text x="425" y="144" text-anchor="middle" class="ts">o gerador de verdade</text>
<text x="595" y="130" text-anchor="middle" class="ts">esta placa,</text><text x="595" y="144" text-anchor="middle" class="ts">agora</text>
<text x="340" y="178" text-anchor="middle" class="ts">o que só aquele lugar vê; um erro achado mais à esquerda custa menos para achar a causa</text>
</svg>
<figcaption>Figura 41.2 — Os quatro lugares onde se testa. Cada um cobre o que os outros não alcançam.</figcaption>
</figure>

### 41.3 O firmware de teste

Quase todo testbench do circuito roda o **firmware de produção**: o mesmo
binário que vai para a placa. O testbench faz o papel do operador e do host,
manda comandos e confere as respostas. A lista completa está no apêndice
F.7.

Três testbenches não podem fazer isso, porque o que eles testam não é
alcançado por um comando dentro do tempo da simulação:

- **O teste de primalidade.** A geração de um par RSA (`R0`) procura dois
  primos de 1024 bits. Ela sorteia candidatos e testa cada um com o
  Miller-Rabin (seção 42.6), até achar um primo. Na placa, isso leva de 13 a
  44 s. A simulação anda cerca de 12 s por milissegundo simulado, e 44 s
  simulados custariam cerca de 6 dias. O Miller-Rabin não tem comando
  próprio: ele só roda dentro do `R0`.
- **O MAC Ethernet pela CPU** (etapa 9.2) e **a pilha TCP/IP** (etapa 9.3).
  Eles foram testados antes de existir a porta host, o primeiro serviço de
  rede da produção. Sem um serviço, não há o que mandar pela rede.

A solução é um **firmware de teste**: o código de produção, mais umas poucas
linhas que só entram quando se compila com uma opção. Essas linhas chamam a
função testada depois do boot e escrevem o resultado na serial. O testbench
lê a serial e confere.

| Variante | Testbench | O que as linhas a mais fazem |
|---|---|---|
| `HSM_TESTE_MR=1` | `tb_rsa_mr` | testam três números do vetor de primalidade do CAVP, um primo e dois compostos, e escrevem o veredito de cada um. O primo tem de passar nas 5 rodadas, e os compostos têm de ser recusados |
| `HSM_TESTE_ETH=1` | `tb_eth_soc` | devolvem cada quadro Ethernet de um tipo reservado a teste (EtherType `0x88B5`) com os endereços trocados. Antes, provocam pela CPU os acessos que o decodificador do barramento tem de recusar |
| `HSM_TESTE_ETH=1` | `tb_eth_tcp` | ligam a pilha TCP/IP com um serviço de eco na porta 1500: o que chega pela conexão volta igual |

<figure class="fig">
<svg viewBox="0 0 680 230" xmlns="http://www.w3.org/2000/svg">
<rect class="cxv" x="230" y="90" width="220" height="70"/><text x="340" y="114" text-anchor="middle" class="tb">código de produção</text><text x="340" y="132" text-anchor="middle" class="ts">Miller-Rabin, driver do MAC, pilha</text><text x="340" y="148" text-anchor="middle" class="ts">o mesmo nos dois firmwares</text>
<rect class="cx" x="10" y="20" width="200" height="60"/><text x="110" y="44" text-anchor="middle" class="tb">firmware de produção</text><text x="110" y="62" text-anchor="middle" class="ts">um comando chama: R0, porta host</text>
<rect class="cxa" x="470" y="20" width="200" height="60"/><text x="570" y="44" text-anchor="middle" class="tb">firmware de teste</text><text x="570" y="62" text-anchor="middle" class="ts">linhas a mais chamam, no boot</text>
<line class="ln" x1="160" y1="80" x2="250" y2="88" marker-end="url(#seta)"/>
<line class="ln" x1="520" y1="80" x2="430" y2="88" marker-end="url(#seta)"/>
<rect class="cx" x="10" y="160" width="200" height="50"/><text x="110" y="182" text-anchor="middle" class="ts">vai para a placa</text><text x="110" y="198" text-anchor="middle" class="ts">hash conferido pelo hsmtool build</text>
<rect class="cxa" x="470" y="160" width="200" height="50"/><text x="570" y="182" text-anchor="middle" class="ts">só na simulação</text><text x="570" y="198" text-anchor="middle" class="ts">resultado escrito na serial</text>
<line class="ln" x1="110" y1="80" x2="110" y2="158" marker-end="url(#seta)"/>
<line class="ln" x1="570" y1="80" x2="570" y2="158" marker-end="url(#seta)"/>
</svg>
<figcaption>Figura 41.3 — O firmware de teste muda quem chama, e não o que é chamado.</figcaption>
</figure>

Três regras fazem isso valer como teste:

- **O código testado é o de produção.** Muda só quem o chama. Se o firmware
  de teste tivesse a sua própria cópia do Miller-Rabin, o teste provaria a
  cópia.
- **O caminho até o código é provado em outro lugar.** O `tb_rsa_mr` prova o
  Miller-Rabin, e não o `R0`. O `R0` inteiro é provado na placa: o
  equipamento gera pares, e um programa independente confere as assinaturas
  feitas com eles (seção 48.1). A pilha da produção é provada pelos
  testbenches da porta host (`tb_eth_host`, `tb_eth_robusto`).
- **O firmware de teste nunca é o da placa.** As linhas a mais são um caminho
  de execução que não passa pela tabela de comandos, pela checagem de
  estado nem pelo log. Num equipamento entregue, código de teste esquecido
  é um caminho que ninguém audita. A memória de código do firmware de teste
  tem outro SHA-256, e o `hsmtool build` acusaria a troca na placa.

Na suíte, os três rodam sozinhos, depois de todos os outros. O firmware é
parte da imagem compilada que todos os testbenches compartilham, e trocá-lo
com outros testbenches rodando mudaria o firmware deles no meio da
simulação. Depois dos três, a imagem de produção volta.

O mesmo vale para os **bitstreams de bancada**: os de diagnóstico, sem CPU
(o da serial e o da Ethernet, seção 32), o do injetor de falha (seção 46.3)
e o do PUF (seção 29). Cada um tem o seu testbench, e nenhum é o de
produção.

## 42. Testes de resposta conhecida

Um **KAT** (*Known Answer Test*) dá uma entrada e cobra a saída exata.
Para uma função determinística, é o teste mais forte que existe: a saída de
um AES tem 128 bits, e um AES errado acerta um vetor por acaso com chance de
`2⁻¹²⁸`.

A força de um conjunto de KATs está na escolha dos vetores. Os conjuntos do
NIST são desenhados para que cada parte do algoritmo seja exercitada por
algum vetor.

### 42.1 AES-256

**O que é.** O AES é a cifra de bloco padrão. Ele transforma um bloco de 16 bytes em outro, sob uma chave de 32 bytes, e a mesma chave desfaz a transformação. Aqui ele protege quase tudo: o key block, os dados do `C0`, o gerador aleatório e o KCV. Fica no coprocessador (seção 25).

**Como é testado.**

1620 vetores: 405 em cada combinação de modo (ECB, CBC) e direção. São
quatro famílias, e cada uma procura um tipo de erro:

| Família | Como é | O erro que ela pega |
|---|---|---|
| GFSbox | chave zero, textos escolhidos | a caixa S e a aritmética do corpo finito |
| KeySbox | texto zero, chaves escolhidas | a caixa S dentro da expansão de chave |
| VarKey | um bit da chave ligado por vez, 256 vetores | bit de chave ignorado ou trocado de posição |
| VarTxt | um bit do bloco ligado por vez, 128 vetores | bit do bloco ignorado ou trocado de posição |

As duas últimas são as que pegam erro **estrutural**. Uma implementação com
dois bytes da chave trocados de lugar passa em todo vetor com chave zero, e
falha no VarKey.

Os mesmos vetores rodam em dois níveis: no núcleo de AES sozinho, e de novo
através do mapa de registradores do coprocessador. O segundo nível pega um
erro que o primeiro não vê: um núcleo certo atrás de um barramento com a
ordem das palavras invertida dá resultados perfeitamente errados.

**Onde roda.**

- na simulação: `tb_aes_kat` (o núcleo, 1620 vetores) e `tb_cfs` (os mesmos vetores pelo barramento)
- no boot: o autoteste (seção 47)
- na placa: `hsmhost.py confere`, com o PC refazendo o AES de cada volta

### 42.2 SHA-256, HMAC, CMAC e o gerador determinístico

**O que é.** O SHA-256 é uma função de hash: reduz uma mensagem de qualquer tamanho a 32 bytes, e ninguém consegue achar duas mensagens com o mesmo resultado. O HMAC e o CMAC são MACs: um código que só quem tem a chave calcula, e que denuncia uma mensagem alterada (seção 8). O gerador determinístico (CTR_DRBG) estica a entropia da fonte física em quantos bytes aleatórios forem pedidos (seção 10).

**Como é testado.**

- **SHA-256:** 65 mensagens, de 0 a 512 bits. O ponto delicado do SHA é o
  **enchimento**: a mensagem recebe um bit 1, zeros, e o tamanho em 64 bits.
  Uma mensagem de 448 a 511 bits não cabe com o enchimento num bloco, e
  transborda para o segundo. Os vetores cobrem os dois lados dessa borda.
- **HMAC-SHA-256:** os casos da RFC 4231, que incluem chave maior que o
  bloco. Nesse caso a chave é trocada pelo hash dela, e é o ramo que uma
  implementação apressada esquece.
- **CMAC-AES-256:** vetores do CAVP. Eles só trazem a tag **truncada**, e a
  comparação é sobre os bytes que o vetor tem. Os últimos 6 bytes da tag não
  são cobertos por vetor oficial, e o projeto registra essa lacuna.
- **CMAC-TDES** (etapa 8.7): vetores do mesmo arquivo do CAVP, 96 com chave
  dupla e 96 com tripla, mensagens de 0, 7, 8, 15, 16 e 32 bytes, que passam
  pelos três ramos do CMAC (vazia, último bloco incompleto, último bloco
  cheio). O C do firmware, compilado no PC, e a biblioteca `cryptography`
  dão todas as tags. Uma lacuna, registrada: os vetores de chave **dupla**
  só trazem tag truncada (5 e 7 bytes), e nenhum vetor oficial confere o
  último byte da tag com chave dupla. Quem confere são os key blocks versão
  B da seção 43.7, cujo MAC de 8 bytes vem de uma KBPK dupla.
- **CTR_DRBG:** o gerador determinístico é uma função: mesma semente, mesma
  saída. O vetor dá a entropia, o nonce e os bytes esperados depois de duas
  chamadas. Isso testa o algoritmo do gerador, e não a qualidade da
  entropia, que é assunto da seção 44.

**Onde roda.**

- no PC: `test_cmac_tdes.py` (o CMAC-TDES, contra a biblioteca `cryptography`)
- na simulação: `tb_sha256_kat` (o núcleo) e `tb_cfs` (pelo barramento). O HMAC, o CMAC-AES e o gerador rodam no autoteste, e o autoteste roda no boot de todo testbench do circuito inteiro
- no boot: o autoteste
- na placa: `hsmtool.py post`, e `hsmhost.py confere`, com o PC refazendo o CMAC

### 42.3 DES e 3DES

**O que é.** O DES é a cifra de bloco antiga: blocos de 8 bytes e chave de 56 bits. O 3DES aplica o DES três vezes, com duas ou três chaves diferentes. O mercado de pagamento ainda o usa (seção 39).

**Como é testado.**

O DES é feito de tabelas: duas permutações, uma expansão, oito caixas S e o
escalonamento de chave (seção 39.2). Um número errado numa tabela dá uma
cifra que funciona, se desfaz, e não é o DES. Os KATs da SP 800-20 foram
feitos para esse erro, tabela por tabela:

| Família | Vetores | O que exercita |
|---|---|---|
| Texto variável | 64 | cada bit do bloco: a permutação inicial e a expansão |
| Permutação inversa | 64 | a permutação final |
| Chave variável | 56 | cada bit útil da chave: a tabela PC-1 |
| Operação de permutação | 32 | a permutação P |
| Tabela de substituição | 19 | cada uma das 64 entradas das 8 caixas S |

Somados aos testes de várias mensagens, com chave dupla e tripla em ECB e
CBC, são 1000 vetores. A implementação em Python e a em C passam em todos.
O autoteste do equipamento leva 25 deles: os 19 de substituição, porque uma
caixa S errada é o defeito mais provável de uma tabela copiada, e seis
mensagens.

**Onde roda.**

- no PC: `test_des.py` (os 1000 vetores, no C e no Python)
- na simulação: `tb_tdes` (as chaves e o autoteste de primeiro uso) e `tb_mac3` (um vetor CBC do NIST)
- no boot: o autoteste de primeiro uso, com 25 vetores
- na placa: `hsmhost.py tdes-confere`

### 42.4 RSA

**O que é.** O RSA usa um par de chaves: a privada assina, e a pública confere a assinatura. A conta é uma exponenciação com números de 2048 bits, feita no coprocessador pelo produto de Montgomery (seção 30).

**Como é testado.**

**Verificar.** O vetor dá `n`, `e`, a mensagem e a assinatura `S`. O teste
calcula `S^e mod n` e exige o bloco PKCS#1 v1.5 inteiro (seção 30). Um
segundo teste troca um bit de `S` e exige a **recusa**: uma verificação que
aceita tudo passa no primeiro teste e falha no segundo.

**Assinar.** O PKCS#1 v1.5 é determinístico, então a assinatura tem resposta
conhecida. O vetor do CAVP dá `n`, `e` e `d`, e o equipamento assina pelo
Teorema Chinês do Resto, que precisa de `p` e `q`. O programa que prepara o
vetor os recupera de `e·d − 1`, que é múltiplo de `(p − 1)(q − 1)`:

```
    escreve  e·d − 1 = 2^s · t,  com t ímpar
    sorteia  g,  calcula  x = g^t mod n
    eleva x ao quadrado até achar  x ≠ ±1  com  x² = 1 (mod n)
    então    mdc(x − 1, n)  é um dos primos
```

Funciona porque um número diferente de `±1` cujo quadrado é 1 só existe
módulo um número composto, e ele separa os fatores. O programa confere que
`p · q` é o `n` do vetor, e que a assinatura por CRT é o `S` do vetor.

**O multiplicador.** Antes de qualquer RSA, o produto de Montgomery é
testado sozinho contra inteiros do Python, com os casos de borda: 0, 1,
`n − 1`, e `R mod n`. São os valores em que a subtração final decide o
resultado.

**Onde roda.**

- na simulação: `tb_rsa_mont` (o multiplicador, o tempo constante e a verificação com vetores do CAVP) e `tb_rsa` (o comando `R4`)
- no boot: a verificação; a assinatura, no primeiro uso
- na placa: `hsmhost.py rsa-cavp` e `rsa-confere`

### 42.5 ECDSA

**O que é.** O ECDSA faz o mesmo que o RSA, assinar e conferir, sobre uma curva elíptica (a P-256). A chave privada tem 32 bytes em vez de 256. Cada assinatura usa um número secreto `k` novo (seção 30).

**Como é testado.**

**Verificar.** Os vetores do CAVP vêm com o veredito: válido, ou inválido
com a causa (mensagem, `r`, `s` ou chave pública alterados). O teste exige o
veredito certo em cada um.

**Assinar.** A assinatura usa um `k` sorteado, então não tem resposta
conhecida (seção 30). Há duas saídas, e o projeto usa as duas:

- No autoteste, uma entrada interna recebe o `k` **do vetor**. Com ele, `r`
  e `s` têm de ser os do vetor. Nenhum comando alcança essa entrada.
- Nos testes na placa, a assinatura é conferida pela **verificação**, com
  uma implementação independente e só com a chave pública.

**Os casos que os vetores não cobrem.** A multiplicação de ponto falha para
os escalares `1`, `n − 1` e `n − 2`, se a implementação não os tratar: um
ponto intermediário vira o ponto no infinito. Um escalar sorteado cai num
deles com chance de `3 / 2²⁵⁶`. Nenhum vetor do CAVP os usa, e nenhum
sorteio os acharia. O teste os inclui de propósito, junto com os casos de
exceção da soma de pontos (pontos iguais, pontos opostos, escalar zero).

**Validação da chave pública.** Os vetores de validação trazem pontos fora
da curva e coordenadas fora da faixa. O equipamento tem de recusá-los antes
de qualquer conta.

**Onde roda.**

- no PC: `test_ecc.py` (52 vetores do CAVP e os casos de borda, com o coprocessador imitado em C)
- na simulação: `tb_ecdsa`
- no boot: o autoteste de primeiro uso
- na placa: `hsmhost.py ecdsa-cavp` e `ecdsa-confere`

### 42.6 Primalidade

**O que é.** Uma chave RSA nasce de dois primos grandes, de 1024 bits cada.
Não há fórmula que produza um primo desse tamanho. O equipamento sorteia um
número ímpar e pergunta se ele é primo. Se não for, sorteia outro. Dividir o
candidato por todos os números até a raiz dele levaria mais tempo que a idade
do universo. O **teste de Miller-Rabin** responde à pergunta com algumas
exponenciações.

Cada rodada escolhe uma base `b` ao acaso e faz uma conta com ela. Um primo
passa em toda rodada, com qualquer base. Um número composto é pego por pelo
menos três de cada quatro bases. Então, um candidato que passa em várias
rodadas seguidas é primo com probabilidade muito alta, mas nunca certa. A
conta de cada rodada, com o exemplo do 561, está na seção 30, "Gerar a
chave: procurar primos".

**Como é testado.** O teste tem resposta conhecida: o CAVP dá números primos
e números compostos escolhidos. O firmware tem de aceitar o primo e recusar
os compostos. Como o Miller-Rabin não tem comando próprio, o `tb_rsa_mr` usa
o firmware de teste da seção 41.3. Na placa, o teste roda dentro de cada
`R0`, e as assinaturas feitas com o par gerado são conferidas fora.

A conta do erro é a parte interessante. Cada rodada de Miller-Rabin deixa
passar um composto com chance de no máximo `1/4`. Com 5 rodadas, o pior caso
seria `4⁻⁵ = 2⁻¹⁰`, o que é muito. A norma (FIPS 186-5, tabela B.1) fixa 5
rodadas mesmo assim, porque o pior caso não é o caso que ocorre: o candidato
é **sorteado**, e para um número sorteado de 1024 bits a chance de ser um
composto que engana 5 rodadas é menor que `2⁻¹¹²` (Damgård, Landrock e
Pomerance, 1993). A garantia é sobre a média dos candidatos, e só vale
porque o candidato vem de um gerador aleatório aprovado.

**Onde roda.**

- na simulação: `tb_rsa_mr`, com o firmware de teste (seção 41.3)
- na placa: dentro de cada `R0`, pelo `hsmhost.py rsa-confere` e `pkcs8-confere`

## 43. Testes de formato e de protocolo

Um formato não é uma função matemática: é um acordo sobre a posição dos
bytes. Não existe "resposta certa" calculável, só a norma. Os testes de
formato usam as outras três referências da seção 41.

### 43.1 O key block

**O que é.** O key block (X9.143) é o envelope de uma chave fora do equipamento. Ele leva a chave cifrada, um cabeçalho que diz para que ela serve, e um MAC que cobre os dois. Sem a LMK, ninguém o abre nem o altera (seção 8).

**Como é testado.**

- **O vetor de terceiros** prova o caminho de **abrir**: derivar as
  subchaves, decifrar e conferir o MAC, contra um bloco que este projeto não
  fez.
- **Ida e volta** prova o caminho de **fechar**. Fechar usa enchimento
  aleatório, então dois blocos da mesma chave são diferentes, e não há
  resposta conhecida.
- **Um bit trocado em cada posição.** O teste troca um caractere em cada uma
  das posições do bloco, uma por vez, e exige a recusa em todas. É o teste
  mais valioso dos três. Uma implementação que esquece de pôr o cabeçalho
  dentro do MAC passa no vetor e na ida e volta, e só falha aqui.
- **As duas subchaves têm de ser diferentes.** Se a chave de cifra e a de
  autenticação coincidissem, todos os testes acima passariam, e um oráculo
  de MAC viraria um oráculo de cifra.

O MAC do bloco tem 128 bits. Quem não tem a chave acerta um MAC com chance
de `2⁻¹²⁸` por tentativa.


<figure class="fig">
<svg viewBox="0 0 680 170" xmlns="http://www.w3.org/2000/svg">
<text x="20" y="20" class="ts">as 112 posições de um key block AES; troca-se um caractere por vez</text>
<rect class="cxa" x="20" y="30" width="20" height="22"/><text x="30" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="42" y="30" width="20" height="22"/><text x="52" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="64" y="30" width="20" height="22"/><text x="74" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="86" y="30" width="20" height="22"/><text x="96" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="108" y="30" width="20" height="22"/><text x="118" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="130" y="30" width="20" height="22"/><text x="140" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="152" y="30" width="20" height="22"/><text x="162" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="174" y="30" width="20" height="22"/><text x="184" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="196" y="30" width="20" height="22"/><text x="206" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="218" y="30" width="20" height="22"/><text x="228" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="240" y="30" width="20" height="22"/><text x="250" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="262" y="30" width="20" height="22"/><text x="272" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="284" y="30" width="20" height="22"/><text x="294" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="306" y="30" width="20" height="22"/><text x="316" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="328" y="30" width="20" height="22"/><text x="338" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cxa" x="350" y="30" width="20" height="22"/><text x="360" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="372" y="30" width="20" height="22"/><text x="382" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="394" y="30" width="20" height="22"/><text x="404" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="416" y="30" width="20" height="22"/><text x="426" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="438" y="30" width="20" height="22"/><text x="448" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="460" y="30" width="20" height="22"/><text x="470" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="482" y="30" width="20" height="22"/><text x="492" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="504" y="30" width="20" height="22"/><text x="514" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="526" y="30" width="20" height="22"/><text x="536" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="548" y="30" width="20" height="22"/><text x="558" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="570" y="30" width="20" height="22"/><text x="580" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="592" y="30" width="20" height="22"/><text x="602" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="614" y="30" width="20" height="22"/><text x="624" y="46" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="20" y="56" width="20" height="22"/><text x="30" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="42" y="56" width="20" height="22"/><text x="52" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="64" y="56" width="20" height="22"/><text x="74" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="86" y="56" width="20" height="22"/><text x="96" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="108" y="56" width="20" height="22"/><text x="118" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="130" y="56" width="20" height="22"/><text x="140" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="152" y="56" width="20" height="22"/><text x="162" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="174" y="56" width="20" height="22"/><text x="184" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="196" y="56" width="20" height="22"/><text x="206" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="218" y="56" width="20" height="22"/><text x="228" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="240" y="56" width="20" height="22"/><text x="250" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="262" y="56" width="20" height="22"/><text x="272" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="284" y="56" width="20" height="22"/><text x="294" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="306" y="56" width="20" height="22"/><text x="316" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="328" y="56" width="20" height="22"/><text x="338" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="350" y="56" width="20" height="22"/><text x="360" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="372" y="56" width="20" height="22"/><text x="382" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="394" y="56" width="20" height="22"/><text x="404" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="416" y="56" width="20" height="22"/><text x="426" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="438" y="56" width="20" height="22"/><text x="448" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="460" y="56" width="20" height="22"/><text x="470" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="482" y="56" width="20" height="22"/><text x="492" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="504" y="56" width="20" height="22"/><text x="514" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="526" y="56" width="20" height="22"/><text x="536" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="548" y="56" width="20" height="22"/><text x="558" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="570" y="56" width="20" height="22"/><text x="580" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="592" y="56" width="20" height="22"/><text x="602" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="614" y="56" width="20" height="22"/><text x="624" y="72" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="20" y="82" width="20" height="22"/><text x="30" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="42" y="82" width="20" height="22"/><text x="52" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="64" y="82" width="20" height="22"/><text x="74" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="86" y="82" width="20" height="22"/><text x="96" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="108" y="82" width="20" height="22"/><text x="118" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="130" y="82" width="20" height="22"/><text x="140" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="152" y="82" width="20" height="22"/><text x="162" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="174" y="82" width="20" height="22"/><text x="184" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="196" y="82" width="20" height="22"/><text x="206" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="218" y="82" width="20" height="22"/><text x="228" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="240" y="82" width="20" height="22"/><text x="250" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="262" y="82" width="20" height="22"/><text x="272" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="284" y="82" width="20" height="22"/><text x="294" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="306" y="82" width="20" height="22"/><text x="316" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="328" y="82" width="20" height="22"/><text x="338" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="350" y="82" width="20" height="22"/><text x="360" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="372" y="82" width="20" height="22"/><text x="382" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="394" y="82" width="20" height="22"/><text x="404" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="416" y="82" width="20" height="22"/><text x="426" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="438" y="82" width="20" height="22"/><text x="448" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="460" y="82" width="20" height="22"/><text x="470" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="482" y="82" width="20" height="22"/><text x="492" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="504" y="82" width="20" height="22"/><text x="514" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cx" x="526" y="82" width="20" height="22"/><text x="536" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="548" y="82" width="20" height="22"/><text x="558" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="570" y="82" width="20" height="22"/><text x="580" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="592" y="82" width="20" height="22"/><text x="602" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="614" y="82" width="20" height="22"/><text x="624" y="98" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="20" y="108" width="20" height="22"/><text x="30" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="42" y="108" width="20" height="22"/><text x="52" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="64" y="108" width="20" height="22"/><text x="74" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="86" y="108" width="20" height="22"/><text x="96" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="108" y="108" width="20" height="22"/><text x="118" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="130" y="108" width="20" height="22"/><text x="140" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="152" y="108" width="20" height="22"/><text x="162" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="174" y="108" width="20" height="22"/><text x="184" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="196" y="108" width="20" height="22"/><text x="206" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="218" y="108" width="20" height="22"/><text x="228" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="240" y="108" width="20" height="22"/><text x="250" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="262" y="108" width="20" height="22"/><text x="272" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="284" y="108" width="20" height="22"/><text x="294" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="306" y="108" width="20" height="22"/><text x="316" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="328" y="108" width="20" height="22"/><text x="338" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="350" y="108" width="20" height="22"/><text x="360" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="372" y="108" width="20" height="22"/><text x="382" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="394" y="108" width="20" height="22"/><text x="404" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="416" y="108" width="20" height="22"/><text x="426" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="438" y="108" width="20" height="22"/><text x="448" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="460" y="108" width="20" height="22"/><text x="470" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="482" y="108" width="20" height="22"/><text x="492" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="504" y="108" width="20" height="22"/><text x="514" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="526" y="108" width="20" height="22"/><text x="536" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="548" y="108" width="20" height="22"/><text x="558" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="570" y="108" width="20" height="22"/><text x="580" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="592" y="108" width="20" height="22"/><text x="602" y="124" text-anchor="middle" class="ts td">✗</text><rect class="cxv" x="614" y="108" width="20" height="22"/><text x="624" y="124" text-anchor="middle" class="ts td">✗</text>
<rect class="cxa" x="20" y="142" width="14" height="14"/><text x="40" y="154" class="ts">cabeçalho (16)</text>
<rect class="cx" x="150" y="142" width="14" height="14"/><text x="170" y="154" class="ts">corpo cifrado (64)</text>
<rect class="cxv" x="300" y="142" width="14" height="14"/><text x="320" y="154" class="ts">MAC (32)</text>
<text x="420" y="154" class="ts td">✗ = o equipamento tem de recusar</text>
</svg>
<figcaption>Figura 43.1 — O teste de um caractere trocado. Uma implementação que deixa o cabeçalho fora do MAC passa nos outros testes e falha nas 16 primeiras casas.</figcaption>
</figure>

**O acordo entre as duas implementações.** O formato está escrito em C e em
Python. Um teste gera 100 chaves no equipamento, exporta, abre no Python, e
faz o caminho inverso. Se uma das duas leu a norma errado, as duas discordam
no primeiro bloco: a discordância num formato é sistemática, e não rara.

**Onde roda.**

- no PC: `test_tr31.py` (o vetor de terceiros, um bit trocado em cada posição, blocos malformados)
- na simulação: `tb_tr31_block` (o C no processador real), `tb_keystore` e `tb_ascii`
- no boot: o autoteste abre o vetor e recusa o bloco adulterado
- na placa: `hsmhost.py confere`, com o PC abrindo os blocos com a LMK

### 43.2 O PIN block

**O que é.** O PIN do portador nunca viaja sozinho. Ele vai misturado com o número do cartão num bloco de 8 ou 16 bytes, cifrado: o PIN block. Este equipamento usa os formatos 0 (3DES) e 4 (AES) (seção 33). Traduzir é abrir o bloco sob uma chave e fechá-lo sob outra, sem o PIN sair do equipamento (seção 34).

**Como é testado.**

- Os três valores de terceiros cobrem o campo do PIN, o campo do PAN e um
  bloco cifrado completo.
- O C do firmware e o Python são comparados na forma dos campos, para todo
  tamanho de PIN e de PAN.
- A conferência do formato é testada com campos válidos e com cada nibble
  alterado para cada um dos outros 15 valores.
- **Formato 0.** Onze valores de terceiros cobrem o bloco em claro, isto é,
  o campo do PIN já combinado com o campo do PAN: seis blocos bem formados e
  cinco malformados. A cifra do formato 0 é um bloco de 3DES, que tem vetor
  oficial (seção 42.3). O C e o Python são comparados no campo do PAN, na
  conferência do campo e nas duas conversões entre a forma do formato 0 e a
  do formato 4.
- **O formato 0 não tem aleatório, e o teste usa isso.** O bloco traduzido é
  previsível: o testbench compara os 8 bytes que o firmware devolve com os
  que o Python calculou, um a um. No formato 4 isso não é possível, e o
  teste tem de abrir o bloco para conferir.

**Quanto vale a conferência do formato.** Um bloco aberto com a chave
errada, ou com o PAN errado, é um bloco de 16 bytes ao acaso. A chance de
ele passar na conferência é a soma, sobre os tamanhos de PIN de 4 a 12, de:

```
    1/16          o controle é 4
  · 1/16          o tamanho é este
  · (10/16)^n     os n dígitos são de 0 a 9
  · (1/16)^(14−n) o enchimento é A
```

A soma dá cerca de `2⁻²⁴`: um bloco ao acaso em 17 milhões passa. Quem
domina a conta é o PIN de 12 dígitos, que só tem dois nibbles de enchimento
para conferir. Um PIN de 4 dígitos tem dez. A conferência serve para pegar
chave e PAN trocados, e não é barreira contra quem pode perguntar milhões de
vezes: esse é o papel do log e do controle de acesso ao comando.

A conta do formato 0 é a mesma, com controle `0` e enchimento `F`, e dá o
mesmo `2⁻²⁴`. Os dois formatos têm `10⁴ + 10⁵ + … + 10¹²` campos válidos,
cerca de `1,1 × 10¹²`, em `2⁶⁴` possíveis.

**Medir um vazamento.** No formato 0, o veredito da conferência depende do
PIN quando quem pede informa um PAN alterado (seção 34.3). O teste de PC faz
o papel do atacante: troca um dígito do PAN por vez, anota só "passou" ou
"recusou", e agrupa os valores do dígito do PIN que dão as mesmas respostas.
Valores no mesmo grupo são indistinguíveis para o atacante. A medida é o
tamanho médio do grupo:

```
   candidatos que sobram  =  soma, sobre os grupos, de  (tamanho)² / 10
```

Com um grupo só, de 10, sobram 10: nada vazou. Com dez grupos de 1, sobra 1:
o dígito saiu inteiro. A medida deu 3,92, na média sobre os dez dígitos do
PAN. O teste também cobra o que **não** pode vazar: os dois primeiros
dígitos do PIN e o último bit de cada dígito. É um teste que mede um defeito
conhecido do formato, e não um defeito do equipamento. Ele existe para o
número do manual sair de um programa, e para acusar se uma mudança no código
alterar o que o veredito revela.

**Onde roda.**

- no PC: `test_pinblock.py`
- na simulação: `tb_pin` (formato 4) e `tb_pin0` (formato 0 e a tradução entre formatos)
- na placa: `hsmhost.py pin-confere`

### 43.3 A verificação de PIN

**O que é.** O emissor confere o PIN sem guardá-lo. Ele guarda só um número derivado do PIN, o offset ou o PVV, calculado com uma chave de verificação. Na transação, o equipamento refaz a conta com o PIN que chegou e compara (seção 35).

**Como é testado.**

O método do offset e o PVV estão em norma paga e em documentação de
bandeira. A referência é de terceiros: 24 valores de uma biblioteca aberta,
fixados por hash.

| Valores | Cobrem | Não cobrem |
|---|---|---|
| 10 de offset para PIN, 10 de PIN para offset | a cifra dos dados de validação, a decimalização, a soma e a subtração módulo 10 | PIN com mais de 4 dígitos, outra tabela, chave tripla |
| 4 de PVV | a montagem do bloco de entrada, com dois índices e três contas, e a primeira passada da extração | a segunda passada |

O que os valores não cobrem é coberto pela comparação entre o C do firmware
e o Python, com casos escolhidos.

**Soma e subtração módulo 10.** Há 100 pares de dígitos (PIN, natural). O
teste percorre os 100, confere o offset de cada um, e confere que os outros
9 offsets são recusados: 100 aceitações e 900 recusas. Não sobra par sem
teste.

**A extração do PVV.** A segunda passada só entra quando o bloco cifrado tem
menos de 4 dígitos decimais. Um dígito hexadecimal é decimal com chance
10/16, e a chance de um bloco de 16 ter menos de 4 é

```
   P = soma, k de 0 a 3, de  C(16,k) · (10/16)^k · (6/16)^(16−k) = 1/2 214
```

Um teste de 5 000 sorteios veria o caso duas vezes, em média, e a chance de
não ver nenhuma seria `(1 − 1/2 214)^5 000 = 10%`. Por isso o teste não
depende do sorteio: ele **constrói** 300 blocos para cada quantidade de
decimais, de 0 a 16, com as posições sorteadas. São 5 100 blocos, e 1 200
deles exercitam a segunda passada.

**Tempo constante.** O PIN natural e o resultado da cifra do PVV são
segredo. O código de decimalização lê as 16 entradas da tabela em toda
volta e escolhe por máscara; a extração do PVV faz sempre as mesmas 128
voltas. O teste confere o **resultado** dessas funções, e não o tempo: a
propriedade está no código, por construção, e não tem medida aqui.

**A tabela autorizada.** O testbench pede a tabela ao console, com os
botões, para a chave do offset, e compara o MAC com o que o Python calcula
com a LMK e o KCV. São duas implementações da derivação e do MAC. Depois ele
espera o erro `17` em três casos:

| Caso | O que prova |
|---|---|
| um dígito da tabela trocado | o MAC cobre a tabela |
| um bit do MAC trocado | a conferência compara o MAC inteiro |
| o MAC da mesma tabela, feito para outra chave | o MAC cobre o KCV, e o equipamento usa o KCV da chave que abriu |

Um MAC de 64 bits ao acaso é aceito com chance de 2⁻⁶⁴ por tentativa. Na
placa, o `pinv-confere` repete o terceiro caso a cada volta, com uma chave
`V1` nova, e confere que a mesma tabela funciona com a chave certa.

**O veredito duplo** não tem teste que o dispare: provocar a discordância
pede uma falha de hardware no meio da conta. A seção 46.2 explica como a
dupla execução é testada nos comandos da fase 6.

**O que o teste não refaz.** A conta do ataque de decimalização (15 pedidos
em média) é do relatório de Bond e Zieliński, citado na seção 35.3. O
equipamento é testado pela defesa: tabela sem MAC não entra.

**Onde roda.**

- no PC: `test_pinverif.py`
- na simulação: `tb_pinv`
- na placa: `hsmhost.py pinv-confere`; com `--tabela`, a tabela autorizada com os botões

### 43.4 O CVV

**O que é.** O CVV são três dígitos calculados do número do cartão, da validade e do código de serviço, com uma chave do emissor. Há um para a tarja (CVV), um para o verso (CVV2) e um para o chip (iCVV) (seção 36).

**Como é testado.**

O método está em documentação de bandeira, sem vetor oficial público. A
referência é de terceiros: 7 valores de **três** bibliotecas abertas e
independentes, cada arquivo fixado por commit e por hash.

| Fonte | Valores | Cobrem |
|---|---|---|
| `psec` | 2 | PAN de 16 dígitos, chave com `A ≠ B`, códigos de serviço da tarja |
| jPOS | 2 | PAN de 12 dígitos, CVV2 (`000`), chave com `A = B` e com `A ≠ B` |
| `jmeter-iso8583` | 3 | o mesmo cartão nos três códigos: `101`, `000` e `999` |

As três fontes concordam com um mesmo algoritmo. Três implementações
escritas por pessoas diferentes que dão o mesmo número são mais fortes que
uma só: um erro de leitura do método teria de se repetir nas três.

No jPOS, a chave está cifrada sob a LMK de teste da biblioteca, e o valor em
claro vem num comentário. O KCV da declaração vai junto, e o teste confere o
KCV contra a chave. Se a leitura do comentário estivesse errada, o KCV não
bateria.

**Os valores de terceiros vão até o firmware.** O testbench embrulha a
chave da fonte num key block, pede o `W0`, e exige o código que a fonte
publicou. Não é só o Python que é conferido contra a fonte: é o equipamento.

**O que nenhum dos 7 cobre.** O caso em que faltam decimais e as letras
completam o código. A chance é

```
   P = soma, k de 0 a 2, de  C(16,k) · (10/16)^k · (6/16)^(16−k) = 1/18 113
```

Um teste de 5 000 sorteios veria o caso 0,28 vez, em média, e a chance de
não ver nenhuma seria `(1 − 1/18 113)^5 000 = 76%`. Por isso o teste de PC
**constrói** 300 blocos para cada quantidade de decimais, de 0 a 16. São
5 100 blocos, e 900 deles exercitam a segunda passada. O C do firmware e o
Python têm de concordar em todos.

**A montagem da entrada** é conferida entre o C e o Python para todo tamanho
de PAN, de 12 a 19, com 200 casos de cada.

**O retail MAC.** A conta do CVV é a da ISO/IEC 9797-1, algoritmo 3 (seção
36.1). A igualdade foi conferida por programa, em 2 000 chaves ao acaso,
quando o manual foi escrito. Ela não é um teste do equipamento: é o que
liga o CVV ao MAC de 3DES da etapa 8.9.

**O que o testbench prova no firmware real:**

| Caso | Espera |
|---|---|
| os 4 valores de terceiros, com as chaves das fontes | o código publicado |
| PAN inventado de 19 e de 12 dígitos | o código do Python |
| `W2` com o código certo, nos três códigos de serviço | `00` |
| `W2` com o primeiro ou o último dígito trocado | `01` |
| chave só de verificar no `W0`, só de gerar no `W2` | `11` |
| chave tripla, chave de outro uso (`V2`) | `11` |
| PAN de 11 dígitos, letra na validade | `16` |
| key block adulterado | `10` |

**O que o teste não prova.** A busca de 1 000 valores não é refeita: a conta
é simples (500 pedidos em média), e o controle é de fora do equipamento.
O veredito duplo, como na seção 43.3, não tem teste que o dispare.

**Onde roda.**

- no PC: `test_cvv.py`
- na simulação: `tb_cvv`
- na placa: `hsmhost.py cvv-confere`

### 43.5 O PKCS#8

**O que é.** O PKCS#8 é o formato padrão de uma chave privada, RSA ou de curva, em bytes DER. Aqui ele é o conteúdo do key block de uma chave assimétrica. É o que permite trocar essas chaves com outro software (seção 30).

**Como é testado.**

A codificação da chave privada é conferida contra uma biblioteca
independente, nos dois sentidos, e byte a byte: o que o firmware monta tem
de ser idêntico ao que a biblioteca monta para a mesma chave. Isso é mais
forte que "a biblioteca consegue abrir", porque uma biblioteca tolerante
abre codificações que não são canônicas.

O leitor é testado pela recusa: um byte alterado em cada posição da
estrutura, o arquivo truncado em vários pontos, bytes sobrando no fim,
outra curva, outro tamanho de chave.

Um byte alterado dentro do **valor** de um inteiro não é recusado, e não
tem como ser: o resultado é outra chave, bem formada. Quem protege o valor é
o MAC do key block, que cobre o PKCS#8 inteiro.

**Onde roda.**

- no PC: `test_pkcs8.py`, contra a biblioteca `cryptography`
- na simulação: `tb_ecdsa`, que assina com uma chave do CAVP embrulhada em PKCS#8
- na placa: `hsmhost.py pkcs8-confere`

### 43.6 O enquadramento da serial

**O que é.** Cada mensagem do console vai num envelope: o tamanho, o comando, os dados e um CRC-32, que denuncia bytes corrompidos no cabo (apêndice B).

**Como é testado.**

Cada mensagem do console leva um CRC-32. Um CRC de 32 bits detecta toda
rajada de erros de até 32 bits, e deixa passar um erro aleatório com chance
de `2⁻³²`. Ele protege contra **ruído**, e não contra **ataque**: quem
altera a mensagem recalcula o CRC. O teste de ataque por falha (seção 46.3)
mostrou exatamente isso: respostas erradas com CRC válido.

Os testes do protocolo cobrem o que acontece fora do caminho feliz: CRC
errado, opcode desconhecido, mensagem maior que o limite, mensagem que para
no meio. Depois de cada um, um `PING` tem de responder: o equipamento se
recupera, e não trava.

**Onde roda.**

- no PC: `hsmtool.py selftest` (o codec) e `test_hsmtool.py` (o transporte, contra um modelo do equipamento)
- na simulação: `tb_uart_frame`, com o CRC calculado pelo testbench
- na placa: todo comando do console; o primeiro passo da regressão é um `ping`

### 43.7 O key block versão B (KEK 3DES)

**O que é.** É o mesmo envelope da seção 43.1, com 3DES no lugar do AES. Ele serve para trocar chaves com uma instituição que só tem 3DES (seção 39.9).

**Como é testado.**

A versão B é o formato da seção 43.1 com 3DES no lugar do AES (seção
39.9). Os testes repetem os da versão D, com números próprios.

**Os valores de terceiros.** A biblioteca `psec` publica seis blocos versão
B no mesmo arquivo do vetor da versão D, fixado por hash. O equipamento
aceita três e recusa três, de propósito:

| Bloco | KBPK | Chave | Resultado |
|---|---|---|---|
| 0 | dupla | 8 bytes (DES simples) | recusado: DES simples não existe aqui |
| 1 | dupla | dupla, uso `M3` | aceito, chave publicada |
| 2 | tripla | dupla | aceito, chave publicada |
| 3 | dupla | dupla, uso `P0` | aceito, chave publicada |
| 4 | dupla | dupla, com blocos opcionais | recusado: blocos opcionais |
| 5 | dupla | dupla, com blocos opcionais | recusado: idem |

O Python e o C compilado no PC (`host/test_tr31b.py`) dão o mesmo resultado
nos seis. O `tb_kek3` leva os blocos 1, 2 e 3 ao firmware real: a KBPK do
bloco 3 entra por componentes no console, e as outras duas, embrulhadas sob
a LMK. O firmware tem de devolver a chave publicada, conferida pelo KCV, e
recusar os blocos 0 e 4. O bloco 3 também está no autoteste de primeiro uso
do 3DES.

**O que os valores de terceiros não cobrem.** Fechar (o enchimento é
aleatório) e a KBPK tripla com chave tripla. Para esses, o teste de PC fecha
24 blocos no C e no Python com o **mesmo enchimento**, nas combinações de
KBPK dupla e tripla, chave dupla e tripla e seis pares de uso e modo, e
exige os blocos iguais caractere a caractere. Cada lado abre o bloco do
outro. Com o enchimento fixado, fechar vira uma função, e duas
implementações independentes que concordam em 24 casos concordam sobre a
leitura da norma.

**Um bit trocado em cada posição.** Num bloco de 96 caracteres (KBPK e chave
triplas), o teste troca um bit de cada caractere, um de cada vez, e o C
recusa as 96 versões. Um bloco versão D apresentado como B, e um bloco sob
outra KBPK, também são recusados.

**A força do MAC.** O MAC da versão B tem 64 bits. Quem não tem a chave
acerta um MAC com chance de `2⁻⁶⁴` por tentativa: com um milhão de
tentativas por segundo, a chance de acertar em um ano é de cerca de
3,15 × 10¹³ / 1,84 × 10¹⁹, ou 1 em 585 mil. É menos que os `2⁻¹²⁸` da versão
D, e é a razão de a regra de força (seção 39.9) não deixar uma chave AES
viajar sob uma KEK 3DES.

**A regra de força, no firmware.** O `tb_kek3` pede ao `K4` uma chave AES e
uma 3DES tripla sob a KEK dupla, e exige `13` nas duas. Uma tripla sob uma
KEK tripla sai, em bloco B. O `tdes-confere` (seção 48.1) faz o mesmo na
placa, nos dois sentidos, com blocos fechados pelo Python.

**A KEK que volta da flash.** O `tb_kek3` religa o equipamento depois de
formar a KEK, e exige no mesmo handle o mesmo KCV. O registro da flash
guarda cada chave numa entrada de 144 caracteres, e o bloco de uma chave
3DES tem 112: o teste prova que o resto da entrada não atrapalha a carga.

**O que estes testes não provam.** Que a versão B deste equipamento
conversa com o equipamento de um parceiro real: a referência é uma
biblioteca aberta, e não a norma, que é paga. E as versões A e C, que o
equipamento não faz.

**Onde roda.**

- no PC: `test_tr31b.py` e `test_cmac_tdes.py`
- na simulação: `tb_kek3`
- no boot: o autoteste de primeiro uso do 3DES abre um bloco versão B
- na placa: `hsmhost.py tdes-confere`

### 43.8 O DUKPT TDES

**O que é.** No DUKPT, cada transação do terminal usa uma chave diferente. A chave sai de uma chave-mãe (a BDK) e de um contador (o KSN). Quem rouba a chave de uma transação não abre as outras (seção 37).

**Como é testado.**

O DUKPT da seção 37.2 é uma conta determinística: a BDK e o KSN dão sempre
a mesma chave. Por isso há valor esperado para cada passo, e os testes
conferem cada passo, e não só o resultado.

**Os valores de terceiros.** O anexo A.4 da X9.24-1:2009 traz a IPEK e 34
transações: o KSN, a chave da transação e o PIN block cifrado. A norma é
paga. Os valores vêm do arquivo de testes do projeto `openemv/dukpt`, que os
transcreve, fixado por commit e por hash. É uma fonte só, por decisão do
usuário.

As 34 transações cobrem:

- a sequência inicial (A.4.2), contadores de 1 a 21: um passo a cada bit 1,
  com até 4 bits 1;
- a sequência de rolagem (A.4.3), contadores de `0FF800` (9 bits 1) a
  `0FFC00` (10 bits 1, o caminho mais longo que a norma permite), e o
  `100000`, que é o bit mais alto do contador sozinho.

**Duas implementações, dois motores.** O `host/test_dukpt.py` confere o
Python (`host/dukpt.py`) e o C do firmware (`fw/src/dukpt.c`, compilado no
PC) contra os 34 valores. O DES do Python é o da biblioteca `cryptography`,
e o do C é o `des.c`: os dois lados não dividem o motor. Depois, os dois
calculam a IPEK e a chave de PIN de 300 BDKs e KSNs ao acaso, com
contadores de 1 a 10 bits 1, e as 300 contas têm de ser iguais.

**O que os valores de terceiros não cobrem:** BDK diferente da do anexo, e o
KSN inválido. Os 300 casos ao acaso cobrem a primeira lacuna. Para a
segunda, o teste exige a recusa dos dois lados com o contador zero, com 11
bits 1 e com 21 bits 1, e a aceitação com 10 bits 1.

**A conta dos contadores válidos.** São válidos os contadores com 1 a 10
bits 1 entre 21 posições: `C(21,1) + … + C(21,10) = 1 048 575`. Como
`C(21,k) = C(21,21−k)`, a soma de 0 a 10 é exatamente a metade de `2²¹`, e
tirando o zero sobram `2²⁰ − 1`. O teste não precisa varrer o milhão: a
regra é a contagem de bits, e as bordas são 10 (aceito) e 11 (recusado).

**No firmware real.** O `tb_dukpt` leva a BDK do anexo ao equipamento,
embrulhada sob a LMK, e pede:

1. o `P2` da transação de contador `0FF800` (9 bits 1): o firmware refaz a chave de PIN, abre o PIN
   block publicado e o fecha sob uma chave de zona. A saída é formato 0,
   sem aleatório, e o testbench a compara inteira com a conta do Python;
2. o `I0` da IPEK do anexo, sob uma KEK 3DES: o cabecalho do bloco tem de
   ser `B0080B1TX00N0000`, e o KCV, o da IPEK publicada (`AF8C07`);
3. quatro recusas: KSN de contador zero (`16`), BDK sem modo `X` (`11`), PIN
   block com um bit trocado (`14`), chave de zona no lugar da KEK (`13`).

O autoteste do 3DES também confere a IPEK e a transação `0FF800` a cada
primeiro uso, antes de qualquer BDK ser usada.

**O bit trocado do PIN block.** Com um bit trocado, o bloco abre num valor
ao acaso, e um valor ao acaso passa como formato 0 cerca de uma vez em
`2²⁴`. O gerador dos vetores escolhe um bit que o Python confirma que não
passa, para a recusa ser certa e não provável. Na placa, o `dukpt-confere`
faz o mesmo a cada volta.

**O que estes testes não provam.** Que a conta é a da norma, e não a do
`openemv/dukpt`: se a transcrição estiver errada, os três lados concordam
no erro. Que o equipamento conversa com um terminal real. Os MACs e a
cifra de dados com chave DUKPT estão na seção 43.11.

**Onde roda.**

- no PC: `test_dukpt.py`
- na simulação: `tb_dukpt`
- no boot: o autoteste de primeiro uso do 3DES refaz uma IPEK e uma transação
- na placa: `hsmhost.py dukpt-confere`

### 43.9 O DUKPT AES

**O que é.** É o DUKPT da seção 43.8 com AES, como a norma nova pede (seção 37.3).

**Como é testado.**

O DUKPT AES da seção 37.3 também é uma conta determinística, e os testes
seguem o molde da seção 43.8.

**Os valores de terceiros.** O suplemento de vetores da X9.24-3 traz, para
uma BDK AES-128 e uma AES-256, a chave inicial (IK) e 15 transações. Vêm do
mesmo projeto `openemv/dukpt`, que os transcreve, fixados por commit e por
hash. As transações cobrem:

- os contadores de 1 a 8, com a chave de PIN AES-128 (e a AES-256, na BDK
  AES-256) e, na BDK AES-128, o PIN block formato 4 cifrado;
- as bordas de `1FFFE` a `20001`, onde o contador muda de 16 para 17 bits
  significativos;
- os quatro últimos contadores, de `FFFE2000` a `FFFF0000`. O último tem 16
  bits 1: o caminho mais longo que a norma permite, 16 derivações.

**O motor AES-128.** O motor em C (`fw/src/aes128.c`) é conferido contra os
568 vetores ECB de 128 bits do CAVP, nas duas direções. As caixas S foram
calculadas da definição por um script, e não copiadas de memória.

**Duas implementações.** O `host/test_dukpt.py` confere o Python e o C do
firmware contra os valores de terceiros: a IK, as 30 chaves de transação,
as 24 chaves de PIN e os 8 PIN blocks. O AES do Python é o da biblioteca
`cryptography`; o do C é o `aes128.c` com chave de 16 bytes. Com chave de
32 bytes o C usa o coprocessador, e no PC o teste o troca pela OpenSSL.
Depois, os dois calculam a chave de PIN de 400 casos ao acaso, nas quatro
combinações de BDK (16 ou 32 bytes) e chave de trabalho (16 ou 32), com
contadores de 1 a 16 bits 1.

**Os KSNs inválidos.** O teste exige a recusa dos dois lados com o contador
zero e com 17 bits 1, a aceitação com 16 bits 1, e a recusa de uma chave de
trabalho de 24 bytes.

**No firmware real.** O `tb_dukpt_aes` leva as duas BDKs publicadas ao
equipamento, embrulhadas sob a LMK, e pede:

1. o `P2` com a BDK AES-128 e a transação de contador 7: o PIN block
   publicado abre pelo motor em C e sai sob uma chave de zona 3DES. A saída é
   formato 0, sem aleatório, e o testbench a compara inteira com a conta do
   Python;
2. o `P2` com a BDK AES-256 e a chave de trabalho AES-256: a derivação e a
   abertura passam pelo coprocessador. O PIN block de origem é conta do
   Python sob a chave de PIN AES-256 publicada (o suplemento não traz um), e
   a saída tem de ser a mesma do passo 1;
3. o `I0` da IK da BDK AES-128 sob uma KEK AES-256: o cabeçalho do bloco
   tem de ser `D0112B1AX00N0000`, e o KCV, o da IK publicada;
4. quatro recusas: a IK sob uma KEK 3DES (`13`), o KSN de contador zero
   (`16`), o PIN block de origem formato 0 com BDK AES (`11`), e uma chave
   AES-128 de dados no `K2` (`10`).

O autoteste do AES-128 e do DUKPT AES (um bit próprio, `0x1000`) roda no
primeiro uso de uma chave AES-128 ou de uma BDK AES. Ele confere o motor nas
duas direções, a chave de PIN AES-128 da transação 7 com o PIN block
publicado refeito sob ela, e a chave de PIN AES-256 da mesma transação.

**O que estes testes não provam.** Os mesmos limites da seção 43.8: que a
conta é a da norma, e não a da transcrição; que o equipamento conversa com
um terminal real. O MAC e os dados com DUKPT estão na seção 43.11.

**Onde roda.**

- no PC: `test_dukpt.py`
- na simulação: `tb_dukpt_aes`
- no boot: o autoteste de primeiro uso do AES-128 e do DUKPT AES
- na placa: `hsmhost.py dukpt-confere`

### 43.10 O retail MAC e os dados com 3DES

**O que é.** O retail MAC é o MAC de mensagem feito com DES e 3DES, o que as mensagens de pagamento usam. Os dados vão cifrados em 3DES-CBC (seção 39.10).

**Como é testado.**

O retail MAC da seção 39.10 não tem vetor oficial público: a ISO/IEC 9797-1
e a X9.19 são pagas. Desde a etapa 8.9, um valor de terceiros só entra com
**duas fontes independentes**.

**Os valores de terceiros.** Seis, de duas fontes, fixadas por commit e por
hash:

- o teste da função do `psec`: a mesma mensagem com os preenchimentos 1 e 2,
  e o MAC de 8 e de 4 bytes;
- o exemplo do crate `retail-mac` do RustCrypto, que transcreve a seção B.4
  da ISO/IEC 9797-1:2011: duas mensagens, de 24 e de 22 bytes.

As duas fontes pedem uma leitura, e o extrator a escreve. O `psec` recebe
cada chave em 16 bytes com as metades iguais, o que faz do 3DES um DES
simples: a chave `K ‖ K'` sai das duas metades. O crate preenche com zeros, o
método 1. Um terceiro valor do `psec`, o exemplo da documentação da função,
fica fora: usa chaves de metades diferentes, e isso não é o algoritmo da
norma.

**Duas implementações.** O `host/test_retail_mac.py` confere o Python
(`host/mac_tdes.py`, com o DES da biblioteca `cryptography`) e o C
(`fw/src/mac_tdes.c`, com o `des.c` do firmware) contra os seis valores.
Depois, os dois calculam o MAC de 2 000 mensagens ao acaso, de 1 a 160 bytes,
nos dois preenchimentos, e de todo tamanho de 1 a 40 bytes, onde moram as
bordas de bloco. Uma em vinte chaves tem `K = K'`, o caso em que o MAC vira um
CBC-MAC de DES simples. Mensagem vazia e preenchimento 0 ou 3 têm de ser
recusados nos dois.

**O 3DES-CBC** tem vetor oficial, os MMT do NIST (seção 42.3), e o teste o
confere no Python nas duas direções.

**No firmware real.** O `tb_mac3` leva ao equipamento as chaves publicadas,
embrulhadas sob a LMK, e pede:

1. o `M0` com a chave e a mensagem da B.4: o MAC publicado. O primeiro uso
   de chave 3DES roda o autoteste do 3DES, que inclui o retail MAC;
2. o `M2` com o mesmo MAC: confere;
3. o `M2` com a chave do `psec`, em modo `V`, e o MAC de 4 bytes do
   preenchimento 2: confere; com um caractere trocado, não confere (`01`);
4. o `C0` e o `C2` com o vetor CBC de chave tripla do NIST, de 64 bytes: a
   saída publicada, nos dois sentidos;
5. sete recusas: `M0` com chave de modo `V`, com chave tripla e com chave
   `D0` (`11`); mensagem vazia (`15`); preenchimento 3 (`16`); `C2` com
   chave de modo `E` (`11`); `C0` com 12 bytes (`15`).

**O que estes testes não provam.** Que a conta é a da norma, e não a das
duas fontes: as duas podem ter lido a norma do mesmo jeito errado. Duas
fontes independentes tornam isso menos provável, e não impossível.

**Onde roda.**

- no PC: `test_retail_mac.py`
- na simulação: `tb_mac3`
- no boot: dois retail MACs publicados, no autoteste de primeiro uso do 3DES
- na placa: `hsmhost.py tdes-confere`

### 43.11 O MAC e os dados com DUKPT

**O que é.** Com DUKPT, o terminal autentica e cifra a mensagem com chaves da transação. O equipamento do adquirente confere o pedido, decifra os dados e autentica a resposta (seção 37.4).

**Como é testado.**

Os valores de terceiros vêm de **duas fontes**, fixadas por commit e por
hash: o `openemv/dukpt` (as mesmas transações da seção 43.8) e o
`moov-io/dukpt`, uma biblioteca em Go. A mensagem das duas é a mesma,
`4012345678909D987`.

| | `openemv/dukpt` | `moov-io/dukpt` |
|---|---|---|
| TDES, MAC de pedido e de resposta | 34 transações, 4 bytes | 5 transações, 8 bytes |
| TDES, dados de pedido | 34 | 5 |
| TDES, dados de resposta | — | 5 |
| AES, chaves de MAC (2000) e de dados (3000) | 8 por BDK, AES-128 e AES-256 | — |
| AES, CMAC e dados de pedido | — | 8 |
| AES, CMAC e dados de resposta (2001, 3001) | — | 8 |

Onde as duas se cruzam, elas concordam: o MAC de 4 bytes do `openemv` é o
começo do MAC de 8 bytes do `moov-io`, e o CMAC do `moov-io` sai das chaves
publicadas pelo `openemv`. As três linhas de resposta têm uma fonte só, e
entraram por decisão do usuário (seção 38.3).

**Duas implementações.** O `host/test_dukpt.py` confere o Python e o C do
firmware contra os 63 valores. Depois compara os dois em 200 BDKs TDES ao
acaso (as quatro chaves de uso) e em 200 casos AES ao acaso, com BDK e chave
de trabalho de 16 e de 32 bytes: a chave de uso, o CMAC e o AES-CBC nos dois
sentidos. O CMAC e o CBC do C rodam no motor AES-128 ou, com 32 bytes, no
coprocessador, que no PC é trocado pela OpenSSL.

**No firmware real.** O `tb_dukpt_mac` leva a BDK do anexo A.4 e a BDK
AES-128 do suplemento ao equipamento, e pede, na primeira transação de
cada uma, os quatro comandos com os valores publicados: o `M4` confere o MAC
de pedido, o `M6` devolve o de resposta, o `C4` decifra o pedido e o `C6`
cifra a resposta. Um CMAC com um caractere trocado tem de dar `01`. E quatro
recusas: contador zero (`16`), chave de trabalho `3` (`16`), chave de zona no
lugar da BDK (`11`) e dados que não são múltiplos de 8 (`15`).

**Onde roda.**

- no PC: `test_dukpt.py`
- na simulação: `tb_dukpt_mac`
- no boot: o MAC de pedido de uma transação, no autoteste do 3DES; o MAC e os dados de uma transação, no do DUKPT AES
- na placa: `hsmhost.py dukpt-confere`

### 43.12 O ARQC e o ARPC

**O que é.** O chip do cartão autentica cada transação com um criptograma, o ARQC, sob uma chave só dele. O emissor confere o ARQC e responde com outro, o ARPC, que o chip confere (seção 40).

**Como é testado.**

Os valores de terceiros vêm de **duas fontes**, fixadas por commit e por
hash: o `pyemv`, uma biblioteca em Python, e o jPOS, em Java. As duas **não
têm entradas em comum**: cada uma confere a implementação em separado.

| | `pyemv` | jPOS |
|---|---|---|
| IMK | `0123…3210`, KCV publicado | "4 times 12345678", conferida pelo KCV do construtor |
| MK do cartão, Opção A | KCV publicado (2 bytes) | — |
| chave de sessão comum | KCV publicado, com o ATC e com um R livre | — |
| ARQC | CVN 10, CVN 18, e cinco casos de R livre, preenchimento 00 e 80 | VSDC (a MK direto) e EMV_CSKD, preenchimento 00 e 80 |
| ARPC | método 1 e método 2, com e sem dado próprio | método 1 e método 2 |

Três casos do `pyemv` calculam o ARPC método 1 com a MK sobre um ARQC da
chave de sessão. A especificação usa a chave do ARQC, como o jPOS e outro
teste do próprio `pyemv`. Esses ARPCs ficam fora; o ARQC deles entra.

**Duas implementações.** O `host/test_emv.py` confere o Python e o C do
firmware contra os 18 casos, e os compara em 500 casos ao acaso: PAN de 12
a 19 dígitos, os dois esquemas, os dois preenchimentos, dados de 1 a 64
bytes e dado próprio de 0 a 8 bytes no método 2. O DES do C é o do firmware;
o do Python é o da biblioteca `cryptography`.

**No firmware real.** O `tb_arqc` leva a IMK de cada fonte para dentro de um
key block e pede, com o `A0`, o ARQC e o ARPC publicados: o VSDC e o EMV_CSKD
do jPOS, o CVN 10 e o CVN 18 do `pyemv`. Um ARQC com um caractere trocado
tem de dar `01` e nenhum ARPC. O `A2` entrega a MK do cartão do `pyemv` sob
uma KEK 3DES, com o cabeçalho `E0`, `T`, `X`, `N`, e o KCV dela começa pelo
publicado (`BAB0`). E três recusas: PAN de 17 dígitos (`15`), esquema `0`
com método 2 (`16`) e uma KEK no lugar da IMK (`11`).

**Na placa.** O `hsmhost.py arqc-confere` faz o papel do chip: com a IMK
aberta pela LMK de desenvolvimento, calcula o ARQC em Python, e o HSM confere
e devolve o ARPC. Ele também leva ao equipamento os casos das duas fontes que
trazem o ATC.

**Onde roda.**

- no PC: `test_emv.py`
- na simulação: `tb_arqc`
- no boot: o autoteste de primeiro uso do 3DES tem um ARQC
- na placa: `hsmhost.py arqc-confere`

### 43.13 A pilha TCP/IP

**O que é.** A pilha TCP/IP é o software que fala o protocolo da rede. Ela responde ao ARP e ao `ping`, abre conexões e entrega os bytes em ordem (seção 32.3).

**Como é testado.**

Os testes das seções anteriores conferem uma conta contra um valor conhecido.
Uma pilha TCP/IP não tem um valor certo para conferir: ela tem de responder
certo ao que é legítimo, e não fazer nada de errado com o resto. "O resto" é
qualquer sequência de bytes que alguém da rede quiser mandar. Por isso ela é
testada de três formas, cada uma mais longe do caso previsto.

<figure class="fig">
<svg viewBox="0 0 680 200" xmlns="http://www.w3.org/2000/svg">
<rect class="cxv" x="10" y="30" width="200" height="110"/><text x="110" y="52" text-anchor="middle" class="tb">casos escritos</text><text x="110" y="72" text-anchor="middle" class="ts">um quadro por vez, contra</text><text x="110" y="86" text-anchor="middle" class="ts">uma pilha de referência</text><text x="110" y="106" text-anchor="middle" class="ts">um caso por patch, que tem</text><text x="110" y="120" text-anchor="middle" class="ts">de falhar sem o patch</text>
<rect class="cxa" x="240" y="30" width="200" height="110"/><text x="340" y="52" text-anchor="middle" class="tb">fuzzing</text><text x="340" y="72" text-anchor="middle" class="ts">milhões de sessões geradas</text><text x="340" y="86" text-anchor="middle" class="ts">e mutadas, com detectores</text><text x="340" y="100" text-anchor="middle" class="ts">de erro de memória</text><text x="340" y="120" text-anchor="middle" class="ts">o caso que ninguém previu</text>
<rect class="cx" x="470" y="30" width="200" height="110"/><text x="570" y="52" text-anchor="middle" class="tb">no circuito</text><text x="570" y="72" text-anchor="middle" class="ts">a pilha no NEORV32, pelo</text><text x="570" y="86" text-anchor="middle" class="ts">MAC, contra um modelo do PHY</text><text x="570" y="106" text-anchor="middle" class="ts">o firmware real, com o</text><text x="570" y="120" text-anchor="middle" class="ts">driver e os tempos</text>
<line class="ln" x1="210" y1="85" x2="238" y2="85" marker-end="url(#seta)"/>
<line class="ln" x1="440" y1="85" x2="468" y2="85" marker-end="url(#seta)"/>
<text x="110" y="165" text-anchor="middle" class="ts">no PC, 2 s</text>
<text x="340" y="165" text-anchor="middle" class="ts">no PC, horas</text>
<text x="570" y="165" text-anchor="middle" class="ts">simulação, 1 h 34</text>
<text x="340" y="190" text-anchor="middle" class="ts">o mesmo código C da pilha nos três lugares</text>
</svg>
<figcaption>Figura 43.13 — As três formas de testar a pilha. Da esquerda para a direita, cada uma vai mais longe do caso previsto, ou mais perto do hardware.</figcaption>
</figure>

**Os casos escritos.** A pilha do firmware é compilada para o PC, com o
*AddressSanitizer*, um detector que para o programa no primeiro acesso fora
de um buffer. Um programa monta quadros com o `scapy`, uma biblioteca de
pacotes de rede, e confere cada resposta: ARP, `ping`, conexão TCP, eco,
retransmissão, fechamento. E um caso de ataque para cada patch da seção
32.4.

Um caso de ataque só prova alguma coisa se falhar sem o patch. Por isso o
mesmo programa roda também contra a uIP original, e os 13 casos de ataque
têm de pegar o defeito lá: estouro de memória, laço sem fim, vazamento de
bytes ou resposta errada. **Um teste que passa com o defeito presente não
testa nada.** É um teste de mutação: estragar o código de propósito e exigir
que o teste perceba.

**O fuzzing.** Um *fuzzer* gera entradas, observa quais caminhos do código
cada uma percorre, e muta as que acharam caminho novo. O projeto usa o
libFuzzer, com o AddressSanitizer e o detector de comportamento indefinido do
C. Cada entrada é uma sessão inteira: vários quadros seguidos, para o fuzzer
chegar ao TCP depois do ARP e da conexão.

Um fuzzer acha defeito quando o programa quebra. Um vazamento não quebra nada:
os bytes errados saem numa resposta bem formada. Para o fuzzer ver
vazamentos, o teste enche o buffer da pilha com um padrão secreto antes de
cada sessão, e acusa defeito se o padrão aparecer numa resposta.

Esse detector ensinou uma coisa sobre o instrumento. O libFuzzer observa as
comparações que o programa faz, e tenta pôr na entrada os valores que vê
comparados. Com um padrão fixo, ele aprendeu o padrão em menos de um segundo,
e o mandou de volta dentro de um `ping`: a pilha o devolveu, e o teste acusou
um vazamento que não existia. O padrão passou a ser sorteado a cada sessão.
Um vazamento de verdade aparece com qualquer padrão; o que o fuzzer decora
numa sessão não vale na seguinte.

Um dos falsos positivos achou um defeito real: um pedido ARP com um tipo de
protocolo errado, que a pilha respondia. É o patch `0009`. **O fuzzer não
julga se uma resposta está certa.** Quem julga é quem lê o achado.

Com os nove patches, duas rodadas de 2 horas somaram cerca de 100 milhões de
sessões, sem defeito. A uIP original, sem os patches, cai em cerca de mil.

**No circuito.** O `tb_eth_tcp` roda a pilha no NEORV32, com o driver e o
MAC reais, contra um modelo do PHY escrito do datasheet. O testbench faz o
papel do computador do outro lado: ARP, `ping`, conexão, eco de 100 e 1460
bytes, RST, fechamento e reabertura. Ele confere também a configuração de
rede pelo console: `NET_SET` impossíveis recusados, um válido que só vale
depois do boot, o `ZEROIZE` que não a apaga, e os registros no log.

**A porta host.** O serviço da seção 32.6 é testado nos mesmos três lugares,
mais a placa:

| Onde | O que prova |
|---|---|
| no PC, com a pilha | dez casos, com um despachante de teste no lugar do verdadeiro: pedido partido em quatro segmentos, pedido e resposta máximos, dois pedidos num segmento, opcode de console, `LEN` impossível, bytes demais, prazo, fechamento pelo cliente, log que não grava. Tirar a checagem do primeiro byte, ou alongar o prazo, faz um caso falhar. E a robustez: segunda conexão, RST no meio do pedido e da resposta, cliente que some, conexão ociosa, lixo no meio da conversa, rajada de broadcast. Tirar o prazo de inatividade faz o caso da conexão ociosa falhar |
| simulação (`tb_eth_host`) | o firmware de produção: `D0` e `K0` pela rede antes da cerimônia; a cerimônia pela UART com a conexão aberta; `K0`, `K2`, `C0` e `C2` pela rede, e o mesmo `K2` pela UART é recusado com `UNKNOWN_CMD`; um opcode de console fecha a conexão; o log tem as conexões, com o IP |
| simulação (`tb_eth_robusto`) | o que chega errado pela rede não muda nada: um segmento TCP forjado no número de sequência certo, com um pedido inteiro, mandado com FCS errado, com erro de recepção do PHY (RXER) e para outro MAC; quadros curtos e gigantes; 40 broadcasts de tamanho máximo seguidos. Depois de cada grupo, a placa não mandou nenhum quadro, o `D0` responde igual ao de antes, e o console responde |
| placa (`porta_rede.py`) | as recusas, o prazo de 5 s e o de 60 s, em tempo real; a segunda conexão espera a primeira fechar; o cliente que cai no meio do pedido não deixa sobra; 2000 broadcasts não atrapalham |

Os prazos de 5 s e de 60 s não se provam na simulação. O relógio do firmware anda em
tempo real lá, e 5 s simulados custariam cerca de 30 horas; 60 s, cerca de
duas semanas. É um caso em que
a placa prova o que a simulação não alcança, e o PC prova a lógica antes.

**Onde roda.**

- no PC: `test_pilha.py` (com e sem os patches), `fuzz_pilha.py`, e `scripts/pilha_tap.py`, contra o TCP do Linux
- na simulação: `tb_eth_xbus` (o MAC sem CPU), `tb_eth_soc` e `tb_eth_tcp` (com o firmware de teste), `tb_eth_host` e `tb_eth_robusto` (com o de produção)
- na placa: `porta_rede.py`, e a regressão inteira, pela rede

### 43.14 A tradução de dados

**O que é.** O `C8` recebe dados cifrados sob uma chave e os devolve
cifrados sob outra, sem que o claro saia do HSM. É a troca de zona dos dados,
como o `P0` é a do PIN (seção 55.3).

**Como é testado.**

O `C8` não tem vetor próprio: ele é um CBC de decifrar seguido de um CBC de
cifrar, e os dois têm vetor do NIST (seções 42.1 e 42.3). O teste usa uma
propriedade que dispensa conta do Python: **traduzir para a mesma chave, com
o mesmo IV, devolve o mesmo criptograma**. Com o criptograma do NIST na
entrada, a saída tem de ser o criptograma do NIST.

Entre algoritmos diferentes, o esperado é conta do Python: o claro de um
vetor cifrado sob a chave do outro. O gerador de vetores confere o AES e o
3DES do Python contra os vetores do NIST antes de usá-los.

**No firmware real.** O `tb_traduz` leva ao equipamento a chave AES-256 do
`CBCKeySbox256` e a chave 3DES tripla do `TCBCMMT3`, embrulhadas sob a LMK,
e pede:

1. o `C8` da chave AES para ela mesma: o criptograma publicado (16 bytes);
2. o mesmo com a chave 3DES e o vetor de 64 bytes;
3. o `C8` da 3DES para a AES e da AES para a 3DES: o que o Python calcula;
4. seis recusas: origem de modo `E` e destino de modo `D` (`11`); uma chave
   de PIN (`11`); 24 bytes com uma chave AES (`15`); dados vazios (`15`);
   IV de 16 bytes com origem 3DES (`22`);
5. o `KEY_INFO` do console no handle 17: o slot efêmero está vazio.

**Na placa.** O `hsmhost.py dados-confere` gera pares de chaves de dados nos
nove pares de algoritmo (AES-256, 3DES duplo, 3DES triplo), abre os blocos
com a LMK de desenvolvimento, cifra um texto ao acaso sob a origem e exige
do `C8` o texto cifrado sob o destino. Ele exige também as recusas de modo,
de uso (chave de PIN, de MAC e KEK) e de tamanho.

**O que estes testes não provam.** Que o claro não passou por fora da área
do key store. Isso é da leitura do código: o tratador do comando nunca
recebe o claro (seção 55.3). A área entra na prova de zeroização (seção
45.1).

**Onde roda.**

- na simulação: `tb_traduz`
- no boot: o AES e o 3DES do `C8` são os do autoteste (seções 42.1 e 42.3)
- na placa: `hsmhost.py dados-confere`

## 44. Testes do gerador aleatório

Não existe KAT para aleatoriedade. Um gerador que devolve sempre a mesma
sequência "aleatória" passaria. O teste aqui é estatístico, e a SP 800-90B
define dois testes **contínuos**, que olham toda amostra da fonte.

Os dois partem de uma hipótese sobre a fonte: cada amostra tem pelo menos
`H` bits de min-entropia. O valor mais provável de uma amostra aparece então
com probabilidade de no máximo `p = 2^(−H)`. O `H` desta fonte foi medido na
placa: `0,739`, e por isso `p = 0,599`. Os dois testes usam a mesma taxa de
alarme falso por amostra, `α = 2⁻⁴⁰`. A seção 10 explica de onde vêm `H` e
`α`, e por que eram `0,5` e `2⁻²⁰` até 2026-12-05.

### 44.1 Teste de repetição (RCT)

**O que é.** A fonte física de aleatoriedade é um circuito, e um circuito pode quebrar. O teste de repetição vigia cada amostra, e dispara se o mesmo valor aparecer muitas vezes seguidas (seção 10).

**Como é testado.**

Pega uma fonte **travada**: o mesmo valor repetido. A chance de ver o mesmo
valor `C` vezes seguidas, numa fonte sã, é no máximo `p^(C−1)`. O limite `C`
é o menor que torna isso menor que `α`:

```
    C = 1 + ⌈ −log₂(α) / H ⌉ = 1 + ⌈ 40 / 0,739 ⌉ = 56
```

Uma fonte no limite de `H` repete 56 vezes com chance de
`0,599⁵⁵ ≈ 2^(−40,7)`, abaixo de `α`. O teste do circuito cobra a
**borda exata**: 55 repetições passam, e a 56ª reprova. Um
teste que dispara uma amostra antes desliga um equipamento são, e um que
dispara uma depois deixa passar entropia degradada.

**Onde roda.**

- na simulação: `tb_trng_health` (a borda exata), `tb_cfs` (o veredito no registrador) e `tb_post_tamper` (a fonte travada leva a `TAMPERED`)
- no boot: o firmware refaz o teste sobre 1024 amostras
- na placa: `hsmtool.py post`

### 44.2 Teste de proporção (APT)

**O que é.** O teste de proporção vigia uma janela de 1024 amostras, e dispara se um valor aparecer vezes demais nela. Ele pega a fonte que não trava, mas está viciada (seção 10).

**Como é testado.**

Pega uma fonte **viciada**, que não trava mas favorece um valor. Numa janela
de `W = 1024` amostras, o teste conta quantas vezes a primeira amostra da
janela reaparece. Numa fonte sã, essa contagem segue uma distribuição
binomial com 1023 tentativas e probabilidade `p`, e a média é

```
    1 + 1023 · 0,599 = 614
```

O limite é o valor que a contagem só ultrapassa com probabilidade `α`: é a
cauda da binomial, calculada por programa, e dá **723**. O programa confere
a conta contra a tabela de exemplo da norma. Uma fonte que solta o mesmo
valor em 85% das amostras passa no teste de repetição, porque raramente
repete 56 vezes seguidas, e reprova aqui.


<figure class="fig">
<svg viewBox="0 0 680 240" xmlns="http://www.w3.org/2000/svg">
<line class="ln" x1="40" y1="190" x2="660" y2="190"/>
<polyline points="40.0,190.0 43.2,190.0 46.3,190.0 49.5,190.0 52.6,190.0 55.8,190.0 58.9,190.0 62.1,190.0 65.3,190.0 68.4,190.0 71.6,190.0 74.7,190.0 77.9,190.0 81.1,190.0 84.2,190.0 87.4,190.0 90.5,189.9 93.7,189.9 96.8,189.8 100.0,189.7 103.2,189.6 106.3,189.3 109.5,189.0 112.6,188.5 115.8,187.9 118.9,187.0 122.1,185.7 125.3,184.1 128.4,181.9 131.6,179.0 134.7,175.5 137.9,171.1 141.1,165.7 144.2,159.3 147.4,151.8 150.5,143.3 153.7,133.8 156.8,123.4 160.0,112.3 163.2,100.9 166.3,89.3 169.5,78.2 172.6,67.7 175.8,58.4 178.9,50.7 182.1,44.9 185.3,41.3 188.4,40.0 191.6,41.2 194.7,44.7 197.9,50.5 201.1,58.2 204.2,67.5 207.4,78.0 210.5,89.3 213.7,100.9 216.8,112.4 220.0,123.6 223.2,134.1 226.3,143.7 229.5,152.3 232.6,159.8 235.8,166.2 238.9,171.6 242.1,176.0 245.3,179.5 248.4,182.3 251.6,184.4 254.7,186.0 257.9,187.2 261.1,188.1 264.2,188.7 267.4,189.1 270.5,189.4 273.7,189.6 276.8,189.8 280.0,189.9 283.2,189.9 286.3,189.9 289.5,190.0 292.6,190.0 295.8,190.0 298.9,190.0 302.1,190.0 305.3,190.0 308.4,190.0 311.6,190.0 314.7,190.0 317.9,190.0 321.1,190.0 324.2,190.0 327.4,190.0 330.5,190.0 333.7,190.0 336.8,190.0 340.0,190.0 343.2,190.0 346.3,190.0 349.5,190.0 352.6,190.0 355.8,190.0 358.9,190.0 362.1,190.0 365.3,190.0 368.4,190.0 371.6,190.0 374.7,190.0 377.9,190.0 381.1,190.0 384.2,190.0 387.4,190.0 390.5,190.0 393.7,190.0 396.8,190.0 400.0,190.0 403.2,190.0 406.3,190.0 409.5,190.0 412.6,190.0 415.8,190.0 418.9,190.0 422.1,190.0 425.3,190.0 428.4,190.0 431.6,190.0 434.7,190.0 437.9,190.0 441.1,190.0 444.2,190.0 447.4,190.0 450.5,190.0 453.7,190.0 456.8,190.0 460.0,190.0 463.2,190.0 466.3,190.0 469.5,190.0 472.6,190.0 475.8,190.0 478.9,190.0 482.1,190.0 485.3,190.0 488.4,190.0 491.6,190.0 494.7,190.0 497.9,190.0 501.1,190.0 504.2,190.0 507.4,190.0 510.5,190.0 513.7,190.0 516.8,190.0 520.0,190.0 523.2,190.0 526.3,190.0 529.5,190.0 532.6,190.0 535.8,190.0 538.9,190.0 542.1,190.0 545.3,190.0 548.4,190.0 551.6,190.0 554.7,190.0 557.9,190.0 561.1,190.0 564.2,190.0 567.4,190.0 570.5,190.0 573.7,190.0 576.8,190.0 580.0,190.0 583.2,190.0 586.3,190.0 589.5,190.0 592.6,190.0 595.8,190.0 598.9,190.0 602.1,190.0 605.3,190.0 608.4,190.0 611.6,190.0 614.7,190.0 617.9,190.0 621.1,190.0 624.2,190.0 627.4,190.0 630.5,190.0 633.7,190.0 636.8,190.0 640.0,190.0" fill="none" stroke="#2f5f2f" stroke-width="2"/>
<polyline points="40.0,190.0 43.2,190.0 46.3,190.0 49.5,190.0 52.6,190.0 55.8,190.0 58.9,190.0 62.1,190.0 65.3,190.0 68.4,190.0 71.6,190.0 74.7,190.0 77.9,190.0 81.1,190.0 84.2,190.0 87.4,190.0 90.5,190.0 93.7,190.0 96.8,190.0 100.0,190.0 103.2,190.0 106.3,190.0 109.5,190.0 112.6,190.0 115.8,190.0 118.9,190.0 122.1,190.0 125.3,190.0 128.4,190.0 131.6,190.0 134.7,190.0 137.9,190.0 141.1,190.0 144.2,190.0 147.4,190.0 150.5,190.0 153.7,190.0 156.8,190.0 160.0,190.0 163.2,190.0 166.3,190.0 169.5,190.0 172.6,190.0 175.8,190.0 178.9,190.0 182.1,190.0 185.3,190.0 188.4,190.0 191.6,190.0 194.7,190.0 197.9,190.0 201.1,190.0 204.2,190.0 207.4,190.0 210.5,190.0 213.7,190.0 216.8,190.0 220.0,190.0 223.2,190.0 226.3,190.0 229.5,190.0 232.6,190.0 235.8,190.0 238.9,190.0 242.1,190.0 245.3,190.0 248.4,190.0 251.6,190.0 254.7,190.0 257.9,190.0 261.1,190.0 264.2,190.0 267.4,190.0 270.5,190.0 273.7,190.0 276.8,190.0 280.0,190.0 283.2,190.0 286.3,190.0 289.5,190.0 292.6,190.0 295.8,190.0 298.9,190.0 302.1,190.0 305.3,190.0 308.4,190.0 311.6,190.0 314.7,190.0 317.9,190.0 321.1,190.0 324.2,190.0 327.4,190.0 330.5,190.0 333.7,190.0 336.8,190.0 340.0,190.0 343.2,190.0 346.3,190.0 349.5,190.0 352.6,190.0 355.8,190.0 358.9,190.0 362.1,190.0 365.3,190.0 368.4,190.0 371.6,190.0 374.7,190.0 377.9,190.0 381.1,190.0 384.2,190.0 387.4,190.0 390.5,190.0 393.7,190.0 396.8,190.0 400.0,190.0 403.2,190.0 406.3,190.0 409.5,190.0 412.6,190.0 415.8,190.0 418.9,190.0 422.1,190.0 425.3,190.0 428.4,190.0 431.6,190.0 434.7,190.0 437.9,190.0 441.1,190.0 444.2,190.0 447.4,190.0 450.5,190.0 453.7,190.0 456.8,190.0 460.0,190.0 463.2,190.0 466.3,190.0 469.5,190.0 472.6,190.0 475.8,190.0 478.9,190.0 482.1,190.0 485.3,190.0 488.4,190.0 491.6,190.0 494.7,190.0 497.9,190.0 501.1,190.0 504.2,190.0 507.4,190.0 510.5,190.0 513.7,190.0 516.8,190.0 520.0,189.9 523.2,189.9 526.3,189.8 529.5,189.6 532.6,189.3 535.8,188.9 538.9,188.2 542.1,187.0 545.3,185.3 548.4,182.9 551.6,179.4 554.7,174.6 557.9,168.2 561.1,160.1 564.2,150.0 567.4,138.0 570.5,124.3 573.7,109.3 576.8,93.7 580.0,78.4 583.2,64.3 586.3,52.6 589.5,44.3 592.6,40.0 595.8,40.2 598.9,45.0 602.1,53.9 605.3,66.3 608.4,81.0 611.6,97.0 614.7,113.3 617.9,128.7 621.1,142.6 624.2,154.6 627.4,164.5 630.5,172.2 633.7,178.0 636.8,182.2 640.0,185.1" fill="none" stroke="#7a1f1f" stroke-width="2"/>
<line x1="360.5" y1="30" x2="360.5" y2="190" stroke="#1a1a1a" stroke-dasharray="5 3"/>
<text x="366.5" y="40" class="ts tb">limite 723</text>
<text x="188.4" y="24" text-anchor="middle" class="ts" fill="#2f5f2f">fonte sã, H = 0,739: média 614</text>
<text x="554.7" y="60" text-anchor="end" class="ts td">fonte viciada, 85%:</text><text x="554.7" y="74" text-anchor="end" class="ts td">média 871</text>
<g class="ts"><text x="87.4" y="206" text-anchor="middle">550</text><text x="166.3" y="206" text-anchor="middle">600</text><text x="245.3" y="206" text-anchor="middle">650</text><text x="324.2" y="206" text-anchor="middle">700</text><text x="403.2" y="206" text-anchor="middle">750</text><text x="482.1" y="206" text-anchor="middle">800</text><text x="561.1" y="206" text-anchor="middle">850</text><text x="640.0" y="206" text-anchor="middle">900</text></g>
<text x="350" y="230" text-anchor="middle" class="ts">quantas vezes a primeira amostra reaparece numa janela de 1024</text>
<text x="366.5" y="170" class="ts">à direita: alarme falso 2⁻⁴⁰</text>
</svg>
<figcaption>Figura 44.1 — O teste de proporção. A fonte sã quase nunca passa de 723; a viciada quase sempre passa.</figcaption>
</figure>

| `α` | `H` (bits por amostra) | Limite do RCT | Limite do APT |
|---|---|---|---|
| `2⁻²⁰` | 0,5 (hipótese antiga) | 41 | 793 |
| `2⁻²⁰` | 0,739 | 29 | 688 |
| `2⁻⁴⁰` | 0,5 | 81 | 824 |
| **`2⁻⁴⁰`** | **0,739 (medido)** | **56** | **723** |
| `2⁻⁴⁰` | 1,0 | 41 | 625 |

⚠ **O `H` foi medido com uma ressalva.** O teste de reinício da norma
reprovou: logo depois de ligar, a fonte repete valores entre reinícios
(seção 10). Pela norma, isso impede conceder um `H` à fonte.

**Onde roda.**

- na simulação: `tb_trng_health` (a sequência viciada que só ele pega) e `tb_cfs`
- no boot: o firmware refaz o teste sobre 1024 amostras
- na placa: `hsmtool.py post`

### 44.3 Onde cada teste roda

A fonte produz uma amostra por ciclo de 100 MHz. O processador veria uma em
mil. Por isso os testes contínuos estão no **circuito**, que vê todas. O
circuito também congela 1024 amostras seguidas, e o **firmware** refaz os
dois testes sobre esse retrato, no boot. São duas implementações
independentes da mesma norma: se discordam, uma delas leu a norma errado.

Um teste do sistema inteiro trava a fonte na simulação e segue a corrente
até o fim: o circuito acusa, o POST reprova, o equipamento vai para
`TAMPERED` e recusa comando.

### 44.4 O que a estatística de saída não prova

O projeto tem um programa que mede a saída do gerador: frequência de bits,
de bytes, correlação. Ele está marcado como **sanidade**, e não como
validação. A razão é que a saída passa por um gerador determinístico baseado
em AES. Uma semente fixa, sem entropia nenhuma, produz uma saída que passa
em qualquer teste estatístico. Testar a saída testa o AES. Quem diz algo
sobre a entropia são os testes sobre as amostras **brutas** da fonte.

Mesmo como sanidade, uma bateria estatística só diz algo se três condições
valem.

**1. A amostra tem o tamanho que a bateria pede.** Cada bateria fixa quantos
bits cada teste consome. Com menos, o programa relê o arquivo do começo, e a
repetição tem estrutura que os testes acham, qualquer que seja a fonte.

| Bateria | Amostra que pede | Pela UART, a 8,4 KB/s |
|---|---|---|
| `dieharder -a` | cerca de 250 GB | quase um ano |
| NIST SP 800-22 (STS) | 100 sequências de 1 Mbit, 12,5 MB | cerca de 25 min |

Por isso o projeto usa a SP 800-22, e não o `dieharder -a`.

**2. Existe um controle.** A mesma bateria roda, com a mesma quantidade de
dados, sobre uma fonte em que se confia, como o `/dev/urandom` do PC. Sobre
1 MB, o `dieharder -a` reprova cerca de 70 testes tanto com a saída do
equipamento como com o `/dev/urandom`. Sem o controle, isso pareceria um
defeito do gerador. Com o controle, fica claro que é a amostra curta.

**3. Uma reprovação isolada é esperada.** Cada teste da SP 800-22 usa
`α = 0,01`: um gerador perfeito reprova 1 sequência em 100, em média. A
norma aprova o teste se pelo menos 96 de 100 sequências passam. Ficar
abaixo disso por acaso tem chance de cerca de 0,4%, mas uma rodada tem 188
resultados, e então se espera perto de 0,7 reprovação por rodada com um
gerador perfeito. O procedimento da norma é coletar uma **amostra nova** e
repetir. Não se descarta o resultado ruim, e não se repete com a mesma
amostra.

| Rodada da SP 800-22 | Aprovados |
|---|---|
| `/dev/urandom`, controle | 188 de 188 |
| Equipamento, amostra 1 | 187 de 188: um modelo do teste de padrões sem sobreposição deu 95/100 |
| Equipamento, amostra 2 | 188 de 188: o mesmo modelo deu 97/100 |

O resultado não muda o que vem antes nesta seção: a saída é a de um
CTR_DRBG, e passaria nestes testes com uma semente fraca.

## 45. Testes de propriedade de segurança

Aqui a pergunta não é "calculou certo?", e sim "a regra vale?". Não há
vetor. O teste constrói a situação em que a regra seria violada, e exige a
recusa.

### 45.1 Zeroização: provar que apagou

**O que é.** Zeroizar é apagar todas as chaves: por comando, com dual control, ou sozinho, quando o equipamento se descobre violado (seção 12).

**Como é testado.**

"Chamei a função de apagar" não é "apagou". O compilador pode eliminar um
laço que zera memória que ninguém lê depois. A prova tem duas camadas, e a
segunda não confia na primeira:

1. O firmware varre a região de chaves byte a byte e acumula com OU. O
   resultado tem de ser zero. A região inclui as áreas de passagem: o PIN
   entre o `P0` abrir e fechar, e os dados entre o `C8` abrir e fechar.
2. O teste refaz a cerimônia com os mesmos componentes e exige o mesmo KCV,
   que é um vetor do CAVP. Um único bit sobrevivente da chave anterior daria
   outra chave, e outro KCV.

O **KCV** são os 3 primeiros bytes da cifra de um bloco de zeros. Duas
chaves diferentes têm o mesmo KCV com chance de `2⁻²⁴`. Ele é fraco como
prova de igualdade num caso isolado, e forte o bastante para acusar uma
chave errada.

**Onde roda.**

- na simulação: `tb_zeroize` (a prova pelo KCV), `tb_cfs` (o apagamento dentro do coprocessador), `tb_persist` (a flash apagada, o log mantido) e `tb_tamper` (o apagamento sem comando)
- no boot: a varredura byte a byte, no autoteste
- na placa: `hsmtool.py zeroize`, com os dois botões, só com autorização

### 45.2 Separação de chaves

**O que é.** Cada chave só serve para o que o cabeçalho dela diz. Uma chave de PIN não cifra dados, e uma KEK não faz MAC. É a defesa contra a confusão de tipo de chave (seção 15.1).

**Como é testado.**

Cada restrição do cabeçalho do key block tem um teste que tenta violá-la:

| Regra | O teste tenta | E espera |
|---|---|---|
| Uso | cifrar dados com uma KEK ou com uma chave de PIN | recusa |
| Modo | decifrar com uma chave só de cifrar | recusa |
| Grupo | autenticar com uma chave de cifra | recusa |
| Exportabilidade | exportar uma chave marcada como não exportável | recusa |
| Tipo | assinar com um key block de chave AES | recusa |
| Algoritmo | cifrar com AES usando uma chave 3DES | recusa |
| Papel | exportar sob uma chave de proteção que não é KEK | recusa |
| Método | calcular PVV com a chave do offset, e o contrário | recusa |
| Emissão | gerar offset ou PVV com uma chave só de verificar | recusa |

O teste confere também o **código** da recusa. Uma recusa pelo motivo
errado indica que a checagem que barrou não foi a que deveria.

**Onde roda.**

- na simulação: `tb_keystore`, `tb_ascii`, e as recusas de cada testbench de pagamento
- no boot: o autoteste do key store
- na placa: as recusas conferidas pelo `hsmhost.py confere` e `tdes-confere`

### 45.3 Dual control

**O que é.** As operações de cerimônia exigem duas pessoas, cada uma apertando um botão. Um operador sozinho não consegue carregar a LMK (seção 7).

**Como é testado.**

O teste cobra o gesto, e não só o nível dos botões:

- sem botão, o comando é recusado;
- com os dois apertados, é aceito;
- com os dois **ainda** apertados, o comando seguinte é recusado: cada
  autorização exige um aperto novo;
- um trem de ressaltos elétricos no botão não conta como aperto.

**Onde roda.**

- na simulação: `tb_debounce` (o ressalto), `tb_seg` (o ponto decimal), `tb_uart_frame` (a cerimônia), `tb_kek3` (os componentes), `tb_gera_comp` (gerar componente) e `tb_pinv` (a tabela autorizada)
- na placa: a cerimônia, com os dois botões, num terminal de verdade

### 45.4 Estado e persistência

**O que é.** O equipamento tem estados (sem chave, autorizado, operacional, violado), e cada comando só roda em alguns deles (seção 9). A LMK e as chaves sobrevivem ao desligamento, na flash (seção 27).

**Como é testado.**

- Antes da cerimônia, todo comando que usa chave responde "estado não
  permite".
- Desligar e religar devolve o equipamento ao estado em que estava, com as
  mesmas chaves, conferidas pelo KCV e por uma cifra de referência.
- Com uma cópia do registro corrompida, o equipamento sobe pela outra.
- O modelo da memória flash conta as escritas abaixo do limite de 4 MB,
  onde mora o bitstream. A contagem tem de ser zero.

**Onde roda.**

- no PC: `test_log.py` (o log, contra uma flash simulada)
- na simulação: `tb_persist` (desligar e religar), e a recusa antes da cerimônia em `tb_ascii`, `tb_rsa`, `tb_ecdsa` e `tb_pin`
- na placa: a regressão começa conferindo o estado; e religar a placa

### 45.5 Silêncio

**O que é.** Um equipamento de segurança só fala quando é perguntado. Uma mensagem de boot ou de depuração entregaria informação a quem só escuta a linha.

**Como é testado.**

O equipamento não fala sem ser perguntado. Um teste observa a linha de
transmissão durante o boot inteiro e exige que ela não se mexa. A janela de
observação é pouco maior que o tempo do autoteste, de propósito: se o boot
ficar mais lento, o teste reprova e alguém tem de olhar.

**Onde roda.**

- na simulação: `tb_soc_silent`

### 45.6 Gerar componente

**O que é.** O equipamento sorteia o componente de uma chave e o entrega ao custodiante com o KCV (`0x83 GEN_COMPONENT`, seção 7). Ele não guarda o componente. O custodiante o carrega depois pelo `0x20` (LMK) ou pelo `0x2C` (chave de trabalho).

**Como é testado.**

- sem os botões, o pedido é recusado;
- um par inválido para o estado é recusado antes dos botões, e a recusa não gasta o aperto: o pedido certo logo depois, sem soltar, passa;
- três componentes de LMK gerados são diferentes entre si e não são zero;
- carregados pelo `0x20`, cada um devolve o mesmo KCV da geração, e o equipamento vai a `AUTHORIZED`;
- em `OPERATIONAL`, os quatro tamanhos: o KCV no `0x2C` é o da geração, e o componente 3DES tem paridade ímpar em todo byte. Dois componentes gerados formam uma chave 3DES tripla num slot;
- o log tem um registro por pedido, com o algoritmo e o resultado, e sem o componente.

O testbench não calcula AES nem 3DES. Ele prova a concordância entre o KCV da geração e o da carga. A conta independente do KCV é do PC: o `comp-gen` confere cada KCV com a biblioteca `cryptography` ou com o `host/des.py`.

**Onde roda.**

- na simulação: `tb_gera_comp`
- na placa: `regressao.py` (as duas recusas sem botões) e o `comp-gen` com os dois botões, num terminal de verdade

## 46. Testes de canal lateral e de falha

### 46.1 Tempo constante

**O que é.** Uma conta cujo tempo depende da chave entrega a chave a quem mede o tempo. Por isso a conta tem de levar sempre o mesmo tempo (seção 16.1).

**Como é testado.**

O multiplicador modular tem de levar o mesmo número de ciclos para
quaisquer operandos (seção 30). O teste conta os ciclos de cada produto e
exige que sejam iguais para o mesmo tamanho, inclusive nos casos em que a
subtração final acontece e nos que não acontece.

O teste tem um controle: o mesmo testbench roda com o circuito
**sabotado** de três formas (sem a subtração, sem o limb alto na comparação,
sem o vai-um do fim de linha) e tem de reprovar nas três. Um teste que nunca
reprovou não provou que consegue reprovar.

Isso mede ciclos, e não corrente. O consumo de energia ao longo do tempo
também vaza, e este projeto não o mede.

**Onde roda.**

- na simulação: `tb_rsa_mont`, que conta os ciclos de cada produto

### 46.2 Dupla execução

**O que é.** Calcular duas vezes e comparar: uma falha provocada numa das contas não entrega uma resposta errada, porque as duas discordam (seção 17.4).

**Como é testado.**

Todo resultado que sai ao host é calculado duas vezes, e só sai se as duas
contas concordarem. Uma falha provocada num cálculo não se repete igual no
outro.

Uma falha não existe em simulação de circuito digital, então o teste a
imita: ele força o resultado do núcleo de AES a partir da metade do segundo
cálculo. O equipamento tem de reter a resposta, marcar o erro grave e seguir
com as chaves intactas.

A condição para a defesa valer é que as duas contas sejam **independentes**.
Com a chave carregada uma vez só para as duas, uma falha na expansão da
chave erra as duas do mesmo jeito, e elas concordam. Isso foi medido na
placa, e a chave passou a ser carregada antes de cada conta.

**Onde roda.**

- na simulação: `tb_confere`
- na placa: a campanha da seção 46.3

### 46.3 A campanha de falha na placa

**O que é.** Um ataque de falha força o circuito a errar uma conta, de propósito, para tirar a chave do resultado errado (seção 17).

**Como é testado.**

Um injetor encurta um ciclo de clock num instante escolhido. O resultado de
cada tentativa cai numa classe: resposta certa, sem resposta, recusa, erro
detectado, ou **resposta errada entregue**. Só a última é uma quebra.

Com a chave carregada a cada execução, foram 13 506 tentativas e nenhuma
resposta errada entregue. Pela regra de três da seção 41, a taxa de quebra
é menor que `3 / 13 506 = 2,2 × 10⁻⁴` por tentativa, com 95% de confiança,
para **este** injetor, **nestes** instantes. Outro tipo de falha (tensão,
laser, campo eletromagnético) é outra medida.

**Onde roda.**

- na simulação: `tb_glitch` (o injetor solta o pulso certo)
- na placa: `glitch.py`, com o bitstream do injetor (apêndice F.6)

### 46.4 Resposta a violação

**O que é.** Sensores vigiam a temperatura e as tensões. Fora da faixa, o equipamento apaga as chaves sozinho, sem esperar comando (seções 18 e 29).

**Como é testado.**

Os sensores de temperatura e de tensão têm limites, e o teste cobra a
borda dos dois lados: um valor logo dentro da faixa não dispara, e um logo
fora dispara o bit certo, e só ele. O alarme fica retido mesmo depois de o
valor voltar à faixa, e mesmo depois de um reset.

O teste do sistema sobe a temperatura na simulação, sem comando e sem
botão, e exige a corrente inteira: o equipamento apaga as chaves sozinho,
vai para `TAMPERED`, recusa comando, e a causa fica no log.

**Onde roda.**

- na simulação: `tb_xadc` (cada limite), `tb_tamper` (a corrente inteira) e `tb_post_tamper`
- na placa: `hsmtool.py env`, e o alarme disparado pelo JTAG, só com autorização

## 47. O autoteste do próprio equipamento

Os testes das seções 43 a 46 rodam no laboratório. O autoteste roda no
equipamento, a cada vez que ele liga, e responde a outra pergunta: **este**
exemplar, **agora**, ainda calcula certo? Uma célula de memória que falhou
ontem não aparece em teste de laboratório nenhum.

| Teste | Quando | Tipo |
|---|---|---|
| AES-256, SHA-256, HMAC, CMAC, gerador determinístico | boot | resposta conhecida |
| Fonte de entropia | boot | os dois testes da seção 44, sobre 1024 amostras |
| Key store | boot | função crítica: as regras da seção 45.2, e a zeroização |
| Key block | boot | função crítica: abrir o vetor, recusar o adulterado |
| RSA, verificação | boot | resposta conhecida, e a recusa da adulterada |
| RSA, assinatura | primeiro uso | resposta conhecida |
| ECDSA | primeiro uso | resposta conhecida com `k` fixo, e verificação |
| DES e 3DES | primeiro uso | resposta conhecida, 25 vetores; o CMAC-TDES e um key block versão B (etapa 8.7); a IPEK e uma transação do DUKPT (etapa 8.8a), com o MAC de pedido dela (etapa 8.9b); dois retail MACs publicados, um de cada preenchimento (etapa 8.9a) |
| AES-128 e DUKPT AES | primeiro uso | resposta conhecida: o motor nas duas direções, e as chaves de PIN AES-128 e AES-256 de uma transação, com o PIN block refeito (etapa 8.8b), e as chaves de MAC e de dados dela (etapa 8.9b) |
| Par assimétrico recém-gerado | a cada geração | assina e verifica antes de entregar |
| Toda assinatura | a cada assinatura | verificada com a chave pública antes de sair |

**Por que alguns rodam no primeiro uso.** A FIPS 140-3 permite que o teste
de um algoritmo rode antes do primeiro uso dele, e não no boot. O critério
aqui foi o custo: cada propriedade conferida no boot cobra tempo de todo
boot, para sempre. Os três testes de primeiro uso são os mais caros.


<figure class="fig">
<svg viewBox="0 0 680 200" xmlns="http://www.w3.org/2000/svg">
<line class="ln" x1="20" y1="120" x2="660" y2="120" marker-end="url(#seta)"/>
<text x="650" y="140" text-anchor="end" class="ts">tempo</text>
<rect class="cxd" x="30" y="90" width="120" height="30"/><text x="90" y="110" text-anchor="middle" class="ts">POST, 28 ms</text>
<text x="90" y="80" text-anchor="middle" class="ts">a cada boot</text>
<rect class="cxv" x="150" y="90" width="510" height="30"/><text x="405" y="110" text-anchor="middle" class="ts">atende comandos</text>
<line class="ln" x1="260" y1="40" x2="260" y2="88" marker-end="url(#seta)"/><rect class="cx" x="200" y="16" width="120" height="24"/><text x="260" y="33" text-anchor="middle" class="ts">1º comando 3DES</text>
<line class="ln" x1="420" y1="40" x2="420" y2="88" marker-end="url(#seta)"/><rect class="cx" x="360" y="16" width="120" height="24"/><text x="420" y="33" text-anchor="middle" class="ts">1ª assinatura RSA</text>
<line class="ln" x1="570" y1="40" x2="570" y2="88" marker-end="url(#seta)"/><rect class="cx" x="510" y="16" width="120" height="24"/><text x="570" y="33" text-anchor="middle" class="ts">1º uso de ECDSA</text>
<text x="260" y="58" text-anchor="middle" class="ts">KAT do 3DES</text>
<text x="420" y="58" text-anchor="middle" class="ts">KAT da assinatura</text>
<text x="570" y="58" text-anchor="middle" class="ts">KAT do ECDSA</text>
<text x="340" y="166" text-anchor="middle" class="ts">cada KAT de primeiro uso roda uma vez por boot, antes do primeiro comando que usa o algoritmo</text>
<text x="340" y="184" text-anchor="middle" class="ts td">reprovou: apaga as chaves, TAMPERED, e o comando responde 91</text>
</svg>
<figcaption>Figura 47.1 — O autoteste no tempo. O que custa pouco roda no boot; o que custa muito, antes do primeiro uso.</figcaption>
</figure>

**O que acontece se reprovar.** O equipamento apaga as chaves e vai para
`TAMPERED`, de onde não sai por comando. Ele continua respondendo só ao
comando de autoteste, para o operador ver qual teste reprovou.

**A máscara.** O resultado é um bit por teste. Um teste novo que não coubesse
na máscara sumiria na conversão, e o equipamento reportaria sucesso sobre um
teste que reprovou. O código tem uma checagem que impede a compilação nesse
caso.

**O que o autoteste não cobre.** A integridade do próprio firmware. O
equipamento informa o hash da memória de código (apêndice E.1), mas não o
compara, no boot, com uma referência autenticada.

## 48. Testes na placa

A placa é o único lugar onde o silício entra no teste. Ela roda em tempo
real, e isso muda o que se pode perguntar: geração de chave RSA de ponta a
ponta, centenas de voltas, o gerador aleatório de verdade.

### 48.1 Os testes de conferência

Cada um segue o mesmo desenho: o equipamento faz uma operação, e uma
implementação independente no PC a refaz ou a desfaz.

| Teste | O equipamento | O PC |
|---|---|---|
| Chaves simétricas | gera, cifra, decifra, autentica, exporta, importa | abre os blocos com a LMK e refaz AES e CMAC |
| Tradução de PIN | traduz um PIN block entre duas chaves e entre os formatos 0 e 4 | faz o papel do terminal e o do destino; no formato 0, prevê o bloco de saída |
| Tradução de dados | traduz dados cifrados de uma chave para outra, entre AES e 3DES | cifra sob a origem com a chave aberta, e confere a saída com a chave de destino |
| Verificação de PIN | gera e verifica offset e PVV, a partir de um PIN block | faz o papel do terminal e o do emissor; calcula o MAC da tabela com a LMK |
| CVV | gera e verifica CVV, CVV2 e iCVV de um cartão | faz o papel do emissor e refaz a conta com a chave aberta |
| Chaves 3DES | gera e devolve o KCV; com uma KEK 3DES, exporta e importa em bloco versão B; cifra e decifra dados e faz o retail MAC | abre o bloco e confere tamanho, paridade e KCV; abre e fecha os blocos B com a KEK, e confere as recusas da regra de força; refaz o 3DES-CBC e o retail MAC com a chave aberta |
| DUKPT TDES e AES | traduz o PIN de um terminal DUKPT para uma chave de zona; gera a IPEK ou a IK sob uma KEK; confere o MAC e decifra o pedido, e faz o MAC e cifra a resposta | faz o papel do terminal (cifra o PIN sob a chave da transação) e o do destino; abre a chave inicial com a KEK e a refaz da BDK; leva as BDKs publicadas (anexo A.4 da X9.24-1, suplemento da X9.24-3) e exige o PIN e a chave inicial publicados, e os MACs e dados das duas fontes |
| ARQC e ARPC | confere o ARQC e devolve o ARPC, nos dois esquemas, nos dois preenchimentos e nos métodos 1 e 2; devolve a MK de um cartão sob uma KEK AES e sob uma KEK 3DES | faz o papel do chip: deriva a MK da IMK aberta e calcula o ARQC; refaz o ARPC; troca um bit do ARQC, do ATC ou dos dados e exige a recusa; abre o bloco da MK com a KEK e confere chave, cabeçalho e KCV; leva as IMKs publicadas e exige o veredito e o ARPC das duas fontes |
| RSA e ECDSA | gera pares e assina | verifica só com a chave pública |
| PKCS#8 | gera, e assina com chave vinda de fora | usa a chave do equipamento numa biblioteca, e o contrário |

O PC precisa da LMK para abrir os blocos. Isso só existe porque o
equipamento é de estudo: num sistema real, quem testa não tem a chave
mestra, e a conferência independente é feita por um segundo HSM.


<figure class="fig">
<svg viewBox="0 0 680 200" xmlns="http://www.w3.org/2000/svg">
<rect class="fr" x="20" y="30" width="230" height="130"/>
<text x="135" y="50" text-anchor="middle" class="tb">a placa</text>
<rect class="cxd" x="40" y="65" width="190" height="34"/><text x="135" y="86" text-anchor="middle" class="ts">gera, cifra, assina, traduz…</text>
<rect class="cx" x="40" y="110" width="190" height="34"/><text x="135" y="131" text-anchor="middle" class="ts">C, coprocessador, silício</text>
<rect class="cxa" x="430" y="30" width="230" height="130"/>
<text x="545" y="50" text-anchor="middle" class="tb">o PC</text>
<rect class="cx" x="450" y="65" width="190" height="34"/><text x="545" y="80" text-anchor="middle" class="ts">abre o bloco com a LMK</text><text x="545" y="93" text-anchor="middle" class="ts">(só num equipamento de estudo)</text>
<rect class="cx" x="450" y="110" width="190" height="34"/><text x="545" y="125" text-anchor="middle" class="ts">refaz ou desfaz a conta</text><text x="545" y="138" text-anchor="middle" class="ts">com outra implementação</text>
<line class="ln" x1="250" y1="80" x2="428" y2="80" marker-end="url(#seta)"/>
<text x="340" y="72" text-anchor="middle" class="ts">key block, criptograma, PIN block</text>
<line class="ln" x1="428" y1="130" x2="250" y2="130" marker-end="url(#seta)"/>
<text x="340" y="148" text-anchor="middle" class="ts">o caminho inverso: bloco do Python</text>
<text x="340" y="188" text-anchor="middle" class="ts">cem voltas por teste; uma discordância de formato aparece na primeira volta</text>
</svg>
<figcaption>Figura 48.1 — O teste de conferência. O equipamento faz; uma implementação independente refaz ou desfaz.</figcaption>
</figure>

**O `r` não se repete.** No teste de ECDSA, cada assinatura tem o `r`
comparado com os das anteriores. Dois `r` iguais significariam o mesmo `k`,
e a chave privada exposta (seção 30). Com `k` de 256 bits, uma repetição
honesta em algumas centenas de assinaturas tem chance desprezível: se
aparecer, o gerador está quebrado.

### 48.2 O que os números da placa dizem

- **"100 de 100 voltas"** diz, pela conta da seção 41, que um defeito que
  afete 5% das entradas teria aparecido com 99,4% de certeza. Não diz nada
  sobre um defeito de borda, que é coberto pelos vetores escolhidos.
- **"10 000 comandos sem erro"** diz que a taxa de erro do enlace é menor
  que 3 em 10 000, com 95% de confiança.
- **Tempos** são medidos na placa, porque a simulação mede ciclos e a placa
  mede o sistema inteiro, serial incluída.

### 48.3 A regressão

Um script roda todos os testes de conferência em sequência e dá um
veredito. O primeiro passo dele é perguntar ao equipamento o hash do
firmware gravado e comparar com o do arquivo compilado no PC. Se não
conferem, o resto testaria outro firmware, e o script para.

Ele não substitui a simulação. Não provoca falhas, não vê sinais internos e
não aperta botões.

## 49. O que não é testado

Uma lista honesta do que fica fora vale tanto quanto a lista do que está
dentro.

- **Consumo de energia e emissão eletromagnética.** O tempo em ciclos é
  constante; o resto dos canais laterais não é medido.
- **A validação completa da fonte.** O `H` foi medido (0,739), mas o teste
  de reinício da norma reprovou (seção 10).
- **Falhas que não sejam de clock.** Tensão, laser e campo não foram
  tentados.
- **A integridade do firmware no boot.**
- **Vetores oficiais para os formatos de pagamento.** As normas são pagas, e
  as fontes são secundárias.
- **Os últimos 6 bytes da tag de CMAC**, que os vetores oficiais não trazem.
- **A geração de chave RSA de ponta a ponta na simulação.** Ela leva
  segundos de tempo real, e horas de simulação por segundo. É provada por
  partes na simulação, e inteira na placa.
- **O invólucro.** A placa é aberta, e não há detecção de abertura.
- **A pilha TCP/IP contra quem já está na conexão.** O fuzzing e os casos
  escritos cobrem a pilha sozinha. Nenhum teste prova que um defeito de
  memória dela não alcança as chaves: as duas dividem a DMEM (seção 32.7).
- **A pilha contra a variedade de sistemas reais.** Os testes a conferem
  contra o `scapy` e contra o TCP do Linux, e não contra outros sistemas.

Um teste que falta e está escrito aqui é uma decisão. Um teste que falta e
ninguém sabe que falta é um defeito esperando.
