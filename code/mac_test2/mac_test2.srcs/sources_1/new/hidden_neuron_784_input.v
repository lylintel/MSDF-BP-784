//
// 模块：单个784输入神经元 (MNIST全连接层适用)
// 功能：计算 z = ReLU(SUM(input[i] * weight[i]) + bias) for i=0 to 783
//
module hidden_neuron_784_input (
    input                           i_clk,
    input                           i_rst,
    input                           i_ena,

    // 784个单比特输入数据
    input      [783:0]              i_inputs_p,
    input      [783:0]              i_inputs_n,

    // 784个单比特权重
    input      [783:0]              i_weights_p,
    input      [783:0]              i_weights_n,

    // 1个单比特偏置
    input                           i_bias_p,
    input                           i_bias_n,

    // 神经元输出接口
    output     [7:0]                ah_p,          // 历史输出(用于反向传播)
    output     [7:0]                ah_n,
    output                          w_mma8_frac,   // 第一级流水线的小数点标志
    output                          w_sum2_z_p,    // 加法树最终结果 P
    output                          w_sum2_z_n,    // 加法树最终结果 N
    output                          o_dot2,        // 加法树最终 Valid/Dot
    output                          o_output_p,    // ReLU 输出 P
    output                          o_output_n,    // ReLU 输出 N
    output                          o_dot3         // ReLU 输出 Valid/Dot
);

    //==========================================================================
    // 1. 第一级：98个 8输入乘加单元 (MMA8)
    //==========================================================================
    wire [97:0] l0_z_p, l0_z_n;
    wire [97:0] l0_unit, l0_frac;

    genvar i;
    generate
        for (i = 0; i < 98; i = i + 1) begin : GEN_MMA8
            // 只有第0个模块接收真实的Bias，其余模块Bias置0
            wire cur_bias_p = (i == 0) ? i_bias_p : 1'b0;
            wire cur_bias_n = (i == 0) ? i_bias_n : 1'b0;

            MSDF_MUL_ADD_8 #( .bit_width(8) ) MMA8_inst (
                .i_clk  (i_clk),
                .i_rst  (i_rst),
                .i_ena  (i_ena),
                .i_x_p  (i_inputs_p[i*8 +: 8]),
                .i_x_n  (i_inputs_n[i*8 +: 8]),
                .i_y_p  (i_weights_p[i*8 +: 8]), 
                .i_y_n  (i_weights_n[i*8 +: 8]),
                .i_a_p  (cur_bias_p),
                .i_a_n  (cur_bias_n),
                .o_z_p  (l0_z_p[i]),
                .o_z_n  (l0_z_n[i]),
                .o_unit (l0_unit[i]),
                .o_int  (), 
                .o_frac (l0_frac[i])
            );
        end
    endgenerate

    // 输出第一级的小数点标志，用于外部参考或调试
    

    //==========================================================================
    // 2. 加法树 (Adder Tree)
    // 结构: 98 -> 49 -> 25 -> 13 -> 7 -> 4 -> 2 -> 1
    //==========================================================================

    // --- Layer 1: 98 -> 49 (全是加法，无轮空) ---
    wire [48:0] l1_z_p, l1_z_n, l1_valid;
    generate
        for (i = 0; i < 49; i = i + 1) begin : L1_ADD
            MSDF_ADD u_add_l1 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(l0_unit[2*i]), 
                .i_x_p(l0_z_p[2*i]), .i_x_n(l0_z_n[2*i]), 
                .i_y_p(l0_z_p[2*i+1]), .i_y_n(l0_z_n[2*i+1]), 
                .o_z_p(l1_z_p[i]), .o_z_n(l1_z_n[i]), 
                .o_valid(), 
                .i_dot(l0_frac[2*i]), .o_dot(l1_valid[i])
            );
        end
    endgenerate

    // --- Layer 2: 49 -> 25 (24个加法 + 1个轮空) ---
    wire [24:0] l2_z_p, l2_z_n, l2_valid;
    wire l1p,l1n,l2p,l2n,l1v,l2v;
    wire l21p,l21n,l22p,l22n,l21v,l22v;
    wire l31p,l31n,l32p,l32n,l31v,l32v;
    wire l41p,l41n,l42p,l42n,l41v,l42v;
    generate
        // 加法部分 (0-47 -> 0-23)
        for (i = 0; i < 24; i = i + 1) begin : L2_ADD
            MSDF_ADD u_add_l2 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(l0_frac[2*i]), 
                .i_x_p(l1_z_p[2*i]), .i_x_n(l1_z_n[2*i]), 
                .i_y_p(l1_z_p[2*i+1]), .i_y_n(l1_z_n[2*i+1]), 
                .o_z_p(l2_z_p[i]), .o_z_n(l2_z_n[i]), 
                .o_valid(), 
                .i_dot(l1_valid[2*i]), .o_dot(l2_valid[i])
            );
        end
        // 轮空部分 (index 48 -> 24)
        // 需要延迟对齐，假设 MSDF_ADD 导致 valid 延迟 1 拍
        // 这里的 DELAY_UNIT 是一个简单的 DFF 封装
    
    endgenerate
        DFF #(
        .bit_width (3)                           //加法3拍为1层
    )
         u_dly_l2 (
            .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
            .i_data({l1_z_p[48], l1_z_n[48], l1_valid[48]}),
            .o_data({l1p,l1n,l1v})
        );
        DFF #(
        .bit_width (3)                           //加法3拍为1层
    )
         u_dly_l21 (
            .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
            .i_data({l1p,l1n,l1v}),
            .o_data({l2p,l2n,l2v})
        );
        DFF #(
        .bit_width (3)                           //加法3拍为1层
    )
         u_dly_l22 (
            .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
            .i_data({l2p,l2n,l2v}),
            .o_data({l2_z_p[24], l2_z_n[24], l2_valid[24]})
        );
    // --- Layer 3: 25 -> 13 (12个加法 + 1个轮空) ---
    wire [12:0] l3_z_p, l3_z_n, l3_valid;
    generate
        for (i = 0; i < 12; i = i + 1) begin : L3_ADD
            MSDF_ADD u_add_l3 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(l1_valid[2*i]), 
                .i_x_p(l2_z_p[2*i]), .i_x_n(l2_z_n[2*i]), 
                .i_y_p(l2_z_p[2*i+1]), .i_y_n(l2_z_n[2*i+1]), 
                .o_z_p(l3_z_p[i]), .o_z_n(l3_z_n[i]), 
                .o_valid(), .i_dot(l2_valid[2*i]), .o_dot(l3_valid[i])
            );
        end
    
    endgenerate
         DFF #(
        .bit_width (3)
    ) u_dly_l3 (
            .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
            .i_data({l2_z_p[24], l2_z_n[24], l2_valid[24]}),
            .o_data({l21p, l21n, l21v})
        );
        DFF #(
        .bit_width (3)
    ) u_dly_l31 (
            .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
            .i_data({l21p, l21n, l21v}),
            .o_data({l22p, l22n, l22v})
        );
        DFF #(  
        .bit_width (3)
    ) u_dly_l32 ( 
            .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
            .i_data({l22p, l22n, l22v}),
            .o_data({l3_z_p[12], l3_z_n[12], l3_valid[12]})
        );
    // --- Layer 4: 13 -> 7 (6个加法 + 1个轮空) ---
    wire [6:0] l4_z_p, l4_z_n, l4_valid;
    generate
        for (i = 0; i < 6; i = i + 1) begin : L4_ADD
            MSDF_ADD u_add_l4 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(l2_valid[2*i]), 
                .i_x_p(l3_z_p[2*i]), .i_x_n(l3_z_n[2*i]), 
                .i_y_p(l3_z_p[2*i+1]), .i_y_n(l3_z_n[2*i+1]), 
                .o_z_p(l4_z_p[i]), .o_z_n(l4_z_n[i]), 
                .o_valid(), .i_dot(l3_valid[2*i]), .o_dot(l4_valid[i])
            );
        end
    
    endgenerate
            DFF #(
            .bit_width (3)
        ) u_dly_l4 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
                .i_data({l3_z_p[12], l3_z_n[12], l3_valid[12]}),
                .o_data({l31p, l31n, l31v})
            );
            DFF #(
            .bit_width (3)
        ) u_dly_l41 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
                .i_data({l31p, l31n, l31v}),
                .o_data({l32p, l32n, l32v})
            );
            DFF #(
            .bit_width (3)
        ) u_dly_l42 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
                .i_data({l32p, l32n, l32v}),
                .o_data({l4_z_p[6], l4_z_n[6], l4_valid[6]})
            );

    // --- Layer 5: 7 -> 4 (3个加法 + 1个轮空) ---
    wire [3:0] l5_z_p, l5_z_n, l5_valid;
    generate
        for (i = 0; i < 3; i = i + 1) begin : L5_ADD
            MSDF_ADD u_add_l5 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(l3_valid[2*i]), 
                .i_x_p(l4_z_p[2*i]), .i_x_n(l4_z_n[2*i]), 
                .i_y_p(l4_z_p[2*i+1]), .i_y_n(l4_z_n[2*i+1]), 
                .o_z_p(l5_z_p[i]), .o_z_n(l5_z_n[i]), 
                .o_valid(), .i_dot(l4_valid[2*i]), .o_dot(l5_valid[i])
            );
        end
    
    endgenerate
            DFF #(
            .bit_width (3)
        ) u_dly_l5 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
                .i_data({l4_z_p[6], l4_z_n[6], l4_valid[6]}),
                .o_data({l41p, l41n, l41v})
            );
            DFF #(
            .bit_width (3)
        ) u_dly_l52 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
                .i_data({l41p, l41n, l41v}),
                .o_data({l42p, l42n, l42v})
            );
            DFF #(
            .bit_width (3)
        ) u_dly_l53 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
                .i_data({l42p, l42n, l42v}),
                .o_data({l5_z_p[3], l5_z_n[3], l5_valid[3]})
            );


    // --- Layer 6: 4 -> 2 (2个加法) ---
    wire [1:0] l6_z_p, l6_z_n, l6_valid;
    generate
        for (i = 0; i < 2; i = i + 1) begin : L6_ADD
            MSDF_ADD u_add_l6 (
                .i_clk(i_clk), .i_rst(i_rst), .i_ena(l4_valid[2*i]), 
                .i_x_p(l5_z_p[2*i]), .i_x_n(l5_z_n[2*i]), 
                .i_y_p(l5_z_p[2*i+1]), .i_y_n(l5_z_n[2*i+1]), 
                .o_z_p(l6_z_p[i]), .o_z_n(l6_z_n[i]), 
                .o_valid(), .i_dot(l5_valid[2*i]), .o_dot(l6_valid[i])
            );
        end
    endgenerate

    // --- Layer 7: 2 -> 1 (最终结果) ---
    MSDF_ADD u_add_l7 (
        .i_clk(i_clk), .i_rst(i_rst), .i_ena(l5_valid[0]), 
        .i_x_p(l6_z_p[0]), .i_x_n(l6_z_n[0]), 
        .i_y_p(l6_z_p[1]), .i_y_n(l6_z_n[1]), 
        .o_z_p(w_sum2_z_p), .o_z_n(w_sum2_z_n), 
        .o_valid(), 
        .i_dot(l6_valid[0]), .o_dot(o_dot2)
    );

    //==========================================================================
    // 3. ReLU 激活与串行化
    //==========================================================================
    
    // ReLU 模块
    RELU_MSDF relu_inst ( 
        .i_clk(i_clk), 
        .i_rst(i_rst),
        .i_ena(l6_valid[0]),  // 使用最终加法器的 valid/dot 作为使能
        .i_dot(o_dot2),
        .i_msdf_p(w_sum2_z_p), 
        .i_msdf_n(w_sum2_z_n), 
        .o_dot(o_dot3),
        .o_relu_p(o_output_p), 
        .o_relu_n(o_output_n)
    );

    // 串行转并行 (Deserializer) - 用于保存历史输出 ah
    deserializer #(.BIT_WIDTH(8)) ah_pp (
        .i_clk  (i_clk),
        .i_rst  (i_rst),
        .i_ena  (o_dot3), // ReLU 的输出有效信号
        .i_bit  (o_output_p), 
        .o_data (ah_p)   
    );

    deserializer #(.BIT_WIDTH(8)) ah_nn (
        .i_clk  (i_clk),
        .i_rst  (i_rst),
        .i_ena  (o_dot3),    
        .i_bit  (o_output_n), 
        .o_data (ah_n)   
    );
    assign w_mma8_frac = l6_valid[0]; 
    
endmodule

