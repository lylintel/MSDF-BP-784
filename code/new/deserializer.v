`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2025/11/10 19:29:38
// Design Name: 
// Module Name: deserializer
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


module deserializer #
(
    parameter BIT_WIDTH = 8
)
(
    input                      i_clk,
    input                      i_rst,
    input                      i_ena,

    input                      i_bit,

    output [BIT_WIDTH - 1 : 0] o_data,
    output                     o_vld
    );

    localparam IDX_WIDTH = $clog2(BIT_WIDTH) + 1;

    reg [BIT_WIDTH - 1 : 0] r_data;
    reg [IDX_WIDTH - 1 : 0] r_cnt;
    // reg                     r_vld;

    assign o_data = r_data;
    // assign o_vld  = r_vld;

    wire w_cnt_full;

    assign w_cnt_full = (r_cnt >= BIT_WIDTH);
    assign o_vld = w_cnt_full;

    always @(posedge i_clk) begin
        if (i_rst) begin
            r_data <= 0;
        end
        else if (i_ena) begin
            if (w_cnt_full) begin
                r_data <= r_data;
            end
            else begin
                r_data <= {r_data[BIT_WIDTH - 2 : 0], i_bit};
            end
        end
        else begin
            r_data <= r_data;
        end
    end

    always @(posedge i_clk) begin
        if (i_rst) begin
            r_cnt <= 0;
        end
        else if (i_ena) begin
            if (w_cnt_full) begin
                r_cnt <= r_cnt;
            end
            else begin
                r_cnt <= r_cnt + 1;
            end
        end
        else begin
            r_cnt <= r_cnt;
        end
    end

    // always @(posedge i_clk) begin
    //     if (i_rst) begin
    //         r_vld <= 1'b0;
    //     end
    //     else if (w_cnt_full) begin
    //         r_vld <= 1'b1;
    //     end
    //     else begin
    //         r_vld <= 1'b0;
    //     end
    // end

endmodule
