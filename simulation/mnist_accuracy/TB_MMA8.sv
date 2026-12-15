`timescale 1ns / 1ps
module TB_MMA8;
    reg clk = 0, reset = 1;
    integer cycle;
    wire [3:0] positive, negative, unit_flag, fraction_flag;
    wire [3:0] sum_p, sum_n, sum_dot;
    integer sums [0:3];
    integer sum_cycle = -1;
    integer unit_cycle, fraction_cycle;
    integer values [0:3];
    always #5 clk = ~clk;
    genvar instance_index;
    generate for (instance_index = 0; instance_index < 4; instance_index = instance_index + 1) begin : CASES
        localparam integer CASE_ID = instance_index;
        localparam [7:0] LANES = CASE_ID == 0 ? 8'h01 : CASE_ID == 1 ? 8'h00 : 8'hff;
        MSDF_MUL_ADD_8 arithmetic (
            .i_clk(clk), .i_rst(reset), .i_ena(!reset),
            .i_x_p(cycle == 1 ? LANES : 8'b0), .i_x_n(8'b0),
            .i_y_p(cycle == 1 ? (CASE_ID == 3 ? 8'h0f : LANES) : 8'b0),
            .i_y_n(cycle == 1 && CASE_ID == 3 ? 8'hf0 : 8'b0),
            .i_a_p(CASE_ID == 1 && cycle == 2), .i_a_n(1'b0),
            .o_z_p(positive[CASE_ID]), .o_z_n(negative[CASE_ID]),
            .o_unit(unit_flag[CASE_ID]), .o_frac(fraction_flag[CASE_ID]), .o_int()
        );
        MSDF_ADD first_level (
            .i_clk(clk), .i_rst(reset), .i_ena(unit_flag[CASE_ID]), .i_dot(fraction_flag[CASE_ID]),
            .i_x_p(positive[CASE_ID]), .i_x_n(negative[CASE_ID]), .i_y_p(1'b0), .i_y_n(1'b0),
            .o_z_p(sum_p[CASE_ID]), .o_z_n(sum_n[CASE_ID]), .o_dot(sum_dot[CASE_ID]), .o_valid()
        );
    end endgenerate
    initial begin
        unit_cycle = -1;
        fraction_cycle = -1;
        for (integer test = 0; test < 4; test++) begin
            values[test] = 0;
            sums[test] = 0;
        end
        repeat (2) @(negedge clk);
        reset = 0;
        for (cycle = 0; cycle < 28; cycle++) begin
            @(posedge clk); #1;
            if (unit_flag == 4'hf && unit_cycle < 0) unit_cycle = cycle;
            if (fraction_flag == 4'hf && fraction_cycle < 0) fraction_cycle = cycle;
            if (sum_dot == 4'hf && sum_cycle < 0) sum_cycle = cycle;
            if ((^{positive, negative, unit_flag, fraction_flag, sum_p, sum_n, sum_dot}) === 1'bx) $fatal(1, "Unknown MMA8 output");
            for (integer test = 0; test < 4; test++) begin
                values[test] = 2*values[test] + positive[test] - negative[test];
                sums[test] = 2*sums[test] + sum_p[test] - sum_n[test];
            end
            @(negedge clk);
        end
        $display("MMA8 start=%0d dot=%0d L1dot=%0d", unit_cycle, fraction_cycle, sum_cycle);
        if (unit_cycle != 8 || fraction_cycle != 10 || sum_cycle != 13) $fatal(1, "Alignment flags");
        for (integer test = 0; test < 4; test++) begin
            $display("case=%0d scaled128=%0d L1=%0d", test, values[test] >>> 10, sums[test] >>> 7);
            if (values[test] != ((test == 3 ? 0 : test == 2 ? 256 : 32) << 10) || values[test] != (sums[test] << 3))
                $fatal(1, "MMA8 or L1 numerical mismatch");
        end
        $display("MMA8_PASS");
        $finish;
    end
endmodule

module TB_HIDDEN784;
    reg clk = 0, reset = 1;
    reg [783:0] pixels, weights_p, weights_n;
    reg bias;
    wire result_p, result_n, dot;
    wire [7:0] saved_p, saved_n;
    integer start_cycle, result;
    always #5 clk = ~clk;
    hidden_neuron_784_input neuron (
        .i_clk(clk), .i_rst(reset), .i_ena(!reset), .i_inputs_p(pixels), .i_inputs_n(784'b0),
        .i_weights_p(weights_p), .i_weights_n(weights_n), .i_bias_p(bias), .i_bias_n(1'b0),
        .o_output_p(result_p), .o_output_n(result_n), .o_dot3(dot), .ah_p(saved_p), .ah_n(saved_n)
    );
    initial begin
        for (integer scenario = 0; scenario < 4; scenario++) begin
            @(negedge clk);
            reset = 1;
            start_cycle = -1;
            result = 0;
            for (integer cycle = 0; cycle < 46; cycle++) begin
                @(negedge clk);
                reset = 0;
                pixels = 0; weights_p = 0; weights_n = 0;
                pixels[0] = cycle == 1;
                pixels[783] = cycle == 1;
                weights_p[0] = cycle == 1 && (scenario == 0 || scenario == 2);
                weights_p[783] = cycle == 1 && scenario == 1;
                weights_n[783] = cycle == 1 && scenario == 2;
                bias = cycle == 2 && scenario >= 2;
                @(posedge clk); #1;
                if (dot && start_cycle < 0) start_cycle = cycle;
                if (dot && cycle < start_cycle+8) result = 2*result + result_p - result_n;
            end
            $display("HIDDEN case=%0d first=%0d result=%0d saved=%0d", scenario, start_cycle, result, int'(saved_p)-int'(saved_n));
            if (start_cycle != 32 || result !== 32 || int'(saved_p)-int'(saved_n) !== result)
                $fatal(1, "Hidden output timing, scaling or activation cache mismatch");
        end
        $display("HIDDEN784_PASS");
        $finish;
    end
endmodule