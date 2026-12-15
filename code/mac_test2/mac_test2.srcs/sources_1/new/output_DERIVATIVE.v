`timescale 1ns / 1ps

// RELU_DERIVATIVE_MSDF_V2
// 功能：计算 Clip ReLU 的导数
// 逻辑：
//   1. 前 3 拍 (INT_WIDTH) 累加计算精确的整数值
//   2. 根据整数值与窗口内首个非零小数位判断；未决时使用配置值
//   3. 输出导数: 1 (Linear Region), 0 (Saturated)

module output_DERIVATIVE #(
    parameter INT_WIDTH = 3,
    parameter FRAC_LOOKAHEAD = 1,
    parameter KEEP_RESULT = 0,
    parameter UNRESOLVED_DEFAULT = 1'b0,
    parameter DEADLINE_BYPASS = 0
)(
    input  wire i_clk,
    input  wire i_rst,
    input  wire i_ena,

    input  wire i_msdf_p,
    input  wire i_msdf_n,

    output wire o_derivative
);

    //==========================================================================
    // 状态定义
    //==========================================================================
    localparam ST_IDLE       = 2'd0;
    localparam ST_CALC_INT   = 2'd1; // 计算整数阶段
    localparam ST_CHECK_FRAC = 2'd2; // 检查小数阶段
    localparam ST_LATCH      = 2'd3; // 锁定输出结果

    reg [1:0] state;
    localparam INT_BITS = INT_WIDTH > 1 ? $clog2(INT_WIDTH+1) : 1;
    localparam FRAC_BITS = FRAC_LOOKAHEAD > 1 ? $clog2(FRAC_LOOKAHEAD) : 1;
    reg [INT_BITS-1:0] cycle_cnt;
    reg [FRAC_BITS-1:0] frac_cnt;

    // 累加器：用于存储整数部分的当前值
    // INT_WIDTH=3, 最大值可能达到 111(bin)=7, 最小值 -7
    // 4位有符号数足够 (-8 ~ 7)
    reg signed [INT_WIDTH:0] acc;
    reg held_derivative;
    wire nonzero = i_msdf_p ^ i_msdf_n;
    wire boundary = acc == 0 || acc == 1;
    wire deadline = frac_cnt == FRAC_LOOKAHEAD-1;
    wire decision = boundary && (nonzero ? (acc == 0 ? i_msdf_p : i_msdf_n) : UNRESOLVED_DEFAULT);
    wire preview = DEADLINE_BYPASS && !i_rst && i_ena && state == ST_CHECK_FRAC && deadline;
    assign o_derivative = preview ? decision : held_derivative;

    //==========================================================================
    // 主逻辑
    //==========================================================================
    always @(posedge i_clk) begin
        if (i_rst) begin
            state        <= ST_IDLE;
            held_derivative <= 1'b0;
            frac_cnt <= 0;
            cycle_cnt    <= 3'd0;
            acc          <= 4'd0;
        end else if (i_ena) begin
            case (state)
                //--------------------------------------------------------------
                // IDLE: 初始化
                //--------------------------------------------------------------
                ST_IDLE: begin
                    held_derivative <= 1'b0;
                    frac_cnt <= 0;
                    state <= INT_WIDTH == 1 ? ST_CHECK_FRAC : ST_CALC_INT;
                    
                    // 处理第一拍 (2^2)
                    // acc = 0 * 2 + input
                    if (i_msdf_p && !i_msdf_n)      acc <= 4'sd1;
                    else if (!i_msdf_p && i_msdf_n) acc <= -4'sd1;
                    else                            acc <= 4'sd0;
                    
                    cycle_cnt <= 3'd1; // 第一拍已处理
                end

                //--------------------------------------------------------------
                // 阶段1：整数累加 (Integer Accumulation)
                // 处理 2^1, 2^0 ...
                //--------------------------------------------------------------
                ST_CALC_INT: begin
                    // 1. 更新累加器: acc = (acc << 1) + input
                    // 注意：这里使用的是上一拍的 acc 和 当前拍的 input
                    if (i_msdf_p && !i_msdf_n)      acc <= (acc <<< 1) + 4'sd1;
                    else if (!i_msdf_p && i_msdf_n) acc <= (acc <<< 1) - 4'sd1;
                    else                            acc <= (acc <<< 1);
                    
                    // 2. 计数与状态跳转
                    if (cycle_cnt == INT_WIDTH - 1) begin
                        // 下一拍就是小数位了，当前拍处理完正好是完整的整数值
                        state <= ST_CHECK_FRAC;
                    end else begin
                        cycle_cnt <= cycle_cnt + 1'b1;
                    end
                end

                //--------------------------------------------------------------
                // 阶段2：检查小数窗口 (Fraction Check)
                // 此时 acc 寄存器中存储的是完整的整数部分的值
                //--------------------------------------------------------------
                ST_CHECK_FRAC: begin
                    if (!boundary || nonzero || deadline) begin
                        held_derivative <= decision;
                        state <= ST_LATCH;
                    end else begin
                        frac_cnt <= frac_cnt + 1'b1;
                    end
                end

                //--------------------------------------------------------------
                // 锁定状态 (Latch)
                //--------------------------------------------------------------
                ST_LATCH: begin
                    // 保持上一拍的 o_derivative 输出不变
                    // (此处代码省略赋值，reg 会保持原值)
                end

                default: state <= ST_IDLE;
            endcase
        end else begin
            // Reset
            state        <= ST_IDLE;
            if (!KEEP_RESULT) held_derivative <= 1'b0;
            frac_cnt <= 0;
            cycle_cnt    <= 3'd0;
            acc          <= 4'd0;
        end
    end

endmodule