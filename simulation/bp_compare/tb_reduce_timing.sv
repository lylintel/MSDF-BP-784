`timescale 1ns/1ps
module tb_reduce_timing #(
    parameter integer LANES = 50,
    parameter integer MAC_WIDTH = 8
);
    localparam integer LEVELS = $clog2(LANES);
    localparam integer LAST_EDGE = 14 + 3*LEVELS;
    localparam integer END_EDGE = LAST_EDGE > 28 ? LAST_EDGE : 28;
    reg clk = 0, reset = 1, load = 0, forward = 0;
    reg [4:0] tick = 0;
    reg [15:0] address;
    reg signed [8:0] load_word;
    reg [9*LANES-1:0] features;
    wire [8:0] activation;
    wire [LANES-1:0] positive [0:LEVELS];
    wire [LANES-1:0] negative [0:LEVELS];
    wire [LANES-1:0] dot [0:LEVELS];
    wire [LANES-1:0] unit_digit, fraction;
    wire relu_dot, relu_pos, relu_neg;
    reg product_dot;
    always #5 clk = ~clk;

    bp_layer #(.INPUTS(LANES),.OUTPUTS(1),.FIRST(1)) parallel_path (
        .clk(clk),.reset(reset),.load(load),.address(address),.load_word(load_word),
        .forward(forward),.backward(1'b0),.update(1'b0),.tick(tick),
        .features(features),.delta(9'd0),.activation(activation)
    );

    always @(posedge clk) product_dot <= reset ? 1'b0 : fraction[0];
    assign dot[0] = {LANES{product_dot}};
    for (genvar lane=0; lane<LANES; lane=lane+1) begin : products
        wire [1:0] left = parallel_path.neurons[0].lanes[lane].left;
        wire [1:0] right = parallel_path.neurons[0].lanes[lane].right;
        MSDF_MUL_ADD #(.bit_width(MAC_WIDTH)) mac (
            .i_clk(clk),.i_rst(reset),.i_ena(forward),
            .i_x_p(left[1]),.i_x_n(left[0]),.i_y_p(right[1]),.i_y_n(right[0]),
            .i_a_p(1'b0),.i_a_n(1'b0),.o_z_p(positive[0][lane]),.o_z_n(negative[0][lane]),
            .o_unit(unit_digit[lane]),.o_frac(fraction[lane])
        );
    end

    for (genvar level=1; level<=LEVELS; level=level+1) begin : tree
        localparam integer WIDTH = (LANES+(1<<(level-1))-1) >> (level-1);
        wire enable;
        if (level==1) assign enable = unit_digit[0];
        else assign enable = dot[level-2][0];
        for (genvar node=0; node<(WIDTH+1)/2; node=node+1) begin : nodes
            if (2*node+1 < WIDTH) begin : pair
                MSDF_ADD adder (
                    .i_clk(clk),.i_rst(reset),.i_ena(enable),.i_dot(dot[level-1][2*node]),
                    .i_x_p(positive[level-1][2*node]),.i_x_n(negative[level-1][2*node]),
                    .i_y_p(positive[level-1][2*node+1]),.i_y_n(negative[level-1][2*node+1]),
                    .o_z_p(positive[level][node]),.o_z_n(negative[level][node]),.o_dot(dot[level][node])
                );
            end else begin : bypass
                wire [2:0] delay [0:3];
                assign delay[0] = {positive[level-1][2*node],negative[level-1][2*node],dot[level-1][2*node]};
                for (genvar stage=0; stage<3; stage=stage+1) begin : alignment
                    DFF #(.bit_width(3)) align_digit (.i_clk(clk),.i_rst(reset),.i_ena(1'b1),
                        .i_data(delay[stage]),.o_data(delay[stage+1]));
                end
                assign {positive[level][node],negative[level][node],dot[level][node]} = delay[3];
            end
        end
    end
    RELU_MSDF clip (.i_clk(clk),.i_rst(reset),.i_ena(dot[LEVELS-1][0]),
        .i_dot(dot[LEVELS][0]),.i_msdf_p(positive[LEVELS][0]),.i_msdf_n(negative[LEVELS][0]),
        .o_dot(relu_dot),.o_relu_p(relu_pos),.o_relu_n(relu_neg));

    integer cycle, depth, index, trial, serial_word, parallel_word, expected;
    reg [1:0] digit;
    initial begin
        for (trial=0;trial<4;trial=trial+1) begin
            reset=1;
            forward=0;
            tick=0;
            @(negedge clk);
            reset=0;
            load=1;
            for (index=0;index<=LANES;index=index+1) begin
                address=index;
                load_word=0;
                if (index<LANES) begin
                    features[9*index+:9]=9'd64;
                    if (trial==0 && index==0) load_word=64;
                    if (trial==1 && index==LANES-1) load_word=64;
                    if (trial==2) load_word=(index%2==0) ? 32 : -32;
                    if (trial==3) load_word=index==LANES-1 ? 2 : 0;
                end
                @(negedge clk);
            end
            expected=trial==3 ? 1 : trial==2 ? 16*(LANES%2) : 32;
            serial_word=0;
            parallel_word=0;
            load=0;
            forward=1;
            for (cycle=1;cycle<=END_EDGE;cycle=cycle+1) begin
                tick=cycle-1;
                @(posedge clk);
                #1;
                if (unit_digit[0] !== (cycle>=4) || fraction[0] !== (cycle>=5))
                    $fatal(1,"MAC marker mismatch at E%0d",cycle);
                for (depth=0;depth<=LEVELS;depth=depth+1) begin
                    if (dot[depth][0] !== (cycle>=6+3*depth)) $fatal(1,"dot mismatch L%0d E%0d",depth,cycle);
                    if (trial==0 && cycle==6+3*depth) $display("L%0d dot E%0d",depth,cycle);
                end
                if (cycle==21 && activation !== expected[8:0]) $fatal(1,"parallel E21=%d expected=%d",activation,expected);
                if (cycle>=21 && cycle<=28) begin
                    digit=parallel_path.rails(activation,cycle-21);
                    parallel_word=2*parallel_word+digit[1]-digit[0];
                end
                if (relu_dot !== (cycle>=LAST_EDGE-7)) $fatal(1,"ReLU marker mismatch at E%0d",cycle);
                if (relu_dot && cycle<=LAST_EDGE) serial_word=2*serial_word+relu_pos-relu_neg;
                @(negedge clk);
            end
            if (parallel_word !== expected) $fatal(1,"trial=%d parallel digits=%d expected=%d",trial,parallel_word,expected);
            if (serial_word !== expected) $fatal(1,"trial=%d serial=%d expected=%d",trial,serial_word,expected);
        end
        $display("TIMING_PASS lanes=%0d width=%0d parallel=21 serial_first=%0d serial_last=%0d",LANES,MAC_WIDTH,LAST_EDGE-7,LAST_EDGE);
        $finish;
    end
endmodule