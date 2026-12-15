`timescale 1ns / 1ps

module output_GRADIENT (
    input wire i_clk,
    input wire i_rst,
     input wire i_ena,
    // 输入误差信号 (t - y)
    input wire i_error_p,
    input wire i_error_n,
    
    // ReLU 导数信号 (1 or 0)
    input wire i_derivative,
    
    // 输出梯度
    output reg o_delta_p,
    output reg o_delta_n
);

    // 梯度 = 误差 * 导数
    // 使用使能信号对输出进行打拍，以确保时序对齐
    always @(posedge i_clk or posedge i_rst) begin
        if (i_rst) begin
            o_delta_p <= 0;
            o_delta_n <= 0;
        end else if (i_ena) begin
            // 如果导数为1，梯度 = 误差；如果导数为0，梯度 = 0
            if (i_derivative) begin
                o_delta_p <= i_error_p;
                o_delta_n <= i_error_n;
            end else begin
                o_delta_p <= 0;
                o_delta_n <= 0;
            end
        end
    end

endmodule