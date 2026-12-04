# Verilator simulator for the Einstein core. Needs Verilator 5.x, GHDL 4+ (for
# the V9938) and zlib.
#   make            obj_dir/Veinstein_sim (one sim clock = one clk_sys)
#   make clean
#
# Sources: the core's own Verilog (rtl/tatung.v, rtl/keyboard.sv, rtl/fdc,
# rtl/ctc, rtl/jt49 ...) and SystemVerilog / Verilog versions of its VHDL:
#   T80 (rtl/T80)       -> rtl_sv/t80sv_all.sv (from SVI328_MiSTer rtl/t80sv)
#   vdp18 (rtl/vdp18)   -> rtl_sv/vdp18v (from SVI328_MiSTer verilator/rtl_sv,
#                          the same TMS9918A as rtl/vdp18 with pal_i)
#   V9938 (rtl/v9938)   -> gen/v9938.v, made here by ghdl --synth from the
#                          core's own VHDL (vdp_vga's 31 kHz start position
#                          held constant: the core runs the VDP at 15 kHz;
#                          the data bus's Z reads FF)
RTL  = ../rtl
SV   = rtl_sv
TOP  = einstein_sim
EXE  = obj_dir/V$(TOP)

V9938_VHD = $(RTL)/v9938/vdp_package.vhd $(filter-out $(RTL)/v9938/vdp_package.vhd,$(wildcard $(RTL)/v9938/*.vhd))

V_SRC = sim.vlt $(TOP).sv \
	$(SV)/t80sv_all.sv \
	$(SV)/vdp18v/vdp18_pkg.sv $(SV)/vdp18v/vdp18_clk_gen.sv $(SV)/vdp18v/vdp18_core.sv \
	$(SV)/vdp18v/vdp18_addr_mux.sv $(SV)/vdp18v/vdp18_col_mux.sv $(SV)/vdp18v/vdp18_cpuio.sv \
	$(SV)/vdp18v/vdp18_ctrl.sv $(SV)/vdp18v/vdp18_hor_vert.sv $(SV)/vdp18v/vdp18_pattern.sv \
	$(SV)/vdp18v/vdp18_sprite.sv \
	gen/v9938.v \
	$(RTL)/tatung.v $(RTL)/keyboard.sv $(RTL)/rom.v $(RTL)/ram.v $(RTL)/x74138.v \
	$(RTL)/T74148.v $(RTL)/T74244.v $(RTL)/ADC0844.v $(RTL)/einstein_fdc.sv $(RTL)/fdc/wd1793.sv \
	$(RTL)/ctc/z80ctc.v $(RTL)/ctc/z80reti.v $(RTL)/pio/z80pio.sv $(RTL)/serial/i8251_async.sv \
	$(RTL)/tc01_mouse.sv $(RTL)/tk02/tk02.sv $(RTL)/tk02/tk02_auto.sv $(RTL)/tk02/um6845r.v \
	$(RTL)/jt49/jt49_bus.v $(RTL)/jt49/jt49.v $(RTL)/jt49/jt49_cen.v $(RTL)/jt49/jt49_div.v \
	$(RTL)/jt49/jt49_eg.v $(RTL)/jt49/jt49_exp.v $(RTL)/jt49/jt49_noise.v

V_FLAGS = --cc --exe --build -j 0 --top-module $(TOP) --no-timing -Wno-fatal -Wno-lint -Wno-style \
	--x-assign fast --x-initial fast --noassert -O3 +incdir+$(SV)/vdp18v +incdir+$(RTL) \
	-CFLAGS "-O2 -std=c++17" -LDFLAGS "-lz"

.PHONY: all clean
all: $(EXE) roms

roms:
	ln -sf $(RTL)/roms roms

gen/v9938.v: $(V9938_VHD) Makefile
	rm -rf gen/v9938 && mkdir -p gen/v9938
	cp $(V9938_VHD) gen/v9938/
	sed -i.bak -E '190,230s/DISP_START_X := [^;]*;/NULL;/' gen/v9938/vdp_vga.vhd
	cd gen/v9938 && ghdl --synth --std=08 -fsynopsys -frelaxed --out=verilog \
		vdp_package.vhd $(filter-out vdp_package.vhd,$(notdir $(V9938_VHD))) -e VDP > ../v9938.v.tmp 2> ghdl.log
	# the CPU data output's reset and idle value is Z (Quartus makes it logic)
	sed -e "s/8'bZ/8'hFF/g" gen/v9938.v.tmp > gen/v9938.v && rm gen/v9938.v.tmp

$(EXE): $(V_SRC) sim_main.cpp Makefile
	verilator $(V_FLAGS) $(V_SRC) sim_main.cpp

clean:
	rm -rf obj_dir gen roms
