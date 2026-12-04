// Einstein disk controller: WD1770 at ports 18h-1Bh, drive select / side latch
// at 23h (MAME tatung/einstein.cpp drsel_w; schematic I043).
//
//   18h R status   W command          23h W bit 0-3 drive 0-3 select
//   19h   track                          bit 4   side (1 = side 1)
//   1Ah   sector
//   1Bh   data
//
// Four drives (0: and 1: internal, 2: and 3: external, service manual 3.10),
// one WD1793 replica each: the CPU talks to the selected one, as the real
// machine's single WD1770 talks to the selected drive. The selects are one
// hot; the highest set bit wins, and with none set the CPU sees drive 0's
// replica, so the controller always answers. Each replica keeps its own
// track register (the real WD1770's is shared; the DOS seeks per drive).
//
// DS(1): a read matches the side as well as the sector number. Without it,
// double-sided images (Hyperball, Jump Mania) read the side 0 sector when
// side 1 was selected. On a single-sided image the side is ignored, as a
// single-sided drive ignores the side line: some protected loaders (Elite,
// Southern Belle, Dragon's Lair, Druid) select side 1 on single-sided disks.
//
// The "ready" input is the image being mounted, whatever is selected: the
// WD1770 has no READY pin, and the BIOS has always worked with this.
//
// After SVI328_MiSTer rtl/sv801/sv801.sv.
module einstein_fdc (
    input         clk,
    input         ce,             // 4 MHz
    input         reset,          // machine reset or the reset port (00h/01h)
    input         io_en,          // FDC_n decode (18h-1Fh)
    input         drsel_wr,       // write to 23h (level, CPU cycle)
    input         rd,
    input         wr,
    input   [1:0] addr,
    input   [7:0] din,
    output  [7:0] dout,
    input         force_ready,    // diagnostic ROM: drive 0 always ready
    // one set per drive, drive n at bit n (hps_io VD 0-3)
    input   [3:0] img_mounted,
    input         img_readonly,
    input  [63:0] img_size,
    output [127:0] sd_lba,        // drive n: [32n+31:32n]
    output  [3:0] sd_rd,
    output  [3:0] sd_wr,
    input   [3:0] sd_ack,
    input   [8:0] sd_buff_addr,
    input   [7:0] sd_buff_dout,
    output [31:0] sd_buff_din,    // drive n: [8n+7:8n]
    input         sd_buff_wr,
    output        busy            // a replica is executing a command
);

reg  [4:0] drsel = 5'd0;
reg  [3:0] fdd_ready = 4'b0000;
reg  [3:0] wp = 4'b0000;
wire [7:0] fdc_dout[4];
wire [3:0] fdc_busy;

wire [1:0] drv = drsel[3] ? 2'd3 : drsel[2] ? 2'd2 : drsel[1] ? 2'd1 : 2'd0;
assign dout = fdc_dout[drv];
assign busy = |fdc_busy;

always @(posedge clk) begin
    reg [3:0] old_mounted;

    old_mounted <= img_mounted;
    for (int i = 0; i < 4; i++) begin
        if (~old_mounted[i] & img_mounted[i]) begin
            fdd_ready[i] <= |img_size;
            wp[i]        <= img_readonly;
        end
    end

    if (reset) drsel <= 5'd0;
    else if (drsel_wr) drsel <= din[4:0];
end

genvar d;
generate
    for (d = 0; d < 4; d = d + 1) begin : drive
        wd1793 #(.RWMODE(1), .EDSK(1), .DS(1)) fdc
        (
            .clk_sys(clk),
            .ce(ce),
            .reset(reset),
            .io_en(io_en && drv == d),
            .rd(rd),
            .wr(wr),
            .addr(addr),
            .din(din),
            .dout(fdc_dout[d]),
            .drq(),
            .intrq(),
            .busy(fdc_busy[d]),
            .wp(wp[d]),
            .size_code(3'b100),
            .layout(1'b0),
            .side(drsel[4]),
            .ready(fdd_ready[d] | (force_ready && d == 0)),
            .prepare(),
            .img_mounted(img_mounted[d]),
            .img_size(img_size[19:0]),
            .sd_lba(sd_lba[32*d +: 32]),
            .sd_rd(sd_rd[d]),
            .sd_wr(sd_wr[d]),
            .sd_ack(sd_ack[d]),
            .sd_buff_addr(sd_buff_addr),
            .sd_buff_dout(sd_buff_dout),
            .sd_buff_din(sd_buff_din[8*d +: 8]),
            .sd_buff_wr(sd_buff_wr),
            .input_active(1'b0),
            .input_addr(20'd0),
            .input_data(8'd0),
            .input_wr(1'b0),
            .buff_din(8'd0),
            .buff_addr(),
            .buff_read()
        );
    end
endgenerate

endmodule
