`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2026/01/17 20:55:10
// Design Name: 
// Module Name: TB_784_12_10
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


module TB_784_12_10(

    );
     reg i_clk;

    initial i_clk = 0;
    always #10 i_clk = ~i_clk;

    reg i_rst;

    initial begin
        i_rst = 1;

        #500
        i_rst = 0;
    end
    bp_784_12_10_test #(.TRAIN_STEPS(100)) tb (
        .i_clk  (i_clk  ),
        .i_rst  (i_rst  )
    );
    reg [783:0] images [0:799];
    reg [9:0] labels [0:99];
    integer frame = 0, image_reads = 0, label_reads = 0, replay_reads = 0;
    integer sample_id, plane;
    time previous_end = 0;
    initial begin
        $readmemb("bram_data_16x100.mif", images);
        $readmemb("bram_lable_16x100.mif", labels);
    end
    always @(posedge i_clk) if (!i_rst) begin
        if (tb.training !== (frame < 100) || tb.base_label_addr !== frame % 100 || tb.base_bram_addr !== (frame % 100)*8)
            $fatal(1, "Frame/address mismatch at frame %0d", frame);
        if (tb.w1_forward_enable) begin
            sample_id = (frame + (tb.cnt >= 93)) % 100;
            plane = tb.cnt >= 93 ? tb.cnt-93 : tb.cnt-9;
            if (tb.w1_read_addr !== plane || tb.i_x !== images[sample_id*8+plane] || (^tb.i_x) === 1'bx)
                $fatal(1, "Forward input mismatch frame=%0d cnt=%0d", frame, tb.cnt);
            image_reads = image_reads+1;
        end
        if (tb.cnt >= 85 && tb.cnt <= 92) begin
            if (tb.w1_replay_input !== images[(frame%100)*8+tb.cnt-85]) $fatal(1, "Replay mismatch");
            replay_reads = replay_reads+1;
        end
        if (tb.cnt == 61) begin
            if (tb.i_t_p !== (frame < 100 ? labels[frame%100] : 10'b0)) $fatal(1, "Label mismatch");
            label_reads = label_reads+1;
        end
        if (tb.cnt > 61 && tb.i_t_p !== 0) $fatal(1, "Nonzero target suffix");
        if (tb.i_weight_we !== (tb.cnt < 8 || (frame < 100 && tb.cnt >= 90)) ||
            tb.w2_write_enable !== (tb.cnt < 8 || (frame < 100 && tb.cnt >= 70 && tb.cnt <= 77)))
            $fatal(1, "Write enable mismatch");
        if (tb.cnt == 97) begin
            if (previous_end && $time-previous_end != 1680) $fatal(1, "Expected 84 clocks per frame");
            previous_end = $time;
            frame <= frame+1;
            if (frame == 101) begin
                if (image_reads != 821 || replay_reads != 816 || label_reads != 102) $fatal(1, "Coverage missing");
                $display("CONTROL784_PASS frames=102 period=84 image_planes=%0d replay_planes=%0d labels=%0d", image_reads, replay_reads, label_reads);
                $finish;
            end
        end
    end
endmodule

`ifdef BP784_CONTROL_ONLY
module bram_data_16x100(input clka, input ena, input [9:0] addra, output reg [783:0] douta);
    always @(posedge clka) if (ena) douta <= TB_784_12_10.images[addra];
endmodule
module bram_lable_16x100(input clka, input ena, input [6:0] addra, output reg [9:0] douta);
    always @(posedge clka) if (ena) douta <= TB_784_12_10.labels[addra];
endmodule
`endif
