`timescale 1ns/1ps
module tb_digit;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;
    integer tick, result;
    reg signed [15:0] left, right, addend;
    wire pos, neg, unit_digit;

    function automatic digit(input signed [15:0] word, input integer index);
        reg [15:0] magnitude;
        begin
            magnitude = word < 0 ? -word : word;
            digit = index < 8 ? magnitude[7-index] : 1'b0;
        end
    endfunction

    MSDF_MUL_ADD #(.bit_width(16)) dut (
        .i_clk(clk), .i_rst(rst), .i_ena(!rst),
        .i_x_p(left > 0 && digit(left,tick)), .i_x_n(left < 0 && digit(left,tick)),
        .i_y_p(right > 0 && digit(right,tick)), .i_y_n(right < 0 && digit(right,tick)),
        .i_a_p(addend > 0 && digit(addend,tick)), .i_a_n(addend < 0 && digit(addend,tick)),
        .o_z_p(pos), .o_z_n(neg), .o_unit(unit_digit)
    );

    task automatic check(input integer operand_x, operand_y, offset);
        begin
            left = operand_x;
            right = operand_y;
            addend = offset;
            rst = 1;
            @(negedge clk);
            rst = 0;
            result = 0;
            for (tick=0; tick<=19; tick=tick+1) begin
                @(negedge clk);
                if (tick >= 3) result = 2*result + pos - neg;
                if (pos !== neg || tick == 3) $display("tick=%0d unit=%b p=%b n=%b",tick,unit_digit,pos,neg);
            end
            if (result !== operand_x*operand_y + 256*offset)
                $fatal(1,"x=%0d y=%0d a=%0d result=%0d expected=%0d",operand_x,operand_y,offset,result,operand_x*operand_y+256*offset);
        end
    endtask

    initial begin
        check(64,64,0);
        check(0,0,64);
        check(-35,70,18);
        check(127,-127,-32);
        check(-1,-1,0);
        $display("BP_DIGIT_PASS");
        $finish;
    end
endmodule