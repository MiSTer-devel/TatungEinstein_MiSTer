//============================================================================
//
//  Tatung Einstein TC-01 and Einstein 256 for MiSTer
//  Pierco (Pierre Cornier); clocks by paulb-nl.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {SDRAM_DQ, SDRAM_A, SDRAM_BA, SDRAM_CLK, SDRAM_CKE, SDRAM_DQML, SDRAM_DQMH, SDRAM_nWE, SDRAM_nCAS, SDRAM_nRAS, SDRAM_nCS} = 'Z;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;

assign VGA_F1 = 0;
assign VGA_SCALER = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign AUDIO_S = 0;
assign AUDIO_MIX = 0;

assign LED_DISK = 0;
assign LED_POWER = 0;
assign BUTTONS = 0;

//////////////////////////////////////////////////////////////////

`include "build_id.v"
// OSD after ~/dev2/osd-standard.md and video-standard.md. Status bits keep
// their old positions (2 Joystick, 5:3 Scandoubler Fx, 6 Diagnostic ROM,
// 7 Border, 9:8 Aspect ratio, 10 Model) with the same values, so saved
// settings stay valid; the new rows use new bits.
//   live:  Joystick, Swap Alt/Win (input); Aspect ratio, Scale, Scandoubler
//          Fx (monitor); TC-01 Border and Video standard (the VDP takes them
//          at the end of a frame)
//   reset: Model, Diagnostic ROM, 256 Language and 256 Video standard (DIP
//          switches the MOS reads at boot), 80-column card and its startup
//          link M003, latched into cfg
//   live:  Display and 80-col charset (link M004: which half of the ROM)
localparam CONF_STR = {
	"TatungEinstein;UART19200:9600:4800:2400:1200:300;",
	"-;",
	"S0,DSK,Pri. disk 0;",
	"S1,DSK,Disk 1;",
	"S2,DSK,Disk 2;",
	"S3,DSK,Disk 3;",
	"F0,ROM,Load ROM;",
	"-;",
	"P1,Machine;",
	"P2,Video;",
	"P3,Input;",
	"H2P5,Advanced;",
	"h2-;",
	"-;",
	"h0-,Changes pending;",
	"R[0],Apply and reset;",

	"P1O[10],Model,TC-01,256;",
	"H1P1O[15:14],Language,English,ASCII,German,Spanish;",
	"h1P1-;",
	"H3P1O[18],80-column card,On,Off;",
	"h3P1-;",
	"H4P1O[19],80-col startup,Normal,80 columns;",
	"h4P1-;",

	"P2O[13],Video standard,PAL,NTSC;",
	"H2P2O[7],Border,Off,On;",
	"h2P2-;",
	"H4P2O[21:20],Display,Auto,80-column,Colour;",
	"h4P2-;",
	"H4P2O[22],80-col charset,Modified,Normal;",
	"h4P2-;",
	"P2-;",
	"P2O[9:8],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"P2O[12:11],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",
	"P2O[5:3],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",

	"P3O[2],Joystick,Digital,Analog;",
	"P3O[17],Keyboard layout,Einstein,PC;",
	"P3O[16],Swap Alt/Win keys,No,Yes;",

	"P5O[6],Diagnostic ROM,Off,On;",
	"P5F1,ROMBIN,Load ROM 2 (I024);",
	"P5FC2,ROMBIN,Load 80-col ROM;",

	"J,Fire;",
	"V,v",`BUILD_DATE
};

wire         clk_sys;
wire         clk_vid;
wire forced_scandoubler;
wire  [21:0] gamma_bus;
wire   [1:0] buttons;
wire [127:0] status;
wire  [10:0] ps2_key;
wire  [24:0] ps2_mouse;

wire   [3:0] img_mounted;
wire         img_readonly;
wire  [63:0] img_size;
wire  [31:0] sd_lba[4];
wire   [3:0] sd_rd, sd_wr, sd_ack;
wire   [8:0] sd_buff_addr;
wire   [7:0] sd_buff_dout;
wire   [7:0] sd_buff_din[4];
wire         sd_buff_wr;

wire         ioctl_download;
wire  [15:0] ioctl_index;
wire   [7:0] uart_mode;
wire         ioctl_wr;
wire  [26:0] ioctl_addr;
wire   [7:0] ioctl_dout;

wire  [31:0] joystick_0;
wire  [31:0] joystick_1;
wire  [15:0] joystick_analog_0;
wire  [15:0] joystick_analog_1;

wire         pending;
wire         alpha_led;

// Load 80-col ROM (index 2, Advanced page; boot2.rom comes at core start as
// index 80h): the TK02's 8 KB character ROM. The machine stays in reset
// while it loads, so the MOS finds the card when it starts.
wire tk02_dl = ioctl_download && (ioctl_index[5:0] == 6'h02 || ioctl_index[7:0] == 8'h80);
reg  tk02_rom = 1'b0;   // the character ROM is loaded: the card can be fitted
always @(posedge clk_sys) if (tk02_dl && ioctl_wr) tk02_rom <= 1'b1;
wire tk02_none = status[10] | ~tk02_rom;

hps_io #(.CONF_STR(CONF_STR), .VDNUM(4)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),

	.forced_scandoubler(forced_scandoubler),
	.gamma_bus(gamma_bus),

	.buttons(buttons),
	.status(status),
	// bit 0: "Changes pending"; bit 1: TC-01 in the OSD (hides 256-only rows);
	// bit 2: 256 in the OSD (hides TC-01-only rows); bit 3: no 80-column card
	// can be fitted (256, or no character ROM loaded); bit 4: the card is not
	// fitted (hides its links and Display)
	.status_menumask({11'd0, tk02_none | status[18], tk02_none, status[10], ~status[10], pending}),

	.ps2_key(ps2_key),
	.ps2_mouse(ps2_mouse),
	.ps2_kbd_led_use(3'b001),
	.ps2_kbd_led_status({2'b00, alpha_led}),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.uart_mode(uart_mode),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(1'b0),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba(sd_lba),
	.sd_blk_cnt('{default:6'd0}),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr),

	.joystick_0(joystick_0),
	.joystick_1(joystick_1),
	.joystick_l_analog_0(joystick_analog_0),
	.joystick_l_analog_1(joystick_analog_1)
);

///////////////////////   RESET   ////////////////////////////////

// Load ROM (index 0; also boot0.rom at core start; .ROM only, because a second
// extension would come as index 40h, which is boot1.rom's) writes the running model's
// MOS and holds the machine in reset while it loads.
wire rom_dl = ioctl_download && ioctl_index[7:0] == 8'h00;
// Load ROM 2 (index 1 from the TC-01 Advanced page; boot1.rom comes at core
// start as index 40h; a .BIN file comes as 41h): the second ROM socket I024 at 4000h-7FFFh, which holds
// the diagnostic ROM until something is loaded there. Once loaded it is
// fitted, diagnostic option or not.
wire rom2_dl = ioctl_download && (ioctl_index[5:0] == 6'h01 || ioctl_index[7:0] == 8'h40);

// Settings the machine runs with, taken from the OSD at every reset
// (osd-standard rule 1). Not while a ROM loads: the ROM goes to the model
// that is running, and the clock must not change under the download.
reg  [127:0] cfg = 0;
wire reset_req = RESET | status[0] | buttons[1];
always @(posedge clk_sys) if (reset_req) cfg <= status;

wire m256 = cfg[10];

assign pending = (status[10] != cfg[10]) |
                 (~status[10] & (status[6] != cfg[6])) |
                 (~tk02_none & (status[19:18] != cfg[19:18])) |
                 ( status[10] & ({status[15:13]} != {cfg[15:13]}));

///////////////////////   CLOCKS   ///////////////////////////////

wire [63:0] reconfig_to_pll;
wire [63:0] reconfig_from_pll;
wire        cfg_waitrequest;
reg         cfg_write;
reg   [5:0] cfg_address;
reg  [31:0] cfg_data;

pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys), // 21.375 / 21.47727
	.outclk_1(clk_vid), // 3 x clk_sys: CLK_VIDEO and the TK02's display
	.reconfig_to_pll(reconfig_to_pll),
	.reconfig_from_pll(reconfig_from_pll)
);

pll_cfg pll_cfg
(
	.mgmt_clk(CLK_50M),
	.mgmt_reset(0),
	.mgmt_waitrequest(cfg_waitrequest),
	.mgmt_read(0),
	.mgmt_readdata(),
	.mgmt_write(cfg_write),
	.mgmt_address(cfg_address),
	.mgmt_writedata(cfg_data),
	.reconfig_to_pll(reconfig_to_pll),
	.reconfig_from_pll(reconfig_from_pll)
);

// The model's clock (paulb-nl): the PLL's fractional multiplier is rewritten
// when the running model changes (cfg, so only at a reset). VCO = 50 MHz x
// (7 + K / 2^32), clk_sys = VCO / 18, clk_vid = VCO / 6 = 3 x clk_sys:
//   TC-01 21.375 MHz    K = 2985002271  (VDP 10.6875 MHz, schematic)
//   256   21.47727 MHz  K = 3143130941  (V9938 21.477 MHz)
// (Until the 80-column card came, VCO = 50 MHz x (8 + K / 2^32) and
// clk_sys = VCO / 19, with no second output.)
// pll_hold keeps the machine in reset while the PLL is rewritten and settles
// (about 2.6 ms at 50 MHz).
reg  [2:0] pll_state = 0;
reg [16:0] pll_hold = '1;
always @(posedge CLK_50M) begin
	reg m256_l = 0, m256_ll = 0;

	m256_l  <= m256;
	m256_ll <= m256_l;

	cfg_write <= 0;
	if(m256_ll != m256_l) pll_state <= 1;

	if(!cfg_waitrequest) begin
		if(pll_state) pll_state <= pll_state + 1'd1;
		case(pll_state)
			1: begin
					cfg_address <= 0;
					cfg_data <= 0;
					cfg_write <= 1;
				end
			3: begin
					cfg_address <= 7;
					cfg_data <= m256_ll ? 32'd3143130941 : 32'd2985002271;
					cfg_write <= 1;
				end
			5: begin
					cfg_address <= 2;
					cfg_data <= 0;
					cfg_write <= 1;
				end
		endcase
	end

	if(pll_state || m256_ll != m256_l) pll_hold <= '1;
	else if(pll_hold) pll_hold <= pll_hold - 1'd1;
end

reg [1:0] pll_busy_s = '1;
always @(posedge clk_sys) pll_busy_s <= {pll_busy_s[0], |pll_hold};

reg reset = 1'b1;
always @(posedge clk_sys) reset <= reset_req | rom_dl | rom2_dl | tk02_dl | pll_busy_s[1];

localparam MCLK_TC01 = 21375000; // TC01 schematics says 10.6875MHz for VDP
localparam MCLK_256  = 21477270;
wire [31:0] MCLK = m256 ? MCLK_256 : MCLK_TC01;
wire [31:0] out_clk = 4000000;

reg clk_en_4m;
always @(posedge clk_sys) begin
	reg [31:0] cnt;

	clk_en_4m <= 0;
	cnt = cnt + out_clk;
	if(cnt >= MCLK) begin
		cnt = cnt - MCLK;
		clk_en_4m <= 1;
	end
end

reg clk_en_10_68m;
always @(posedge clk_sys) clk_en_10_68m <= ~clk_en_10_68m;

///////////////////////   LOAD ROM   /////////////////////////////

// An 8 KB file (MOS 1.2 / 1.21) is mirrored at 2000h, as in its 2764 socket.
reg rom_8k_tc01 = 0, rom_8k_256 = 0, rom2_8k = 0, rom2_fitted = 0;
always @(posedge clk_sys) begin
	reg old_dl, old_dl2;
	reg [26:0] last;

	old_dl <= rom_dl;
	old_dl2 <= rom2_dl;
	if ((rom_dl | rom2_dl) && ioctl_wr) last <= ioctl_addr;
	if (old_dl & ~rom_dl) begin
		if (m256) rom_8k_256  <= last < 27'h2000;
		else      rom_8k_tc01 <= last < 27'h2000;
	end
	if (old_dl2 & ~rom2_dl) begin
		rom2_8k     <= last < 27'h2000;
		rom2_fitted <= 1'b1;
	end
end

///////////////////////   KEYBOARD   /////////////////////////////

// Swap Alt/Win keys (osd-standard rule 8): left Alt <-> left Win, right Alt
// <-> right Win. Alt is the Einstein's GRAPH key.
reg [10:0] kbd_key;
always @(*) begin
	kbd_key = ps2_key;
	if (status[16]) begin
		case ({ps2_key[8], ps2_key[7:0]})
			9'h011: kbd_key[8:0] = 9'h11F; // left Alt  -> left Win
			9'h111: kbd_key[8:0] = 9'h127; // right Alt -> right Win
			9'h11F: kbd_key[8:0] = 9'h011; // left Win  -> left Alt
			9'h127: kbd_key[8:0] = 9'h111; // right Win -> right Alt
			default: ;
		endcase
	end
end

wire [7:0] kb_row;
wire [7:0] kb_col;
wire shift, ctrl, graph;
wire press_btn;
wire alpha_key;

keyboard keyboard(
  .clk_sys(clk_sys),
  .reset(reset),
  .ps2_key(kbd_key),
  .addr(kb_row),
  .kb_cols(kb_col),
  .layout(status[17]),
  .modif({ ctrl, graph, shift }),
  .press_btn(press_btn),
  .alpha_key(alpha_key)
);

///////////////////////   MACHINE   //////////////////////////////

wire [9:0] sound;
assign AUDIO_L = { sound, 5'd0 };
assign AUDIO_R = { sound, 5'd0 };

wire [7:0] vga_red, vga_green, vga_blue;
wire vga_hsync, vga_vsync;
wire vga_hblank, vga_vblank;
wire ce_pix;
wire fdc_busy;

// TK02 80-column card (Machine page, taken at reset): fitted on the TC-01
// once its character ROM has loaded (boot2.rom or Load 80-col ROM).
wire tk02_on = ~m256 & ~cfg[18] & tk02_rom;
wire tk02_ce_pix, tk02_video, tk02_hsync, tk02_vsync, tk02_de, tk02_hblank, tk02_vblank;
wire tk02_ram_wr, vdp_wr;

assign LED_USER = fdc_busy | ioctl_download;

tatung tatung
(
	.clk_sys(clk_sys),
	.clk_vid(clk_vid),
	.clk_en_10_68m(clk_en_10_68m),
	.clk_en_4m(clk_en_4m),

	.reset(reset),

	.vga_red(vga_red),
	.vga_green(vga_green),
	.vga_blue(vga_blue),
	.vga_hblank(vga_hblank),
	.vga_vblank(vga_vblank),
	.vga_hsync(vga_hsync),
	.vga_vsync(vga_vsync),
	.ce_pix(ce_pix),

	.sound(sound),

	.kb_row(kb_row),
	.kb_col(kb_col),
	.kb_shift(shift),
	.kb_ctrl(ctrl),
	.kb_graph(graph),
	.kb_down(press_btn),
	.kb_alpha(alpha_key),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba({sd_lba[3], sd_lba[2], sd_lba[1], sd_lba[0]}),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_dout(sd_buff_dout),
	.sd_din({sd_buff_din[3], sd_buff_din[2], sd_buff_din[1], sd_buff_din[0]}),
	.sd_dout_strobe(sd_buff_wr),
	.fdc_busy(fdc_busy),
	.uart_txd(UART_TXD),
	.uart_rxd(UART_RXD),
	.uart_rts_n(UART_RTS),
	.uart_dtr_n(UART_DTR),
	// with no UART mode chosen nothing is plugged in: DSR off (the HPS line
	// reads asserted then)
	.uart_dsr_n(UART_DSR | ~|uart_mode),

	.rom_wr(rom_dl && ioctl_wr && ioctl_addr < 27'h4000),
	.rom_waddr(ioctl_addr[13:0]),
	.rom_wdata(ioctl_dout),
	.rom_8k(m256 ? rom_8k_256 : rom_8k_tc01),
	.rom2_wr(rom2_dl && ioctl_wr && ioctl_addr < 27'h4000),
	.rom2_8k(rom2_8k),
	.rom2_fitted(rom2_fitted & ~m256),

	.joystick_0(joystick_0),
	.joystick_1(joystick_1),
	.joystick_analog_0(joystick_analog_0),
	.joystick_analog_1(joystick_analog_1),

	.diagnostic(cfg[6] & ~m256),
	.border(status[7]),
	.pal(m256 ? ~cfg[13] : ~status[13]),
	.language(cfg[15:14]),
	.analog(status[2]),
	.m256(m256),
	.alpha_led(alpha_led),

	.ps2_mouse(ps2_mouse),

	.tk02_en(tk02_on),
	.tk02_m002(status[13]),
	.tk02_m003(cfg[19]),
	.tk02_m004(status[22]),
	.tk02_rom_wr(tk02_dl && ioctl_wr && ioctl_addr < 27'h2000),
	.tk02_rom_addr(ioctl_addr[12:0]),
	.tk02_rom_data(ioctl_dout),
	.tk02_ce_pix(tk02_ce_pix),
	.tk02_video(tk02_video),
	.tk02_hsync(tk02_hsync),
	.tk02_vsync(tk02_vsync),
	.tk02_de(tk02_de),
	.tk02_hblank(tk02_hblank),
	.tk02_vblank(tk02_vblank),
	.tk02_ram_wr(tk02_ram_wr),
	.vdp_wr(vdp_wr)
);

///////////////////////   VIDEO   ////////////////////////////////

// Aspect ratio, Scale and Scandoubler Fx change the monitor, not the machine:
// they act at once (video-standard.md rule 3).
// Fx: 0 None, 1 HQ2x, 2-4 CRT 25/50/75% (VGA_SL 1-3).
wire [2:0] sfx = status[5:3];
wire [2:0] sl3 = sfx - 3'd1;
wire [1:0] sl  = (sfx >= 3'd2 && sfx <= 3'd4) ? sl3[1:0] : 2'd0;
assign VGA_SL = sl;

// CLK_VIDEO is clk_vid, 3 x clk_sys from the same PLL (64.125 MHz on the
// TC-01, 64.43 MHz on the 256): the scandoubler needs 4 clocks per dot, and
// the TK02's 16 MHz dots get 4. (6 x clk_sys, 8 clocks a dot, failed timing
// in the sys scaler's input.) The VDPs' outputs are registered in clk_sys,
// then taken in clk_vid: the pixel enable (one clk_sys long) only in the
// first clk_vid of that clk_sys, so each dot counts once. The 256's V9938
// dots (clk_sys / 2) get 6 clk_vid, enough for HQ2x (it needs 4).
wire scandoubler = (sfx != 3'd0) || forced_scandoubler;

assign CLK_VIDEO = clk_vid;

reg  [7:0] vdp_r, vdp_g, vdp_b;
reg        vdp_hs, vdp_vs, vdp_hb, vdp_vb, vdp_ce;
always @(posedge clk_sys) begin
	{vdp_r, vdp_g, vdp_b} <= {vga_red, vga_green, vga_blue};
	{vdp_hs, vdp_vs, vdp_hb, vdp_vb, vdp_ce} <= {vga_hsync, vga_vsync, vga_hblank, vga_vblank, ce_pix};
end

reg sys_tgl = 0, sys_tgl_v = 0;
always @(posedge clk_sys) sys_tgl <= ~sys_tgl;
always @(posedge clk_vid) sys_tgl_v <= sys_tgl;
wire ce_pix_vdp = vdp_ce & (sys_tgl ^ sys_tgl_v);

// Display (status[21:20], acts at once; only with the TK02 fitted): the
// colour picture (VDP) or the card's own monochrome monitor. 0 = Auto, the
// screen the software writes to (rtl/tk02/tk02_auto.sv), 1 = 80-column,
// 2/3 = Colour.
wire auto80;
tk02_auto tk02_auto
(
	.clk(clk_sys),
	.reset(reset),
	.enable(tk02_on),
	.card_wr(tk02_ram_wr),
	.vdp_wr(vdp_wr),
	.show80(auto80)
);
reg show80 = 0;
always @(posedge clk_vid) show80 <= tk02_on & ((status[21:20] == 2'd1) | ((status[21:20] == 2'd0) & auto80));

reg hs_o, vs_o;
always @(posedge CLK_VIDEO) begin
	// VSync changes at an HSync start, as the scandoubler wants (the 6845
	// starts it at the start of a line)
	if (show80) begin
		hs_o <= tk02_hsync;
		if (~hs_o & tk02_hsync) vs_o <= tk02_vsync;
	end else begin
		hs_o <= vdp_hs;
		if (~hs_o & vdp_hs) vs_o <= vdp_vs;
	end
end

// The monochrome monitor: green phosphor, as MAME shows it.
wire [23:0] rgb80 = (tk02_de & tk02_video) ? 24'h33FF33 : 24'h000000;

wire vga_de;
wire freeze_sync;

video_mixer #(.LINE_LENGTH(640), .GAMMA(1)) video_mixer
(
	.*,

	.ce_pix(show80 ? tk02_ce_pix : ce_pix_vdp),
	.scandoubler(scandoubler),
	.hq2x(sfx == 3'd1),

	.VGA_DE(vga_de),
	.R(show80 ? rgb80[23:16] : vdp_r),
	.G(show80 ? rgb80[15:8]  : vdp_g),
	.B(show80 ? rgb80[7:0]   : vdp_b),

	// Positive pulses.
	.HSync(hs_o),
	.VSync(vs_o),
	// The TK02's blanking: the 6845's horizontal and vertical display
	// periods (HBlank must come on every line, also in vertical blanking:
	// the scandoubler times its lines from the end of HBlank)
	.HBlank(show80 ? tk02_hblank : vdp_hb),
	.VBlank(show80 ? tk02_vblank : vdp_vb)
);

// Original aspect ratio (video-standard.md, Sizes): ARX:ARY = hsize x PAR :
// vsize, PAR = square-pixel rate / pixel rate. Square-pixel rate: PAL 7.375
// MHz, NTSC 6.1364 MHz. Sizes as the scaler receives them:
//   TC-01, TMS9129 at 5.34375 MHz (21.375 / 4):
//     PAL   256 x 192  -> 1.8402   944:513
//     NTSC  256 x 192  -> 1.5311   320:209
//     PAL   284 x 292  -> 1.3422   671:500    (Border = On)
//     NTSC  284 x 241  -> 1.3532  1353:1000   (Border = On)
//   256, V9938 at 10.7386 MHz (21.477 / 2), 15 kHz output: the window runs
//   H_CNT 170-1366 of 1368 (598 dots), lines 40-524 / 40-626 in half lines:
//     PAL   598 x 293  -> 1.4016   701:500
//     NTSC  598 x 242  -> 1.4120   353:250
//   TK02, 16.03 MHz dots (clk_vid / 4), 80 x 8 dots, as the MOS programs
//   the 6845 (link M002 = Video standard):
//     PAL   640 x 250  -> 1.1777   589:500
//     NTSC  640 x 225  -> 1.0888  1089:1000
// The 256's line standard is the DIP (cfg), the VDP's R#9 follows it.
wire [1:0] ar = status[9:8];
reg [11:0] orig_x, orig_y;
always @(posedge CLK_VIDEO) begin
	if (show80)
		{orig_x, orig_y} <= status[13] ? {12'd1089, 12'd1000} : {12'd589, 12'd500};
	else if (m256)
		{orig_x, orig_y} <= cfg[13] ? {12'd353, 12'd250} : {12'd701, 12'd500};
	else if (~status[7])
		{orig_x, orig_y} <= status[13] ? {12'd320, 12'd209} : {12'd944, 12'd513};
	else
		{orig_x, orig_y} <= status[13] ? {12'd1353, 12'd1000} : {12'd671, 12'd500};
end

video_freak video_freak
(
	.*,
	.VGA_DE_IN(vga_de),
	.ARX((!ar) ? orig_x : {10'd0, ar - 2'd1}),
	.ARY((!ar) ? orig_y : 12'd0),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE({1'b0, status[12:11]})
);

endmodule
