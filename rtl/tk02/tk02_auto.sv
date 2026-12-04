// Display = Auto: show the screen the software writes its text to.
//
// From the SVI-328 core's sv806_auto.sv. On the real machine the TK02 drove
// its own monochrome monitor next to the colour one, so nothing chose between
// the two pictures. Here one output is shown, and Auto follows the software:
// a CPU write to the card's display RAM points at the 80-column screen, a
// write to the VDP (ports 08h-0Fh) at the colour one. The shown screen changes
// once the other one has been the last written for 2^HOLD clocks with no write
// to the shown one in between (0.39 s at 21.375 MHz), so software that writes
// to both can't make the picture flicker between them. The MOS writes to the
// card only after Ctrl-P (or at start with link M003), and to the VDP again
// after Ctrl-N / Ctrl-O; its card check at reset (one write to 40h) is
// followed by the 40-column screen at once.
//
// Starts on the VDP at reset, and stays there without the card.

module tk02_auto #(parameter HOLD = 23) (
    input      clk,
    input      reset,
    input      enable,      // the TK02 is fitted
    input      card_wr,     // CPU write to the card's display RAM (level)
    input      vdp_wr,      // CPU write to the VDP (level)
    output reg show80 = 1'b0
);

reg last80 = 1'b0, card_wr_r = 1'b0, vdp_wr_r = 1'b0;
reg [HOLD-1:0] hold = '0;

always @(posedge clk) begin
    card_wr_r <= card_wr;
    vdp_wr_r  <= vdp_wr;
    if (reset | ~enable) begin
        show80 <= 1'b0;
        last80 <= 1'b0;
        hold   <= '0;
    end else begin
        if (card_wr & ~card_wr_r)    last80 <= 1'b1;
        else if (vdp_wr & ~vdp_wr_r) last80 <= 1'b0;

        if (last80 == show80) hold <= '0;
        else if (&hold) begin
            show80 <= last80;
            hold   <= '0;
        end else hold <= hold + 1'd1;
    end
end

endmodule
