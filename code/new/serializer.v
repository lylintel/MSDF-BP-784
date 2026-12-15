`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2025/11/10 17:57:04
// Design Name: 
// Module Name: serializer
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


module serializer #
(
    parameter BIT_WIDTH = 8
)
(
    input                     i_clk,
    input                     i_rst,
    input                     i_ena,

    input [BIT_WIDTH - 1 : 0] i_data,

    output                    o_bit,
    output                    o_vld
    );

    reg [BIT_WIDTH - 1 : 0] r_data;
    reg                     r_mark;
    reg                     r_vld;

    assign o_bit = r_data[BIT_WIDTH - 1];
    assign o_vld = r_vld;

    always @(posedge i_clk) begin
        if (i_rst) begin
            r_data <= 0;
        end
        else if (i_ena) begin
            if (r_mark) begin
                r_data <= {r_data[BIT_WIDTH - 2 : 0], 1'b0};
            end
            else begin
                r_data <= i_data;
            end
        end
        else begin
            r_data <= r_data;
        end
    end

    always @(posedge i_clk) begin
        if (i_rst) begin
            r_mark <= 1'b0;
        end
        else if (i_ena && !r_mark) begin
            r_mark <= 1'b1;
        end
        else begin
            r_mark <= r_mark;
        end
    end

    always @(posedge i_clk) begin
        if (i_rst) begin
            r_vld <= 1'b0;
        end
        else if (i_ena) begin
            r_vld <= 1'b1;
        end
        else begin
            r_vld <= 1'b0;
        end
    end

endmodule
