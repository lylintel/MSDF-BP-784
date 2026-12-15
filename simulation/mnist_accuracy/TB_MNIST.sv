`timescale 1ns / 1ps

`ifdef BP784
`define IMAGE_BITS 784
`else
`define IMAGE_BITS 100
`endif
module bram_data_16x100(input clka, input ena, input [9:0] addra, output reg [`IMAGE_BITS-1:0] douta);
    always @(posedge clka) if (ena) begin
        if (addra[9:3] !== (TB_MNIST.image_frame % 100))
            $fatal(1, "Unexpected image address %0d, frame %0d", addra, TB_MNIST.image_frame);
        douta <= TB_MNIST.images[8 * TB_MNIST.image_index + addra[2:0]];
    end
endmodule

module bram_lable_16x100(input clka, input ena, input [6:0] addra, output reg [9:0] douta);
    always @(posedge clka) if (ena) begin
        if (addra !== (TB_MNIST.frame % 100)) $fatal(1, "Unexpected label address %0d", addra);
        douta <= TB_MNIST.training ? TB_MNIST.labels[TB_MNIST.sample_index] : 10'b0;
    end
endmodule

module TB_MNIST;
    parameter integer TRAIN_COUNT = 100;
    parameter integer TEST_COUNT = 10000;
    parameter integer EPOCHS = 1;
    parameter integer LR_SHIFT = 4;
    localparam integer TRAIN_STEPS = TRAIN_COUNT * EPOCHS;
    localparam integer TOTAL = TRAIN_COUNT + TEST_COUNT;
    reg clk = 0, reset = 1, frozen = 0;
    integer frame = 0;
    reg [`IMAGE_BITS-1:0] images [0:8*TOTAL-1];
    reg [9:0] labels [0:TOTAL-1];
    reg [15:0] hidden_bias [0:11], output_bias [0:9];
    integer results, digits = 0, best, ties, truth;
    integer hits = 0, tied = 0, samples = 0;
    longint signed scores [0:9];
    string phase;
    always #5 clk = ~clk;
`ifdef BP784
    localparam LAST_COUNT = 97, PREFETCH = 91, FIRST_NEXT = 93, DIGITS = 37;
    bp_784_12_10_test #(.LR_SHIFT(LR_SHIFT), .TRAIN_STEPS(TRAIN_STEPS)) dut (.i_clk(clk), .i_rst(reset));
    wire frame_reset = dut.frame_rst;
`else
    localparam LAST_COUNT = 92, PREFETCH = 86, FIRST_NEXT = 88, DIGITS = 39;
    bp_100_12_10_test dut (.i_clk(clk), .i_rst(reset));
    wire frame_reset = dut.rst;
`endif

    function automatic integer data_index(input integer position);
        if (position < TRAIN_STEPS) data_index = position % TRAIN_COUNT;
        else if (position == TRAIN_STEPS || position > TRAIN_STEPS + TOTAL) data_index = 0;
        else data_index = position - TRAIN_STEPS - 1;
    endfunction

    wire training = frame < TRAIN_STEPS;
    wire [31:0] sample_index = data_index(frame);
    wire [31:0] image_frame = frame + (dut.cnt >= PREFETCH);
    wire [31:0] image_index = data_index(image_frame);

    initial begin
        $readmemh("images.mem", images);
        $readmemh("labels.mem", labels);
        results = $fopen("predictions.csv", "w");
        if (!results) $fatal(1, "Cannot open predictions.csv");
        $fwrite(results, "phase,frame,index,label,predicted,ties");
        for (integer neuron = 0; neuron < 10; neuron++) $fwrite(results, ",score%0d", neuron);
        $fwrite(results, "\n");
        for (integer neuron = 0; neuron < 10; neuron++) scores[neuron] = 0;
        #100 reset = 0;
        wait (frame == TRAIN_STEPS && dut.cnt == 14);
        @(posedge clk);
        #1;
    `ifndef BP784
        force dut.i_weight_we = 1'b0;
        force dut.w2_write_enable = 1'b0;
        force dut.b1_bias_valid_p = 12'b0;
        force dut.b2_bias_valid_p = 10'b0;
    `endif
        for (integer neuron = 0; neuron < 12; neuron++)
            hidden_bias[neuron] = {dut.i_bias_h_p[neuron], dut.i_bias_h_n[neuron]};
        for (integer neuron = 0; neuron < 10; neuron++)
            output_bias[neuron] = {dut.i_bias_o_p[neuron], dut.i_bias_o_n[neuron]};
        frozen = 1;
        $display("FROZEN after %0d training updates", TRAIN_STEPS);
    end

    always @(posedge clk) if (!reset) begin
`ifdef BP784
        monitor_network();
`endif
        if (frozen && {dut.u_mem_weights_p.we, dut.u_mem_weights_n.we, dut.u_mem_weights_p2.we, dut.u_mem_weights_n2.we} !== 4'b0)
            $fatal(1, "Weight write during evaluation");
        if (dut.w1_forward_enable && dut.r_ena && !dut.r_rst) begin
            if (dut.i_x !== images[8 * data_index(frame + (dut.cnt >= FIRST_NEXT)) + dut.w1_read_addr] || $isunknown(dut.i_x))
                $fatal(1, "Image mismatch frame=%0d cnt=%0d", frame, dut.cnt);
        end
        if (!frame_reset && dut.w_output_dot !== 10'b0) begin
            if (dut.w_output_dot !== 10'h3ff || $isunknown({dut.w_output_y_p, dut.w_output_y_n}))
                $fatal(1, "Invalid output frame=%0d", frame);
            if (dut.i_t_p !== ((training && digits == 0) ? labels[sample_index] : 10'b0))
                $fatal(1, "Incorrect target or test label leakage frame=%0d", frame);
            for (integer neuron = 0; neuron < 10; neuron++)
                scores[neuron] = (scores[neuron] <<< 1) + dut.w_output_y_p[neuron] - dut.w_output_y_n[neuron];
            digits++;
        end
        if (dut.cnt == LAST_COUNT) begin
            if (digits != DIGITS || !$onehot(labels[sample_index]) || $isunknown(labels[sample_index]))
                $fatal(1, "Invalid digit count or label frame=%0d digits=%0d", frame, digits);
            if (!training) begin
                if (!frozen) $fatal(1, "Evaluation not frozen");
                for (integer neuron = 0; neuron < 12; neuron++)
                    if (hidden_bias[neuron] !== {dut.i_bias_h_p[neuron], dut.i_bias_h_n[neuron]}) $fatal(1, "B1 changed");
                for (integer neuron = 0; neuron < 10; neuron++)
                    if (output_bias[neuron] !== {dut.i_bias_o_p[neuron], dut.i_bias_o_n[neuron]}) $fatal(1, "B2 changed");
            end
            if (frame != TRAIN_STEPS) begin
                if (training) phase = "online";
                else if (sample_index < TRAIN_COUNT) phase = "train_frozen";
                else phase = "test_frozen";
                best = 0;
                ties = 1;
                for (integer neuron = 0; neuron < 10; neuron++) begin
                    if (labels[sample_index][neuron]) truth = neuron;
                    if (scores[neuron] < 0 || scores[neuron] > (64'sd1 <<< (digits - 1))) $fatal(1, "Output outside [0,1]");
                    if (scores[neuron] > scores[best]) begin
                        best = neuron;
                        ties = 1;
                    end else if (neuron != best && scores[neuron] == scores[best]) ties++;
                end
                samples++;
                if (best == truth) hits++;
                if (ties > 1) tied++;
`ifdef BP784
                write_metrics();
`endif
                $fwrite(results, "%s,%0d,%0d,%0d,%0d,%0d", phase, frame,
                    sample_index < TRAIN_COUNT ? sample_index : sample_index - TRAIN_COUNT, truth, best, ties);
                for (integer neuron = 0; neuron < 10; neuron++) $fwrite(results, ",%0d", scores[neuron]);
                $fwrite(results, "\n");
                if (samples % 100 == 0) $fflush(results);
                if (sample_index == TRAIN_COUNT - 1 || sample_index == TOTAL - 1) begin
                    $display("METRIC phase=%s frame=%0d correct=%0d total=%0d ties=%0d", phase, frame, hits, samples, tied);
                    hits = 0; samples = 0; tied = 0;
                end
            end
            if (frame == TRAIN_STEPS + TOTAL) begin
                $fclose(results);
                $display("MNIST_ACCURACY_PASS train=%0d epochs=%0d test=%0d digits=%0d", TRAIN_COUNT, EPOCHS, TEST_COUNT, digits);
                $finish;
            end
            digits = 0;
            for (integer neuron = 0; neuron < 10; neuron++) scores[neuron] = 0;
            frame <= frame + 1;
        end
    end
`ifdef BP784
    `include "monitor784.svh"
`endif
endmodule
`undef IMAGE_BITS