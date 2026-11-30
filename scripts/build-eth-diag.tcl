# scripts/build-eth-diag.tcl -- bitstream de diagnostico da Ethernet (fase 9,
# etapa 9.1).
#
# NAO E O HSM. Ver o cabecalho de rtl/diag/eth_diag_top.v. Sem SoC, sem
# firmware, sem cripto: prova a pinagem do PHY, os clocks do MII e o MAC.
#
# Sai em build/eth_diag.bit. NAO sobrescreve build/hsm_top.bit nem
# build/hsm_diag.bit.
#
# Gravar na SRAM (volatil; a placa volta a producao ao religar), sem tocar a
# flash:
#   BIT=build/eth_diag.bit ./scripts/program.sh
# ATENCAO: o caminho por JTAG nao inicializa Block RAMs nesta bancada (ver
# CLAUDE.md). Este design nao depende de conteudo inicial de BRAM -- as
# FIFOs do MAC comecam vazias --, entao o JTAG serve. Se nao responder,
# gravar na flash e regravar a producao depois.
#
# Nenhuma operacao de eFUSE, nunca -- PLANO.md secao 0.

set part    xc7a35tftg256-1
set top     eth_diag_top
set outdir  ./build

file mkdir $outdir

create_project -in_memory -part $part

add_files rtl/soc/clk_rst_gen.v
add_files rtl/eth/eth_mdio.v
add_files rtl/diag/eth_diag_top.v

set fh [open scripts/eth-files.txt r]
foreach linha [split [read $fh] "\n"] {
    set linha [string trim $linha]
    if {$linha eq "" || [string index $linha 0] eq "#"} { continue }
    add_files third_party/verilog-ethernet/$linha
}
close $fh

# O XDC principal (mesmo do design de verdade) e o da Ethernet.
read_xdc constraints/qmtech_a35t.xdc
read_xdc constraints/eth.xdc

synth_design -top $top -part $part
opt_design
place_design
phys_opt_design
route_design

report_timing_summary -file $outdir/timing_eth_diag.txt
report_utilization    -file $outdir/utilization_eth_diag.txt
report_clock_interaction -file $outdir/clocks_eth_diag.txt

write_bitstream -force $outdir/eth_diag.bit
puts "OK -> $outdir/eth_diag.bit"
