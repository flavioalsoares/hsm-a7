# patches/

Correções em código de terceiros ficam aqui como arquivos `.patch` aplicados
pelo build — **nunca** editadas direto em `third_party/`.

Uma edição direta no submódulo não é guardada em lugar nenhum deste
repositório, é descartada em silêncio por `git submodule update`, e não existe
num clone novo. Além disso quebra a procedência: o pin continua dizendo
`v1.13.3` enquanto o bitstream contém outra coisa.

Nomear como `NNNN-alvo-descricao.patch`, gerado com `git format-patch` ou
`git diff` a partir do submódulo limpo.

**Vazio de propósito.** Não há nenhuma modificação nos cores externos, e o
caminho da Fase 2 (substituir o CFS na lista de arquivos do build) também não
precisa de patch.

Antes de adicionar o primeiro, ler `doc/submodulos.md` — a escada de decisão
coloca patch só no degrau 2, e configuração via wrapper resolve a maioria dos
casos.

## `patches/uip/` (fase 9, etapa 9.3)

Firmware, não RTL: a pilha uIP 1.0 (`third_party/uip`). Aplicados por
`scripts/uip-prep.sh` numa cópia em `build/uip/`, que o `fw/Makefile` chama.
Corrigem falhas publicadas (AMNESIA:33) e defeitos achados no teste. Cada um
tem um caso em `host/test_pilha.py`, e `--sem-patch` prova que o caso pega o
defeito. Ver `doc/fase9-notas.md`, etapa 9.3.
