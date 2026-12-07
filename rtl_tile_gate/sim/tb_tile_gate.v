// tb_tile_gate.v
// T1 joint rule vs golden_decisions.txt, T2 exact counts, T3 cloud-only rule,
// T4 threshold edge, T5 back-to-back tiles (all tiles streamed with no gap).
`timescale 1ns / 1ps

module tb_tile_gate;

    // ---- EDIT THESE TWO PATHS (use forward slashes, even on Windows)
    parameter DATA_DIR  = "C:/path/to/labels";   // unzip reference_model/results/labels_hex.zip here
    parameter GOLD_FILE = "C:/path/to/golden_decisions.txt";   // reference_model/results/golden_decisions.txt
    parameter NT       = 200;
    parameter NPIX     = 65536;
    parameter THRESH   = 45876;

    reg         clk = 0, rst = 1;
    reg         in_valid = 0, in_last = 0;
    reg  [1:0]  in_label = 0;
    reg  [16:0] cfg_thresh = THRESH;
    reg         cfg_water_en = 1;

    wire [16:0] cloud_cnt, water_cnt;
    wire        decision, done, commit, drop, buf_sel;
    wire [7:0]  keep_total, drop_total;

    tile_gate dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_label(in_label), .in_last(in_last),
        .cfg_thresh(cfg_thresh), .cfg_water_en(cfg_water_en),
        .cloud_cnt(cloud_cnt), .water_cnt(water_cnt),
        .decision(decision), .done(done),
        .commit(commit), .drop(drop), .buf_sel(buf_sel),
        .keep_total(keep_total), .drop_total(drop_total)
    );

    always #5 clk = ~clk;   // 100 MHz

    reg  [1:0]  pix  [0:NPIX-1];      // one tile of labels
    reg  [3:0]  gold [0:NT-1];        // golden decisions from Python
    reg  [16:0] exp_cloud [0:NT+1];
    reg  [16:0] exp_water [0:NT+1];
    reg         exp_dec   [0:NT+1];

    integer t, p, chk, errors, cc, wc;
    reg [8*256-1:0] fname;

    // ---- checker: runs on every done pulse
    always @(negedge clk) begin
        if (done) begin
            if (cloud_cnt !== exp_cloud[chk] || water_cnt !== exp_water[chk] ||
                decision  !== exp_dec[chk]   || commit !== ~exp_dec[chk] ||
                drop      !==  exp_dec[chk]) begin
                errors = errors + 1;
                $display("FAIL tile %0d: got cloud=%0d water=%0d dec=%0d, expected cloud=%0d water=%0d dec=%0d",
                         chk, cloud_cnt, water_cnt, decision,
                         exp_cloud[chk], exp_water[chk], exp_dec[chk]);
            end
            chk = chk + 1;
        end
    end

    // ---- load one tile and work out what the DUT should report
    task load_tile(input integer idx, input integer water_on);
        integer i;
        begin
            $sformat(fname, "%0s/tile_%03d.hex", DATA_DIR, idx);
            $readmemh(fname, pix);
            cc = 0; wc = 0;
            for (i = 0; i < NPIX; i = i + 1) begin
                if (pix[i] == 2'd2) cc = cc + 1;
                if (pix[i] == 2'd1) wc = wc + 1;
            end
            exp_cloud[idx] = cc;
            exp_water[idx] = water_on ? wc : 0;
            exp_dec[idx]   = ((cc + (water_on ? wc : 0)) >= THRESH);
        end
    endtask

    // ---- stream the tile in pix[] one label per clock, no gaps
    task stream_tile;
        integer i;
        begin
            for (i = 0; i < NPIX; i = i + 1) begin
                @(negedge clk);
                in_valid = 1;
                in_label = pix[i];
                in_last  = (i == NPIX-1);
            end
        end
    endtask

    task finish_pass;
        begin
            @(negedge clk); in_valid = 0; in_last = 0;
            repeat (3) @(negedge clk);
        end
    endtask

    task reset_dut;
        begin
            rst = 1; repeat (3) @(negedge clk); rst = 0; chk = 0;
        end
    endtask

    integer gold_mismatch, i;

    initial begin
        errors = 0; chk = 0;
        $readmemh(GOLD_FILE, gold);

        // ===== T1 + T2 + T5: joint cloud + water rule, 200 real tiles back to back
        $display("T1/T2/T5: joint rule, %0d tiles, threshold %0d", NT, THRESH);
        cfg_water_en = 1; reset_dut;
        gold_mismatch = 0;
        for (t = 0; t < NT; t = t + 1) begin
            load_tile(t, 1);
            if (exp_dec[t] !== gold[t][0]) gold_mismatch = gold_mismatch + 1;
            stream_tile;
        end
        finish_pass;
        $display("  kept %0d, dropped %0d (expected dropped 66)", keep_total, drop_total);
        $display("  reference vs golden_decisions.txt mismatches: %0d", gold_mismatch);
        if (drop_total != 66 || gold_mismatch != 0) errors = errors + 1;

        // ===== T3: cloud-only rule
        $display("T3: cloud-only rule");
        cfg_water_en = 0; reset_dut;
        for (t = 0; t < NT; t = t + 1) begin
            load_tile(t, 0);
            stream_tile;
        end
        finish_pass;
        $display("  kept %0d, dropped %0d (expected dropped 55)", keep_total, drop_total);
        if (drop_total != 55) errors = errors + 1;

        // ===== T4: threshold edge (synthetic tiles)
        $display("T4: edge, %0d cloud pixels -> discard, %0d -> keep", THRESH, THRESH-1);
        cfg_water_en = 1; reset_dut;
        for (i = 0; i < NPIX; i = i + 1) pix[i] = (i < THRESH) ? 2'd2 : 2'd0;
        exp_cloud[0] = THRESH;   exp_water[0] = 0; exp_dec[0] = 1;
        stream_tile;
        for (i = 0; i < NPIX; i = i + 1) pix[i] = (i < THRESH-1) ? 2'd2 : 2'd0;
        exp_cloud[1] = THRESH-1; exp_water[1] = 0; exp_dec[1] = 0;
        stream_tile;
        finish_pass;

        if (errors == 0) $display("PASS: all tests passed (T1-T5)");
        else             $display("FAIL: %0d error(s)", errors);
        $finish;
    end

endmodule
