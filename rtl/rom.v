// ROM in block RAM, initialised from ROMFILE, with a write port for OSD
// Load ROM (hps_io ioctl). The CPU reads through port a; the loader writes
// through port b.
module rom #(
  parameter ROMFILE = "rom", SIZE = 8191
) (
  input clk,
  input [13:0] addr,
  output reg [7:0] q,
  input cs,

  input        wr,
  input [13:0] waddr,
  input  [7:0] wdata
);

reg [7:0] memory[SIZE:0];
initial $readmemh(ROMFILE, memory, 0, SIZE);

always @(posedge clk) begin
  if (wr) memory[waddr] <= wdata;
  if (~cs) q <= memory[addr];
end

endmodule
