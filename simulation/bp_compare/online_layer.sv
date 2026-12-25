`timescale 1ns/1ps
module online_layer #(
    parameter integer INPUTS=10, OUTPUTS=3, BASE=0, FIRST=0, LR_SHIFT=2,
    parameter integer FSTART=0, BSTART=50
)(
    input wire clk, reset, load, busy, training,
    input wire [15:0] address,
    input wire signed [8:0] load_word,
    input wire [7:0] tick,
    input wire [INPUTS-1:0] feature_p, feature_n,
    input wire [OUTPUTS-1:0] delta_p, delta_n,
    output wire [OUTPUTS-1:0] act_p, act_n, linear,
    output wire [INPUTS-1:0] feedback_p, feedback_n,
    output wire [9*(INPUTS+1)*OUTPUTS-1:0] parameters_out
);
    localparam integer WEIGHTS = INPUTS*OUTPUTS;
    localparam integer ACT = FSTART+7+3*$clog2(INPUTS);
    localparam integer FEED = BSTART+7+3*$clog2(OUTPUTS);
    localparam integer UPDATE = BSTART+(FIRST ? 0 : 21);
    wire forward = busy && tick>=FSTART && tick<FSTART+20;
    wire backward = busy && training && !FIRST && tick>=BSTART && tick<BSTART+20;
    wire update = busy && training && tick>=UPDATE && tick<=UPDATE+19+LR_SHIFT;
    wire commit = update && tick==UPDATE+19+LR_SHIFT;
    wire active = forward || backward || update;
    wire collecting = busy && tick>=FSTART && tick<ACT+8;
    wire returning = busy && training && tick>=BSTART && tick<FEED+8;
    wire [7:0] step = tick-(update ? UPDATE : backward ? BSTART : FSTART);
    wire [7:0] sample_index = step-(LR_SHIFT-1);
    wire [WEIGHTS-1:0] positive, negative;
    reg [7:0] history_p [0:INPUTS-1], history_n [0:INPUTS-1];
    wire [INPUTS-1:0] replay_p, replay_n;

    function automatic [1:0] rails(input signed [8:0] word, input [7:0] position);
        reg [7:0] magnitude;
        begin
            magnitude = word<0 ? -word : word;
            rails = position<8 && magnitude[7-position] ? (word<0 ? 2'b01 : 2'b10) : 2'b00;
        end
    endfunction

    function automatic signed [8:0] rounded(input signed [20:0] value, input integer shift);
        integer magnitude;
        begin
            magnitude = ((value<0 ? -value : value)+(1<<(shift-1))) >>> shift;
            if (magnitude>128) magnitude=128;
            rounded = value<0 ? -magnitude : magnitude;
        end
    endfunction

    for (genvar col=0; col<INPUTS; col=col+1) begin : replay
        always @(posedge clk) begin
            if (forward && step<8) begin
                history_p[col] <= {history_p[col][6:0],feature_p[col]};
                history_n[col] <= {history_n[col][6:0],feature_n[col]};
            end
        end
        assign replay_p[col] = sample_index<8 && history_p[col][7-sample_index];
        assign replay_n[col] = sample_index<8 && history_n[col][7-sample_index];
    end

    for (genvar row=0; row<OUTPUTS; row=row+1) begin : neurons
        reg signed [8:0] bias;
        reg [7:0] saved_p, saved_n;
        reg in_range;
        wire [1:0] current_delta = {delta_p[row],delta_n[row]};
        wire [1:0] replay_delta = FIRST ? current_delta :
            (step<8 ? {saved_p[7-step],saved_n[7-step]} : 2'b00);
        wire [1:0] bias_digit = rails(bias,step-1'b1);
        always @(posedge clk) begin
            if (backward && step<8) begin
                saved_p <= {saved_p[6:0],delta_p[row]};
                saved_n <= {saved_n[6:0],delta_n[row]};
            end
            if (reset || !busy) in_range <= 0;
            else if (tick>ACT && tick<ACT+8 && (act_p[row]^act_n[row])) in_range <= 1;
        end
        assign linear[row] = in_range;
        for (genvar col=0; col<INPUTS; col=col+1) begin : lanes
            localparam integer INDEX = row*INPUTS+col;
            reg signed [8:0] weight;
            wire [1:0] weight_digit = rails(weight,step);
            wire [1:0] left = update ? {replay_p[col],replay_n[col]} :
                backward ? current_delta : {feature_p[col],feature_n[col]};
            wire [1:0] right = update ? replay_delta : weight_digit;
            wire [1:0] addend = update ? weight_digit : forward && col==0 ? bias_digit : 2'b00;
            MSDF_MUL_ADD #(.bit_width(16)) mac (
                .i_clk(clk),.i_rst(reset || !active || commit),.i_ena(active),
                .i_x_p(left[1]),.i_x_n(left[0]),.i_y_p(right[1]),.i_y_n(right[0]),
                .i_a_p(addend[1]),.i_a_n(addend[0]),
                .o_z_p(positive[INDEX]),.o_z_n(negative[INDEX]),.o_unit(),.o_int(),.o_frac()
            );
            reg signed [19:0] prefix;
            wire signed [20:0] next_prefix = 2*$signed(prefix)+$signed({1'b0,positive[INDEX]})-$signed({1'b0,negative[INDEX]});
            always @(posedge clk) begin
                if (reset || !update || step==0) prefix <= 0;
                else prefix <= next_prefix;
                if (load && address==BASE+INDEX) weight <= load_word;
                else if (commit) weight <= rounded(next_prefix,7+LR_SHIFT);
            end
            assign parameters_out[9*INDEX+:9] = weight;
        end

        wire sum_p, sum_n, dot, clip_p, clip_n;
        online_tree #(.LANES(INPUTS)) forward_tree (
            .clk(clk),.reset(reset || !collecting),.active(collecting),.unit_in(tick==FSTART+6),
            .pos(positive[row*INPUTS+:INPUTS]),.neg(negative[row*INPUTS+:INPUTS]),
            .sum_pos(sum_p),.sum_neg(sum_n),.unit_out(dot)
        );
        RELU_MSDF activation (.i_clk(clk),.i_rst(reset),.i_ena(collecting),.i_dot(dot),
            .i_msdf_p(sum_p),.i_msdf_n(sum_n),.o_relu_p(clip_p),.o_relu_n(clip_n),.o_dot());
        assign act_p[row] = collecting && tick>=ACT && clip_p;
        assign act_n[row] = collecting && tick>=ACT && clip_n;

        reg [LR_SHIFT-1:0] delay_p, delay_n;
        wire [1:0] old_bias = rails(bias,step);
        wire new_p, new_n;
        reg signed [12:0] bias_prefix;
        wire signed [20:0] next_bias = 2*$signed(bias_prefix)+$signed({1'b0,new_p})-$signed({1'b0,new_n});
        MSDF_ADD bias_add (.i_clk(clk),.i_rst(reset || !update),.i_ena(update),.i_dot(step==0),
            .i_x_p(old_bias[1]),.i_x_n(old_bias[0]),.i_y_p(delay_p[LR_SHIFT-1]),.i_y_n(delay_n[LR_SHIFT-1]),
            .o_z_p(new_p),.o_z_n(new_n),.o_dot(),.o_valid());
        always @(posedge clk) begin
            if (reset || !update) begin
                delay_p <= 0;
                delay_n <= 0;
                bias_prefix <= 0;
            end else begin
                delay_p <= (delay_p<<1) | replay_delta[1];
                delay_n <= (delay_n<<1) | replay_delta[0];
                if (step<=10+LR_SHIFT) bias_prefix <= next_bias;
            end
            if (load && address==BASE+WEIGHTS+row) bias <= load_word;
            else if (commit) bias <= rounded(bias_prefix,LR_SHIFT);
        end
        assign parameters_out[9*(WEIGHTS+row)+:9] = bias;
    end

    if (FIRST) begin : no_input_gradient
        assign feedback_p = 0;
        assign feedback_n = 0;
    end else begin : transpose
        for (genvar col=0; col<INPUTS; col=col+1) begin : columns
            wire [OUTPUTS-1:0] col_p, col_n;
            for (genvar row=0; row<OUTPUTS; row=row+1) begin : entries
                assign col_p[row] = positive[row*INPUTS+col];
                assign col_n[row] = negative[row*INPUTS+col];
            end
            wire sum_p, sum_n, dot, plus_p, plus_n, minus_p, minus_n;
            online_tree #(.LANES(OUTPUTS)) backward_tree (
                .clk(clk),.reset(reset || !returning),.active(returning),.unit_in(tick==BSTART+6),
                .pos(col_p),.neg(col_n),.sum_pos(sum_p),.sum_neg(sum_n),.unit_out(dot)
            );
            RELU_MSDF clip_plus (.i_clk(clk),.i_rst(reset),.i_ena(returning),.i_dot(dot),
                .i_msdf_p(sum_p),.i_msdf_n(sum_n),.o_relu_p(plus_p),.o_relu_n(plus_n),.o_dot());
            RELU_MSDF clip_minus (.i_clk(clk),.i_rst(reset),.i_ena(returning),.i_dot(dot),
                .i_msdf_p(sum_n),.i_msdf_n(sum_p),.o_relu_p(minus_p),.o_relu_n(minus_n),.o_dot());
            assign feedback_p[col] = returning && tick>=FEED && (plus_p || minus_n);
            assign feedback_n[col] = returning && tick>=FEED && (plus_n || minus_p);
        end
    end
endmodule