`timescale 1ns / 1ps
// tile_gate.v
// Tile judge (counts + threshold rule) and gate control (commit/drop, buffer select)
// One pixel label per clock, decision 1 clock after the tile's last pixel.

module tile_gate (
    // clock and reset
    input  wire        clk,
    input  wire        rst,            // synchronous, active high

    // pixel label stream
    input  wire        in_valid,       // label present this clock
    input  wire [1:0]  in_label,       // 0 = land, 1 = water, 2 = cloud
    input  wire        in_last,        // last pixel of the tile

    // configuration (from PS later, plain inputs for now)
    input  wire [16:0] cfg_thresh,     // 45876 = 70% of 65536
    input  wire        cfg_water_en,   // 1 = water counts as useless

    // result of the last finished tile (held until next tile finishes)
    output reg  [16:0] cloud_cnt,
    output reg  [16:0] water_cnt,
    output reg         decision,       // 1 = discard, 0 = keep
    output reg         done,           // 1-clock pulse

    // gate control
    output reg         commit,         // 1-clock pulse on KEEP
    output reg         drop,           // 1-clock pulse on DISCARD
    output reg         buf_sel,        // 0 = buffer A, 1 = buffer B

    // running totals
    output reg  [7:0]  keep_total,
    output reg  [7:0]  drop_total
);

    // running counters for the tile currently streaming in
    reg  [16:0] cloud_acc;
    reg  [16:0] water_acc;

    // this pixel's contribution and the next counter values
    wire        is_cloud    = in_valid && (in_label == 2'd2);
    wire        is_water    = in_valid && (in_label == 2'd1) && cfg_water_en;
    wire [16:0] cloud_next  = cloud_acc + is_cloud;
    wire [16:0] water_next  = water_acc + is_water;
    wire [17:0] useless_sum = cloud_next + water_next;
    wire        discard_now = (useless_sum >= {1'b0, cfg_thresh});

    always @(posedge clk) begin
        if (rst) begin
            cloud_acc  <= 17'd0;
            water_acc  <= 17'd0;
            cloud_cnt  <= 17'd0;
            water_cnt  <= 17'd0;
            decision   <= 1'b0;
            done       <= 1'b0;
            commit     <= 1'b0;
            drop       <= 1'b0;
            buf_sel    <= 1'b0;
            keep_total <= 8'd0;
            drop_total <= 8'd0;
        end
        else begin
            // pulses last exactly one clock
            done   <= 1'b0;
            commit <= 1'b0;
            drop   <= 1'b0;

            if (in_valid && in_last) begin
                // end of tile: publish result, act on it, start fresh
                cloud_cnt <= cloud_next;
                water_cnt <= water_next;
                decision  <= discard_now;
                done      <= 1'b1;

                if (discard_now) begin
                    drop       <= 1'b1;               // shelf reused, tile overwritten
                    drop_total <= drop_total + 8'd1;
                end
                else begin
                    commit     <= 1'b1;               // shelf locked, next tile to other shelf
                    buf_sel    <= ~buf_sel;
                    keep_total <= keep_total + 8'd1;
                end

                cloud_acc <= 17'd0;
                water_acc <= 17'd0;
            end
            else if (in_valid) begin
                // middle of tile: keep counting
                cloud_acc <= cloud_next;
                water_acc <= water_next;
            end
            // no valid pixel: hold everything
        end
    end

endmodule
