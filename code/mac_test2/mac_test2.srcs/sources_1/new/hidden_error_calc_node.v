`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: hidden_error_calc_node
// Description: 单个隐藏层神经元的误差反向传播计算节点
//              计算 Sum(Delta_o * W_oj)
//////////////////////////////////////////////////////////////////////////////////

module hidden_error_calc_node #(
    parameter OUTPUT_NEURONS = 10
)(
    input  wire i_clk,
    input  wire i_rst,
    
    // ---- 控制信号 ----
    input  wire i_calc_en,                // 权重选通使能 (对应原代码 i_calc_en)
    input  wire [OUTPUT_NEURONS-1:0] i_mul_ena, // 乘法器使能 (对应原代码 o_hidden)

    // ---- 输入数据 (来自输出层) ----
    // 输出层梯度 (Delta O)
    input  wire [OUTPUT_NEURONS-1:0] i_delta_o_p,
    input  wire [OUTPUT_NEURONS-1:0] i_delta_o_n,

    // ---- 权重数据 ----
    // 连接当前隐藏神经元到所有10个输出神经元的权重列
    // 注意：在顶层实例化时，需要根据 i 和 j 的关系正确连接这些位
    input  wire [OUTPUT_NEURONS-1:0] i_weight_col_p,
    input  wire [OUTPUT_NEURONS-1:0] i_weight_col_n,

    // ---- 模块输出 ----
    output wire o_back_sum_p,      // 累加后的误差 P (对应 w_back_sum_p[i])
    output wire o_back_sum_n,      // 累加后的误差 N (对应 w_back_sum_n[i])
    output wire o_deriv_valid,     // 用于导数计算的对齐信号 (对应 w_back_valid[i])
    output wire o_final_dot        // 最终输出有效信号 (对应 w_back_sum_v[i])
);

    //==========================================================================
    // 内部信号定义
    //==========================================================================
    wire [OUTPUT_NEURONS-1:0] w_mul_p;
    wire [OUTPUT_NEURONS-1:0] w_mul_n;
    wire [OUTPUT_NEURONS-1:0] w_mul_v;    // Unit (Valid)
    wire [OUTPUT_NEURONS-1:0] w_mul_frac; // Frac (Dot)

    //==========================================================================
    // 1. 并行乘法阵列 (计算 Delta_o * Weight)
    //==========================================================================
    genvar j;
    generate
        for (j = 0; j < OUTPUT_NEURONS; j = j + 1) begin : GEN_BACK_MUL
            
            // 权重选通逻辑 (Gating)
            wire cur_w_p = i_calc_en ? i_weight_col_p[j] : 1'b0;
            wire cur_w_n = i_calc_en ? i_weight_col_n[j] : 1'b0;

            MSDF_MUL #(
                .bit_width(8)
            ) u_back_mul (
                .i_clk      (i_clk),
                .i_rst      (i_rst),
                .i_ena      (i_mul_ena[j]), // 每个乘法器可能有独立的 enable
                
                .i_x_p      (i_delta_o_p[j]), // 梯度
                .i_x_n      (i_delta_o_n[j]),
                
                .i_y_p      (cur_w_p),        // 权重
                .i_y_n      (cur_w_n), 
                
                .o_z_p      (w_mul_p[j]),
                .o_z_n      (w_mul_n[j]),
                .o_unit     (w_mul_v[j]),
                .o_frac     (w_mul_frac[j])
            );
        end
    endgenerate

    //==========================================================================
    // 2. 加法树累加 (10个反向误差项求和)
    //==========================================================================
    
    // 实例化 addtree_10
    // 注意：这里我们只使用 ReLU 前的求和结果，因为反向传播的误差不需要经过 ReLU
    // 但我们需要 derivate_valid 信号来对齐隐藏层的导数计算
    
    // 临时悬空信号 (ReLU部分在误差反向传播中不需要)
    wire unused_final_p, unused_final_n, unused_final_dot;
    
    addtree_10 u_back_adder (
        .i_clk          (i_clk),
        .i_rst          (i_rst),
        
        // 数据输入
        .i_data_p       (w_mul_p),
        .i_data_n       (w_mul_n),
        
        // 控制输入
        .i_dot          (w_mul_frac[0]), // 假设所有乘法器同步，取第0个的小数点
        .i_ena          (w_mul_v[0]),    // 取第0个的 unit 作为启动信号
        
        // 输出：我们需要的是累加和 (Sum2 Z)
       // 累加完成的有效信号
        
        // 导数对齐信号
        .derivate_valid (o_deriv_valid),
        
        // ReLU 后输出 (此处不用)
        .o_final_p      (o_back_sum_p),
        .o_final_n      (o_back_sum_n),
        .o_final_dot    (o_final_dot)
    );

endmodule