`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2025/06/26 15:44:10
// Design Name: 
// Module Name: MSDF_MUL
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module MSDF_MUL #(
    parameter bit_width = 32
)
(
    input i_clk,
    input i_rst,
    input i_ena,
    
    input i_x_p,
    input i_x_n,
    input i_y_p,
    input i_y_n,

    output o_z_p,
    output o_z_n,
    
    output o_int ,
    output o_unit,
    output o_frac
    );

    wire        w_valid;
    reg [1 : 0] cnt_int;

    wire w_int ;
    wire w_unit;
    wire w_frac;
wire o_unit1;
wire o_unit2;
    assign w_int  = w_valid & (cnt_int <  3);
    assign w_unit = w_valid & (cnt_int >= 2);
    

    always @(posedge i_clk) begin
        if (i_rst) begin
            cnt_int <= 2'b0;
        end
        else if (w_int) begin
            cnt_int <= cnt_int + 1;
        end
        else begin
            cnt_int <= cnt_int;
        end
    end

    DFF #(
        .bit_width (3)
    )
    DFF_FLAG(
        .i_clk  (i_clk),
        .i_rst  (i_rst),

        .i_ena  (w_valid),

        .i_data ({w_int, w_unit, w_frac}),
        .o_data ({o_int, o_unit, o_frac})
    );
DFF #(
        .bit_width (1)
    )
    DFF_FLAG1(
        .i_clk  (i_clk),
        .i_rst  (i_rst),

        .i_ena  (w_valid),

        .i_data ( w_unit),
        .o_data ( o_unit1)
    );
    

        DFF #(
        .bit_width (1)
    )
    DFF_FLAG3(
        .i_clk  (i_clk),
        .i_rst  (i_rst),

        .i_ena  (w_valid),

        .i_data ( o_unit1),
        .o_data ( w_frac)
    );
    wire [bit_width - 1 : 0] w_vec_x_p;
    wire [bit_width - 1 : 0] w_vec_x_n;
    wire [bit_width - 1 : 0] w_vec_y_p;
    wire [bit_width - 1 : 0] w_vec_y_n;

    append_and_select #(
        .bit_width (bit_width)
    )
    AAS(
        .i_clk     (i_clk    ),
        .i_rst     (i_rst    ),
        .i_ena     (i_ena    ),

        .i_x_p     (i_x_p    ),
        .i_x_n     (i_x_n    ),
        .i_y_p     (i_y_p    ),
        .i_y_n     (i_y_n    ),

        .o_vec_x_p (w_vec_x_p),
        .o_vec_x_n (w_vec_x_n),
        .o_vec_y_p (w_vec_y_p),
        .o_vec_y_n (w_vec_y_n),

        .o_valid   (w_valid  )
    );

    wire [bit_width : 0] w_sum_p;
    wire [bit_width : 0] w_sum_n;

    parallel_online_adder #(
        .bit_width (bit_width)
    )
    POA_SUM(
        .i_x_p (w_vec_x_p),
        .i_x_n (w_vec_x_n),
        .i_y_p (w_vec_y_p),
        .i_y_n (w_vec_y_n),

        .i_c_p (1'b0),
        .i_c_n (1'b0),

        .o_z_p (w_sum_p[bit_width - 1 : 0]),
        .o_z_n (w_sum_n[bit_width - 1 : 0]),

        .o_c_p (w_sum_p[bit_width]),
        .o_c_n (w_sum_n[bit_width])
    );

    wire [bit_width + 3 : 0] w_vec_wj1_p;
    wire [bit_width + 3 : 0] w_vec_wj1_n;

    wire [bit_width + 3 : 0] w_vec_wj_p;
    wire [bit_width + 3 : 0] w_vec_wj_n;

    DFF #(
        .bit_width (bit_width + 4)
    )
    DFF_W_P(
        .i_clk  (i_clk),
        .i_rst  (i_rst),

        .i_ena  (w_valid),

        .i_data (w_vec_wj1_p),
        .o_data (w_vec_wj_p )
    );

    DFF #(
        .bit_width (bit_width + 4)
    )
    DFF_W_N(
        .i_clk  (i_clk),
        .i_rst  (i_rst),

        .i_ena  (w_valid),

        .i_data (w_vec_wj1_n),
        .o_data (w_vec_wj_n )
    );

    wire [bit_width + 4 : 0] w_vec_2wj_p;
    wire [bit_width + 4 : 0] w_vec_2wj_n;

    assign w_vec_2wj_p = {w_vec_wj_p, 1'b0};
    assign w_vec_2wj_n = {w_vec_wj_n, 1'b0};

    wire [bit_width + 4 : 0] w_vec_v_p;
    wire [bit_width + 4 : 0] w_vec_v_n;

    parallel_online_adder #(
        .bit_width (bit_width + 5)
    )
    POA_V(
        .i_x_p (w_vec_2wj_p),
        .i_x_n (w_vec_2wj_n),

        .i_y_p ({4'b0000, w_sum_p}),
        .i_y_n ({4'b0000, w_sum_n}),

        .i_c_p (1'b0),
        .i_c_n (1'b0),

        .o_z_p (w_vec_v_p),
        .o_z_n (w_vec_v_n)
    );

    wire w_z_p;
    wire w_z_n;

    output_and_update_0 OAU0(
        .i_v_p_4msd (w_vec_v_p[bit_width + 4 : bit_width + 1]),
        .i_v_n_4msd (w_vec_v_n[bit_width + 4 : bit_width + 1]),

        .o_w_p_3msd (w_vec_wj1_p[bit_width + 3 : bit_width + 1]),
        .o_w_n_3msd (w_vec_wj1_n[bit_width + 3 : bit_width + 1]),

        .o_z_p      (w_z_p),
        .o_z_n      (w_z_n)
    );

    assign w_vec_wj1_p[bit_width : 0] = w_vec_v_p[bit_width : 0];
    assign w_vec_wj1_n[bit_width : 0] = w_vec_v_n[bit_width : 0];

    DFF #(
        .bit_width (2)
    )
    DFF_Z(
        .i_clk  (i_clk),
        .i_rst  (i_rst),

        .i_ena  (w_valid),

        .i_data ({w_z_p, w_z_n}),
        .o_data ({o_z_p, o_z_n})
    );

endmodule
