# Ideia: autenticação na porta host da rede

*Ideia registrada em 2026-12-03, a pedido do usuário. **Não implementada.** O
manual descreve o que existe; este texto descreve uma possibilidade.*

## A pergunta

> Existe alguma autenticação via rede?

Não. Qualquer máquina da sub-rede que alcance a porta 1500 conecta e manda
comandos ASCII (manual, seção 32.7).

## O que existe hoje

- Um opcode de console pela rede fecha a conexão: cerimônia, `NET_SET` e
  `ZEROIZE` não passam.
- Abrir e fechar a conexão entram no log, com o IP. Cada comando entra como
  `HOST xy`. O log registra, mas não impede.
- Uma conexão por vez, prazo de 5 s por pedido, recusa de bytes demais.
- As chaves de trabalho chegam como key block sob a LMK. Sem bloco válido o
  comando não faz nada útil; com um bloco, quem chama usa a chave dele.
- Na bancada, a rede é um cabo direto entre o PC e a placa: o controle de
  acesso é físico.

## O que a categoria costuma ter

| Controle | O que faz | Custo provável aqui |
|---|---|---|
| Lista de clientes permitidos | aceita só os IPs ou sub-redes configurados | pequeno: uma lista no registro de rede (D5), conferida na abertura da conexão. Não protege contra quem falsifica o IP na mesma sub-rede |
| TLS com autenticação mútua | cliente e HSM apresentam certificados; o HSM só aceita os que conhece | grande: biblioteca TLS em C, ECDHE e certificados X.509 na mesma CPU e DMEM das chaves (sobram cerca de 4,9 KB de pilha), e o handshake custa tempo de CPU com um pedido por vez |
| Comandos liberados por cliente | cada cliente só chama os comandos dele | médio, e depende de um dos dois acima para saber quem é o cliente |

O ECDSA P-256 e o SHA-256 já existem no firmware; o TLS precisaria também
de ECDH, do AES-GCM ou de outro modo AEAD, e do parser de certificado, que é
superfície de ataque nova dentro da fronteira (mesmo risco da seção 32.7).

## O que este texto não decide

Se entra, qual controle e em que fase. Decisão do usuário.
