#!/usr/bin/env python3
"""Teste da pilha TCP/IP do firmware no PC (fase 9, etapa 9.3).

Compila fw/src/rede.c, fw/src/rede_eco.c e a uIP com os patches de
patches/uip/ (scripts/uip-prep.sh) para o PC, com AddressSanitizer e
UndefinedBehaviorSanitizer, e conduz a pilha quadro a quadro
(host/pilha/pc.c). Os quadros de entrada e as conferencias sao do scapy,
uma implementacao independente de IPv4, ARP, ICMP e TCP.

  python3 host/test_pilha.py             a pilha do firmware: tudo passa
  python3 host/test_pilha.py --sem-patch a uIP 1.0 original: os casos do
                                         AMNESIA:33 e os outros defeitos
                                         corrigidos TEM de falhar

O --sem-patch existe para provar que cada caso de ataque pega o defeito que
o patch corrige. Um caso que passa sem o patch nao testa nada.

Nao substitui o tb_eth_tcp (a pilha no NEORV32, pelo MAC simulado) nem o
teste contra o TCP do Linux (scripts/pilha_tap.py, precisa de sudo).
Precisa de gcc e do scapy.
"""
import argparse
import os
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import time

from scapy.all import ARP, ICMP, IP, TCP, UDP, Ether, Raw, raw  # noqa: E402
from scapy.config import conf

conf.verb = 0

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

MAC_HSM = "02:48:53:4d:00:01"
MAC_PC = "02:00:00:00:00:aa"
IP_HSM = "10.10.10.10"
IP_PC = "10.10.10.1"
PORTA = 1500
MSS = 1460


class Morreu(Exception):
    pass


class Pilha:
    def __init__(self, sem_patch, host=False):
        self.dir = tempfile.TemporaryDirectory()
        d = self.dir.name
        uip = os.path.join(d, "uip")
        if sem_patch:
            os.makedirs(uip)
            for f in ("uip.c", "uip.h", "uipopt.h", "uip_arch.h", "uip_arp.c",
                      "uip_arp.h", "timer.c", "timer.h", "clock.h"):
                shutil.copy(os.path.join(RAIZ, "third_party/uip/uip", f), uip)
        else:
            subprocess.run([os.path.join(RAIZ, "scripts/uip-prep.sh"), uip],
                           check=True)
        exe = os.path.join(d, "pilha")
        fw = os.path.join(RAIZ, "fw")
        extra = []
        if host:
            # a porta host da etapa 9.4, com um despachante de mentira
            extra = ["-DPC_PORTA_HOST", os.path.join(fw, "src/porta_host.c"),
                     os.path.join(fw, "src/wipe.c")]
        subprocess.run(
            ["gcc", "-g", "-O1", "-fsanitize=address,undefined",
             "-fno-sanitize-recover=all", "-DHSM_TESTE_ETH",
             "-I", os.path.join(fw, "include"), "-I", uip,
             os.path.join(RAIZ, "host/pilha/pc.c"),
             os.path.join(fw, "src/rede.c"), os.path.join(fw, "src/rede_eco.c"),
             os.path.join(uip, "uip.c"), os.path.join(uip, "uip_arp.c"),
             os.path.join(uip, "timer.c")] + extra + ["-o", exe],
            check=True, stderr=subprocess.DEVNULL)
        self.exe = exe
        self.host = host
        self.sem_log = False
        self.p = None
        self.ms = 0
        self.reinicia()

    def reinicia(self, arp=True):
        if self.p is not None:
            self.p.kill()
            self.p.wait()
        env = dict(os.environ)
        env.pop("PH_SEM_LOG", None)
        if self.sem_log:
            env["PH_SEM_LOG"] = "1"
        self.p = subprocess.Popen([self.exe], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, env=env)
        self.buf = b""
        self.ms = 0
        self.outros = 0
        self.pedidos = []     # porta host: o que chegou ao despachante
        self.log = []         # porta host: ("A"|"F", ip, motivo)
        if arp:
            # como o Linux faz antes do primeiro pacote: pergunta o MAC do
            # HSM, e o HSM aprende o do PC pela pergunta
            r = self.entra(Ether(src=MAC_PC, dst="ff:ff:ff:ff:ff:ff") /
                           ARP(op=1, hwsrc=MAC_PC, psrc=IP_PC, pdst=IP_HSM))
            if len(r) != 1 or ARP not in r[0]:
                raise Morreu("sem resposta ao ARP inicial")

    def _cmd(self, linha, limite=2.0):
        try:
            self.p.stdin.write(linha + "\n")
            self.p.stdin.flush()
        except BrokenPipeError:
            raise Morreu(self._erro())
        saida = []
        fim = time.time() + limite
        while True:
            resta = fim - time.time()
            if resta <= 0:
                raise Morreu("sem resposta em %.1f s (laco infinito?)" % limite)
            if b"\n" not in self.buf:
                r, _, _ = select.select([self.p.stdout], [], [], resta)
                if not r:
                    continue
                pedaco = os.read(self.p.stdout.fileno(), 65536)
                if not pedaco:
                    raise Morreu(self._erro())
                self.buf += pedaco
                continue
            ln, self.buf = self.buf.split(b"\n", 1)
            ln = ln.decode().strip()
            if ln == ".":
                return saida
            if ln.startswith("S "):
                saida.append(Ether(bytes.fromhex(ln[2:])))
            elif ln.startswith("O "):
                self.outros += 1
            elif ln.startswith("D "):
                self.pedidos.append(bytes.fromhex(ln[2:]))
            elif ln.startswith("L "):
                _, ev, ipx, mot = ln.split()
                self.log.append((ev, ipx, int(mot)))
            else:
                raise Morreu("linha inesperada: " + ln)

    def _erro(self):
        self.p.wait(timeout=5)
        err = self.p.stderr.read()
        linhas = [x for x in err.splitlines() if "ERROR" in x or "runtime error" in x]
        return "processo morreu (%d): %s" % (self.p.returncode,
                                           linhas[0] if linhas else err[-300:])

    def entra(self, quadro):
        return self._cmd("E " + raw(quadro).hex())

    def entra_bytes(self, b):
        return self._cmd("E " + b.hex())

    def avanca(self, ms):
        self.ms += ms
        self._cmd("T %d" % self.ms)
        return self._cmd("P")

    def fecha(self):
        if self.p is not None:
            self.p.kill()
            self.p.wait()
        self.dir.cleanup()


def eth():
    return Ether(src=MAC_PC, dst=MAC_HSM)


def ip(**k):
    return IP(src=IP_PC, dst=IP_HSM, **k)


def soma_ok(pkt):
    """As somas de IP, ICMP e TCP de um quadro que a pilha enviou conferem:
    o scapy recalcula cada uma e compara com a recebida."""
    for cam in (IP, ICMP, TCP):
        e = Ether(raw(pkt))
        if cam not in e:
            continue
        orig = e[cam].chksum
        e[cam].chksum = None
        if Ether(raw(e))[cam].chksum != orig:
            return False
    return True


class Conexao:
    """Um cliente TCP minimo, para conduzir a pilha passo a passo."""

    def __init__(self, pl, sport=40000, opcoes=None, ack_vazio=True):
        self.pl = pl
        self.sport = sport
        self.seq = 1000
        self.ack = 0
        syn = eth() / ip() / TCP(sport=sport, dport=PORTA, flags="S",
                                 seq=self.seq, window=8192,
                                 options=opcoes if opcoes is not None
                                 else [("MSS", 1460)])
        r = pl.entra(syn)
        self.synack = r
        if len(r) != 1 or TCP not in r[0] or r[0][TCP].flags != "SA":
            raise AssertionError("sem SYN-ACK: %r" % r)
        self.seq += 1
        self.ack = r[0][TCP].seq + 1
        r = pl.entra(self.seg("A"))
        self.pos_ack = r
        if r and ack_vazio:
            raise AssertionError("resposta inesperada ao ACK do handshake")

    def seg(self, flags, dados=b"", **k):
        t = TCP(sport=self.sport, dport=PORTA, flags=flags, seq=self.seq,
                ack=self.ack, window=8192, **k)
        return eth() / ip() / t / Raw(dados) if dados else eth() / ip() / t

    def envia(self, dados, flags="PA", **k):
        r = self.pl.entra(self.seg(flags, dados, **k))
        self.seq += len(dados)
        return r

    def confirma(self, quadros):
        """Confirma os dados recebidos; devolve o que a pilha mandou."""
        dados = b""
        for q in quadros:
            if TCP in q and q[TCP].seq == self.ack:
                d = bytes(q[TCP].payload)
                dados += d
                self.ack += len(d)
        return dados


# ---------------------------------------------------------------------------
# Casos. Cada um devolve None (passou) ou o texto da falha.


def t_arp(pl):
    r = pl.entra(Ether(src=MAC_PC, dst="ff:ff:ff:ff:ff:ff") /
                 ARP(op=1, hwsrc=MAC_PC, psrc=IP_PC, pdst=IP_HSM))
    if len(r) != 1 or ARP not in r[0]:
        return "sem resposta ARP"
    a = r[0][ARP]
    if a.op != 2 or a.hwsrc != MAC_HSM or a.psrc != IP_HSM or a.pdst != IP_PC \
            or a.hwdst != MAC_PC or r[0].dst != MAC_PC:
        return "resposta ARP errada: " + a.summary()
    r = pl.entra(Ether(src=MAC_PC, dst="ff:ff:ff:ff:ff:ff") /
                 ARP(op=1, hwsrc=MAC_PC, psrc=IP_PC, pdst="10.10.10.2"))
    if r:
        return "respondeu ARP de outro IP"


def t_arp_aprende(pl):
    """Sem o MAC do PC na tabela, a resposta vira uma pergunta ARP; depois
    da resposta ARP, o TCP retransmite e a conexao abre."""
    syn = eth() / ip() / TCP(sport=40030, dport=PORTA, flags="S", seq=50)
    r = pl.entra(syn)
    if len(r) != 1 or ARP not in r[0] or r[0][ARP].op != 1 \
            or r[0][ARP].pdst != IP_PC or r[0].dst != "ff:ff:ff:ff:ff:ff":
        return "sem pergunta ARP: %r" % r
    if pl.entra(Ether(src=MAC_PC, dst=MAC_HSM) /
                ARP(op=2, hwsrc=MAC_PC, psrc=IP_PC, hwdst=MAC_HSM, pdst=IP_HSM)):
        return "respondeu a resposta ARP"
    for _ in range(20):
        r = pl.avanca(500)
        if r:
            break
    if len(r) != 1 or TCP not in r[0] or r[0][TCP].flags != "SA" \
            or r[0].dst != MAC_PC:
        return "SYN-ACK nao foi retransmitido: %r" % r


def t_ping(pl):
    carga = bytes(range(56))
    r = pl.entra(eth() / ip() / ICMP(type=8, id=0x1234, seq=7) / Raw(carga))
    if len(r) != 1 or ICMP not in r[0]:
        return "sem eco ICMP"
    q = r[0]
    if q[ICMP].type != 0 or q[ICMP].id != 0x1234 or q[ICMP].seq != 7 \
            or bytes(q[ICMP].payload) != carga or q[IP].dst != IP_PC \
            or q[IP].src != IP_HSM or not soma_ok(q):
        return "eco ICMP errado: " + q.summary()


def t_ping_soma_errada(pl):
    r = pl.entra(eth() / ip() / ICMP(type=8, id=1, seq=1, chksum=0x1234) /
                 Raw(b"x" * 20))
    if r:
        return "respondeu ICMP com soma errada"


def t_descartes(pl):
    casos = [
        ("UDP", eth() / ip() / UDP(sport=1, dport=1500) / Raw(b"oi")),
        ("fragmento", eth() / ip(flags="MF", id=9) / ICMP(type=8) / Raw(b"x" * 16)),
        ("opcoes IP", eth() / IP(src=IP_PC, dst=IP_HSM, options=b"\x01\x01\x01\x00") /
         ICMP(type=8) / Raw(b"x" * 16)),
        ("outro IP", eth() / IP(src=IP_PC, dst="10.10.10.11") / ICMP(type=8)),
        ("ICMP nao eco", eth() / ip() / ICMP(type=13)),
        ("soma IP errada", eth() / IP(src=IP_PC, dst=IP_HSM, chksum=0x4321) / ICMP(type=8)),
    ]
    for nome, q in casos:
        if pl.entra(q):
            return "respondeu: " + nome
    pl.entra(Ether(src=MAC_PC, dst=MAC_HSM, type=0x88B5) / Raw(b"z" * 46))
    if pl.outros != 1:
        return "quadro 0x88B5 nao chegou ao servico"


def t_tcp_outra_porta(pl):
    r = pl.entra(eth() / ip() / TCP(sport=40001, dport=23, flags="S", seq=77))
    if len(r) != 1 or TCP not in r[0] or r[0][TCP].flags != "RA" \
            or r[0][TCP].ack != 78:
        return "sem RST para a porta 23"


def t_tcp_eco(pl):
    c = Conexao(pl)
    sa = c.synack[0][TCP]
    if dict((o[0], o[1]) for o in sa.options).get("MSS") != MSS:
        return "SYN-ACK sem MSS %d: %r" % (MSS, sa.options)
    if not soma_ok(c.synack[0]):
        return "soma errada no SYN-ACK"
    r = c.envia(b"abc")
    if c.confirma(r) != b"abc":
        return "eco de 3 bytes: %r" % r
    pl.entra(c.seg("A"))
    # um segmento cheio
    d = bytes((i * 7) & 0xff for i in range(MSS))
    r = c.envia(d)
    if c.confirma(r) != d:
        return "eco de %d bytes" % MSS
    pl.entra(c.seg("A"))
    # dois segmentos seguidos: o segundo chega com o primeiro eco pendente
    d1 = b"1" * 1000
    d2 = b"2" * 1200
    r1 = c.envia(d1)
    r2 = c.envia(d2)
    eco = c.confirma(r1 + r2)
    for _ in range(4):
        if eco == d1 + d2:
            break
        eco += c.confirma(pl.entra(c.seg("A")))
    if eco != d1 + d2:
        return "eco de dois segmentos: %d de %d bytes" % (len(eco), len(d1 + d2))
    # fechamento
    r = pl.entra(c.seg("FA"))
    c.seq += 1
    if not r or not (r[-1][TCP].flags & 0x01):
        return "sem FIN depois do FIN do cliente"
    c.ack += 1
    if pl.entra(c.seg("A")):
        return "resposta ao ultimo ACK"
    # porta livre de novo
    Conexao(pl, sport=40002)


def t_tcp_retransmissao(pl):
    c = Conexao(pl)
    r = c.envia(b"perdido")
    if len(r) != 1 or bytes(r[0][TCP].payload) != b"perdido":
        return "sem eco"
    seq = r[0][TCP].seq
    for _ in range(20):
        r = pl.avanca(500)
        if r:
            break
    if len(r) != 1 or r[0][TCP].seq != seq or bytes(r[0][TCP].payload) != b"perdido":
        return "retransmissao errada: %r" % r


def t_tcp_mss_do_cliente(pl):
    c = Conexao(pl, opcoes=[("MSS", 536)])
    r = c.envia(b"m" * 1400)
    eco = c.confirma(r)
    tams = [len(bytes(q[TCP].payload)) for q in r]
    for _ in range(4):
        if len(eco) == 1400:
            break
        r = pl.entra(c.seg("A"))
        tams += [len(bytes(q[TCP].payload)) for q in r]
        eco += c.confirma(r)
    if eco != b"m" * 1400 or max(tams) > 536:
        return "segmentos %r com MSS 536" % tams


def a_tcp_sem_mss(pl):
    """SYN sem opcao MSS: vale 536 (RFC 9293). O original deixava o MSS da
    conexao sem valor, e com 0 nada saia (patch 0003)."""
    c = Conexao(pl, opcoes=[])
    r = c.envia(b"n" * 1000)
    eco = c.confirma(r)
    tams = [len(bytes(q[TCP].payload)) for q in r]
    for _ in range(4):
        if len(eco) == 1000:
            break
        r = pl.entra(c.seg("A"))
        tams += [len(bytes(q[TCP].payload)) for q in r]
        eco += c.confirma(r)
    if eco != b"n" * 1000 or not tams or max(tams) > 536:
        return "segmentos %r sem MSS no SYN" % tams


def t_segunda_conexao(pl):
    Conexao(pl)
    r = pl.entra(eth() / ip() / TCP(sport=40009, dport=PORTA, flags="S", seq=5))
    if r:
        return "segunda conexao recebeu resposta: %r" % r


# --- casos de ataque: cada um pega um defeito que um patch corrige ---------


def a_ip_comprimento_menor(pl):
    """IP com comprimento total 10 (menor que o cabecalho): a soma TCP lia
    64 KB (CVE-2020-13987; patch 0001)."""
    q = eth() / ip() / TCP(sport=4, dport=PORTA, flags="S")
    b = bytearray(raw(q))
    b[16:18] = (10).to_bytes(2, "big")
    b[24:26] = b"\x00\x00"
    s = 0
    for i in range(14, 34, 2):
        s += (b[i] << 8) | b[i + 1]
    while s >> 16:
        s = (s & 0xffff) + (s >> 16)
    b[24:26] = ((~s) & 0xffff).to_bytes(2, "big")
    if pl.entra_bytes(bytes(b)):
        return "respondeu"


def a_ip_comprimento_maior(pl):
    """IP declarando 14 bytes a mais que o quadro: a pilha usava restos de
    um quadro anterior, e o eco ICMP os devolvia (patch 0001)."""
    c = Conexao(pl)
    c.envia(b"S" * 400)                # deixa bytes conhecidos em uip_buf
    q = eth() / ip() / ICMP(type=8, id=3, seq=3) / Raw(b"p" * 32)
    b = bytearray(raw(q))
    n = int.from_bytes(b[16:18], "big") + 14
    q2 = eth() / IP(raw(q[IP]))
    q2[IP].len = n
    q2[IP].chksum = None
    b2 = raw(q2)[:len(b)]
    r = pl.entra_bytes(b2)
    if r:
        return "respondeu ao ping com %d bytes a mais: %r" % (
            14, bytes(r[0][ICMP].payload)[-14:])


def a_tcp_deslocamento(pl):
    """Deslocamento de dados TCP maior que o pacote, e menor que 5: o
    tamanho dos dados dava a volta (patch 0002)."""
    c = Conexao(pl)
    for dofs in (15, 2):
        q = c.seg("PA", b"zz")
        q[TCP].dataofs = dofs
        q[TCP].chksum = None
        if pl.entra(q):
            return "respondeu com dataofs=%d" % dofs
    r = c.envia(b"ok")
    if c.confirma(r) != b"ok":
        return "conexao nao sobreviveu"


def a_tcp_dados_com_opcoes(pl):
    """Segmento de dados com opcoes TCP: os dados comecam depois delas
    (patch 0002)."""
    c = Conexao(pl)
    r = c.envia(b"dados", options=[("NOP", None), ("NOP", None),
                                   ("Timestamp", (1, 2))])
    eco = c.confirma(r)
    if eco != b"dados":
        return "eco %r" % eco


def a_tcp_opcao_laco(pl):
    """Opcao TCP de comprimento 255 depois de um NOP: o contador de 8 bits
    dava a volta e o laco nao terminava (CVE-2020-13988; patch 0003)."""
    q = eth() / ip() / TCP(sport=40020, dport=PORTA, flags="S", seq=9,
                           dataofs=6) / Raw(b"\x01\x03\xff\x00")
    r = pl.entra(q)
    if len(r) != 1 or r[0][TCP].flags != "SA":
        return "sem SYN-ACK: %r" % r


def a_tcp_mss_zero(pl):
    """MSS 0 no SYN: a conexao abria e nunca enviava dados (patch 0003)."""
    c = Conexao(pl, opcoes=[("MSS", 0)])
    r = c.envia(b"mss")
    if c.confirma(r) != b"mss":
        return "sem eco com MSS 0"


def a_tcp_urgente(pl):
    """Ponteiro urgente 0xFFFF com 1 byte de dados: uip_appdata saia do
    buffer (CVE-2020-17437; patch 0004)."""
    c = Conexao(pl)
    r = c.envia(b"U", flags="PAU", urgptr=0xFFFF)
    if c.confirma(r) != b"U":
        return "eco %r" % r


def a_icmp_curto(pl):
    """ICMP de 4 bytes (menor que o cabecalho de 8) com soma valida: o
    original respondia (patch 0005)."""
    if pl.entra(eth() / IP(src=IP_PC, dst=IP_HSM, proto=1) /
                Raw(b"\x08\x00\xf7\xff")):
        return "respondeu"


def a_tcp_isn(pl):
    """Numero de sequencia inicial: 20 conexoes seguidas, sem o relogio
    andar. O original repetia o mesmo numero (patch 0006)."""
    isns = []
    for k in range(20):
        c = Conexao(pl, sport=41000 + k)
        isns.append(c.ack - 1)
        if pl.entra(c.seg("R")):        # RST exato: libera a conexao
            return "resposta ao RST do cliente"
    perto = [(a, b) for a, b in zip(isns, isns[1:])
             if min((a - b) % 2**32, (b - a) % 2**32) < 1000]
    if len(set(isns)) != 20 or perto:
        return "numeros previsiveis: %s" % ", ".join("%08x" % x for x in isns[:6])


def a_tcp_rst_cego(pl):
    """RST com numero de sequencia errado: na janela recebe ACK de desafio,
    fora dela e ignorado, e a conexao continua; so o exato derruba
    (RFC 5961; patch 0007)."""
    c = Conexao(pl)
    q = c.seg("R")
    q[TCP].seq = c.seq + 100
    r = pl.entra(q)
    if len(r) != 1 or r[0][TCP].flags != "A" or r[0][TCP].ack != c.seq:
        return "RST na janela: sem ACK de desafio (%r)" % r
    q = c.seg("R")
    q[TCP].seq = c.seq + 100000
    if pl.entra(q):
        return "respondeu RST fora da janela"
    if c.confirma(c.envia(b"vivo")) != b"vivo":
        return "a conexao caiu com RST de numero errado"
    pl.entra(c.seg("A"))
    pl.entra(c.seg("R"))
    r = pl.entra(c.seg("PA", b"morto"))
    if len(r) != 1 or not (r[0][TCP].flags & 0x04):
        return "RST exato nao derrubou a conexao: %r" % r


def a_tcp_ack_invalido(pl):
    """Dados com numero de confirmacao que confirma o que nunca foi enviado:
    descartados, com um ACK de volta (RFC 5961; patch 0008)."""
    c = Conexao(pl)
    q = c.seg("PA", b"injetado")
    q[TCP].ack = c.ack + 5000
    r = pl.entra(q)
    if len(r) != 1 or bytes(r[0][TCP].payload) or r[0][TCP].ack != c.seq:
        return "aceitou dados com ACK invalido: %r" % [bytes(x[TCP].payload) for x in r]
    if c.confirma(c.envia(b"certo")) != b"certo":
        return "a conexao nao seguiu depois do ACK invalido"


def arp_cru(hwtype=1, ptype=0x0800, hwlen=6, plen=4, op=1, sha=MAC_PC,
            spa=IP_PC, tha="00:00:00:00:00:00", tpa=IP_HSM):
    """ARP montado byte a byte. O scapy codifica os enderecos conforme o
    ptype, e com um ptype desconhecido o IP de destino sairia trocado."""
    import socket
    import struct
    mac = lambda m: bytes.fromhex(m.replace(":", ""))     # noqa: E731
    return (struct.pack(">HHBBH", hwtype, ptype, hwlen, plen, op) +
            mac(sha) + socket.inet_aton(spa) + mac(tha) + socket.inet_aton(tpa))


def a_arp_formato(pl):
    """ARP fora do formato Ethernet/IPv4, ou com origem de grupo: nada de
    resposta, e o MAC de grupo nao entra na tabela (patch 0009; achado pelo
    fuzzing)."""
    casos = [("protocolo 0x0803", dict(ptype=0x0803)),
             ("hwtype 6", dict(hwtype=6)),
             ("hwlen 8", dict(hwlen=8)),
             ("plen 16", dict(plen=16)),
             ("origem broadcast", dict(sha="ff:ff:ff:ff:ff:ff")),
             ("origem multicast", dict(sha="01:00:5e:00:00:01"))]
    for nome, k in casos:
        q = Ether(src=MAC_PC, dst="ff:ff:ff:ff:ff:ff", type=0x0806) / Raw(arp_cru(**k))
        if pl.entra(q):
            return "respondeu ARP com " + nome
    # a resposta ARP com origem broadcast nao pode ensinar a tabela
    pl.entra(Ether(src=MAC_PC, dst=MAC_HSM, type=0x0806) /
             Raw(arp_cru(op=2, sha="ff:ff:ff:ff:ff:ff", tha=MAC_HSM)))
    r = pl.entra(eth() / ip() / ICMP(type=8, id=9, seq=9))
    if not r or (ICMP in r[0] and r[0].dst != MAC_PC):
        return "a tabela ARP aprendeu um MAC de grupo: %r" % r


CASOS = [t_arp, t_arp_aprende, t_ping, t_ping_soma_errada, t_descartes, t_tcp_outra_porta,
         t_tcp_eco, t_tcp_retransmissao, t_tcp_mss_do_cliente,
         t_segunda_conexao]
ATAQUES = [a_ip_comprimento_menor, a_ip_comprimento_maior, a_tcp_deslocamento,
           a_tcp_dados_com_opcoes, a_tcp_opcao_laco, a_tcp_mss_zero, a_tcp_sem_mss,
           a_tcp_urgente, a_icmp_curto, a_tcp_isn, a_tcp_rst_cego,
           a_tcp_ack_invalido, a_arp_formato]


# --- porta host (etapa 9.4): fw/src/porta_host.c, despachante de mentira ---

CMD_MAX_PAYLOAD = 3072
CMD_MAX_LEN = CMD_MAX_PAYLOAD + 1


def h_completa(d):
    return len(d) >= 2 and len(d) >= 2 + struct.unpack(">H", d[:2])[0]


def h_junta(pl, c, r, voltas=12):
    """Junta o que a porta host devolve ate uma resposta inteira,
    confirmando cada segmento."""
    dados = c.confirma(r)
    for _ in range(voltas):
        if h_completa(dados):
            break
        dados += c.confirma(pl.entra(c.seg("A")))
    return dados


def h_pede(pl, c, msg, partes=None):
    quadro = struct.pack(">H", len(msg)) + msg
    r = []
    for p in (partes or [quadro]):
        r += c.envia(p)
    return h_junta(pl, c, r)


def h_resp(msg):
    """A resposta do despachante de mentira (host/pilha/pc.c)."""
    m = bytearray(msg[:CMD_MAX_PAYLOAD])
    if len(m) >= 2:
        m[1] += 1
    return struct.pack(">H", len(m)) + bytes(m)


def h_fechou(pl, c, r, voltas=6):
    """1 se a pilha fechou esta conexao (FIN ou RST). Com FIN, o cliente
    fecha tambem, como o Linux faria, e a pilha chega ao fim da conexao."""
    for _ in range(voltas):
        for q in r:
            if TCP in q and q[TCP].dport == c.sport:
                if q[TCP].flags & 0x04:
                    return True
                if q[TCP].flags & 0x01:
                    c.ack = q[TCP].seq + len(bytes(q[TCP].payload)) + 1
                    pl.entra(c.seg("FA"))
                    c.seq += 1
                    return True
        r = pl.entra(c.seg("A"))
    return False


def h_eco(pl):
    c = Conexao(pl)
    if pl.log != [("A", IP_PC, 0)]:
        return "abertura fora do log: %r" % pl.log
    d = h_pede(pl, c, b"D0abc")
    if d != h_resp(b"D0abc"):
        return "resposta %r" % d
    if pl.pedidos != [b"D0abc"]:
        return "pedidos %r" % pl.pedidos
    # outro pedido na mesma conexao
    d = h_pede(pl, c, b"K2" + b"x" * 200)
    if d != h_resp(b"K2" + b"x" * 200):
        return "segundo pedido"


def h_cortes(pl):
    """O pedido chega em pedacos: o LEN partido, a mensagem em tres."""
    c = Conexao(pl)
    msg = b"C0" + bytes(range(0x30, 0x7e))
    q = struct.pack(">H", len(msg)) + msg
    d = h_pede(pl, c, msg, [q[:1], q[1:3], q[3:40], q[40:]])
    if d != h_resp(msg):
        return "resposta %r" % d[:20]


def h_maiores(pl):
    """O maior pedido (CMD_MAX_LEN, tres segmentos) e a maior resposta
    (CMD_MAX_PAYLOAD + 2 bytes, tres segmentos) passam inteiros."""
    c = Conexao(pl)
    msg = b"K6" + bytes(0x30 + (i % 70) for i in range(CMD_MAX_LEN - 2))
    q = struct.pack(">H", len(msg)) + msg
    d = h_pede(pl, c, msg, [q[i:i + MSS] for i in range(0, len(q), MSS)])
    if pl.pedidos != [msg]:
        return "o pedido maximo nao chegou inteiro"
    if d != h_resp(msg):
        return "resposta ao pedido maximo: %d bytes" % len(d)
    d = h_pede(pl, c, b"ZZ")
    esperado = bytes(ord("A") + (i % 26) for i in range(CMD_MAX_PAYLOAD))
    if d != struct.pack(">H", CMD_MAX_PAYLOAD) + esperado:
        return "resposta maxima: %d bytes" % len(d)


def h_seguidos(pl):
    """Dois pedidos no mesmo segmento, sem esperar a resposta: os dois
    sao atendidos, em ordem."""
    c = Conexao(pl)
    a, b = b"M0um", b"M2dois"
    q = struct.pack(">H", len(a)) + a + struct.pack(">H", len(b)) + b
    d = h_junta(pl, c, c.envia(q))
    if not d.startswith(h_resp(a)):
        return "primeira resposta %r" % d
    d = d[len(h_resp(a)):]
    for _ in range(12):
        if h_completa(d):
            break
        d += c.confirma(pl.entra(c.seg("A")))
    if d != h_resp(b):
        return "segunda resposta %r" % d
    if pl.pedidos != [a, b]:
        return "pedidos %r" % pl.pedidos


def h_recusa(pl, quadro, motivo=1):
    c = Conexao(pl)
    r = c.envia(quadro)
    if not h_fechou(pl, c, r):
        return "a conexao nao fechou"
    if pl.pedidos:
        return "chegou ao despachante: %r" % pl.pedidos
    if ("F", IP_PC, motivo) not in pl.log:
        return "fechamento fora do log: %r" % pl.log


def h_binario(pl):
    """Um opcode binario de console (0x01, PING; 0x81, NET_SET) nao passa
    pela rede."""
    for op in (0x01, 0x20, 0x81):
        f = h_recusa(pl, struct.pack(">HB", 5, op) + b"\0" * 4)
        if f:
            return "opcode 0x%02x: %s" % (op, f)
        pl.reinicia()


def h_len(pl):
    for n in (0, CMD_MAX_LEN + 1, 0xFFFF):
        f = h_recusa(pl, struct.pack(">H", n) + b"D0")
        if f:
            return "LEN %d: %s" % (n, f)
        pl.reinicia()


def h_excesso(pl):
    """Mais que um pedido maximo esperando: fecha."""
    c = Conexao(pl)
    msg = b"D0" + b"y" * (CMD_MAX_LEN - 2)
    q = struct.pack(">H", len(msg)) + msg + struct.pack(">H", 4) + b"D0zz"
    r = []
    for i in range(0, len(q), MSS):
        r += c.envia(q[i:i + MSS])
    # o terceiro segmento termina o primeiro pedido e traz o comeco do
    # segundo: nao cabe no buffer, e a conexao fecha sem atender nenhum
    if not h_fechou(pl, c, r):
        return "a conexao nao fechou"
    if pl.pedidos or ("F", IP_PC, 1) not in pl.log:
        return "pedidos %d, log %r" % (len(pl.pedidos), pl.log)


def h_prazo(pl):
    """Pedido comecado que nao termina: fecha depois do prazo."""
    c = Conexao(pl)
    r = c.envia(struct.pack(">H", 10) + b"D0a")
    if h_fechou(pl, c, r, voltas=1):
        return "fechou antes do prazo"
    r = pl.avanca(4000)
    if h_fechou(pl, c, r, voltas=1):
        return "fechou antes do prazo (4 s)"
    r = pl.avanca(1500)
    if not h_fechou(pl, c, r):
        return "nao fechou depois de 5,5 s"
    if ("F", IP_PC, 2) not in pl.log or pl.pedidos:
        return "log %r, pedidos %r" % (pl.log, pl.pedidos)


def h_fim(pl):
    """O cliente fecha: o fechamento entra no log, e outra conexao abre."""
    c = Conexao(pl)
    h_pede(pl, c, b"D0")
    r = pl.entra(c.seg("FA"))
    c.seq += 1
    c.ack += 1
    pl.entra(c.seg("A"))
    if pl.log != [("A", IP_PC, 0), ("F", IP_PC, 0)]:
        return "log %r" % pl.log
    c2 = Conexao(pl, sport=40003)
    if h_pede(pl, c2, b"D0") != h_resp(b"D0"):
        return "segunda conexao"
    if len(pl.log) != 3:
        return "segunda abertura fora do log"


def h_sem_log(pl):
    """Sem o registro de abertura, a conexao fecha sem atender nada."""
    pl.sem_log = True
    try:
        pl.reinicia()
        c = Conexao(pl, ack_vazio=False)
        r = c.pos_ack + c.envia(struct.pack(">H", 2) + b"D0")
        if not h_fechou(pl, c, r):
            return "a conexao nao fechou"
        if pl.pedidos:
            return "atendeu sem log: %r" % pl.pedidos
    finally:
        pl.sem_log = False


HOST = [h_eco, h_cortes, h_maiores, h_seguidos, h_binario, h_len, h_excesso,
        h_prazo, h_fim, h_sem_log]


# --- robustez (etapa 9.5): a porta host sob trafego ruim -------------------


def r_arp_responde(pl, r):
    """Responde as perguntas ARP da pilha pelo IP do PC (a tabela pode ter
    perdido a entrada); devolve os outros quadros."""
    resto = []
    for q in r:
        if ARP in q and q[ARP].op == 1 and q[ARP].pdst == IP_PC:
            pl.entra(Ether(src=MAC_PC, dst=MAC_HSM) /
                     ARP(op=2, hwsrc=MAC_PC, psrc=IP_PC, hwdst=MAC_HSM, pdst=IP_HSM))
        else:
            resto.append(q)
    return resto


def r_pede_paciente(pl, c, msg, ms=500, voltas=40):
    """Pede e junta a resposta, com o relogio andando: a pilha pode
    precisar de ARP e de retransmissao antes de responder."""
    q = struct.pack(">H", len(msg)) + msg
    d = c.confirma(r_arp_responde(pl, c.envia(q)))
    for _ in range(voltas):
        if h_completa(d):
            break
        r = r_arp_responde(pl, pl.entra(c.seg("A")))
        if not r:
            r = r_arp_responde(pl, pl.avanca(ms))
        d += c.confirma(r)
    return d


def r_segunda(pl):
    """Com uma conexao aberta, o SYN de outra recebe silencio. Depois que a
    primeira fecha, a segunda abre e e atendida."""
    c = Conexao(pl)
    syn = eth() / ip() / TCP(sport=40100, dport=PORTA, flags="S", seq=9)
    if pl.entra(syn):
        return "a segunda conexao recebeu resposta"
    if h_pede(pl, c, b"D0um") != h_resp(b"D0um"):
        return "a primeira nao foi atendida com a segunda esperando"
    pl.entra(c.seg("FA"))
    c.seq += 1
    c.ack += 1
    pl.entra(c.seg("A"))
    c2 = Conexao(pl, sport=40100)
    if h_pede(pl, c2, b"D0dois") != h_resp(b"D0dois"):
        return "a segunda nao foi atendida depois"
    if pl.pedidos != [b"D0um", b"D0dois"]:
        return "pedidos %r" % pl.pedidos


def r_rst_no_pedido(pl):
    """O cliente cai no meio do pedido (RST). Nada chega ao despachante, o
    fechamento entra no log, e o pedaco nao se junta ao pedido da conexao
    seguinte."""
    c = Conexao(pl)
    c.envia(struct.pack(">H", 40) + b"K2" + b"v" * 10)
    pl.entra(c.seg("R"))
    if pl.pedidos:
        return "chegou ao despachante: %r" % pl.pedidos
    if ("F", IP_PC, 0) not in pl.log:
        return "fechamento fora do log: %r" % pl.log
    c2 = Conexao(pl, sport=40101)
    if h_pede(pl, c2, b"D0novo") != h_resp(b"D0novo"):
        return "a conexao seguinte nao foi atendida"
    if pl.pedidos != [b"D0novo"]:
        return "pedidos %r: sobra da conexao anterior" % pl.pedidos


def r_rst_na_resposta(pl):
    """O cliente cai com a resposta pela metade (RST depois do primeiro
    segmento). A fila e descartada, e a conexao seguinte recebe a resposta
    dela, inteira, sem sobra da anterior."""
    c = Conexao(pl)
    r = c.envia(struct.pack(">H", 2) + b"ZZ")
    d = c.confirma(r)
    for _ in range(4):
        if d:
            break
        d = c.confirma(pl.entra(c.seg("A")))
    if not d or h_completa(d):
        return "a resposta longa nao ficou pela metade (%d bytes)" % len(d)
    pl.entra(c.seg("R"))
    c2 = Conexao(pl, sport=40102)
    if h_pede(pl, c2, b"D0x") != h_resp(b"D0x"):
        return "a conexao seguinte recebeu outra coisa"


def r_some_na_resposta(pl):
    """O cliente some sem RST, com a resposta sem confirmacao. A pilha
    retransmite, desiste, e a porta fica livre; o fechamento entra no log."""
    c = Conexao(pl)
    r = c.envia(struct.pack(">H", 2) + b"D0")
    if not r:
        return "sem resposta"
    t = 0
    while ("F", IP_PC, 0) not in pl.log and t < 600000:
        pl.avanca(500)
        t += 500
    if ("F", IP_PC, 0) not in pl.log:
        return "a conexao nao fechou em 600 s"
    print("    (desistiu em %.1f s)" % (t / 1000.0), end=" ")
    c2 = Conexao(pl, sport=40103)
    if h_pede(pl, c2, b"D0") != h_resp(b"D0"):
        return "a conexao seguinte nao foi atendida"


def r_ociosa(pl):
    """Uma conexao aberta que nunca manda nada fecha depois do prazo de
    inatividade (60 s), com o motivo 4 no log; uma que pede de tempos em
    tempos, abaixo do prazo, continua aberta. Enquanto isso, a segunda
    conexao recebe silencio (decisao do usuario, 2026-12-03)."""
    c = Conexao(pl)
    for _ in range(3):
        r = pl.avanca(50000)
        if h_fechou(pl, c, r, voltas=1):
            return "fechou com atividade a cada 50 s"
        if h_pede(pl, c, b"D0") != h_resp(b"D0"):
            return "pedido a cada 50 s"
        pl.entra(c.seg("A"))        # confirma a resposta, como o Linux
    r = pl.avanca(59000)
    if h_fechou(pl, c, r, voltas=1):
        return "fechou antes de 60 s sem pedido"
    syn = eth() / ip() / TCP(sport=40104, dport=PORTA, flags="S", seq=9)
    if pl.entra(syn):
        return "a segunda conexao foi atendida com a primeira aberta"
    r = pl.avanca(2000)
    if not h_fechou(pl, c, r):
        return "nao fechou depois de 61 s sem pedido"
    if ("F", IP_PC, 4) not in pl.log:
        return "fechamento fora do log, ou sem o motivo 4: %r" % pl.log
    c2 = Conexao(pl, sport=40105)
    if h_pede(pl, c2, b"D0") != h_resp(b"D0"):
        return "a conexao seguinte nao foi atendida"


def r_lixo_no_meio(pl):
    """Quadros ruins no meio de um pedido: descartados, sem resposta, e o
    pedido termina certo."""
    c = Conexao(pl)
    msg = b"C0" + b"q" * 60
    q = struct.pack(">H", len(msg)) + msg
    c.envia(q[:20])
    ruins = [
        eth() / ip() / UDP(sport=1, dport=PORTA) / Raw(b"oi"),
        eth() / ip(flags="MF", id=3) / TCP(sport=c.sport, dport=PORTA) / Raw(b"f"),
        eth() / IP(src=IP_PC, dst=IP_HSM, chksum=0x4321) /
        TCP(sport=c.sport, dport=PORTA, flags="PA", seq=c.seq, ack=c.ack) / Raw(b"X"),
        eth() / ip() / TCP(sport=c.sport, dport=PORTA, flags="PA", seq=c.seq,
                           ack=c.ack, chksum=0x1111) / Raw(b"Y"),
        eth() / IP(src="10.10.10.66", dst=IP_HSM) /
        TCP(sport=c.sport, dport=PORTA, flags="PA", seq=c.seq, ack=c.ack) / Raw(b"Z"),
        Ether(src=MAC_PC, dst=MAC_HSM, type=0x0800) / Raw(b"\x45" + b"\0" * 5),
        Ether(src=MAC_PC, dst=MAC_HSM, type=0x0800) / Raw(b"\x4f" + b"\xff" * 40),
    ]
    for x in ruins:
        r = pl.entra(x)
        if any(bytes(y[TCP].payload) for y in r if TCP in y):
            return "um quadro ruim fez a pilha mandar dados: " + x.summary()
        if any(TCP in y and y[TCP].flags & 0x05 for y in r):
            return "um quadro ruim derrubou a conexao: " + x.summary()
    if pl.pedidos:
        return "algo chegou ao despachante: %r" % pl.pedidos
    d = h_junta(pl, c, c.envia(q[20:]))
    if d != h_resp(msg) or pl.pedidos != [msg]:
        return "o pedido nao terminou certo: %r" % pl.pedidos


def r_rajada(pl):
    """Rajada de broadcast no meio de uma conexao: ARP de muitas maquinas
    (algumas perguntando pelo HSM, o que gira a tabela ARP), UDP e quadros
    de outro tipo. A pilha so responde o ARP dirigido a ela, e o pedido
    seguinte e atendido."""
    c = Conexao(pl)
    respostas = 0
    for k in range(600):
        mac = "02:00:00:00:%02x:%02x" % (k >> 8, k & 0xff)
        orig = "10.10.10.%d" % (20 + k % 200)
        if k % 3 == 0:
            q = Ether(src=mac, dst="ff:ff:ff:ff:ff:ff") / \
                ARP(op=1, hwsrc=mac, psrc=orig, pdst=IP_HSM)
        elif k % 3 == 1:
            q = Ether(src=mac, dst="ff:ff:ff:ff:ff:ff") / \
                ARP(op=1, hwsrc=mac, psrc=orig, pdst="10.10.10.2")
        else:
            q = Ether(src=mac, dst="ff:ff:ff:ff:ff:ff") / \
                IP(src=orig, dst="10.10.10.255") / UDP(sport=137, dport=137) / Raw(b"n" * 50)
        r = pl.entra(q)
        for y in r:
            if not (ARP in y and y[ARP].op == 2 and y[ARP].pdst == orig and k % 3 == 0):
                return "respondeu a rajada: " + y.summary()
            respostas += 1
    if respostas != 200:
        return "respondeu %d dos 200 ARP dirigidos ao HSM" % respostas
    d = r_pede_paciente(pl, c, b"D0pos")
    if d != h_resp(b"D0pos"):
        return "o pedido depois da rajada: %r" % d


ROBUSTEZ = [r_segunda, r_rst_no_pedido, r_rst_na_resposta, r_some_na_resposta,
            r_ociosa, r_lixo_no_meio, r_rajada]


def roda(pl, caso):
    try:
        pl.reinicia(arp=caso not in (t_arp, t_arp_aprende))
        return caso(pl)
    except Morreu as e:
        return str(e)
    except AssertionError as e:
        return "falhou: %s" % e


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--sem-patch", action="store_true")
    a = ap.parse_args()

    falhas = 0
    if not a.sem_patch:
        # a configuracao de rede (D5), antes da pilha
        with tempfile.TemporaryDirectory() as d:
            exe = os.path.join(d, "t")
            subprocess.run(
                ["gcc", "-Wall", "-Wextra", "-Werror",
                 "-fsanitize=address,undefined",
                 "-I", os.path.join(RAIZ, "fw/include"),
                 os.path.join(RAIZ, "host/pilha/test_redecfg.c"),
                 os.path.join(RAIZ, "fw/src/redecfg.c"), "-o", exe],
                check=True)
            r = subprocess.run([exe], capture_output=True, text=True)
            print("%-26s %s" % ("redecfg", "ok" if r.returncode == 0
                                else "FALHA: " + r.stdout.strip()))
            falhas += r.returncode != 0
    pl = Pilha(a.sem_patch)
    try:
        if not a.sem_patch:
            for caso in CASOS + ATAQUES:
                f = roda(pl, caso)
                print("%-26s %s" % (caso.__name__, "ok" if f is None else "FALHA: " + f))
                falhas += f is not None
            print("%d casos, %d falhas" % (len(CASOS + ATAQUES), falhas))
            # a porta host (etapa 9.4), sobre a mesma pilha
            ph = Pilha(False, host=True)
            try:
                for caso in HOST:
                    f = roda(ph, caso)
                    print("%-26s %s" % (caso.__name__,
                                        "ok" if f is None else "FALHA: " + f))
                    falhas += f is not None
            finally:
                ph.fecha()
            print("%d casos da porta host" % len(HOST))
            # robustez (etapa 9.5)
            ph = Pilha(False, host=True)
            try:
                for caso in ROBUSTEZ:
                    f = roda(ph, caso)
                    print("%-26s %s" % (caso.__name__,
                                        "ok" if f is None else "FALHA: " + f))
                    falhas += f is not None
            finally:
                ph.fecha()
            print("%d casos de robustez" % len(ROBUSTEZ))
        else:
            # sem os patches, os ataques TEM de falhar
            for caso in ATAQUES:
                f = roda(pl, caso)
                print("%-26s %s" % (caso.__name__,
                                    "pegou: " + f if f else "NAO PEGOU"))
                falhas += f is None
            print("%d ataques, %d nao pegaram o defeito sem o patch"
                  % (len(ATAQUES), falhas))
    finally:
        pl.fecha()
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
