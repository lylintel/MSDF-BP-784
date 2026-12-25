`timescale 1ns/1ps
module online_tree #(
    parameter integer LANES=2
)(
    input wire clk, reset, active, unit_in,
    input wire [LANES-1:0] pos, neg,
    output wire sum_pos, sum_neg, unit_out
);
    localparam integer LEVELS = $clog2(LANES);
    wire [LANES-1:0] positive [0:LEVELS];
    wire [LANES-1:0] negative [0:LEVELS];
    wire [0:LEVELS] aligned;
    assign positive[0] = pos;
    assign negative[0] = neg;
    assign aligned[0] = unit_in;
    for (genvar level=0; level<LEVELS; level=level+1) begin : levels
        localparam integer WIDTH = (LANES+(1<<level)-1) >> level;
        for (genvar node=0; node<WIDTH/2; node=node+1) begin : nodes
            wire marker;
            MSDF_ADD adder (
                .i_clk(clk),.i_rst(reset),.i_ena(active),.i_dot(aligned[level]),
                .i_x_p(positive[level][2*node]),.i_x_n(negative[level][2*node]),
                .i_y_p(positive[level][2*node+1]),.i_y_n(negative[level][2*node+1]),
                .o_z_p(positive[level+1][node]),.o_z_n(negative[level+1][node]),
                .o_valid(),.o_dot(marker)
            );
            if (node==0) assign aligned[level+1] = marker;
        end
        if (WIDTH%2) begin : odd
            reg [5:0] delay_digits;
            always @(posedge clk) begin
                if (reset) delay_digits <= 0;
                else if (active) delay_digits <= {delay_digits[3:0],positive[level][WIDTH-1],negative[level][WIDTH-1]};
            end
            assign {positive[level+1][WIDTH/2],negative[level+1][WIDTH/2]} = delay_digits[5:4];
        end
    end
    assign sum_pos = positive[LEVELS][0];
    assign sum_neg = negative[LEVELS][0];
    assign unit_out = aligned[LEVELS];
endmodule