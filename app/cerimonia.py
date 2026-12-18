#!/usr/bin/env python3
"""Fase 10, etapa 10.1: cerimônias de chave (ato 1) e injeção no terminal
(ato 3) da aplicação 1, a compra.

Uso:

    # cerimônia de verdade: o HSM gera cada componente (GEN_COMPONENT) e os
    # custodiantes os carregam; dual control a cada geração e a cada carga,
    # num terminal interativo (os botões da placa)
    python3 app/cerimonia.py

    # laboratório: sem botões. O Python embrulha as chaves de componentes sob
    # a LMK de desenvolvimento, que ele conhece. NÃO é como um banco trabalha:
    # existe para rodar os testes sem ninguém na bancada.
    python3 app/cerimonia.py --laboratorio --lmk <hex>

    # só confere o que está guardado (K2 em cada bloco) e mostra o inventário
    python3 app/cerimonia.py --confere

    # forma uma chave com componentes de fora (outra instituição, ou um
    # gerador próprio): o HSM não gera, só forma; dual control em cada carga
    python3 app/cerimonia.py --so ZMK_AB ZPK_AB --componentes ZMK_AB <A> <B>

    # refaz só algumas chaves (por exemplo, as do ATM, etapa 10.6)
    python3 app/cerimonia.py --refaz --so TMK_CX1 TPK_CX1 TAK_CX1 TEK_CX1

O inventário está em app/inventario.py. Os key blocks de cada instituição
vão para app/dados/<instituição>.json; os componentes dos envelopes, para
app/dados/envelopes.json. app/dados/ não vai para o repositório.

⚠ Os componentes aparecem na tela e ficam num arquivo. Num banco cada
custodiante tem o seu envelope lacrado e ninguém vê os dois. Aqui é um
brinquedo: o terminal e o personalizador são programas Python e precisam
deles.
"""

import argparse
import os
import sys

import hsm
import inventario as inv
from hsm import hsmhost, hsmtool

import des
import dukpt
import tr31

# KSN inicial do terminal T1: identificador do conjunto de chaves FFFF999999,
# terminal 1, contador 0. Inventado, como os PANs (prefixo 999999).
KSN_T1 = bytes.fromhex("FFFF9999990000200000")


def xor(a, b):
    return bytes(x ^ y for x, y in zip(a, b))


def kcv3(chave):
    return des.kcv(chave).hex().upper()


def envelope(nome, comps, quem):
    print()
    print("  Envelopes da %s (3DES duplo, dois custodiantes, componentes "
          "gerados %s):" % (nome, quem))
    for i, c in enumerate(comps):
        print("    custodiante %s: %s   KCV %s"
              % ("AB"[i], c.hex().upper(), kcv3(c)))
    print("    KCV da chave montada, previsto: %s" % kcv3(xor(*comps)))


# -- como nasce cada chave ---------------------------------------------------

def gera_componente(con, c, n):
    """GEN_COMPONENT (0x83): o HSM sorteia um componente 3DES duplo e o
    entrega ao custodiante, com o KCV. O HSM não o guarda.

    O KCV vem do HSM e é conferido aqui, pelo des.py: os dois lados
    calculam a mesma conta de forma independente."""
    hsmtool._pede_dual_control(
        "%s: GERAR o componente %d de 2 (custodiante %s)."
        % (c["nome"], n, "AB"[n]))
    p = con.command(hsmtool.CMD_GEN_COMPONENT, b"T" + bytes([16]))
    comp, kcv = p[:16], p[16:19]
    if kcv.hex().upper() != kcv3(comp) or des.paridade_impar(comp) != comp:
        raise SystemExit("componente gerado pelo HSM não confere (KCV %s, "
                         "calculado aqui %s)" % (kcv.hex().upper(),
                                                 kcv3(comp)))
    print("  componente %d gerado pelo HSM, KCV %s"
          % (n, kcv.hex().upper()))
    return comp


def por_componentes(c, h, args):
    """Dois componentes 3DES, montados dentro do HSM. Devolve o bloco sob a
    LMK e os componentes.

    Na cerimônia, o HSM gera cada componente (GEN_COMPONENT) e o entrega a um
    custodiante; depois cada custodiante carrega o seu (KEY_FROM_COMPONENTS).
    São quatro autorizações por chave: gerar e carregar, para cada um. No
    laboratório não há HSM com botões, e o Python sorteia os componentes.

    Com --componentes, os componentes vêm de fora (terceiros): o HSM não gera
    nada, e só a carga pede os botões (duas autorizações)."""
    terceiros = args.componentes.get(c["nome"])
    if args.laboratorio:
        if terceiros:
            comps = terceiros
            envelope(c["nome"], comps, "fora daqui (terceiros)")
        else:
            comps = [des.paridade_impar(os.urandom(16)) for _ in range(2)]
            envelope(c["nome"], comps, "no PC")
        # Sem botões: o Python faz o que a cerimônia faria. Só é possível
        # porque a LMK de desenvolvimento não é segredo.
        return tr31.embrulha(args.lmk, xor(*comps), c["uso"], tr31.ALG_TDES,
                             c["modo"], c["exp"]), comps

    with hsm.console(args.porta) as con:
        if terceiros:
            # Componentes que chegaram de fora: de outra instituição, ou de
            # um gerador próprio. O HSM só FORMA a chave (0x2C).
            comps = terceiros
            envelope(c["nome"], comps, "fora daqui (terceiros)")
        else:
            comps = [gera_componente(con, c, n) for n in range(2)]
            envelope(c["nome"], comps, "pelo HSM")
        handle = 0
        for n, comp in enumerate(comps):
            hsmtool._pede_dual_control(
                "%s: CARREGAR o componente %d de 2 (custodiante %s)."
                % (c["nome"], n, "AB"[n]))
            pl = (bytes([n, 2]) + c["uso"].encode() + b"T"
                  + c["modo"].encode() + c["exp"].encode() + comp)
            p = con.command(hsmtool.CMD_KEY_FROM_COMPONENTS, pl)
            print("  KCV do componente, no HSM: %s" % p[:3].hex().upper())
            handle = p[5]
            if p[:3].hex().upper() != kcv3(comp):
                # A chave pode ter sido montada mesmo assim: não deixar
                # chave errada (ou certa, sem dono) num slot.
                if handle:
                    con.command(hsmtool.CMD_DELETE_KEY, bytes([handle]))
                    print("  slot %d apagado" % handle)
                raise SystemExit(
                    "KCV do componente não confere (esperado %s). Outro "
                    "programa usou o console ao mesmo tempo? Refaça com "
                    "--refaz." % kcv3(comp))
        if not handle:
            raise SystemExit("o HSM não instalou a chave montada")
        bloco = con.command(hsmtool.CMD_EXPORT_KEY,
                            bytes([handle])).decode("ascii")
        # O bloco é a cópia que fica; o slot volta a ficar livre.
        con.command(hsmtool.CMD_DELETE_KEY, bytes([handle]))
    return bloco, comps


def confere_bloco(h, c, bloco, kcv=None):
    """K2: o HSM abre o bloco e devolve os atributos e o KCV."""
    info = h.check(bloco)
    alg = "T" if c["alg"].startswith("T") else "A"
    esperado = {"uso": c["uso"], "algoritmo": alg, "modo": c["modo"],
                "exportabilidade": c["exp"]}
    for k, v in esperado.items():
        if info[k] != v:
            raise SystemExit("%s: %s = %s, esperado %s"
                             % (c["nome"], k, info[k], v))
    if kcv is not None and info["kcv"] != kcv:
        raise SystemExit("%s: KCV %s, esperado %s"
                         % (c["nome"], info["kcv"], kcv))
    return info["kcv"]


def guarda(instituicao, nome, bloco, kcv, origem, extra=None):
    d = inv.le(instituicao)
    e = {"bloco": bloco, "kcv": kcv, "origem": origem}
    if extra:
        e.update(extra)
    d.setdefault("chaves", {})[nome] = e
    inv.grava(instituicao, d)


def ja_tem(c):
    return all(c["nome"] in inv.le(d).get("chaves", {}) for d in c["donos"])


# -- ato 1 -------------------------------------------------------------------

def ato1(h, args):
    print("== Ato 1: cerimônias e chaves das instituições")
    envs = inv.le("envelopes")
    for c in inv.CHAVES:
        if args.so and c["nome"] not in args.so:
            continue
        if ja_tem(c) and not args.refaz and c["nome"] not in args.componentes:
            print("-- %s: já existe, mantida" % c["nome"])
            continue
        print()
        print("-- %s (%s): %s" % (c["nome"], c["origem"], c["para"]))

        if c["origem"] == "componentes":
            bloco, comps = por_componentes(c, h, args)
            kcv = confere_bloco(h, c, bloco, kcv3(xor(*comps)))
            origem = "componentes"
            if c["nome"] in args.componentes:
                origem += " de terceiros"
            if args.laboratorio:
                origem += ", laboratório (sem botões)"
            for dono in c["donos"]:
                guarda(dono, c["nome"], bloco, kcv, origem)
            envs[c["nome"]] = {"componentes": [x.hex().upper() for x in comps],
                               "kcv": kcv}
            inv.grava("envelopes", envs)
            if c["nome"] in inv.EQUIPAMENTOS:
                # Os custodiantes digitam os mesmos componentes no
                # equipamento, que os monta na memória segura dele.
                eq = inv.EQUIPAMENTOS[c["nome"]]
                d = inv.le(eq)
                d[c["nome"]] = {"componentes": envs[c["nome"]]["componentes"],
                                "kcv": kcv}
                inv.grava(eq, d)

        elif c["origem"] == "gerada":
            bloco, kcv = h.gen(c["uso"], c["modo"], c["exp"], c["alg"])
            confere_bloco(h, c, bloco, kcv)
            # Com mais de um dono, todos são do mesmo banco e da mesma LMK
            # (o concentrador e o emissor): o mesmo bloco serve aos dois.
            for d in c["donos"]:
                guarda(d, c["nome"], bloco, kcv, "gerada")

        elif c["origem"] == "equipamento":
            # Quem tem a KEK do equipamento manda a chave; pode não ser quem
            # a guarda (a TEK do ATM: o emissor manda, a biometria guarda).
            dono = c.get("sob_de", c["donos"][0])
            bloco, kcv = h.gen(c["uso"], c["modo"], c["exp"], c["alg"])
            confere_bloco(h, c, bloco, kcv)
            # Sai do HSM sob a KEK do equipamento: é o que viaja.
            viaja, _ = h.exporta(inv.bloco(dono, c["sob"]), bloco)
            # O equipamento abre com a KEK que montou dos componentes.
            eq = inv.le(c["equipamento"])
            kek = xor(*[bytes.fromhex(x)
                        for x in eq[c["sob"]]["componentes"]])
            chave, _ = tr31.desembrulha(kek, viaja)
            if kcv3(chave) != kcv:
                raise SystemExit("%s: o equipamento abriu outro KCV"
                                 % c["nome"])
            eq[c["nome"]] = {"chave": chave.hex().upper(), "kcv": kcv}
            inv.grava(c["equipamento"], eq)
            for d in c["donos"]:
                guarda(d, c["nome"], bloco, kcv,
                       "gerada; enviada ao %s sob %s"
                       % (c["equipamento"], c["sob"]))
            print("  sob %s, a caminho do %s (versão %s)"
                  % (c["sob"], c["equipamento"], viaja[0]))

        else:  # trocada
            gera = c["gera"]
            recebe = [d for d in c["donos"] if d != gera][0]
            bloco, kcv = h.gen(c["uso"], c["modo"], c["exp"], c["alg"])
            # Sai do HSM de quem gera sob a ZMK do par: é o que viaja.
            viaja, _ = h.exporta(inv.bloco(gera, c["sob"]), bloco)
            # Entra no HSM de quem recebe, sob a cópia dele da mesma ZMK.
            recebido, kcv_r = h.importa(inv.bloco(recebe, c["sob"]), viaja)
            if kcv_r != kcv:
                raise SystemExit("%s: KCV %s no %s, %s no %s"
                                 % (c["nome"], kcv, gera, kcv_r, recebe))
            confere_bloco(h, c, bloco, kcv)
            confere_bloco(h, c, recebido, kcv)
            guarda(gera, c["nome"], bloco, kcv, "gerada; enviada sob %s"
                   % c["sob"])
            guarda(recebe, c["nome"], recebido, kcv,
                   "recebida de %s sob %s" % (gera, c["sob"]),
                   {"em_transito": viaja})
            print("  sob %s, a caminho (versão %s): %s..."
                  % (c["sob"], viaja[0], viaja[:40]))
        print("  KCV %s" % kcv)
    retira_antigas()


def retira_antigas():
    """Tira do arquivo de cada instituição as chaves que o inventário não dá
    mais a ela (a TPK, a TAK e a TEK do ATM passaram ao concentrador na
    etapa 10.7)."""
    for i in inv.INSTITUICOES:
        d = inv.le(i)
        ch = d.get("chaves", {})
        fora = [n for n in ch if n in inv.POR_NOME
                and i not in inv.POR_NOME[n]["donos"]]
        for n in fora:
            del ch[n]
            print("-- %s: retirada de %s (agora é de %s)"
                  % (n, i, ", ".join(inv.POR_NOME[n]["donos"])))
        if fora:
            inv.grava(i, d)


# -- ato 3 -------------------------------------------------------------------

def ato3(h, args):
    print()
    print("== Ato 3: injeção da IPEK no terminal T1")
    term = inv.le("terminal")
    if "T1" in term and not args.refaz:
        print("-- T1: já tem IPEK, mantida (KSN %s)" % term["T1"]["ksn"])
        return
    adq = inv.ADQUIRENTE
    bloco, kcv = h.ipek(inv.bloco(adq, "KEK_T1"), inv.bloco(adq, "BDK"), KSN_T1)
    print("  I0: IPEK sob a KEK_T1 (versão %s), KCV %s" % (bloco[0], kcv))

    # O terminal abre o bloco com a KEK_T1 que ele montou dos componentes.
    comps = [bytes.fromhex(x) for x in term["KEK_T1"]["componentes"]]
    kik = xor(*comps)
    ipek, cab = tr31.desembrulha(kik, bloco)
    if kcv3(ipek) != kcv:
        raise SystemExit("o terminal abriu uma IPEK com outro KCV")
    if args.laboratorio:
        # Com a LMK, o laboratório confere também contra o dukpt.py.
        bdk, _ = tr31.desembrulha(args.lmk, inv.bloco(adq, "BDK"))
        if dukpt.ipek(bdk, KSN_T1) != ipek:
            raise SystemExit("IPEK difere do dukpt.py")
        print("  conferida contra o dukpt.py")
    term["T1"] = {"ksn": KSN_T1.hex().upper(), "ipek": ipek.hex().upper(),
                  "kcv": kcv, "contador": 0}
    inv.grava("terminal", term)
    print("  T1 guardou a IPEK na memória segura dele (KSN %s)"
          % KSN_T1.hex().upper())


# -- inventário ----------------------------------------------------------------

def mostra(h):
    print()
    print("== Inventário (conferido pelo K2 de cada bloco)")
    print("  %-10s %-12s %-3s %-3s %-1s %-1s %-6s %s"
          % ("chave", "instituição", "uso", "alg", "m", "e", "KCV", "origem"))
    for c in inv.CHAVES:
        for dono in c["donos"]:
            e = inv.le(dono).get("chaves", {}).get(c["nome"])
            if e is None:
                print("  %-10s %-12s (falta)" % (c["nome"], dono))
                continue
            kcv = confere_bloco(h, c, e["bloco"], e["kcv"])
            print("  %-10s %-12s %-3s %-3s %-1s %-1s %-6s %s"
                  % (c["nome"], dono, c["uso"], c["alg"] or "A4", c["modo"],
                     c["exp"], kcv, e["origem"]))
    t = inv.le("terminal").get("T1")
    if t:
        print("  terminal T1: KSN %s, IPEK KCV %s" % (t["ksn"], t["kcv"]))


def le_componentes(args):
    """--componentes CHAVE A B: valida e devolve {CHAVE: [A, B]}.

    Confere tudo antes de usar a placa: um erro de digitação aqui não pode
    custar um aperto de botão."""
    por_nome = {c["nome"]: c for c in inv.CHAVES}
    r = {}
    for nome, *hexes in args.componentes:
        c = por_nome.get(nome)
        if c is None or c["origem"] != "componentes":
            raise SystemExit("--componentes: %s não é chave por componentes "
                             "(são: %s)" % (nome, ", ".join(
                                 x["nome"] for x in inv.CHAVES
                                 if x["origem"] == "componentes")))
        if args.so and nome not in args.so:
            raise SystemExit("--componentes: %s não está no --so" % nome)
        comps = []
        for i, x in enumerate(hexes):
            try:
                b = bytes.fromhex(x)
            except ValueError:
                raise SystemExit("--componentes: %s, componente %s não é hex"
                                 % (nome, "AB"[i]))
            if len(b) != 16:
                raise SystemExit("--componentes: %s, componente %s tem %d "
                                 "bytes; 3DES duplo pede 16"
                                 % (nome, "AB"[i], len(b)))
            if not des.paridade_ok(b):
                raise SystemExit("--componentes: %s, componente %s sem "
                                 "paridade ímpar (com paridade: %s)"
                                 % (nome, "AB"[i],
                                    des.paridade_impar(b).hex().upper()))
            comps.append(b)
        if comps[0] == comps[1]:
            raise SystemExit("--componentes: %s com os dois componentes "
                             "iguais: a chave montada seria zero" % nome)
        r[nome] = comps
    return r


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--laboratorio", action="store_true",
                    help="sem botões: embrulha as chaves de componentes "
                         "com a LMK informada")
    ap.add_argument("--lmk", help="LMK em hex (só no laboratório)")
    ap.add_argument("--refaz", action="store_true",
                    help="refaz as chaves que já existem")
    ap.add_argument("--so", nargs="+", metavar="CHAVE",
                    help="só estas chaves (por exemplo TMK_CX1 TPK_CX1)")
    ap.add_argument("--componentes", nargs=3, action="append", default=[],
                    metavar=("CHAVE", "A", "B"),
                    help="forma CHAVE com dois componentes de fora (outra "
                         "instituição, gerador próprio): 16 bytes em hex, "
                         "paridade ímpar. Refaz a chave, se ela já existir. "
                         "Pode repetir")
    ap.add_argument("--confere", action="store_true",
                    help="só confere o inventário guardado")
    ap.add_argument("--tcp", default="10.10.10.10:1500")
    ap.add_argument("--porta", default=None, help="porta serial do console")
    args = ap.parse_args(argv)

    args.componentes = le_componentes(args)

    h = hsm.host(args.tcp)
    d = h.diag()
    print("HSM: estado %d, LMK KCV %s, firmware %s"
          % (d["estado"], d["kcv_lmk"], d["versao"]))
    if d["estado"] != 2:
        raise SystemExit("o HSM precisa estar em OPERATIONAL")

    if args.laboratorio:
        if not args.lmk:
            raise SystemExit("--laboratorio exige --lmk")
        args.lmk = bytes.fromhex(args.lmk)
        if hsmtool._kcv_local(args.lmk).hex().upper() != d["kcv_lmk"]:
            raise SystemExit("a LMK informada não é a do HSM")

    # As chaves guardadas só valem sob esta LMK.
    for i in inv.INSTITUICOES:
        x = inv.le(i)
        if x.get("lmk_kcv") not in (None, d["kcv_lmk"]):
            raise SystemExit("app/dados/%s.json é de outra LMK (%s); apague "
                             "app/dados/ e refaça" % (i, x["lmk_kcv"]))
        x["lmk_kcv"] = d["kcv_lmk"]
        inv.grava(i, x)

    if not args.confere:
        ato1(h, args)
        if not args.so:
            ato3(h, args)
    mostra(h)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except hsmhost.HostErro as e:
        print("HSM recusou: %s" % e, file=sys.stderr)
        sys.exit(1)
    except hsmtool.HsmError as e:
        print("console recusou: %s" % e, file=sys.stderr)
        sys.exit(1)
