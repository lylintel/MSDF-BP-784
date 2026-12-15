`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: addtree_10
// Description: 10输入加法树 (用于反向传播误差累加) -> ReLU -> Serial Output
//////////////////////////////////////////////////////////////////////////////////

module addtree_10(
    input           i_clk,
    input           i_rst,

    // ---- 10个输入数据 ----
    input  [9:0]    i_data_p,       // Map to l3_z_p
    input  [9:0]    i_data_n,       // Map to l3_z_n
    
    // ---- 控制信号 ----
    input           i_dot,          // 小数点/有效信号
    input           i_ena,          // 上一级模块的启动信号

    // ---- 模块输出 ----
     // ReLU 前 N (导数用)
       // ReLU 前 Valid (导数用)
    output          derivate_valid,  // 导数计算有效信号 (对齐用)
    
    output          o_final_p,       // ReLU 后 P
    output          o_final_n,       // ReLU 后 N
    output          o_final_dot      // ReLU 后 Valid
    );

    //==========================================================================
    // 信号声明
    //==========================================================================
    genvar i;

    // 映射输入端口
    wire [9:0] l3_z_p = i_data_p;
    wire [9:0] l3_z_n = i_data_n;
    wire       l3_valid = i_dot;

    // ReLU 输出
    wire o_output_p, o_output_n, o_dot3;

    // Layer 5 延迟链中间信号 (3级 DFF)
    wire l41p, l41n, l41v;
    wire l42p, l42n, l42v;

    // Layer 6 延迟链中间信号 (3级 DFF)
    wire l51p, l51n, l51v;
    wire l52p, l52n, l52v;

    //==========================================================================
    // 加法树逻辑 (10 -> 5 -> 3 -> 2 -> 1)
    //==========================================================================

    // --- Layer 4: 10 -> 5 (5个加法器) ---
    // 输入是偶数，无轮空
    wire [4:0] l4_z_p, l4_z_n, l4_valid;
    generate
        for (i = 0; i < 5; i = i + 1) begin : L4_ADD
            MSDF_ADD u_add_l4 (
                .i_clk(i_clk), .i_rst(i_rst), 
                .i_ena(i_ena),  // 使用统一的启动信号
                .i_x_p(l3_z_p[2*i]), .i_x_n(l3_z_n[2*i]), 
                .i_y_p(l3_z_p[2*i+1]), .i_y_n(l3_z_n[2*i+1]), 
                .o_z_p(l4_z_p[i]), .o_z_n(l4_z_n[i]), 
                .o_valid(), 
                .i_dot(l3_valid), .o_dot(l4_valid[i])
            );
        end
    endgenerate

    // --- Layer 5: 5 -> 3 (2个加法器 + 1个轮空) ---
    // 输入是奇数 (5)，第5个元素 (index 4) 轮空
    wire [2:0] l5_z_p, l5_z_n, l5_valid;
    generate
        // 前2对加法 (0-3 -> 0-1)
        for (i = 0; i < 2; i = i + 1) begin : L5_ADD
            MSDF_ADD u_add_l5 (
                .i_clk(i_clk), .i_rst(i_rst), 
                .i_ena(l3_valid), // 上一级的 valid 充当本级 enable
                .i_x_p(l4_z_p[2*i]), .i_x_n(l4_z_n[2*i]), 
                .i_y_p(l4_z_p[2*i+1]), .i_y_n(l4_z_n[2*i+1]), 
                .o_z_p(l5_z_p[i]), .o_z_n(l5_z_n[i]), 
                .o_valid(), 
                .i_dot(l4_valid[2*i]), .o_dot(l5_valid[i])
            );
        end
    endgenerate

    // Layer 5 轮空节点 (index 4) 的延迟补偿 (3拍)
    // l4 -> l5 跨越一级加法器，需要匹配延迟
    DFF #(.bit_width (3)) u_dly_l5_0 (
        .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
        .i_data({l4_z_p[4], l4_z_n[4], l4_valid[4]}),
        .o_data({l41p, l41n, l41v})
    );
    DFF #(.bit_width (3)) u_dly_l5_1 (
        .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
        .i_data({l41p, l41n, l41v}),
        .o_data({l42p, l42n, l42v})
    );
    DFF #(.bit_width (3)) u_dly_l5_2 (
        .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
        .i_data({l42p, l42n, l42v}),
        .o_data({l5_z_p[2], l5_z_n[2], l5_valid[2]}) // 连接到 Layer 5 的第 3 个节点
    );


    // --- Layer 6: 3 -> 2 (1个加法器 + 1个轮空) ---
    // 输入是奇数 (3)，第3个元素 (index 2) 轮空
    wire [1:0] l6_z_p, l6_z_n, l6_valid;
    
    // 加法器处理前两个 (0, 1)
    MSDF_ADD u_add_l6 (
        .i_clk(i_clk), .i_rst(i_rst), 
        .i_ena(l4_valid[0]), 
        .i_x_p(l5_z_p[0]), .i_x_n(l5_z_n[0]), 
        .i_y_p(l5_z_p[1]), .i_y_n(l5_z_n[1]), 
        .o_z_p(l6_z_p[0]), .o_z_n(l6_z_n[0]), 
        .o_valid(), 
        .i_dot(l5_valid[0]), .o_dot(l6_valid[0])
    );

    // Layer 6 轮空节点 (index 2) 的延迟补偿 (3拍)
    // l5 -> l6 跨越一级加法器，需要匹配延迟
    DFF #(.bit_width (3)) u_dly_l6_0 (
        .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
        .i_data({l5_z_p[2], l5_z_n[2], l5_valid[2]}),
        .o_data({l51p, l51n, l51v})
    );
    DFF #(.bit_width (3)) u_dly_l6_1 (
        .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
        .i_data({l51p, l51n, l51v}),
        .o_data({l52p, l52n, l52v})
    );
    DFF #(.bit_width (3)) u_dly_l6_2 (
        .i_clk(i_clk), .i_rst(i_rst), .i_ena(1'b1),
        .i_data({l52p, l52n, l52v}),
        .o_data({l6_z_p[1], l6_z_n[1], l6_valid[1]}) // 连接到 Layer 6 的第 2 个节点
    );

    // --- Layer 7: 2 -> 1 (最终结果) ---
    MSDF_ADD u_add_l7 (
        .i_clk(i_clk), .i_rst(i_rst), 
        .i_ena(l5_valid[0]), 
        .i_x_p(l6_z_p[0]), .i_x_n(l6_z_n[0]), 
        .i_y_p(l6_z_p[1]), .i_y_n(l6_z_n[1]), 
        .o_z_p(o_output_p), .o_z_n(o_output_n), 
        .o_valid(), 
        .i_dot(l6_valid[0]), .o_dot(o_dot3)
    );



    // 连接到模块输出端口
    assign o_final_p      = o_output_p;
    assign o_final_n      = o_output_n;
    assign o_final_dot    = o_dot3;
    assign derivate_valid = l6_valid[0]; // 或者使用更靠后的 o_dot2，取决于对齐需求

endmodule