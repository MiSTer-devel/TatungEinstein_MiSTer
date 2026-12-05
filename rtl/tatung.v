
// Tatung Einstein TC-01 and Einstein 256.
//
// One clock: clk_sys (21.375 MHz TC-01, 21.47727 MHz 256), every part runs on
// it with clock enables (paulb-nl, issue #8). Nothing in here is clocked by a
// decoded or divided signal, and nothing has an asynchronous input driven by
// logic: the I/O decode is combinational from the CPU's registers and only
// ever sampled on clk_sys.
//
// I/O map (MAME tatung/einstein.cpp; schematic I026 / I027):
//   00-01 PSG + FDC reset        02/03 PSG      08-0B VDP
//   10-11 8251 (not fitted)      18-1B FDC      20 KB int mask / status
//   21 ADC int mask   22 Alpha lock toggle      23 drive select
//   24 ROM toggle     25 fire int mask          26 256 system status
//   28-2B CTC         30-33 PIO (256: joysticks) 38 ADC (256: pseudo ADC)
//   40-4F (TC-01) Tatung Pipe: the TK02 80-column card, if fitted
//   80 (256) VDP int mask, bit 1 printer strobe

module tatung(
  input clk_sys, // 21.375 / 21.47727
  input clk_vid, // 3 x clk_sys, same PLL: the TK02's display side
  input clk_en_10_68m,
  input clk_en_4m,
  input reset,

  output [7:0] vga_red,
  output [7:0] vga_green,
  output [7:0] vga_blue,
  output vga_hsync,       // positive
  output vga_vsync,       // positive
  output vga_hblank,
  output vga_vblank,
  output ce_pix,          // one pulse per pixel the active VDP sends

  output [9:0] sound,

  output [7:0] kb_row,
  input [7:0] kb_col,
  input kb_shift,
  input kb_ctrl,
  input kb_graph,
  input kb_down,
  input kb_alpha,         // Alpha Lock key held

  // floppies: [0] drive 0, [1] drive 1
  input  [3:0] img_mounted,   // drives 0-3 (hps_io VD 0-3)
  input        img_readonly,
  input [63:0] img_size,
  output [127:0] sd_lba,      // drive n: [32n+31:32n]
  output  [3:0] sd_rd,
  output  [3:0] sd_wr,
  input   [3:0] sd_ack,
  input   [8:0] sd_buff_addr,
  input   [7:0] sd_dout,
  output [31:0] sd_din,       // drive n: [8n+7:8n]
  input         sd_dout_strobe,
  output        fdc_busy,
  // serial port (8251 I060), MiSTer UART; the modem lines are the HPS
  // UART's pins, active low like the 8251's
  output        uart_txd,
  input         uart_rxd,
  output        uart_rts_n,
  output        uart_dtr_n,
  input         uart_dsr_n,

  // OSD Load ROM: the MOS of the model being written (m256 = 0 TC-01, 1 256)
  input        rom_wr,
  input [13:0] rom_waddr,
  input  [7:0] rom_wdata,
  input        rom_8k,      // the loaded MOS is 8 KB: mirror it at 2000h
  input        rom2_wr,     // Load ROM 2: socket I024 (4000h-7FFFh), same address/data
  input        rom2_8k,
  input        rom2_fitted, // something was loaded into I024 (else: diagnostic only)

  input [31:0] joystick_0,
  input [31:0] joystick_1,
  input [15:0] joystick_analog_0,
  input [15:0] joystick_analog_1,

  input diagnostic,
  input border,           // TC-01: VDP border (taken at the end of a frame)
  input pal,              // TC-01: 1 = 50 Hz (taken at the end of a frame);
                          // 256: DIP 1, 625 lines (read by the MOS at boot)
  input [1:0] language,   // 256: DIP 3-4, 0 English, 1 ASCII, 2 German, 3 Spanish
  input analog,
  input m256,

  // TC-01 user port: the mouse (hps_io ps2_mouse)
  input [24:0] ps2_mouse,

  // TK02 80-column card on the Tatung Pipe (TC-01)
  input        tk02_en,
  input        tk02_m002,     // link M002: 1 = 525 lines / 60 Hz
  input        tk02_m003,     // link M003: 1 = automatic 80 columns
  input        tk02_m004,     // link M004: 1 = normal Einstein characters
  input        tk02_rom_wr,   // character ROM load
  input [12:0] tk02_rom_addr,
  input  [7:0] tk02_rom_data,
  output       tk02_ce_pix,   // clk_vid domain from here
  output       tk02_video,
  output       tk02_hsync,    // positive
  output       tk02_vsync,    // positive
  output       tk02_de,
  output       tk02_hblank,
  output       tk02_vblank,
  output       tk02_ram_wr,   // clk_sys: CPU write to the card's RAM
  output       vdp_wr,        // clk_sys: CPU write to the VDP
  output alpha_led        // Alpha Lock LED (port 22h toggles it)
);

wire [15:0] cpu_addr;
wire [7:0] cpu_dout;
wire iorq_n;
wire m1_n;
wire mreq_n;
wire rd_n;
wire wr_n;

wire io_en = ~iorq_n & m1_n;
wire rom_en = ~io_en && cpu_addr < 16'h8000 && ~I025a && ~rd_n;
wire ram_en = ~io_en;

// 256 DIP switches (MAME einst256 "DIPS"): S1 line standard (1 = 625 lines
// 50 Hz), S2 printer (0 = parallel), S3-4 language.
wire [3:0] DIPS = { language, 1'b0, pal };

// CPU data bus

wire [7:0] cpu_din =
  ~PSG_n & ~rd_n ? I030_dout :
  ~VDP_n & ~rd_n ? vdp_dout :
  ~I054c ? int_vect :
  ~KB_MSK_n & ~rd_n ? { kb_shift, kb_ctrl, kb_graph, 3'b100, ~joystick_1[4], ~joystick_0[4] } : // todo: add I036 (printer/fire)
  ~FDC_n & ~rd_n ? fdc_dout :
  ~ADC_n & ~rd_n ? (m256 ? padc_dout : adc_dout) :
  ~PIO & ~rd_n & m256 & ~cpu_addr[0] ? (cpu_addr[1] ? joy_port_b : joy_port_a) :
  ~PIO & ~rd_n & ~m256 ? pio_dout :
  ~PCI & ~rd_n ? usart_dout :
  tk02_dout_en ? tk02_dout :
  ~MB_n & ~rd_n & m256 ? { 2'b01, DIPS, ~I025a, kb_alpha } : // system status
  ctc_doe ? ctc_dout :
  rom_a ? rom_a_dout :
  rom_b ? rom_b_dout :
  ram_en ? ram_dout : 8'hff;

// interrupts
// see bottom left section of schematic: I055, I056 & I057

reg int_n;
reg I054c;
wire T148gs;
wire INA_n = m1_n | iorq_n;
wire [3:0] T75q;
wire [2:0] T148q;
wire [7:0] int_vect;
// /INT is the wired OR of the CTC (and PIO) and the I056 priority encoder's
// GS, a level, as on the board. It was set on a falling edge of either and
// cleared by any acknowledge, so a CTC request made while another interrupt
// was acknowledged was lost and the CTC stayed waiting for its acknowledge
// (Lazy Jones's music on CTC channel 3 never played).
always @(posedge clk_sys) begin
  I054c <= INA_n | T148gs;
  int_n <= reset | (ctc_int_n & T148gs);
end

// I057 (74LS75): transparent while I054c is high, holds during the interrupt
// acknowledge. A register that follows d while en is high: the same thing one
// clk_sys later, without a latch.
reg [3:0] T75q_r = 4'hf;
always @(posedge clk_sys) if (I054c) T75q_r <= { m256 ? vdp_int_n : 1'b1, adc_int_n, fire_int_n, kb_int_n };
assign T75q = T75q_r;

// priority encoder
T74148 T74148(
  .I({ 4'b1111, T75q[0], T75q[1], T75q[2], T75q[3] }),
  .EN(1'b0),
  .GS(T148gs),
  .Q(T148q)
);

T74244 T74244(
  .A({ 1'b0, T148q[0], T148q[1], T148q[2], 4'b0 }),
  .OE({ I054c, I054c }),
  .Y({
    int_vect[0], int_vect[1], int_vect[2], int_vect[3],
    int_vect[4], int_vect[5], int_vect[6], int_vect[7]
  })
);

// keyboard interrupt & mask

wire kb_int_n = I031a | I031b;

reg I031a, oldkb;
always @(posedge clk_sys) begin
  oldkb <= kb_down;
  if (reset | (~KB_MSK_n & ~rd_n)) I031a <= 1'b1;
  else if (oldkb ^ kb_down) I031a <= ~kb_down;
end

reg I031b; // kb int mask
always @(posedge clk_sys) begin
  if (reset) I031b <= 1'b1;
  else if (~wr_n & ~KB_MSK_n) I031b <= cpu_dout[0];
end

// fire interrupt & mask

reg fire_int_n = 1;
reg fire_int_mask = 1;
always @(posedge clk_sys) begin
  fire_int_n <= ~(joystick_0[4]|joystick_1[4]) | fire_int_mask | ~ctc_ieo;
  if (reset) begin
    fire_int_mask <= 1'b1;
    fire_int_n <= 1'b1;
  end
  else if (~wr_n & ~FIREINT_MSK_n) begin
    fire_int_mask <= cpu_dout[0];
  end
end

// adc interrupt & mask

reg adc_int_n = 1;
reg adc_int_mask = 1;
always @(posedge clk_sys) begin
  adc_int_n <= ((m256 ? padc_intr_n : adc_intr_n) | adc_int_mask) | ~ctc_ieo;
  if (reset) begin
    adc_int_mask <= 1'b1;
    adc_int_n <= 1'b1;
  end
  else if (~wr_n & ~ADC_MSK_n) begin
    adc_int_mask <= cpu_dout[0];
  end
end

// vdp interrupt for 256: mask at port 80h bit 0 (MAME evdpint_msk_w; the 256
// MOS writes 00h/02h there, and its IM2 table has the VDP handler at vector
// 0Eh). Port 80h is outside I026's decode (A7 = 1): decoded on its own.

wire EVDP_n = ~(io_en & cpu_addr[7:0] == 8'h80);

reg vdp_int_n = 1;
reg vdp_int_mask = 1;
always @(posedge clk_sys) begin
  vdp_int_n <= (v9938_int_n | vdp_int_mask);
  if (reset) begin
    vdp_int_mask <= 1'b1;
    vdp_int_n <= 1'b1;
  end
  else if (~wr_n & ~EVDP_n & m256) begin
    vdp_int_mask <= cpu_dout[0];
  end
end


// 2M clock & enable

reg clk_2m, clk_2m_l;
wire clk_en_2m = ~clk_2m_l & clk_2m;
always @(posedge clk_sys) begin
	clk_2m_l <= clk_2m;
	if (clk_en_4m) clk_2m <= ~clk_2m;
end

// CPU

t80s t80s(
  .RESET_n(~reset),
  .CLK(clk_sys),
  .CEN(clk_en_4m),
  .WAIT_n(1'b1),
  .INT_n(int_n),
  .NMI_n(1'b1),
  .BUSRQ_n(1'b1),
  .M1_n(m1_n),
  .MREQ_n(mreq_n),
  .IORQ_n(iorq_n),
  .RD_n(rd_n),
  .WR_n(wr_n),
  .RFSH_n(),
  .HALT_n(),
  .BUSAK_n(),
  .A(cpu_addr),
  .DI(cpu_din),
  .DO(cpu_dout)
);


// I/O enables

wire ADC_n, PIO, CTC_n, I026_Y4, FDC_n, PCI, VDP_n, PSG_n;
wire JR_n, MB_n, FIREINT_MSK_n, ROM_n, DRSEL_n, APH, ADC_MSK_n, KB_MSK_n;

x74138 I026(
  .G1(~(iorq_n|~m1_n)),
  .G2A(cpu_addr[6]),
  .G2B(cpu_addr[7]),
  .A(cpu_addr[5:3]),
  .Y({ ADC_n, PIO, CTC_n, I026_Y4, FDC_n, PCI, VDP_n, PSG_n })
);

x74138 I027(
  .G1(1'b1),
  .G2A(I026_Y4),
  .G2B(1'b0),
  .A(cpu_addr[2:0]),
  .Y({ JR_n, MB_n, FIREINT_MSK_n, ROM_n, DRSEL_n, APH, ADC_MSK_n, KB_MSK_n })
);

// ROM status toggler (I025a): every access to port 24h, read or write,
// toggles the ROM in and out (MAME rom_r / rom_w). On the board ROM_n clocks a
// flip-flop; here the end of the access is found on clk_sys.
//
// Alpha Lock (I025b): every access to port 22h toggles the Alpha Lock LED
// (MAME alpha_lock_r / alpha_lock_w; on at reset). Before, I025b toggled on
// port 24h with the ROM and was read back as system status bit 0, which is
// the Alpha Lock key (kb_alpha).

reg I025a, I025b;
reg old_rom_n, old_aph;
always @(posedge clk_sys) begin
  old_rom_n <= ROM_n;
  old_aph <= APH;
  if (reset) begin
    I025a <= 1'b0;
    I025b <= 1'b1;
  end
  else begin
    if (~old_rom_n & ROM_n) I025a <= ~I025a;
    if (~old_aph & APH) I025b <= ~I025b;
  end
end
assign alpha_led = I025b;

// Memories

wire [7:0] rom01, rom256;
wire [7:0] rom_a_dout = m256 ? rom256 : rom01;
wire [7:0] rom_b_dout;

wire rom_a = rom_en && ~I025a && ~cpu_addr[14];
wire rom_b = rom_en && ~I025a && cpu_addr[14] && (diagnostic | rom2_fitted);

// An 8 KB MOS (MOS 1.2 / 1.21, i023 a 2764) shows at 0000h and 2000h.
wire [13:0] rom_addr = { cpu_addr[13] & ~rom_8k, cpu_addr[12:0] };

rom #(.ROMFILE("roms/rom.mem"), .SIZE(16383)) I023(
  .clk(clk_sys),
  .cs(~rom_a),
  .addr(rom_addr),
  .q(rom01),
  .wr(rom_wr & ~m256),
  .waddr(rom_waddr),
  .wdata(rom_wdata)
);

rom #(.ROMFILE("roms/rom2.mem"), .SIZE(16383)) I008(
  .clk(clk_sys),
  .cs(~rom_a),
  .addr(rom_addr),
  .q(rom256),
  .wr(rom_wr & m256),
  .waddr(rom_waddr),
  .wdata(rom_wdata)
);

// Second socket (2764/27128, link M018): the diagnostic ROM, or Load ROM 2.
rom #(.ROMFILE("roms/diagnostic.mem"), .SIZE(16383)) I024(
  .clk(clk_sys),
  .cs(~rom_b),
  .addr({ cpu_addr[13] & ~rom2_8k, cpu_addr[12:0] }),
  .q(rom_b_dout),
  .wr(rom2_wr),
  .waddr(rom_waddr),
  .wdata(rom_wdata)
);

wire [7:0] ram_dout;

ram #(.ADDRWIDTH(16), .DATAWIDTH(8)) ram(
  .clk(clk_sys),
  .addr(cpu_addr),
  .din(cpu_dout),
  .q(ram_dout),
  .wr_n(wr_n),
  .ce_n(~ram_en)
);

wire [13:0] vdp18_vram_addr;
wire [16:0] v9938_vram_addr;
wire vdp18_vram_we;
wire v9938_vram_we_n;
wire [7:0] vdp18_vram_din;
wire [7:0] v9938_vram_din;
wire v9938_vram_oe_n;

wire [16:0] vram_addr = m256 ? v9938_vram_addr : { 3'd0, vdp18_vram_addr[13:0] };
wire [7:0] vram_din = m256 ? v9938_vram_din : vdp18_vram_din;
wire [7:0] vram_lo_dout, vram_hi_dout, vram_exp_dout;
wire v9938_vram_exp;              // V9938 expansion RAM access (R#45 MXC/MXS/MXD)
wire vram_exp = m256 & v9938_vram_exp;
// The V9938 reads its 128 KB as two 64 KB banks side by side (address bit
// 16 picks the bank): it takes the byte it addressed and, in G6 and G7, the
// other bank's byte at the same address as the second of a pair.
wire [15:0] v9938_vram_dbi = vram_exp ? {2{vram_exp_dout}} : {vram_hi_dout, vram_lo_dout};
wire vram_we = m256 ? v9938_vram_we_n : ~vdp18_vram_we;

wire [7:0] vdp18_vga_red;
wire [7:0] vdp18_vga_green;
wire [7:0] vdp18_vga_blue;
wire [5:0] v9938_vga_red;
wire [5:0] v9938_vga_green;
wire [5:0] v9938_vga_blue;
wire v9938_vga_hsync;
wire v9938_vga_vsync;
wire v9938_vga_hblank;
wire v9938_vga_vblank;
wire vdp18_vga_hsync;
wire vdp18_vga_vsync;
wire vdp18_vga_hblank;
wire vdp18_vga_vblank;
wire v9938_int_n;
wire v9938_dhclk;

// Sync to the mixer as positive pulses (both VDPs send active-low sync).
assign vga_red = m256 ? { v9938_vga_red, v9938_vga_red[5:4] } : vdp18_vga_red;
assign vga_green = m256 ? { v9938_vga_green, v9938_vga_green[5:4] } : vdp18_vga_green;
assign vga_blue = m256 ? { v9938_vga_blue, v9938_vga_blue[5:4] } : vdp18_vga_blue;
assign vga_hsync = m256 ? ~v9938_vga_hsync : ~vdp18_vga_hsync;
assign vga_vsync = m256 ? ~v9938_vga_vsync : ~vdp18_vga_vsync;
assign vga_hblank = m256 ? v9938_vga_hblank : vdp18_vga_hblank;
assign vga_vblank = m256 ? v9938_vga_vblank : vdp18_vga_vblank;

// Pixel enables: TMS9129 5.34 MHz (clk_sys / 4: every vdp18 pixel lasts four
// clk_sys, so any fixed phase takes each one once); V9938 its own dot enable,
// 10.74 MHz (512 dots per line in every mode, 256-dot modes doubled).
reg [1:0] pxcnt;
always @(posedge clk_sys) pxcnt <= pxcnt + 1'd1;
assign ce_pix = m256 ? v9938_dhclk : (pxcnt == 2'd3);

// 16k only for TC01 (bank 0), 128k for TSC256: banks 0 and 1, address bit 16
ram #(.ADDRWIDTH(16), .DATAWIDTH(8)) vram_lo(
  .clk(clk_sys),
  .addr(vram_addr[15:0]),
  .din(vram_din),
  .q(vram_lo_dout),
  .wr_n(vram_we | vram_exp | vram_addr[16]),
  .ce_n(1'b0)
);

ram #(.ADDRWIDTH(16), .DATAWIDTH(8)) vram_hi(
  .clk(clk_sys),
  .addr(vram_addr[15:0]),
  .din(vram_din),
  .q(vram_hi_dout),
  .wr_n(vram_we | vram_exp | ~vram_addr[16]),
  .ce_n(1'b0)
);

// The 256's further 64 KB, the V9938's expansion RAM (MAME: 192 KB VRAM).
ram #(.ADDRWIDTH(16), .DATAWIDTH(8)) vram_x(
  .clk(clk_sys),
  .addr(vram_addr[15:0]),
  .din(vram_din),
  .q(vram_exp_dout),
  .wr_n(vram_we | ~vram_exp),
  .ce_n(1'b0)
);

wire [7:0] vdp18_dout;
wire [7:0] v9938_dout;
wire [7:0] vdp_dout = m256 ? v9938_dout : vdp18_dout;


// VDP #1 (TC01): TMS9129, the 50 Hz part (MAME). Video standard and border
// change only at the end of a frame (vsync end, when the line counter has just
// gone back to the first line), so a frame never mixes two settings.

reg vdp18_pal = 1'b1, vdp18_border = 1'b0;
reg old_vdp18_vs;
always @(posedge clk_sys) begin
  old_vdp18_vs <= vdp18_vga_vsync;
  if (reset | (~old_vdp18_vs & vdp18_vga_vsync)) begin
    vdp18_pal <= pal;
    vdp18_border <= border;
  end
end

vdp18_core vdp18(
  .clk_i(clk_sys),
  .pal_i(vdp18_pal),
  .clk_en_10m7_i(clk_en_10_68m),
  .reset_n_i(~reset),

  .csr_n_i(VDP_n|rd_n),
  .csw_n_i(VDP_n|wr_n),
  .mode_i(cpu_addr[0]),
  .int_n_o(),
  .cd_i(cpu_dout),
  .cd_o(vdp18_dout),
  .cpu_busy_o(),

  .vram_we_o(vdp18_vram_we),
  .vram_a_o(vdp18_vram_addr),
  .vram_d_o(vdp18_vram_din),
  .vram_d_i(vram_lo_dout),

  .border_i(vdp18_border),
  .col_o(),
  .rgb_r_o(vdp18_vga_red),
  .rgb_g_o(vdp18_vga_green),
  .rgb_b_o(vdp18_vga_blue),
  .hsync_n_o(vdp18_vga_hsync),
  .vsync_n_o(vdp18_vga_vsync),
  .blank_n_o(),
  .hblank_o(vdp18_vga_hblank),
  .vblank_o(vdp18_vga_vblank),
  .comp_sync_n_o()
);

// VDP #2 (256)

reg v9938_req;
reg old_vdp_n;
wire v9938_ack;
reg v9938_cpu_wr;

always @(posedge clk_sys) begin
  old_vdp_n <= VDP_n;
  if (old_vdp_n & ~VDP_n) begin
    v9938_req <= 1'b1;
    if (~wr_n) v9938_cpu_wr <= 1'b1;
  end
  if (v9938_ack) begin
    v9938_req <= 1'b0;
    v9938_cpu_wr <= 1'b0;
  end
end

// 15 kHz output only (DISPRESO = 0): the MiSTer scandoubler makes 31 kHz.
// The VDP's own VGA mode drove the same blanking outputs a line apart and was
// doubled a second time by the mixer. NTSC_PAL_TYPE = 1: R#9 bit 1 picks 50
// or 60 Hz, as on the real chip (the MOS sets it from DIP 1).
VDP vdp9938(
  .CLK21M(clk_sys),
  .RESET(reset),
  .REQ(v9938_req & ~v9938_ack),
  .ACK(v9938_ack),
  .WRT(v9938_cpu_wr),
  .ADR(cpu_addr),
  .DBI(v9938_dout),
  .DBO(cpu_dout),
  .INT_N(v9938_int_n),

  .PRAMOE_N(v9938_vram_oe_n),
  .PRAMWE_N(v9938_vram_we_n),
  .PRAMADR(v9938_vram_addr),
  .PRAMEXP(v9938_vram_exp),
  .PRAMDBI(~v9938_vram_oe_n ? v9938_vram_dbi : 16'd0),
  .PRAMDBO(v9938_vram_din),

  .VDPSPEEDMODE(1'b0),
  .RATIOMODE(3'b000),
  .CENTERYJK_R25_N(1'b0),

  .PVIDEOR(v9938_vga_red),
  .PVIDEOG(v9938_vga_green),
  .PVIDEOB(v9938_vga_blue),
  .PVIDEODE(),
  .PVIDEOHS_N(v9938_vga_hsync),
  .PVIDEOVS_N(v9938_vga_vsync),
  .PVIDEOHB(v9938_vga_hblank),
  .PVIDEOVB(v9938_vga_vblank),
  .PVIDEOCS_N(),
  .PVIDEODHCLK(v9938_dhclk),
  .PVIDEODLCLK(),

  .DISPRESO(1'b0),
  .NTSC_PAL_TYPE(1'b1),
  .FORCED_V_MODE(1'b0),
  .LEGACY_VGA(1'b1)
);

// AUDIO

wire [7:0] I030_dout;

// Ports 00h/01h (any access) reset the PSG and the FDC (MAME reset_r /
// reset_w). Registered: the PSG takes it on asynchronous reset inputs, where
// a glitch of the combinational decode used to reset it at random.
reg soft_reset = 1'b0;
always @(posedge clk_sys) soft_reset <= ~((~PSG_n & ~cpu_addr[1]) | reset);

jt49_bus I030(
  .rst_n(soft_reset),
  .clk(clk_sys),
  .clk_en(clk_en_2m),
  .bdir(~(PSG_n|wr_n)),
  .bc1(~(PSG_n|cpu_addr[0])),
  .din(cpu_dout),
  .sel(1'b1),
  .dout(I030_dout),
  .sound(sound),
  .A(),
  .B(),
  .C(),
  .sample(),
  .IOA_in(8'hff),
  .IOA_out(kb_row),
  .IOB_in(kb_col),
  .IOB_out()
);

// CTC - Timer

wire [3:0] zc_to;
wire ctc_int_n;
wire ctc_doe;
wire [7:0] ctc_dout;
wire ctc_ieo;

wire zreti;
wire zspm1;

z80reti z80reti(
  .I_RESET(reset),
  .I_CLK(clk_sys),
  .I_CLKEN(clk_en_4m),
  .I_M1_n(m1_n),
  .I_MREQ_n(mreq_n),
  .I_IORQ_n(iorq_n),
  .I_D(cpu_din),      // opcode fetches: RETI (ED 4D) ends the CTC's service
  .O_RETI(zreti),
  .O_SPM1(zspm1)
);

z80ctc ctc(
  .I_RESET(reset),
  .I_CLK(clk_sys),
  .I_CLKEN(clk_en_4m),
  .I_A(cpu_addr[1:0]),
  .I_D(cpu_dout),
  .O_D(ctc_dout),
  .O_DOE(ctc_doe),
  .I_M1_n(m1_n),
  .I_CS_n(CTC_n),
  .I_WR_n(wr_n),
  .I_RD_n(rd_n),
  .I_SPM1(zspm1),
  .I_RETI(zreti),
  .O_INT_n(ctc_int_n),
  .I_IEI(kb_int_n),
  .O_IEO(ctc_ieo),
  .I_TI({ zc_to[2], {3{clk_2m}} }),
  .O_TO(zc_to)
);


// FDC - disk controller, two drives

wire [7:0] fdc_dout;

einstein_fdc fdc(
  .clk(clk_sys),
  .ce(clk_en_4m),
  .reset(~soft_reset),
  .io_en(~FDC_n),
  .drsel_wr(~DRSEL_n & ~wr_n),
  .rd(~rd_n),
  .wr(~wr_n),
  .addr(cpu_addr[1:0]),
  .din(cpu_dout),
  .dout(fdc_dout),
  .force_ready(diagnostic),
  .img_mounted(img_mounted),
  .img_readonly(img_readonly),
  .img_size(img_size),
  .sd_lba(sd_lba),
  .sd_rd(sd_rd),
  .sd_wr(sd_wr),
  .sd_ack(sd_ack),
  .sd_buff_addr(sd_buff_addr),
  .sd_buff_dout(sd_dout),
  .sd_buff_din(sd_din),
  .sd_buff_wr(sd_dout_strobe),
  .busy(fdc_busy)
);


// Serial port: uPD8251A I060 at 10h (data) / 11h (control), mirrored to 17h.
// TxC and RxC are CTC channels 0 and 1.
wire [7:0] usart_dout;
wire       usart_rts_n, usart_dtr_n;
i8251_async usart(
  .clk(clk_sys),
  .reset(reset),
  .cs(~PCI),
  .a0(cpu_addr[0]),
  .wr(~wr_n),
  .rd(~rd_n),
  .din(cpu_dout),
  .dout(usart_dout),
  .txc(zc_to[0]),
  .rxc(zc_to[1]),
  .txd(uart_txd),
  .rxd(uart_rxd),
  .rts_n(usart_rts_n),
  .dtr_n(usart_dtr_n),
  .cts_n(1'b0),
  .dsr_n(uart_dsr_n)
);
assign uart_rts_n = usart_rts_n;
assign uart_dtr_n = usart_dtr_n;

// TC-01 PIO (Z8420 I063) at 30h-33h: 30h data A, 31h control A, 32h data B,
// 33h control B (A0 = C/D, A1 = B/A). Port A is the Centronics data/strobe,
// port B the user port, where the mouse is (rtl/tc01_mouse.sv; with the mouse
// still its lines read high, as with nothing plugged in). No printer: port A's
// inputs float high. Its interrupts need a printer's ACK strobe, so it never
// requests one and passes IEI straight through.
wire [7:0] mouse_port;
tc01_mouse mouse(
  .clk(clk_sys),
  .reset(reset),
  .ps2_mouse(ps2_mouse),
  .port(mouse_port)
);

wire [7:0] pio_dout;
reg        old_pio_wr, old_pio_rd;
wire       pio_acc_wr = ~PIO & ~wr_n & ~m256;
wire       pio_acc_rd = ~PIO & ~rd_n & ~m256;
always @(posedge clk_sys) begin
  old_pio_wr <= pio_acc_wr;
  old_pio_rd <= pio_acc_rd;
end
z80pio pio(
  .clk(clk_sys),
  .reset(reset),
  .wr(pio_acc_wr & ~old_pio_wr),
  .rd(pio_acc_rd & ~old_pio_rd),
  .cd(cpu_addr[0]),
  .ba(cpu_addr[1]),
  .din(cpu_dout),
  .dout(pio_dout),
  .pa_i(8'hFF),
  .pb_i(mouse_port),
  .pa_o(),
  .pb_o(),
  .evt(2'b00),
  .iei(1'b1),
  .irq(),
  .ieo(),
  .ack(1'b0),
  .reti(1'b0),
  .vector(),
  .in_svc()
);

// 256 joystick ports (256 manual Appendix K; MAME porta_r/portb_r): no PIO,
// 30h and 32h read the two 9-pin joysticks, active low: b0 up, b1 down,
// b2 left, b3 right, b4 fire 1, b5 fire 2 (or printer PE/BUSY), b6 printer
// ERR/ACK (no printer: 1), b7 0. Writes (printer data) are ignored.
wire [7:0] joy_port_a = { 2'b01, ~joystick_0[5], ~joystick_0[4], ~joystick_0[0], ~joystick_0[1], ~joystick_0[2], ~joystick_0[3] };
wire [7:0] joy_port_b = { 2'b01, ~joystick_1[5], ~joystick_1[4], ~joystick_1[0], ~joystick_1[1], ~joystick_1[2], ~joystick_1[3] };

// 256 pseudo ADC at 38h (MAME pseudo_adc_r/w): a write selects the axis
// (4 = L/R joystick 2, 5 = F/B joystick 2, 6 = L/R joystick 1, 7 = F/B
// joystick 1) and raises the ADC interrupt; a read clears it and returns
// 7Fh centre, 00h left/down, FFh right/up.
reg  [7:0] padc_sel;
reg        padc_intr_n = 1;
reg        old_adc_n;
always @(posedge clk_sys) begin
  old_adc_n <= ADC_n;
  if (reset) begin
    padc_sel <= 8'd0;
    padc_intr_n <= 1'b1;
  end else if (old_adc_n & ~ADC_n) begin
    if (~wr_n) begin
      padc_sel <= cpu_dout;
      padc_intr_n <= 1'b0;
    end else if (~rd_n)
      padc_intr_n <= 1'b1;
  end
end
wire [31:0] padc_joy = padc_sel[1] ? joystick_0 : joystick_1;
wire [7:0] padc_dout =
  (padc_sel[2] & ~padc_sel[0]) ? (padc_joy[0] & ~padc_joy[1] ? 8'hFF : padc_joy[1] & ~padc_joy[0] ? 8'h00 : 8'h7F) :
  (padc_sel[2] &  padc_sel[0]) ? (padc_joy[3] & ~padc_joy[2] ? 8'hFF : padc_joy[2] & ~padc_joy[3] ? 8'h00 : 8'h7F) :
  8'h7F;

// ADC

wire [7:0] adc_dout;
wire adc_intr_n;

wire [3:0] dj1 = { joystick_0[2], joystick_0[3], joystick_0[1], joystick_0[0] };
wire [3:0] dj2 = { joystick_1[2], joystick_1[3], joystick_1[1], joystick_1[0] };

ADC0844 adc(
  .clk(clk_sys),
  .ma(cpu_dout[3:0]),
  .db(adc_dout),
  .rd_n(rd_n),
  .wr_n(wr_n),
  .cs_n(ADC_n),
  .intr_n(adc_intr_n),
  .ch1(joystick_analog_0[7:0]+127),
  .ch2(255-(joystick_analog_0[15:8]+127)),
  .ch3(joystick_analog_1[7:0]+127),
  .ch4(255-(joystick_analog_1[15:8]+127)),
  .analog(analog),
  .dj1(dj1),
  .dj2(dj2)
);

// TK02 80-column card on the Tatung Pipe (TC-01 only): 40h-4Fh.
wire [7:0] tk02_dout;
wire       tk02_dout_en;
tk02 tk02(
  .clk_sys(clk_sys),
  .clk_vid(clk_vid),
  .reset(reset),
  .enable(tk02_en & ~m256),
  .io_en(io_en),
  .cpu_addr(cpu_addr),
  .cpu_din(cpu_dout),
  .cpu_rd_n(rd_n),
  .cpu_wr_n(wr_n),
  .cpu_dout(tk02_dout),
  .dout_en(tk02_dout_en),
  .m002(tk02_m002),
  .m003(tk02_m003),
  .m004(tk02_m004),
  .rom_wr(tk02_rom_wr),
  .rom_addr(tk02_rom_addr),
  .rom_data(tk02_rom_data),
  .ram_wr(tk02_ram_wr),
  .ce_pix(tk02_ce_pix),
  .video(tk02_video),
  .hsync(tk02_hsync),
  .vsync(tk02_vsync),
  .de(tk02_de),
  .hblank(tk02_hblank),
  .vblank(tk02_vblank)
);

assign vdp_wr = ~VDP_n & ~wr_n;

endmodule
