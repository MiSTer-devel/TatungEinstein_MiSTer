// Simulation top for the Einstein core: rtl/tatung.v with the keyboard and the
// clock enables of TatungEinstein.sv. One sim clock = one clk_sys (21.375 MHz
// TC-01, 21.47727 MHz 256: MCLK below). The hps_io side (SD blocks, ROM
// download, PS/2 keys) is driven from sim_main.cpp. clk_vid (3 x clk_sys,
// rising with it) runs only the TK02's display; the harness toggles it only
// with --tk02.
module einstein_sim (
	input         clk_sys,
	input         clk_vid,
	input         reset,

	// OSD settings
	input         m256,
	input         pal,          // 1 = 50 Hz
	input         border,
	input   [1:0] language,
	input         diagnostic,
	input         kb_pc,        // keyboard layout: 0 Einstein, 1 PC

	input  [10:0] ps2_key,
	input  [24:0] ps2_mouse,

	// TK02 80-column card
	input         tk02_en,
	input         tk02_m003,
	input         tk02_m004,
	input         tk02_rom_wr,
	input  [12:0] tk02_rom_addr,
	input   [7:0] tk02_rom_data,
	output        tk02_ce_pix,
	output        tk02_video,
	output        tk02_hsync,
	output        tk02_vsync,
	output        tk02_de,
	output        tk02_hblank,
	output        tk02_vblank,
	output        auto80,       // Display = Auto would show the 80-column screen

	// floppies (hps_io VD 0 and 1)
	input   [3:0] img_mounted,
	input         img_readonly,
	input  [63:0] img_size,
	output [127:0] sd_lba,
	output  [3:0] sd_rd,
	output  [3:0] sd_wr,
	input   [3:0] sd_ack,
	input   [8:0] sd_buff_addr,
	input   [7:0] sd_buff_dout,
	output [31:0] sd_buff_din,
	input         sd_buff_wr,

	// Load ROM
	input         rom_wr,
	input  [13:0] rom_waddr,
	input   [7:0] rom_wdata,
	input         rom_8k,

	input  [31:0] joystick_0,
	input  [31:0] joystick_1,

	output  [7:0] r, g, b,
	output        hs, vs, hb, vb,
	output        ce_pix,
	output  [9:0] sound,
	output        fdc_busy,
	output        alpha_led
);

localparam MCLK_TC01 = 21375000;
localparam MCLK_256  = 21477270;
wire [31:0] MCLK = m256 ? MCLK_256 : MCLK_TC01;

reg clk_en_4m;
reg [31:0] cnt = 0;
always @(posedge clk_sys) begin
	clk_en_4m <= 0;
	if (cnt + 32'd4000000 >= MCLK) begin
		cnt <= cnt + 32'd4000000 - MCLK;
		clk_en_4m <= 1;
	end else
		cnt <= cnt + 32'd4000000;
end

reg clk_en_10_68m = 0;
always @(posedge clk_sys) clk_en_10_68m <= ~clk_en_10_68m;

wire tk02_ram_wr, vdp_wr;
tk02_auto tk02_auto(
	.clk(clk_sys), .reset(reset), .enable(tk02_en & ~m256),
	.card_wr(tk02_ram_wr), .vdp_wr(vdp_wr), .show80(auto80)
);

wire [7:0] kb_row, kb_col;
wire shift, ctrl, graph, press_btn, alpha_key;

keyboard keyboard(
	.clk_sys(clk_sys),
	.reset(reset),
	.ps2_key(ps2_key),
	.addr(kb_row),
	.kb_cols(kb_col),
	.layout(kb_pc),
	.modif({ ctrl, graph, shift }),
	.press_btn(press_btn),
	.alpha_key(alpha_key)
);

tatung tatung(
	.clk_sys(clk_sys),
	.clk_vid(clk_vid),
	.clk_en_10_68m(clk_en_10_68m),
	.clk_en_4m(clk_en_4m),
	.reset(reset),

	.vga_red(r), .vga_green(g), .vga_blue(b),
	.vga_hsync(hs), .vga_vsync(vs), .vga_hblank(hb), .vga_vblank(vb),
	.ce_pix(ce_pix),
	.sound(sound),

	.kb_row(kb_row), .kb_col(kb_col),
	.kb_shift(shift), .kb_ctrl(ctrl), .kb_graph(graph), .kb_down(press_btn), .kb_alpha(alpha_key),

	.img_mounted(img_mounted), .img_readonly(img_readonly), .img_size(img_size),
	.sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr), .sd_dout(sd_buff_dout), .sd_din(sd_buff_din),
	.sd_dout_strobe(sd_buff_wr), .fdc_busy(fdc_busy),
	.uart_txd(), .uart_rxd(1'b1), .uart_rts_n(), .uart_dtr_n(), .uart_dsr_n(1'b1),

	.rom_wr(rom_wr), .rom_waddr(rom_waddr), .rom_wdata(rom_wdata), .rom_8k(rom_8k), .rom2_wr(1'b0), .rom2_8k(1'b0), .rom2_fitted(1'b0),

	.joystick_0(joystick_0), .joystick_1(joystick_1),
	.joystick_analog_0(16'd0), .joystick_analog_1(16'd0),

	.diagnostic(diagnostic), .border(border), .pal(pal), .language(language),
	.analog(1'b0), .m256(m256), .alpha_led(alpha_led),

	.ps2_mouse(ps2_mouse),
	.tk02_en(tk02_en), .tk02_m002(~pal), .tk02_m003(tk02_m003), .tk02_m004(tk02_m004),
	.tk02_rom_wr(tk02_rom_wr), .tk02_rom_addr(tk02_rom_addr), .tk02_rom_data(tk02_rom_data),
	.tk02_ce_pix(tk02_ce_pix), .tk02_video(tk02_video), .tk02_hsync(tk02_hsync), .tk02_vsync(tk02_vsync),
	.tk02_de(tk02_de), .tk02_hblank(tk02_hblank), .tk02_vblank(tk02_vblank), .tk02_ram_wr(tk02_ram_wr), .vdp_wr(vdp_wr)
);

endmodule

// The hardware build uses the VHDL T80 (rtl/T80, t80s); the simulator uses
// t80sv, its SystemVerilog translation, with the same defaults.
module t80s #(parameter Mode = 0, T2Write = 1, IOWait = 1) (
	input         RESET_n, CLK, CEN, WAIT_n, INT_n, NMI_n, BUSRQ_n,
	output        M1_n, MREQ_n, IORQ_n, RD_n, WR_n, RFSH_n, HALT_n, BUSAK_n,
	output [15:0] A,
	input   [7:0] DI,
	output  [7:0] DO
);
t80sv_T80s #(.Mode(Mode), .T2Write(T2Write), .IOWait(IOWait)) u(
	.RESET_n(RESET_n), .CLK(CLK), .CEN(CEN), .WAIT_n(WAIT_n), .INT_n(INT_n), .NMI_n(NMI_n),
	.BUSRQ_n(BUSRQ_n), .M1_n(M1_n), .MREQ_n(MREQ_n), .IORQ_n(IORQ_n), .RD_n(RD_n), .WR_n(WR_n),
	.RFSH_n(RFSH_n), .HALT_n(HALT_n), .BUSAK_n(BUSAK_n), .OUT0(1'b0), .A(A), .DI(DI), .DO(DO)
);
endmodule
