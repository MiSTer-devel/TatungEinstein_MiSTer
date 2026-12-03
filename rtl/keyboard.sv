//
// HT1080Z for MiSTer Keyboard module
//
// Copyright (c) 2009-2011 Mike Stirling
// Copyright (c) 2015-2017 Sorgelig
//
// All rights reserved
//
// Redistribution and use in source and synthezised forms, with or without
// modification, are permitted provided that the following conditions are met:
//
// * Redistributions of source code must retain the above copyright notice,
//   this list of conditions and the following disclaimer.
//
// * Redistributions in synthesized form must reproduce the above copyright
//   notice, this list of conditions and the following disclaimer in the
//   documentation and/or other materials provided with the distribution.
//
// * Neither the name of the author nor the names of other contributors may
//   be used to endorse or promote products derived from this software without
//   specific prior written agreement from the author.
//
// * License is granted for non-commercial use only.  A fee may not be charged
//   for redistributions as source code or in synthesized/hardware form without
//   specific prior written agreement from the author.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
// AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO,
// THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE
// LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
// CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
// SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
// INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
// CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
// ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
// POSSIBILITY OF SUCH DAMAGE.
//
//
// PS/2 to Tatung Einstein keyboard matrix (service manual fig. 3.5; MAME
// tatung/einstein.cpp LINE0-7). The AY's port A drives the rows (addr, low
// = selected), port B reads the columns (kb_cols, low = pressed). SHIFT,
// CTRL and GRAPH are not in the matrix: port 20h bits 7, 6, 5 (modif).
//
//        b0     b1     b2     b3     b4     b5     b6     b7
//   r0  BREAK   -      F0     F7     ALPHA  ENTER  SPACE  ESC
//   r1  I      O      P      [ {    _ `    LF VT  | \    0 @
//   r2  K      L      ; +    : *    ] }    HT BS  9 )    F5
//   r3  , <    . >    / ?    8 (    DEL INS = -   ^ ~    F4
//   r4  7 '    6 &    5 %    4 $    3 #    2 "    1 !    F3
//   r5  U      Y      T      R      E      W      Q      F2
//   r6  J      H      G      F      D      S      A      F1
//   r7  M      N      B      V      C      X      Z      F6
//
// The codes are the MOS 1.2 key table's (unshifted, shifted); the key caps
// show [ { as ← ¼, _ ` as £ _, | \ as ‖ ½, ] } as → ¾, ^ ~ as ↑ ÷. LF/VT is
// the up/down cursor key (unshifted down), HT/BS the left/right one
// (unshifted right).
//
// layout 0, Einstein: each PC key presses the Einstein key in its place
// (PC [ is ¼←, ] is £_ ... as printed on the Einstein), the shifted symbols
// are the Einstein's (Shift+2 is ").
// layout 1, PC: each PC key types what is printed on it; the core presses
// the Einstein key that has that character and sets SHIFT as that key needs
// (Shift+2 is @, = is =, ' is ').
// In both, the arrow keys drive the two cursor keys with SHIFT set for them,
// whatever the PC's Shift keys are doing.

module keyboard
(
	input             reset,
	input             clk_sys,

	input      [10:0] ps2_key,		// [7:0] scancode, [8] extended, [9] pressed, [10] toggles

	input       [7:0] addr,			// AY port A: row selects, low = selected
	output reg  [7:0] kb_cols,		// AY port B: columns, low = pressed

	input             layout,		// 0 = Einstein (positional), 1 = PC (symbolic)

	output      [2:0] modif,		// { CTRL, GRAPH, SHIFT }, low = pressed
	output reg        press_btn = 0,
	output            alpha_key		// Alpha Lock key held (256 system status bit 0)
);

reg  [7:0] keys[7:0];
initial for (int i = 0; i < 8; i++) keys[i] = 8'hFF;

always @* begin
	kb_cols = 8'hFF;
	for (int i = 0; i < 8; i++) if (~addr[i]) kb_cols = kb_cols & keys[i];
end

assign alpha_key = ~keys[0][4];

// {valid, row, col, shift control}: shift control 0x = as the PC's Shift
// keys, 10 = SHIFT released, 11 = SHIFT pressed.
localparam [1:0] AS = 2'b00, SOFF = 2'b10, SON = 2'b11;
function [8:0] k(input [2:0] row, input [2:0] col, input [1:0] sh);
	k = { 1'b1, row, col, sh };
endfunction

// Einstein (positional) map, and the keys both layouts share.
function [8:0] pos(input [8:0] c);
	case (c)
		9'h00D, 9'h07E:  pos = k(0,0,AS);   // Tab, Scroll Lock: BREAK
		9'h001, 9'h009:  pos = k(0,2,AS);   // F9, F10: F0
		9'h083:          pos = k(0,3,AS);   // F7
		9'h058:          pos = k(0,4,AS);   // Caps Lock: ALPHA LOCK
		9'h05A, 9'h15A:  pos = k(0,5,AS);   // Enter, keypad Enter
		9'h029:          pos = k(0,6,AS);   // Space
		9'h076:          pos = k(0,7,AS);   // Esc

		9'h043:          pos = k(1,0,AS);   // I
		9'h044:          pos = k(1,1,AS);   // O
		9'h04D:          pos = k(1,2,AS);   // P
		9'h05B:          pos = k(1,3,AS);   // ]: ¼ ←
		9'h054:          pos = k(1,4,AS);   // [: £ _
		9'h172, 9'h072:  pos = k(1,5,SOFF); // Down: LF
		9'h175, 9'h075:  pos = k(1,5,SON);  // Up: VT
		9'h00A:          pos = k(1,6,AS);   // F8: ½ ‖
		9'h045:          pos = k(1,7,AS);   // 0

		9'h042:          pos = k(2,0,AS);   // K
		9'h04B:          pos = k(2,1,AS);   // L
		9'h04C:          pos = k(2,2,AS);   // ;
		9'h052:          pos = k(2,3,AS);   // ': * :
		9'h05D:          pos = k(2,4,AS);   // \: ¾ →
		9'h174, 9'h074:  pos = k(2,5,SOFF); // Right: HT
		9'h16B, 9'h06B:  pos = k(2,5,SON);  // Left: BS
		9'h046:          pos = k(2,6,AS);   // 9
		9'h003:          pos = k(2,7,AS);   // F5

		9'h041:          pos = k(3,0,AS);   // ,
		9'h049:          pos = k(3,1,AS);   // .
		9'h04A:          pos = k(3,2,AS);   // /
		9'h03E:          pos = k(3,3,AS);   // 8
		9'h066, 9'h171:  pos = k(3,4,AS);   // Backspace, Delete: DEL
		9'h170:          pos = k(3,4,SON);  // Insert: INS
		9'h04E:          pos = k(3,5,AS);   // -: - =
		9'h055, 9'h079:  pos = k(3,6,AS);   // =, keypad +: ÷ ↑
		9'h00C:          pos = k(3,7,AS);   // F4

		9'h03D:          pos = k(4,0,AS);   // 7
		9'h036:          pos = k(4,1,AS);   // 6
		9'h02E:          pos = k(4,2,AS);   // 5
		9'h025:          pos = k(4,3,AS);   // 4
		9'h026:          pos = k(4,4,AS);   // 3
		9'h01E:          pos = k(4,5,AS);   // 2
		9'h016:          pos = k(4,6,AS);   // 1
		9'h004:          pos = k(4,7,AS);   // F3

		9'h03C:          pos = k(5,0,AS);   // U
		9'h035:          pos = k(5,1,AS);   // Y
		9'h02C:          pos = k(5,2,AS);   // T
		9'h02D:          pos = k(5,3,AS);   // R
		9'h024:          pos = k(5,4,AS);   // E
		9'h01D:          pos = k(5,5,AS);   // W
		9'h015:          pos = k(5,6,AS);   // Q
		9'h006:          pos = k(5,7,AS);   // F2

		9'h03B:          pos = k(6,0,AS);   // J
		9'h033:          pos = k(6,1,AS);   // H
		9'h034:          pos = k(6,2,AS);   // G
		9'h02B:          pos = k(6,3,AS);   // F
		9'h023:          pos = k(6,4,AS);   // D
		9'h01B:          pos = k(6,5,AS);   // S
		9'h01C:          pos = k(6,6,AS);   // A
		9'h005:          pos = k(6,7,AS);   // F1

		9'h03A:          pos = k(7,0,AS);   // M
		9'h031:          pos = k(7,1,AS);   // N
		9'h032:          pos = k(7,2,AS);   // B
		9'h02A:          pos = k(7,3,AS);   // V
		9'h021:          pos = k(7,4,AS);   // C
		9'h022:          pos = k(7,5,AS);   // X
		9'h01A:          pos = k(7,6,AS);   // Z
		9'h00B:          pos = k(7,7,AS);   // F6
		default:         pos = 9'd0;
	endcase
endfunction

// PC (symbolic) map: the keys whose characters sit elsewhere on the
// Einstein, by the PC's Shift state s; the rest as pos().
function [8:0] sym(input [8:0] c, input s);
	case ({ c, s })
		{ 9'h00E, 1'b0 }: sym = k(1,4,SON);  // `
		{ 9'h00E, 1'b1 }: sym = k(3,6,SON);  // ~
		{ 9'h01E, 1'b1 }: sym = k(1,7,SON);  // @
		{ 9'h036, 1'b1 }: sym = k(3,6,SOFF); // ^
		{ 9'h03D, 1'b1 }: sym = k(4,1,SON);  // &
		{ 9'h03E, 1'b1 }: sym = k(2,3,SON);  // *
		{ 9'h046, 1'b1 }: sym = k(3,3,SON);  // (
		{ 9'h045, 1'b1 }: sym = k(2,6,SON);  // )
		{ 9'h04E, 1'b0 }: sym = k(3,5,SON);  // -
		{ 9'h04E, 1'b1 }: sym = k(1,4,SOFF); // _
		{ 9'h055, 1'b0 }: sym = k(3,5,SOFF); // =
		{ 9'h055, 1'b1 }: sym = k(2,2,SON);  // +
		{ 9'h054, 1'b0 }: sym = k(1,3,AS);   // [
		{ 9'h054, 1'b1 }: sym = k(1,3,AS);   // {
		{ 9'h05B, 1'b0 }: sym = k(2,4,AS);   // ]
		{ 9'h05B, 1'b1 }: sym = k(2,4,AS);   // }
		{ 9'h05D, 1'b0 }: sym = k(1,6,SON);  // \
		{ 9'h05D, 1'b1 }: sym = k(1,6,SOFF); // |
		{ 9'h04C, 1'b1 }: sym = k(2,3,SOFF); // :
		{ 9'h052, 1'b0 }: sym = k(4,0,SON);  // '
		{ 9'h052, 1'b1 }: sym = k(4,5,SON);  // "
		default:          sym = pos(c);
	endcase
endfunction

reg  [8:0] code;
reg        input_strobe = 0;
reg        lshift = 0, rshift = 0;
reg        graph = 0, ctrl = 0;
reg        ovr_on = 0, ovr_val = 0;     // SHIFT forced by the key ovr_code
reg  [8:0] ovr_code;

wire       pc_shift = lshift | rshift;
assign modif = { ~ctrl, ~graph, ~(ovr_on ? ovr_val : pc_shift) };

wire [8:0] m_down = layout ? sym(code, pc_shift) : pos(code);
// on release, clear every place the key may have pressed (its map can
// depend on the Shift state at the time it went down)
wire [8:0] m_up0  = pos(code);
wire [8:0] m_up1  = layout ? sym(code, 1'b0) : 9'd0;
wire [8:0] m_up2  = layout ? sym(code, 1'b1) : 9'd0;

always @(posedge clk_sys) begin
	reg old_reset;
	old_reset <= reset;

	if (~old_reset & reset) begin
		for (int i = 0; i < 8; i++) keys[i] <= 8'hFF;
		{ lshift, rshift, graph, ctrl, ovr_on } <= 0;
	end
	else if (input_strobe) begin
		case (code[7:0])
			8'h12: lshift <= press_btn;
			8'h59: rshift <= press_btn;
			8'h11: graph  <= press_btn;    // Alt (and AltGr): GRAPH
			8'h14: ctrl   <= press_btn;    // Ctrl (left and right)
			default: ;
		endcase

		if (press_btn) begin
			if (m_down[8]) begin
				keys[m_down[7:5]][m_down[4:2]] <= 1'b0;
				if (m_down[1]) begin
					ovr_on   <= 1'b1;
					ovr_val  <= m_down[0];
					ovr_code <= code;
				end
			end
		end
		else begin
			if (m_up0[8]) keys[m_up0[7:5]][m_up0[4:2]] <= 1'b1;
			if (m_up1[8]) keys[m_up1[7:5]][m_up1[4:2]] <= 1'b1;
			if (m_up2[8]) keys[m_up2[7:5]][m_up2[4:2]] <= 1'b1;
			if (ovr_on && ovr_code == code) ovr_on <= 1'b0;
		end
	end
end

always @(posedge clk_sys) begin
	reg old_state;

	input_strobe <= 0;
	old_state <= ps2_key[10];

	if (old_state != ps2_key[10]) begin
		press_btn <= ps2_key[9];
		code <= ps2_key[8:0];
		input_strobe <= 1;
	end
end

endmodule
