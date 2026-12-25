`timescale 1ns/1ps
module bp_layer #(
    parameter integer INPUTS = 10, OUTPUTS = 3, BASE = 0,
    parameter integer FIRST = 0, LR_SHIFT = 2
)(
    input wire clk, reset, load,
    input wire [15:0] address,
    input wire signed [8:0] load_word,
    input wire forward, backward, update,
    input wire [4:0] tick,
    input wire [9*INPUTS-1:0] features,
    input wire [9*OUTPUTS-1:0] delta,
    output wire [9*OUTPUTS-1:0] activation,
    output wire [OUTPUTS-1:0] linear,
    output wire [9*INPUTS-1:0] feedback,
    output wire [9*(INPUTS+1)*OUTPUTS-1:0] parameters_out
);
    localparam integer WEIGHTS = INPUTS * OUTPUTS;
    localparam integer STEP = 128 << LR_SHIFT;
    wire active = forward || backward || update;
    wire finish = tick == (update ? 19 + LR_SHIFT : 20);
    wire [WEIGHTS-1:0] positive, negative;

    function automatic signed [8:0] quantize(input signed [31:0] value, input integer shift);
        integer rounded;
        begin
            rounded = ((value < 0 ? -value : value) + (1 << (shift-1))) >>> shift;
            if (rounded > 128) rounded = 128;
            quantize = value < 0 ? -rounded : rounded;
        end
    endfunction

    function automatic [1:0] rails(input signed [8:0] word, input [4:0] index);
        reg [7:0] magnitude;
        begin
            magnitude = word < 0 ? -word : word;
            rails = 0;
            if (index < 8 && magnitude[7-index]) rails = word < 0 ? 2'b01 : 2'b10;
        end
    endfunction

    for (genvar row = 0; row < OUTPUTS; row = row + 1) begin : neurons
        reg signed [8:0] bias, output_word;
        reg gate;
        wire signed [8:0] error_word = delta[9*row+:9];
        assign activation[9*row+:9] = output_word;
        assign linear[row] = gate;
        assign parameters_out[9*(WEIGHTS+row)+:9] = bias;

        for (genvar column = 0; column < INPUTS; column = column + 1) begin : lanes
            localparam integer INDEX = row*INPUTS + column;
            reg signed [8:0] weight;
            wire signed [8:0] feature = features[9*column+:9];
            wire [1:0] left = rails(backward ? error_word : feature,
                                    update ? tick - (LR_SHIFT-1) : tick);
            wire [1:0] right = rails(update ? error_word : weight, tick);
            wire [1:0] addend = update ? rails(weight,tick) :
                                forward && column == 0 ? rails(bias,tick-1'b1) : 2'b00;
            MSDF_MUL_ADD #(.bit_width(16)) mac (
                .i_clk(clk), .i_rst(reset || !active || finish), .i_ena(active),
                .i_x_p(left[1]), .i_x_n(left[0]), .i_y_p(right[1]), .i_y_n(right[0]),
                .i_a_p(addend[1]), .i_a_n(addend[0]),
                .o_z_p(positive[INDEX]), .o_z_n(negative[INDEX])
            );
            reg signed [19:0] prefix;
            wire signed [20:0] next_prefix = 2*$signed(prefix) + $signed({1'b0,positive[INDEX]}) - $signed({1'b0,negative[INDEX]});
            always @(posedge clk) begin
                if (reset || !update || tick == 0) prefix <= 0;
                else prefix <= next_prefix;
                if (load && address == BASE+INDEX) weight <= load_word;
                else if (update && finish) weight <= quantize(next_prefix,7+LR_SHIFT);
            end
            assign parameters_out[9*INDEX+:9] = weight;
        end

        reg signed [23:0] sum;
        integer next_sum;
        always @* begin
            next_sum = 2*$signed(sum);
            for (integer index=0; index<INPUTS; index=index+1)
                next_sum = next_sum + positive[row*INPUTS+index] - negative[row*INPUTS+index];
        end
        always @(posedge clk) begin
            if (reset || !forward || tick == 0) sum <= 0;
            else sum <= next_sum;
            if (forward && finish) begin
                output_word <= next_sum <= 0 ? 0 : quantize(next_sum,7);
                gate <= next_sum > 0 && next_sum < 16384;
            end
            if (load && address == BASE+WEIGHTS+row) bias <= load_word;
            else if (update && finish)
                bias <= quantize($signed(bias)*STEP + $signed(error_word)*128,7+LR_SHIFT);
        end
    end

    if (FIRST) begin : input_layer
        assign feedback = 0;
    end else begin : return_path
        for (genvar column=0; column<INPUTS; column=column+1) begin : columns
            reg signed [23:0] sum;
            reg signed [8:0] gradient;
            integer next_sum;
            always @* begin
                next_sum = 2*$signed(sum);
                for (integer index=0; index<OUTPUTS; index=index+1)
                    next_sum = next_sum + positive[index*INPUTS+column] - negative[index*INPUTS+column];
            end
            always @(posedge clk) begin
                if (reset || !backward || tick == 0) sum <= 0;
                else sum <= next_sum;
                if (backward && finish) gradient <= quantize(next_sum,7);
            end
            assign feedback[9*column+:9] = gradient;
        end
    end
endmodule