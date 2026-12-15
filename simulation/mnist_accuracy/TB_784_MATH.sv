`timescale 1ns / 1ps
module TB_784_MATH;
    reg clk = 0, reset = 1;
    always #5 clk = ~clk;
    integer cycle;
    wire [1:0] out_p, out_n, out_dot;
    wire back_p, back_n, back_dot;
    integer output_start = -1, back_start = -1;
    integer product = 0, bias = 0, feedback = 0;
    genvar lane;
    generate for (lane = 0; lane < 2; lane = lane + 1) begin : FORWARD
        output_neuron neuron (
            .i_clk(clk), .i_rst(reset), .i_ena(!reset),
            .i_hidden_y_p(cycle == 1 && lane == 0 ? 12'h800 : 12'b0), .i_hidden_y_n(12'b0),
            .i_weights_p(cycle == 1 ? 12'h800 : 12'b0), .i_weights_n(12'b0),
            .i_bias_p(lane == 1 && cycle == 2), .i_bias_n(1'b0),
            .o_final_p(out_p[lane]), .o_final_n(out_n[lane]), .o_final_dot(out_dot[lane])
        );
    end endgenerate
    hidden_error_calc_node backward (
        .i_clk(clk), .i_rst(reset), .i_calc_en(!reset), .i_mul_ena({10{!reset}}),
        .i_delta_o_p(10'b0), .i_delta_o_n(cycle == 1 ? 10'h200 : 10'b0),
        .i_weight_col_p(cycle == 1 ? 10'h200 : 10'b0), .i_weight_col_n(10'b0),
        .o_back_sum_p(back_p), .o_back_sum_n(back_n), .o_final_dot(back_dot)
    );
    wire [11:0] weight_p, weight_n, bias_p, bias_n;
    integer weights [0:11], biases [0:11];
    generate for (lane = 0; lane < 12; lane = lane + 1) begin : UPDATES
        localparam integer SHIFT = 2 + lane / 3;
        wire pos = lane % 3 == 0;
        wire neg = lane % 3 == 1;
        MSDF_MUL_ADD #(.bit_width(12)) update_weight (
            .i_clk(clk), .i_rst(reset), .i_ena(!reset),
            .i_x_p(pos && cycle == SHIFT), .i_x_n(neg && cycle == SHIFT),
            .i_y_p(cycle == 3), .i_y_n(1'b0), .i_a_p(cycle == 4), .i_a_n(1'b0),
            .o_z_p(weight_p[lane]), .o_z_n(weight_n[lane])
        );
        MSDF_ADD update_bias (
            .i_clk(clk), .i_rst(reset), .i_ena(!reset), .i_dot(!reset),
            .i_x_p(cycle == 2), .i_x_n(1'b0),
            .i_y_p(pos && cycle == SHIFT+1), .i_y_n(neg && cycle == SHIFT+1),
            .o_z_p(bias_p[lane]), .o_z_n(bias_n[lane])
        );
    end endgenerate
    initial begin
        for (integer index = 0; index < 12; index++) begin
            weights[index] = 0;
            biases[index] = 0;
        end
        repeat (2) @(negedge clk);
        reset = 0;
        for (cycle = 0; cycle < 32; cycle++) begin
            @(posedge clk); #1;
            if (&out_dot && output_start < 0) output_start = cycle;
            if (back_dot && back_start < 0) back_start = cycle;
            if (&out_dot && cycle < output_start+8) begin
                product = 2*product + out_p[0] - out_n[0];
                bias = 2*bias + out_p[1] - out_n[1];
            end
            if (back_dot && cycle < back_start+8) feedback = 2*feedback + back_p - back_n;
            for (integer index = 0; index < 12; index++) begin
                if (cycle >= 6 && cycle < 14) weights[index] = 2*weights[index] + weight_p[index] - weight_n[index];
                if (cycle >= 2 && cycle < 10) biases[index] = 2*biases[index] + bias_p[index] - bias_n[index];
            end
            @(negedge clk);
        end
        $display("FORWARD unit=%0d product=%0d bias=%0d BACK unit=%0d feedback=%0d", output_start, product, bias, back_start, feedback);
        for (integer index = 0; index < 12; index++) begin
            integer sign_value;
            sign_value = index % 3 == 0 ? 1 : index % 3 == 1 ? -1 : 0;
            $display("UPDATE shift=%0d sign=%0d weight=%0d bias=%0d", 2+index/3, sign_value, weights[index], biases[index]);
            if (weights[index] !== 32+sign_value*(8 >> (index/3)) || biases[index] !== 32+sign_value*(16 >> (index/3)))
                $fatal(1, "Update mismatch");
        end
        if (product !== 32 || bias !== 32 || feedback !== -32) $fatal(1, "Layer scaling mismatch");
        $display("MATH784_PASS");
        $finish;
    end
endmodule

module TB_784_HOLD;
    reg clk = 0, reset = 1, old_p = 0, old_n = 0;
    wire weight_p, weight_n, bias_p, bias_n;
    integer cycle, weight, bias;
    always #5 clk = ~clk;
    MSDF_MUL_ADD #(.bit_width(12)) update_weight (
        .i_clk(clk), .i_rst(reset), .i_ena(!reset),
        .i_x_p(1'b0), .i_x_n(1'b0), .i_y_p(cycle == 2), .i_y_n(1'b0),
        .i_a_p(old_p), .i_a_n(old_n), .o_z_p(weight_p), .o_z_n(weight_n));
    MSDF_ADD update_bias (
        .i_clk(clk), .i_rst(reset), .i_ena(!reset), .i_dot(cycle >= 2),
        .i_x_p(old_p), .i_x_n(old_n), .i_y_p(1'b0), .i_y_n(1'b0),
        .o_z_p(bias_p), .o_z_n(bias_n));
    initial begin
        for (integer word = -127; word <= 127; word++) begin
            @(negedge clk);
            reset = 1;
            weight = 0;
            bias = 0;
            for (cycle = 0; cycle < 14; cycle++) begin
                @(negedge clk);
                reset = 0;
                old_p = cycle >= 2 && cycle < 10 && word > 0 && ((word >> (9-cycle)) & 1);
                old_n = cycle >= 2 && cycle < 10 && word < 0 && (((-word) >> (9-cycle)) & 1);
                @(posedge clk); #1;
                if (cycle >= 6) weight = 2*weight + weight_p - weight_n;
                if (cycle >= 4 && cycle < 12) bias = 2*bias + bias_p - bias_n;
            end
            if (weight !== word || bias !== word) $fatal(1, "Zero gradient old=%0d weight=%0d bias=%0d", word, weight, bias);
        end
        $display("HOLD784_PASS words=255");
        $finish;
    end
endmodule