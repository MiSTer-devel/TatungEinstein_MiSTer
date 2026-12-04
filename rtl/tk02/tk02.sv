// TK02 80 Column Monochrome Unit, for the TC-01's Tatung Pipe.
//
// After MAME's tk02.cpp (Dirk Best, Phill Harvey-Smith) and P. Harvey-Smith's
// trace of the board (80col.pdf, 2011):
//   40h-47h  2 KB display RAM (6116 IC2), read and write. The RAM's A0-A7 are
//            the CPU's A8-A15 and its A8-A10 the CPU's A0-A2 (IC13-IC15), so
//            OUT (C),r with B = column and C = 40h + n reaches byte n*256 + B.
//   48h      6845 address register (IC3), 49h its data (A0 = RS; mirrored at
//            4Ah/4Bh). R10-R15 read back (as the UM6845R gives them).
//   4Ch      status (IC12, read; mirrored to 4Fh): bit 3 link M001, bit 2
//            M002 (0 625 lines / 50 Hz, 1 525 / 60 Hz), bit 1 M003 (1 = the
//            MOS starts in 80 columns), bit 0 the 6845's display enable as
//            latched for the shift register. Bits 7-4 are not driven (1).
//   16 MHz crystal: the dot clock; the 6845 gets it / 8 (74LS293 IC10).
//   Character ROM (2764 IC4): {M004, RA3, code, RA2-RA0}; the shift register
//   (74LS165 IC5) is XORed with the cursor, both latched with the display
//   enable one character after the 6845 gave the address (IC18).
//
// The MOS (1.2 and later) finds the card by writing to 40h and reading it
// back, programs the 6845 from one of two tables (M002), and switches its
// output to the card on Ctrl-P (or at once with M003). It reads 4Ch to wait
// for the display enable before each RAM access.
//
// Clocks: the CPU side runs on clk_sys; the display on clk_vid, three times
// clk_sys from the same PLL (64.125 MHz on the TC-01), with a dot every fourth
// clk_vid: 16.03 MHz, the card's 16 MHz within 0.2 %. The clocks are related,
// so the few signals that cross need no synchroniser, only a register on each
// side: the timing analyser checks them as ordinary paths (one clk_vid).
//
// With enable = 0 the card is not there: nothing answers at 40h-4Fh (reads
// FFh) and the MOS finds no card.

module tk02 (
    input             clk_sys,
    input             clk_vid,
    input             reset,
    input             enable,

    input             io_en,       // I/O cycle (IORQ, not interrupt acknowledge)
    input      [15:0] cpu_addr,
    input       [7:0] cpu_din,
    input             cpu_rd_n,
    input             cpu_wr_n,
    output reg  [7:0] cpu_dout,
    output            dout_en,

    input             m002,        // 1 = 525 lines / 60 Hz
    input             m003,        // 1 = automatic 80 columns at start
    input             m004,        // 1 = normal Einstein character set

    // character ROM load (clk_sys)
    input             rom_wr,
    input      [12:0] rom_addr,
    input       [7:0] rom_data,

    output            ram_wr,      // a CPU write to the display RAM (for Display = Auto)

    // video, clk_vid domain; every signal changes on ce_pix only
    output            ce_pix,
    output reg        video = 1'b0,
    output reg        hsync = 1'b0,
    output reg        vsync = 1'b0,
    output reg        de = 1'b0,
    output reg        hblank = 1'b1,  // every line, as the scandoubler needs
    output reg        vblank = 1'b1   // changes with hblank's end
);

// ---------------------------------------------------------------- CPU side
wire sel     = enable & io_en & (cpu_addr[7:4] == 4'h4);
wire sel_ram = sel & ~cpu_addr[3];
wire sel_crt = sel &  cpu_addr[3] & ~cpu_addr[2];
wire sel_sts = sel &  cpu_addr[3] &  cpu_addr[2];
wire [10:0] cpu_ram_addr = {cpu_addr[2:0], cpu_addr[15:8]};

assign ram_wr  = sel_ram & ~cpu_wr_n;
assign dout_en = ~cpu_rd_n & (sel_ram | sel_crt | sel_sts);

// display enable as IC18 latches it, and the 6845's data register, read in
// clk_sys
reg de_sys = 1'b0;

wire [7:0] crtc_do;
reg  [7:0] crtc_do_v, crtc_do_s;
reg  [7:0] ram_cpu_q;
always @(*) begin
    if (sel_ram)      cpu_dout = ram_cpu_q;
    else if (sel_crt) cpu_dout = cpu_addr[0] ? crtc_do_s : 8'hFF;
    else              cpu_dout = {4'hF, 1'b1, m002, m003, de_sys};
end

// 6845 writes: taken once per I/O write in clk_sys and handed to clk_vid by
// a toggle.
reg       crtc_wr_tgl = 1'b0;
reg       crtc_rs = 1'b0;
reg [7:0] crtc_di = 8'd0;
always @(posedge clk_sys) begin
    reg old_wr;
    old_wr <= sel_crt & ~cpu_wr_n;
    if (~old_wr & sel_crt & ~cpu_wr_n) begin
        crtc_rs     <= cpu_addr[0];
        crtc_di     <= cpu_din;
        crtc_wr_tgl <= ~crtc_wr_tgl;
    end
end

// ---------------------------------------------------------------- memories
// Display RAM: port A the CPU (clk_sys), port B the 6845 (clk_vid). MAME
// starts it at FFh.
reg [7:0] ram [0:2047];
integer i;
initial for (i = 0; i < 2048; i = i + 1) ram[i] = 8'hFF;

always @(posedge clk_sys) begin
    if (sel_ram & ~cpu_wr_n) ram[cpu_ram_addr] <= cpu_din;
    ram_cpu_q <= ram[cpu_ram_addr];
end

wire [13:0] crtc_ma;
wire  [4:0] crtc_ra;
reg   [7:0] code;
always @(posedge clk_vid) code <= ram[crtc_ma[10:0]];

// Character ROM, loaded at start (boot2.rom) or from the OSD.
reg [7:0] rom [0:8191];
reg [7:0] rom_q;
always @(posedge clk_sys) if (rom_wr) rom[rom_addr] <= rom_data;
always @(posedge clk_vid) rom_q <= rom[{m004, crtc_ra[3], code, crtc_ra[2:0]}];

// ---------------------------------------------------------------- display
// Dot and character enables: 32 clk_vid per character, a dot every 4.
reg [4:0] cnt = 5'd0;
always @(posedge clk_vid) cnt <= cnt + 1'd1;
wire ce_dot  = cnt[1:0] == 2'd3;
wire ce_char = cnt == 5'd31;
assign ce_pix = ce_dot;

reg crtc_wr_d = 1'b0;
always @(posedge clk_vid) crtc_wr_d <= crtc_wr_tgl;
wire crtc_wr = crtc_wr_d ^ crtc_wr_tgl;

wire crtc_de, crtc_cursor, crtc_hs, crtc_vs, crtc_hde, crtc_vde;

um6845r crtc
(
    .CLOCK(clk_vid),
    .CLKEN(ce_char),
    .nRESET(~reset),
    .CRTC_TYPE(1'b0),

    // reads: DO follows the selected register (R14-R17; 0 for the others)
    .ENABLE(1'b1),
    .nCS(1'b0),
    .R_nW(~crtc_wr),
    .RS(crtc_wr ? crtc_rs : 1'b1),
    .DI(crtc_di),
    .DO(crtc_do),

    .VSYNC(crtc_vs),
    .HSYNC(crtc_hs),
    .DE(crtc_de),
    .HDE(crtc_hde),
    .VDE(crtc_vde),
    .FIELD(),
    .CURSOR(crtc_cursor),

    .MA(crtc_ma),
    .RA(crtc_ra)
);

// The 6845 moves to the next character on ce_char; its address has had 31
// clk_vid to go through the RAM and the ROM by the next ce_char, which loads
// the shift register and latches the display enable and cursor of that
// character (IC18), as on the board.
reg [7:0] shreg = 8'd0;
reg       de_l = 1'b0, cur_l = 1'b0, hde_l = 1'b0, vde_l = 1'b0;
always @(posedge clk_vid) begin
    if (ce_dot) begin
        if (ce_char) begin
            shreg <= rom_q;
            de_l  <= crtc_de;
            cur_l <= crtc_cursor;
            hde_l <= crtc_hde;
            vde_l <= crtc_vde;
        end else
            shreg <= {shreg[6:0], 1'b0};

        video <= (shreg[7] ^ cur_l) & de_l;
        de    <= de_l;
        hblank <= ~hde_l;
        vblank <= ~vde_l;
        hsync <= crtc_hs;
        vsync <= crtc_vs;
    end
end

always @(posedge clk_vid) crtc_do_v <= crtc_do;
always @(posedge clk_sys) begin
    de_sys    <= de_l;
    crtc_do_s <= crtc_do_v;
end

endmodule
