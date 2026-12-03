// Elaboration stub of Vectrex_MiSTer's vectrex entity (as patched, rtl/vectrex-trims.patch) for iverilog benches: the load ports are modelled
// (BIOS 8 KB, cartridge 64 KB, one-clock read latency as the VHDL), the beam draws a fixed square.
`timescale 1ns / 1ps
module vectrex (
    input clock, reset, pause, clk_en, bios_we, input [12:0] bios_waddr, input [7:0] bios_wdata, output reg [7:0] bios_q, output reg [7:0] cart_q,
    input bios_factory, boot_reset, input [32:0] timestamp,
    input cart_download, input [7:0] cart_data, input [24:0] cart_addr, input cart_wr,
    input [17:0] backup_addr, input [7:0] backup_data, input backup_wr, backup_req, output backup_ready, output [7:0] backup_q,
    input [2:0] eeprom_kind, score_kind, output flash_enabled, cart_busy, cart_changed, output [5:0] cart_sector,
    input speech_mode, input [1:0] speech_level, output signed [9:0] audio_out,
    input up_1, dn_1, lf_1, rt_1, input signed [7:0] pot_x_1, pot_y_1,
    input up_2, dn_2, lf_2, rt_2, input signed [7:0] pot_x_2, pot_y_2,
    output reg signed [19:0] beam_x, output reg signed [19:0] beam_y, output beam_on, output [7:0] beam_z, output reg beam_ce, output beam_zero_n,
    output t2_reload, output [15:0] t2_period
);
    reg [7:0] bios [0:8191];
    reg [7:0] cart [0:65535];
    always @(posedge clock) begin
        if (bios_we) bios[bios_waddr] <= bios_wdata;
        bios_q <= bios[bios_waddr];
        if (cart_download && cart_wr) cart[cart_addr[15:0]] <= cart_data;
        cart_q <= cart[cart_addr[15:0]];
    end
    // the beam: 12 MHz samples, a square of +-100000 traced edge by edge
    reg [1:0] ph = 0; reg [1:0] edge_ = 0; reg [1:0] e2 = 0;
    initial begin beam_x = -100000; beam_y = -100000; beam_ce = 0; end
    always @(posedge clock) begin
        beam_ce <= 1'b0;
        if (clk_en && !reset) begin
            e2 <= e2 + 1;
            if (e2[0]) begin
                beam_ce <= 1'b1;
                case (edge_)
                    0: begin beam_y <= beam_y + 100; if (beam_y >= 100000) edge_ <= 1; end
                    1: begin beam_x <= beam_x + 100; if (beam_x >= 100000) edge_ <= 2; end
                    2: begin beam_y <= beam_y - 100; if (beam_y <= -100000) edge_ <= 3; end
                    3: begin beam_x <= beam_x - 100; if (beam_x <= -100000) edge_ <= 0; end
                endcase
            end
        end
    end
    assign beam_on = 1'b1; assign beam_z = 8'h60; assign beam_zero_n = 1'b1;
    assign audio_out = 10'sd0; assign backup_ready = 0; assign backup_q = 0; assign flash_enabled = 0; assign cart_busy = 0; assign cart_changed = 0;
    assign cart_sector = 0; assign t2_period = 16'h7530;
    // the BIOS's frame: a Timer 2 load every 12 ms (vectrex_strokes.v ends a frame on it)
    reg t2r = 0; integer t2c = 0;
    always @(posedge clock) begin t2r <= 0; t2c = t2c + 1; if (t2c == 384000) begin t2c = 0; t2r <= 1; end end
    assign t2_reload = t2r;
endmodule
