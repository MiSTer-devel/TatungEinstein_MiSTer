// A mouse on the TC-01's user port (PIO port B), as the NEOS / Contriver
// mice sold for the Einstein worked in joystick mode: an Atari-pinout DE9
// with the four direction lines and two buttons, active low.
//   b0 up, b1 down, b2 left, b3 right, b4 left button, b5 right button
// (Emsoft's Mouse Art, MOUSE.COM, reads port 32h this way: a held direction
// line moves its cursor continuously, one pixel per few reads.)
//
// The MiSTer's PS/2 mouse (hps_io ps2_mouse) gives relative counts. They are
// added to an accumulator per axis, and a direction line is held low while
// its accumulator is not zero, the accumulator draining by one count every
// DRAIN_CLKS clk_sys. So a short movement gives a short press and a long one
// a long press, and the pointer stops soon after the mouse does (the
// accumulator is clamped to +-LIMIT counts).
//
// A button press is held on the port for at least BTN_MIN clk_sys, so a click
// shorter than a program's polling loop (a KVM's click is a few ms, a finger's
// about 100 ms) is still seen.

module tc01_mouse #(
    parameter DRAIN_CLKS = 32'd32063,  // one count per 1.5 ms at 21.375 MHz
    parameter LIMIT      = 10'd200,    // 300 ms of travel at most
    parameter BTN_MIN    = 32'd1710000 // 80 ms at 21.375 MHz
) (
    input             clk,
    input             reset,
    input      [24:0] ps2_mouse,      // [24] toggles per packet; [23:16] dy, [15:8] dx, [5] dy sign, [4] dx sign, [1] right, [0] left
    output      [7:0] port            // active low, b7-b6 high
);

reg  signed [10:0] acc_x = 0, acc_y = 0;
reg  [31:0] drain = 0;
reg         old_stb = 0;

wire signed [10:0] dx = {{3{ps2_mouse[4]}}, ps2_mouse[15:8]};
wire signed [10:0] dy = {{3{ps2_mouse[5]}}, ps2_mouse[23:16]};

function signed [10:0] clamp(input signed [11:0] v);
    if (v > $signed({2'b00, LIMIT}))       clamp = $signed({1'b0, LIMIT});
    else if (v < -$signed({2'b00, LIMIT})) clamp = -$signed({1'b0, LIMIT});
    else                                   clamp = v[10:0];
endfunction

always @(posedge clk) begin
    reg signed [10:0] x, y;
    x = acc_x;
    y = acc_y;

    drain <= drain + 1'd1;
    if (drain >= DRAIN_CLKS - 1'd1) begin
        drain <= 0;
        if (x > 0) x = x - 1'd1; else if (x < 0) x = x + 1'd1;
        if (y > 0) y = y - 1'd1; else if (y < 0) y = y + 1'd1;
    end

    old_stb <= ps2_mouse[24];
    if (old_stb != ps2_mouse[24]) begin
        x = clamp({x[10], x} + {dx[10], dx});
        y = clamp({y[10], y} + {dy[10], dy});
    end

    if (reset) begin
        x = 0;
        y = 0;
    end
    acc_x <= x;
    acc_y <= y;
end

// Buttons: pressed while the PS/2 button is down, and for BTN_MIN after it
// went down.
reg  [31:0] btn_t[2];
reg   [1:0] old_btn = 0;
wire  [1:0] btn;
always @(posedge clk) begin
    old_btn <= ps2_mouse[1:0];
    for (int i = 0; i < 2; i++) begin
        if (ps2_mouse[i] & ~old_btn[i]) btn_t[i] <= BTN_MIN;
        else if (btn_t[i] != 0)         btn_t[i] <= btn_t[i] - 1'd1;
        if (reset)                      btn_t[i] <= 0;
    end
end
assign btn[0] = ps2_mouse[0] | (btn_t[0] != 0);
assign btn[1] = ps2_mouse[1] | (btn_t[1] != 0);

// PS/2: dx positive right, dy positive up.
assign port = {2'b11, ~btn[1], ~btn[0],
               ~(acc_x > 0), ~(acc_x < 0), ~(acc_y < 0), ~(acc_y > 0)};

endmodule
