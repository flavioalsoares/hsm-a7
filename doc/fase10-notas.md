# Fase 10 — duas aplicações de teste: compra e saque

O plano e as decisões estão no `PLANO.md`, Fase 10. Este arquivo registra o
que foi feito e como conferir.

O código das aplicações está em `app/`. Ele usa os clientes que já existem
em `host/` (`hsmhost.Host` na porta host, `hsmtool.HsmClient` no console) e
não reimplementa nenhum comando. As chaves e as bases ficam em `app/dados/`,
que não vai para o repositório.

## Etapa 10.1 — cerimônias e inventário das chaves (atos 1 e 3)

### O inventário

Uma placa só: as três instituições dividem o HSM e a LMK ("on-us geral").
Cada instituição guarda os seus key blocks (sob a LMK) no arquivo dela:
`app/dados/adquirente.json`, `bandeira.json` e `emissor.json`. A definição
está em `app/inventario.py`.

| Chave | Quem guarda | Uso | Alg. | Modo | Exp. | Como nasce | Para quê |
|---|---|---|---|---|---|---|---|
| ZMK_AB | adquirente, bandeira | K0 | 3DES duplo | B | E | componentes | transporta a ZPK_AB |
| ZMK_BE | bandeira, emissor | K0 | 3DES duplo | B | E | componentes | transporta a ZPK_BE |
| BDK | adquirente | B0 | 3DES duplo | X | E | componentes | DUKPT: IPEK (`I0`), PIN (`P2`), MAC (`M4`/`M6`) |
| KIK | adquirente | K0 | 3DES duplo | E | E | componentes | leva a IPEK ao terminal (`I0`) |
| KEK_PERSO | emissor | K0 | 3DES duplo | E | E | componentes | leva a MK do chip ao personalizador (`A2`) |
| KEK_AG | emissor | K0 | 3DES duplo | E | E | componentes | leva a TPK_AG ao PIN pad da agência |
| ZPK_AB | adquirente, bandeira | P0 | 3DES duplo | B | E | adquirente gera, `K4`/`K6` sob ZMK_AB | PIN na zona adquirente–bandeira |
| ZPK_BE | bandeira, emissor | P0 | 3DES duplo | B | E | bandeira gera, `K4`/`K6` sob ZMK_BE | PIN na zona bandeira–emissor |
| PVK | emissor | V2 | 3DES duplo | C | N | `K0` | PVV (`V4`, `V6`) |
| CVK | emissor | C0 | 3DES duplo | C | N | `K0` | CVV, CVV2, iCVV (`W0`, `W2`) |
| IMK | emissor | E0 | 3DES duplo | X | N | `K0` | MK do cartão (`A2`), ARQC (`A0`) |
| TPK_AG | emissor | P0 | 3DES duplo | B | E | emissor gera, `K4` sob KEK_AG | PIN escolhido na agência, na emissão (`V4`) |
| IDX_BASE | emissor | M0 | AES-256 | C | N | `K0` | índice da base: CMAC do PAN (`M0`) |
| DEK_BASE | emissor | D0 | AES-256 | B | N | `K0` | PAN cifrado na base (`C0`, `C2`) |

Por que cada chave nasce como nasce:

- **Componentes**, quando duas partes precisam ter a mesma chave e ninguém
  pode ver a chave inteira: as chaves de zona entre instituições, a BDK, e as
  chaves de transporte para equipamentos fora do HSM (o terminal, o
  personalizador de cartão e o PIN pad da agência). Cada componente entra com dual control.
- **Gerada no HSM** (`K0`), quando a chave fica só com uma instituição. Ninguém
  a vê, e ela sai com exportabilidade `N`: nunca sai do HSM, nem embrulhada.
- **Enviada a um equipamento**: o emissor gera a TPK_AG e a manda ao PIN pad
  sob a KEK_AG (`K4`). O PIN pad a abre com a KEK que montou dos componentes.
- **Trocada**, quando uma instituição gera a chave e a outra precisa dela: sai
  sob a ZMK do par (`K4`, key block versão B, porque a ZMK é 3DES) e entra
  sob a cópia da outra instituição (`K6`). O KCV é o mesmo nos dois lados.

Tudo que passa por terminal, zona ou cartão é 3DES, como na maior parte do
mercado. A base do emissor é AES.

### O terminal e o personalizador

O terminal T1, o personalizador de cartão e o PIN pad da agência são
programas Python. Os custodiantes digitam neles os mesmos componentes da KIK,
da KEK_PERSO e da KEK_AG. O arquivo de cada um (`app/dados/terminal.json`,
`personalizador.json`, `pinpad.json`) faz o papel da memória segura do
equipamento.

Ato 3: o adquirente pede ao HSM a IPEK do terminal (`I0`, com a BDK, a KIK e o
KSN inicial `FFFF9999990000200000`). Ela sai sob a KIK. O terminal a abre com a
KIK que montou dos componentes e confere o KCV.

### Como rodar

```bash
# cerimônia de verdade: 6 chaves por componentes, 2 componentes cada,
# dual control a cada componente. Num terminal interativo (não pelo `!`).
python3 app/cerimonia.py

# laboratório: sem botões; o Python embrulha as chaves de componentes sob a
# LMK de desenvolvimento. Não é como um banco trabalha.
python3 app/cerimonia.py --laboratorio --lmk <hex>

# confere o inventário guardado (K2 em cada bloco)
python3 app/cerimonia.py --confere
```

`--refaz` gera tudo de novo. As chaves que já existem são mantidas sem ele.

⚠ **Os componentes aparecem na tela e ficam em `app/dados/envelopes.json`.**
Num banco cada custodiante tem o seu envelope lacrado. Aqui o terminal e o
personalizador são programas e precisam deles.

⚠ **Os arquivos de `app/dados/` valem só sob a LMK em que foram feitos.** O
`cerimonia.py` recusa misturar: um `ZEROIZE` ou uma LMK nova exigem apagar
`app/dados/` e refazer.

### Resultado (2026-12-04, firmware `0.9.3`)

- **Laboratório, na placa:** as chaves e a IPEK do T1. Cada bloco conferido
  pelo `K2` (uso, algoritmo, modo, exportabilidade e KCV). O KCV de cada chave
  de componentes é o previsto pelo host. As duas ZPKs têm o mesmo KCV nos dois
  lados da zona. A IPEK que o terminal abriu é igual à do `dukpt.py`. Rodar de
  novo mantém as 11 chaves.
- **O caminho do PIN, com essas chaves:** PIN block DUKPT do T1 → `P2` para a
  ZPK_AB → `P0` para a ZPK_BE → `V4`/`V6` com a PVK. O PIN certo confere, e o
  PIN errado é recusado.
- **Cerimônia de verdade, com os botões (2026-12-05):** 6 chaves, 12
  componentes, cada um com dual control. Os 12 KCVs de componente e os 6 de
  chave montada conferem com os previstos pelo host. As 14 chaves e a IPEK do
  T1 passam no `--confere`; os slots voltaram a ficar livres. O KCV da chave
  que cada equipamento monta dos componentes é o mesmo do inventário. O PIN
  pelo caminho `P2` → `P0` → `V6` confere com as chaves da cerimônia.

⚠ **Durante a cerimônia, ninguém mais usa a placa.** Na primeira tentativa,
outro programa leu o log pela serial ao mesmo tempo: a resposta de um
componente chegou misturada, o KCV lido não conferiu, e a chave montada ficou
num slot. Desde então o `cerimonia.py` apaga o slot quando o KCV não confere,
e abre uma conexão da porta host por pedido (`app/hsm.py`): o HSM atende uma
conexão por vez e fecha a que fica 60 s sem pedido.
