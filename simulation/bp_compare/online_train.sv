`timescale 1ns/1ps
module online_train #(
    parameter integer INPUTS=10, HIDDEN=3, SECOND=0, OUTPUTS=1, LR_SHIFT=2
)(
    input wire clk, reset, load, start, train,
    input wire [15:0] address,
    input wire signed [8:0] load_word,
    input wire [9*INPUTS-1:0] sample,
    input wire [OUTPUTS-1:0] target,
    output wire [9*OUTPUTS-1:0] scores,
    output wire ready,
    output reg done
);
    localparam integer LAST = SECOND>0 ? SECOND : HIDDEN;
    localparam integer FIRST_SIZE = (INPUTS+1)*HIDDEN;
    localparam integer FINAL_BASE = FIRST_SIZE+(HIDDEN+1)*SECOND;
    localparam integer TOTAL = FINAL_BASE+(LAST+1)*OUTPUTS;
    localparam integer HACT = 7+3*$clog2(INPUTS);
    localparam integer LACT = HACT+(SECOND>0 ? 7+3*$clog2(HIDDEN) : 0);
    localparam integer OACT = LACT+7+3*$clog2(LAST);
    localparam integer OBACK = OACT+8;
    localparam integer LBACK = OBACK+7+3*$clog2(OUTPUTS);
    localparam integer HBACK = LBACK+(SECOND>0 ? 7+3*$clog2(LAST) : 0);
    localparam integer REPLAY = (SECOND>0 ? LBACK : OBACK)+21;
    localparam integer TRAIN_END = (HBACK>REPLAY ? HBACK : REPLAY)+19+LR_SHIFT;
    reg [7:0] tick;
    reg busy, training;
    reg [9*INPUTS-1:0] features;
    reg [OUTPUTS-1:0] labels;
    wire [9*TOTAL-1:0] snapshot;
    wire [INPUTS-1:0] input_p, input_n;
    wire [HIDDEN-1:0] hidden_p, hidden_n, hidden_linear, hidden_error_p, hidden_error_n;
    wire [LAST-1:0] last_p, last_n, last_linear, last_error_p, last_error_n;
    wire [OUTPUTS-1:0] score_p, score_n, output_linear, output_delta_p, output_delta_n;
    wire [HIDDEN-1:0] hidden_delta_p = hidden_error_p & hidden_linear;
    wire [HIDDEN-1:0] hidden_delta_n = hidden_error_n & hidden_linear;
    wire [LAST-1:0] last_delta_p = last_error_p & last_linear;
    wire [LAST-1:0] last_delta_n = last_error_n & last_linear;
    wire writing = load && !busy && !reset;
    assign ready = !busy && !reset && !load;
    always @(posedge clk) begin
        done <= 0;
        if (reset) begin
            busy <= 0;
            training <= 0;
            tick <= 0;
        end else if (!busy) begin
            if (start && ready) begin
                features <= sample;
                labels <= target;
                training <= train;
                busy <= 1;
                tick <= 0;
            end
        end else if (tick==(training ? TRAIN_END : OBACK-1)) begin
            done <= 1;
            busy <= 0;
        end else tick <= tick+1'b1;
    end
    for (genvar index=0; index<INPUTS; index=index+1) begin : encode
        wire signed [8:0] value = features[9*index+:9];
        wire [7:0] magnitude = value<0 ? -value : value;
        assign input_p[index] = tick<8 && magnitude[7-tick] && !value[8];
        assign input_n[index] = tick<8 && magnitude[7-tick] && value[8];
    end
    for (genvar index=0; index<OUTPUTS; index=index+1) begin : loss
        reg signed [8:0] score;
        reg [7:0] residual_p, residual_n;
        wire positive = score_p[index] && !score_n[index];
        wire negative = score_n[index] && !score_p[index];
        wire truth = tick==OACT && labels[index];
        wire enabled = busy && training && tick>=OBACK && tick<OBACK+8 && output_linear[index];
        always @(posedge clk) begin
            if (busy && tick>=OACT && tick<OBACK) begin
                score <= (tick==OACT ? 0 : 2*$signed(score))+positive-negative;
                residual_p <= {residual_p[6:0],negative || (truth && !positive)};
                residual_n <= {residual_n[6:0],positive && !truth};
            end
        end
        assign output_delta_p[index] = enabled && residual_p[7-(tick-OBACK)];
        assign output_delta_n[index] = enabled && residual_n[7-(tick-OBACK)];
        assign scores[9*index+:9] = score;
    end
    online_layer #(.INPUTS(INPUTS),.OUTPUTS(HIDDEN),.FIRST(1),.LR_SHIFT(LR_SHIFT),.FSTART(0),.BSTART(HBACK)) first_layer (
        .clk(clk),.reset(reset),.load(writing),.busy(busy),.training(training),.tick(tick),.address(address),.load_word(load_word),
        .feature_p(input_p),.feature_n(input_n),.delta_p(hidden_delta_p),.delta_n(hidden_delta_n),
        .act_p(hidden_p),.act_n(hidden_n),.linear(hidden_linear),.feedback_p(),.feedback_n(),
        .parameters_out(snapshot[0+:9*FIRST_SIZE])
    );
    if (SECOND>0) begin : two_hidden
        online_layer #(.INPUTS(HIDDEN),.OUTPUTS(SECOND),.BASE(FIRST_SIZE),.LR_SHIFT(LR_SHIFT),.FSTART(HACT),.BSTART(LBACK)) middle_layer (
            .clk(clk),.reset(reset),.load(writing),.busy(busy),.training(training),.tick(tick),.address(address),.load_word(load_word),
            .feature_p(hidden_p),.feature_n(hidden_n),.delta_p(last_delta_p),.delta_n(last_delta_n),
            .act_p(last_p),.act_n(last_n),.linear(last_linear),.feedback_p(hidden_error_p),.feedback_n(hidden_error_n),
            .parameters_out(snapshot[9*FIRST_SIZE+:9*(FINAL_BASE-FIRST_SIZE)])
        );
    end else begin : one_hidden
        assign last_p = hidden_p;
        assign last_n = hidden_n;
        assign last_linear = hidden_linear;
        assign hidden_error_p = last_error_p;
        assign hidden_error_n = last_error_n;
    end
    online_layer #(.INPUTS(LAST),.OUTPUTS(OUTPUTS),.BASE(FINAL_BASE),.LR_SHIFT(LR_SHIFT),.FSTART(LACT),.BSTART(OBACK)) output_layer (
        .clk(clk),.reset(reset),.load(writing),.busy(busy),.training(training),.tick(tick),.address(address),.load_word(load_word),
        .feature_p(last_p),.feature_n(last_n),.delta_p(output_delta_p),.delta_n(output_delta_n),
        .act_p(score_p),.act_n(score_n),.linear(output_linear),.feedback_p(last_error_p),.feedback_n(last_error_n),
        .parameters_out(snapshot[9*FINAL_BASE+:9*(TOTAL-FINAL_BASE)])
    );
endmodule