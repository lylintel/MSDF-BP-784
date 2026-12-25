`timescale 1ns/1ps
module bp_train #(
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
    localparam integer LAST = SECOND > 0 ? SECOND : HIDDEN;
    localparam integer FIRST_SIZE = (INPUTS+1)*HIDDEN;
    localparam integer FINAL_BASE = FIRST_SIZE + (HIDDEN+1)*SECOND;
    localparam integer TOTAL = FINAL_BASE + (LAST+1)*OUTPUTS;
    localparam [2:0] IDLE=0, FORWARD1=1, FORWARD2=2, PREDICT=3, BACK_OUT=4, BACK_MID=5, COMMIT=6;
    reg [2:0] phase;
    reg [4:0] tick;
    reg training;
    reg [9*INPUTS-1:0] features;
    reg [OUTPUTS-1:0] labels;
    wire [9*TOTAL-1:0] snapshot;
    wire [9*HIDDEN-1:0] hidden_act, hidden_error, hidden_delta;
    wire [9*LAST-1:0] last_act, last_error, last_delta;
    wire [9*OUTPUTS-1:0] output_delta;
    wire [HIDDEN-1:0] hidden_linear;
    wire [LAST-1:0] last_linear;
    wire [OUTPUTS-1:0] output_linear;
    wire writing = load && phase == IDLE && !reset;
    wire update = phase == COMMIT && !reset;
    assign ready = phase == IDLE && !reset && !load;

    always @(posedge clk) begin
        done <= 0;
        if (reset) begin
            phase <= IDLE;
            tick <= 0;
        end else if (phase == IDLE) begin
            if (start && ready) begin
                features <= sample;
                labels <= target;
                training <= train;
                phase <= FORWARD1;
            end
        end else if (tick == (phase == COMMIT ? 19+LR_SHIFT : 20)) begin
            tick <= 0;
            case (phase)
                FORWARD1: phase <= SECOND > 0 ? FORWARD2 : PREDICT;
                FORWARD2: phase <= PREDICT;
                PREDICT: begin
                    phase <= training ? BACK_OUT : IDLE;
                    done <= !training;
                end
                BACK_OUT: phase <= SECOND > 0 ? BACK_MID : COMMIT;
                BACK_MID: phase <= COMMIT;
                COMMIT: begin
                    phase <= IDLE;
                    done <= 1;
                end
                default: phase <= IDLE;
            endcase
        end else tick <= tick + 1'b1;
    end

    for (genvar index=0; index<OUTPUTS; index=index+1) begin : loss
        assign output_delta[9*index+:9] = output_linear[index] ?
            (labels[index] ? 9'd128 : 9'd0) - scores[9*index+:9] : 9'd0;
    end
    for (genvar index=0; index<LAST; index=index+1) begin : last_derivative
        assign last_delta[9*index+:9] = last_linear[index] ? last_error[9*index+:9] : 9'd0;
    end

    bp_layer #(.INPUTS(INPUTS),.OUTPUTS(HIDDEN),.FIRST(1),.LR_SHIFT(LR_SHIFT)) first_layer (
        .clk(clk),.reset(reset),.load(writing),.address(address),.load_word(load_word),
        .forward(phase==FORWARD1),.backward(1'b0),.update(update),.tick(tick),
        .features(features),.delta(hidden_delta),.activation(hidden_act),.linear(hidden_linear),
        .feedback(),.parameters_out(snapshot[0+:9*FIRST_SIZE])
    );
    if (SECOND > 0) begin : two_hidden
        bp_layer #(.INPUTS(HIDDEN),.OUTPUTS(SECOND),.BASE(FIRST_SIZE),.LR_SHIFT(LR_SHIFT)) middle_layer (
            .clk(clk),.reset(reset),.load(writing),.address(address),.load_word(load_word),
            .forward(phase==FORWARD2),.backward(phase==BACK_MID),.update(update),.tick(tick),
            .features(hidden_act),.delta(last_delta),.activation(last_act),.linear(last_linear),
            .feedback(hidden_error),.parameters_out(snapshot[9*FIRST_SIZE+:9*(FINAL_BASE-FIRST_SIZE)])
        );
        for (genvar index=0; index<HIDDEN; index=index+1) begin : first_derivative
            assign hidden_delta[9*index+:9] = hidden_linear[index] ? hidden_error[9*index+:9] : 9'd0;
        end
    end else begin : one_hidden
        assign last_act = hidden_act;
        assign last_linear = hidden_linear;
        assign hidden_delta = last_delta;
    end
    bp_layer #(.INPUTS(LAST),.OUTPUTS(OUTPUTS),.BASE(FINAL_BASE),.LR_SHIFT(LR_SHIFT)) output_layer (
        .clk(clk),.reset(reset),.load(writing),.address(address),.load_word(load_word),
        .forward(phase==PREDICT),.backward(phase==BACK_OUT),.update(update),.tick(tick),
        .features(last_act),.delta(output_delta),.activation(scores),.linear(output_linear),
        .feedback(last_error),.parameters_out(snapshot[9*FINAL_BASE+:9*(TOTAL-FINAL_BASE)])
    );
endmodule