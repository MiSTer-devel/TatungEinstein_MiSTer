// uPD8251A USART (Einstein I060, ports 10h data / 11h mode-command-status),
// asynchronous mode only, with real serial lines (MiSTer UART).
//
// TxC and RxC are the CTC's channel 0 and 1 ZC/TO outputs (MAME
// einstein.cpp zc_callback<0>/<1>; service manual: CTC CLK/TRG 2 MHz, so
// time constant 13 with factor 16 is 9600 baud). They arrive here as one
// clk pulse per TxC/RxC cycle.
//
//   mode (first write to 11h after reset or internal reset):
//     7-6 stop bits (01 1, 10 1.5, 11 2), 5 even parity, 4 parity enable,
//     3-2 character length (5 + n bits), 1-0 baud factor (01 x1, 10 x16,
//     11 x64; 00 = sync, not modelled: treated as x1)
//   command: 6 internal reset, 5 RTS, 4 error reset, 3 send break,
//     2 RxE, 1 DTR, 0 TxEN
//   status: 7 DSR, 6 SYNDET/BRKDET, 5 FE, 4 OE, 3 PE, 2 TxEMPTY, 1 RxRDY,
//     0 TxRDY
// Sources: NEC uPD8251A data sheet; MAME i8251.cpp.
module i8251_async
(
	input            clk,
	input            reset,
	input            cs,          // 10h-17h decode, held for the access
	input            a0,          // 0 data, 1 control/status
	input            wr,          // write strobe (level, with cs)
	input            rd,          // read strobe (level, with cs)
	input      [7:0] din,
	output     [7:0] dout,

	input            txc,         // one-clk pulses
	input            rxc,

	output reg       txd = 1,
	input            rxd,
	output           rts_n,
	output           dtr_n,
	input            cts_n,
	input            dsr_n
);

reg  [7:0] mode = 0, command = 0;
reg        mode_next = 1;

assign rts_n = ~command[5];
assign dtr_n = ~command[1];

// one event per access
reg  old_wr, old_rd;
wire wr_e = cs & wr & ~old_wr;
wire rd_e = cs & rd & ~old_rd;    // start of a read
wire rd_end = ~(cs & rd) & old_rd;
always @(posedge clk) begin
	old_wr <= cs & wr;
	old_rd <= cs & rd;
end

wire [3:0] nbits  = 4'd5 + mode[3:2];
wire [6:0] factor = mode[1:0] == 2'b11 ? 7'd64 : mode[1:0] == 2'b10 ? 7'd16 : 7'd1;

// ---------------------------------------------------------------- transmit
reg  [7:0] tx_buf;
reg        tx_full = 0;       // a byte waits in the buffer
reg  [11:0] tx_sh;            // start, data, parity, stop bits, LSB first
reg  [3:0] tx_left = 0;       // bits still to send
reg  [6:0] tx_div = 0;
wire       tx_busy = tx_left != 0;
wire       txrdy_st = ~tx_full;
// TxEMPTY: nothing in the shift register (a byte waiting in the buffer with
// the transmitter disabled still reads TxEMPTY; the diagnostic ROM checks 04h)
wire       txempty = ~tx_busy;

function [11:0] frame(input [7:0] d);
	reg [11:0] f;
	reg p;
	begin
		p = ^(d & ((8'd1 << nbits) - 8'd1)) ^ ~mode[5];   // even: xor, odd: xnor
		f = 12'hFFF;
		f[0] = 1'b0;
		for (int i = 0; i < 8; i++) if (i < nbits) f[1 + i] = d[i];
		if (mode[4]) f[1 + nbits] = p;
		frame = f;
	end
endfunction

// start, data, parity, stop bits; 1.5 stop bits are sent as 2
wire [3:0] tx_len = 4'd1 + nbits + mode[4] + (mode[7:6] == 2'b01 ? 4'd1 : 4'd2);

// ---------------------------------------------------------------- receive
reg  [1:0] rxd_s = 2'b11;
always @(posedge clk) rxd_s <= { rxd_s[0], rxd };
wire       rx_in = rxd_s[1];

reg  [7:0] rx_data = 0;
reg        rx_rdy = 0, oe = 0, fe = 0, pe = 0;
reg        rx_act = 0;
reg  [6:0] rx_div = 0;
reg  [3:0] rx_bit = 0;        // 0 start, 1..nbits data, then parity, stop
reg  [7:0] rx_sh;
reg        rx_par;

assign dout = a0 ? { ~dsr_n, 1'b0, fe, oe, pe, txempty, rx_rdy, txrdy_st } : rx_data;

always @(posedge clk) begin
	if (reset) begin
		mode_next <= 1;
		mode <= 0;
		command <= 0;
		tx_full <= 0;
		tx_left <= 0;
		txd <= 1;
		rx_rdy <= 0; oe <= 0; fe <= 0; pe <= 0; rx_act <= 0;
	end
	else begin
		// ---- CPU
		if (wr_e) begin
			if (~a0) begin
				tx_buf <= din;
				tx_full <= 1;
			end
			else if (mode_next) begin
				mode <= din;
				mode_next <= 0;
			end
			else begin
				command <= din;
				if (din[4]) { oe, fe, pe } <= 3'b000;
				if (din[6]) begin
					mode_next <= 1;
					command <= 0;
					tx_full <= 0;
				end
			end
		end
		if (rd_end & ~a0) rx_rdy <= 0;

		// ---- transmitter
		if (txc) begin
			if (tx_busy) begin
				if (tx_div == factor - 7'd1) begin
					tx_div <= 0;
					txd <= tx_sh[0];
					tx_sh <= { 1'b1, tx_sh[11:1] };
					tx_left <= tx_left - 4'd1;
				end
				else tx_div <= tx_div + 7'd1;
			end
			else if (tx_full & command[0] & ~cts_n) begin
				// the start bit goes out now; the last of tx_len shifts ends
				// the final stop bit
				tx_sh <= { 1'b1, frame(tx_buf) } >> 1;
				txd <= 1'b0;
				tx_left <= tx_len;
				tx_div <= 0;
				tx_full <= 0;
			end
			else txd <= ~command[3];   // idle mark, or send break
		end

		// ---- receiver
		if (rxc & command[2]) begin
			if (~rx_act) begin
				if (~rx_in) begin
					rx_act <= 1;
					rx_bit <= 0;
					// sample mid-bit: half a bit for the start bit
					rx_div <= factor == 7'd1 ? 7'd0 : factor[6:1];
				end
			end
			else if (rx_div != 0) rx_div <= rx_div - 7'd1;
			else begin
				rx_div <= factor - 7'd1;
				if (rx_bit == 0) begin
					if (rx_in) rx_act <= 0;   // false start
					rx_sh <= 0;
					rx_par <= ~mode[5];
				end
				else if (rx_bit <= nbits) begin
					rx_sh[rx_bit - 1] <= rx_in;
					rx_par <= rx_par ^ rx_in;
				end
				else if (mode[4] && rx_bit == nbits + 1) begin
					rx_par <= rx_par ^ rx_in;
				end
				else begin
					// first stop bit
					rx_act <= 0;
					rx_data <= rx_sh;
					if (rx_rdy) oe <= 1;
					rx_rdy <= 1;
					if (~rx_in) fe <= 1;
					if (mode[4] && rx_par) pe <= 1;
				end
				rx_bit <= rx_bit + 4'd1;
			end
		end
	end
end

endmodule
