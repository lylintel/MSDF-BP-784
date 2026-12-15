`timescale 1ns / 1ps

module output_neuron #(
    parameter HIDDEN_NEURONS = 12
)(
    input  wire i_clk,
    input  wire i_rst,
    input  wire i_ena, // 通常连接上一层的 valid 信号

    // ---- 输入数据 (来自隐藏层) ----
    input  wire [HIDDEN_NEURONS-1:0] i_hidden_y_p,
    input  wire [HIDDEN_NEURONS-1:0] i_hidden_y_n,

    // ---- 权重 (当前神经元的12个权重) ----
    input  wire [HIDDEN_NEURONS-1:0] i_weights_p,
    input  wire [HIDDEN_NEURONS-1:0] i_weights_n,

    // ---- 偏置 (当前神经元的1个偏置) ----
    input  wire i_bias_p,
    input  wire i_bias_n,

    // ---- 模块输出 ----
    // 1. ReLU前的加权和 (用于计算导数)
    output wire w_sum2_z_p,      
    output wire w_sum2_z_n,      
    output wire o_dot2,          // 加权和的小数点/有效信号
    
    // 2. 导数计算有效信号 (通常与 o_dot2 相同或对其进行延迟对齐)
    output wire derivate_valid,
    
    // 3. 最终输出 (ReLU后)
    output wire o_final_p,      
    output wire o_final_n,      
    output wire o_final_dot      // 最终输出有效信号
);

    //==========================================================================
    // 内部信号定义
    //==========================================================================
    wire [HIDDEN_NEURONS-1:0] w_mul_p;
    wire [HIDDEN_NEURONS-1:0] w_mul_n;
    wire [HIDDEN_NEURONS-1:0] w_mul_v;    // 乘法单元的 Unit 信号
    wire [HIDDEN_NEURONS-1:0] w_mul_frac; // 乘法单元的 Frac 信号 (用作加法树的输入 dot)
    reg aligned_bias_p, aligned_bias_n, product_dot;
    always @(posedge i_clk) begin
        if (i_rst) begin
            aligned_bias_p <= 1'b0;
            aligned_bias_n <= 1'b0;
            product_dot <= 1'b0;
        end else if (i_ena) begin
            aligned_bias_p <= i_bias_p;
            aligned_bias_n <= i_bias_n;
            product_dot <= w_mul_frac[0];
        end
    end

    //==========================================================================
    // 1. 并行乘加阵列 (12个)
    //    将偏置 (Bias) 加在第 0 个乘法器的累加输入端
    //==========================================================================
    genvar k;
    generate
        for (k = 0; k < HIDDEN_NEURONS; k = k + 1) begin : GEN_MUL_ARRAY
            
            // 仅在第 0 个节点注入偏置
            wire cur_bias_p = (k == 0) ? aligned_bias_p : 1'b0;
            wire cur_bias_n = (k == 0) ? aligned_bias_n : 1'b0;

            MSDF_MUL_ADD #(
                .bit_width(8)
            ) u_mul (
                .i_clk  (i_clk),
                .i_rst  (i_rst),
                .i_ena  (i_ena),
                
                .i_x_p  (i_hidden_y_p[k]),
                .i_x_n  (i_hidden_y_n[k]),
                
                .i_y_p  (i_weights_p[k]),
                .i_y_n  (i_weights_n[k]),
                
                // 偏置接入
                .i_a_p  (cur_bias_p),
                .i_a_n  (cur_bias_n),
                
                .o_z_p  (w_mul_p[k]),
                .o_z_n  (w_mul_n[k]),
                .o_unit (w_mul_v[k]),
                .o_int  (), 
                .o_frac (w_mul_frac[k])
            );
        end
    endgenerate

    //==========================================================================
    // 2. 加法树归约 (12输入 -> 1输出)
    //    包含加法树逻辑和 ReLU 逻辑
    //==========================================================================
    
    // 注意：这里假设你的 addtree_12 模块已经按照之前的讨论，
    // 将内部的 w_sum2_z_p (ReLU前结果) 等信号引出到了端口上。
    addtree_12 u_out_adder_tree (
        .i_clk          (i_clk),
        .i_rst          (i_rst),
        
        // 使用乘法器的输出作为树的输入
        .i_data_p       (w_mul_p),
        .i_data_n       (w_mul_n),
        
        // 控制信号
        .i_dot          (product_dot),
        .i_ena          (w_mul_v[0]), // 使用第0个乘法器的 unit 作为启动信号
        
        // ---- 输出连接 ----
        
        // ReLU 前的结果 (用于反向传播求导)
        .w_sum2_z_p     (w_sum2_z_p),
        .w_sum2_z_n     (w_sum2_z_n),
        .o_dot2         (o_dot2),
        
        // 导数计算有效位 (假设 addtree_12 内部生成了此信号，通常等同于 o_dot2)
        // 如果 addtree_12 没有这个端口，可以将 o_dot2 连接给 derivate_valid
        .derivate_valid (derivate_valid),
        
        // ReLU 后的最终结果 (用于 Loss 计算)
        .o_final_p      (o_final_p),
        .o_final_n      (o_final_n),
        .o_final_dot  (o_final_dot)
    );

endmodule