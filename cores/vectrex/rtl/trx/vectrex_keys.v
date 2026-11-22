// Vectrex core: the C64 joysticks and keyboard into the two Vectrex controllers (four buttons and an analog stick each). Written for TRX64U-MultiCore.
// C64 key index = col*8+row (1 = down); joyN[4:0] = fire, right, left, down, up (bit 0 up .. bit 4 fire), 1 = active.
// Player 1 is the joystick in C64 port 2 (port 1 with 'swap'); player 2 the other one.
//   stick: the joystick's directions, full deflection (+127 / -127; up and right positive); for player 1 also W A S D on the keyboard
//   buttons 1..4: player 1 keys 1 2 3 4 (and Z X C V); the joystick's fire is button 4 (fire in most games), SPACE too
//   player 2: keys F1 F3 F5 F7 are its buttons 1..4, its joystick's fire is button 4
// Unverified on hardware: the stick polarity (up/right positive) and which button a game wants for fire.
`timescale 1ns / 1ps
module vectrex_keys (
    input  wire [63:0] keys,
    input  wire [4:0]  joy1,
    input  wire [4:0]  joy2,
    input  wire        swap,
    input  wire [7:0]  pad1,             // USB pad of player 1 / 2 (b0 up, b1 down, b2 left, b3 right, b4..b7 buttons 1..4), OR-ed with the rest
    input  wire [7:0]  pad2,
    output wire [3:0]  btn1,             // player 1 buttons 1..4 (bit 0 = button 1), 1 = pressed
    output wire [3:0]  btn2,
    output wire [7:0]  pot_x1, pot_y1, pot_x2, pot_y2   // signed
);
    wire [4:0] ja = swap ? joy1 : joy2;   // player 1
    wire [4:0] jb = swap ? joy2 : joy1;   // player 2

    wire k_w = keys[9], k_a = keys[10], k_s = keys[13], k_d = keys[18];
    wire k_1 = keys[56], k_2 = keys[59], k_3 = keys[8], k_4 = keys[11];
    wire k_z = keys[12], k_x = keys[23], k_c = keys[20], k_v = keys[31];
    wire k_sp = keys[60];
    wire k_f1 = keys[4], k_f3 = keys[5], k_f5 = keys[6], k_f7 = keys[3];

    wire u1 = ja[0] | k_w | pad1[0], d1 = ja[1] | k_s | pad1[1], l1 = ja[2] | k_a | pad1[2], r1 = ja[3] | k_d | pad1[3];
    wire u2 = jb[0] | pad2[0], d2 = jb[1] | pad2[1], l2 = jb[2] | pad2[2], r2 = jb[3] | pad2[3];

    assign btn1 = {k_4 | k_v | ja[4] | k_sp, k_3 | k_c, k_2 | k_x, k_1 | k_z} | pad1[7:4];
    assign btn2 = {k_f7 | jb[4], k_f5, k_f3, k_f1} | pad2[7:4];

    function [7:0] axis(input pos, input neg);
        axis = (pos && !neg) ? 8'h7F : (neg && !pos) ? 8'h81 : 8'h00;
    endfunction
    assign pot_x1 = axis(r1, l1);
    assign pot_y1 = axis(u1, d1);
    assign pot_x2 = axis(r2, l2);
    assign pot_y2 = axis(u2, d2);
endmodule
