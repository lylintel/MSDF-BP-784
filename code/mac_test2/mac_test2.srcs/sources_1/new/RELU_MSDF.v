`timescale 1ns / 1ps
// CLIP_RELU_MSDF_V7 (Flattened / Synthesizable)
// 功能：torch.clamp(x, 0.0, 1.0)
// 修改：移除 function 和 task，展开为纯 RTL 逻辑

module RELU_MSDF (
    input  wire i_clk,
    input  wire i_rst,
    input  wire i_ena,

    // 输入数据与控制
    input  wire i_dot,     // 输入小数点标志 (高电平表示当前是 2^0 位)
    input  wire i_msdf_p,
    input  wire i_msdf_n,
    
    // 输出数据与控制
    output reg  o_dot,     // 输出小数点标志 (与 o_relu 同步)
    output reg  o_relu_p,
    output reg  o_relu_n
);

    //==========================================================================
    // 状态定义
    //==========================================================================
    // 主状态机
    localparam ST_INTEGER = 2'd0; // 处理所有整数位
    localparam ST_FRAC    = 2'd1; // 处理小数位

    // 小数处理子状态 (用于 ST_FRAC)
    localparam SUB_EDGE_MAX = 3'd1; // 1.0 边界
    localparam SUB_EDGE_MIN = 3'd2; // 0.0 边界
    localparam SUB_IDENTITY = 3'd3; // 直通
    localparam SUB_FORCE_0  = 3'd4; // 强制0

    // 高位趋势状态 (用于 ST_INTEGER)
    localparam TR_NEUTRAL    = 3'd0; // 全0
    localparam TR_POS_ACTIVE = 3'd1; // 积累了一个高位的 +1 (Virtual +1)
    localparam TR_NEG_ACTIVE = 3'd2; // 积累了一个高位的 -1 (Virtual -1)
    localparam TR_SAT_MAX    = 3'd3; // 确定 > 1
    localparam TR_SAT_MIN    = 3'd4; // 确定 < 0

    //==========================================================================
    // 寄存器
    //==========================================================================
    reg [1:0]   main_state;
    reg [2:0]   sub_state;
    reg [2:0]   trend_state;

    //==========================================================================
    // 组合逻辑：计算下一个趋势状态 (替代 next_trend 函数)
    //==========================================================================
    reg [2:0] w_next_trend;

    always @(*) begin
        // 默认保持
        w_next_trend = trend_state;
        
        case (trend_state)
            TR_NEUTRAL: begin
                if (i_msdf_p && !i_msdf_n)      w_next_trend = TR_POS_ACTIVE;
                else if (!i_msdf_p && i_msdf_n) w_next_trend = TR_NEG_ACTIVE;
                else                            w_next_trend = TR_NEUTRAL;
            end
            TR_POS_ACTIVE: begin 
                if (!i_msdf_p && i_msdf_n)      w_next_trend = TR_POS_ACTIVE; // +2 -1 = +1
                else                            w_next_trend = TR_SAT_MAX;    // >= +2
            end
            TR_NEG_ACTIVE: begin 
                if (i_msdf_p && !i_msdf_n)      w_next_trend = TR_NEG_ACTIVE; // -2 +1 = -1
                else                            w_next_trend = TR_SAT_MIN;    // <= -2
            end
            TR_SAT_MAX: w_next_trend = TR_SAT_MAX;
            TR_SAT_MIN: w_next_trend = TR_SAT_MIN;
            default:    w_next_trend = TR_NEUTRAL;
        endcase
    end

    //==========================================================================
    // 时序逻辑：主状态机
    //==========================================================================
    always @(posedge i_clk) begin
        if (i_rst) begin
            main_state  <= ST_INTEGER;
            sub_state   <= SUB_EDGE_MIN;
            trend_state <= TR_NEUTRAL;
            o_relu_p    <= 1'b0;
            o_relu_n    <= 1'b0;
            o_dot       <= 1'b0;
        end else if (i_ena) begin
            case (main_state)
                //--------------------------------------------------------------
                // 阶段1：整数处理 (Integer Phase)
                //--------------------------------------------------------------
                ST_INTEGER: begin
                    if (i_dot == 1'b0) begin
                        // [情况A] i_dot 为低：高位整数 (>2^0)
                        // 输出保持 0
                        o_relu_p <= 1'b0;
                        o_relu_n <= 1'b0;
                        o_dot    <= 1'b0;
                        
                        // 使用组合逻辑计算出的结果更新寄存器
                        trend_state <= w_next_trend;
                    end else begin
                        // [情况B] i_dot 为高：单位整数 (2^0)
                        // 将原 task handle_unit_int 的逻辑内联在此处
                        
                        main_state <= ST_FRAC; // 下一拍进入小数阶段
                        o_dot      <= 1'b1;    // 标记小数点

                        case (trend_state)
                            // --- 之前高位全是0 ---
                            TR_NEUTRAL: begin
                                if (i_msdf_p && !i_msdf_n) begin      
                                    // Input +1 -> 1.0 (Edge Max)
                                    o_relu_p <= 1'b1; o_relu_n <= 1'b0; sub_state <= SUB_EDGE_MAX;
                                end else if (!i_msdf_p && i_msdf_n) begin 
                                    // Input -1 -> -1.0 (Clip)
                                    o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                                end else begin          
                                    // Input 0 -> 0.0 (Edge Min)
                                    o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_EDGE_MIN;
                                end
                            end

                            // --- 之前积累了 +2 ---
                            TR_POS_ACTIVE: begin
                                if (!i_msdf_p && i_msdf_n) begin 
                                    // Virtual(+2) + Input(-1) = 1.0
                                    o_relu_p <= 1'b1; o_relu_n <= 1'b0; sub_state <= SUB_EDGE_MAX;
                                end else begin
                                    // >= 2.0 -> Clip
                                    o_relu_p <= 1'b1; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                                end
                            end

                            // --- 之前积累了 -2 ---
                            TR_NEG_ACTIVE: begin
                                if (i_msdf_p && !i_msdf_n) begin
                                    // Virtual(-2) + Input(+1) = -1.0 -> Clip
                                    o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                                end else begin
                                    // <= -2.0 -> Clip
                                    o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                                end
                            end

                            // --- 之前已经饱和 ---
                            TR_SAT_MAX: begin
                                // 已经 > 1，强制 Clip 到 1.0 (当前位出1，后续补0)
                                o_relu_p <= 1'b1; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                            end
                            TR_SAT_MIN: begin
                                // 已经 < 0，强制 Clip 到 0.0
                                o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                            end
                            
                            default: begin 
                                o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_EDGE_MIN;
                            end
                        endcase
                    end
                end

                //--------------------------------------------------------------
                // 阶段2：小数部分 (Fraction Phase)
                //--------------------------------------------------------------
                ST_FRAC: begin
                    //o_dot <= 1'b0;

                    case (sub_state)
                        SUB_EDGE_MAX: begin // 1.0 边界
                            if (i_msdf_p && !i_msdf_n) begin // 1.1 -> >1 -> Clip
                                o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                            end else if (!i_msdf_p && i_msdf_n) begin // 1.-1 -> 0.5 -> Identity
                                o_relu_p <= 1'b0; o_relu_n <= 1'b1; sub_state <= SUB_IDENTITY;
                            end else begin // 1.0 -> Wait
                                o_relu_p <= 1'b0; o_relu_n <= 1'b0;
                            end
                        end

                        SUB_EDGE_MIN: begin // 0.0 边界
                            if (i_msdf_p && !i_msdf_n) begin // 0.1 -> 0.5 -> Identity
                                o_relu_p <= 1'b1; o_relu_n <= 1'b0; sub_state <= SUB_IDENTITY;
                            end else if (!i_msdf_p && i_msdf_n) begin // 0.-1 -> -0.5 -> Clip
                                o_relu_p <= 1'b0; o_relu_n <= 1'b0; sub_state <= SUB_FORCE_0;
                            end else begin // 0.0 -> Wait
                                o_relu_p <= 1'b0; o_relu_n <= 1'b0;
                            end
                        end

                        SUB_IDENTITY: begin
                            o_relu_p <= i_msdf_p;
                            o_relu_n <= i_msdf_n;
                        end

                        SUB_FORCE_0: begin
                            o_relu_p <= 1'b0;
                            o_relu_n <= 1'b0;
                        end
                        
                        default: begin 
                            o_relu_p <= 1'b0; o_relu_n <= 1'b0; 
                        end
                    endcase
                end
            endcase
        end else begin
            // Reset when ena is low
            main_state  <= ST_INTEGER;
            trend_state <= TR_NEUTRAL;
            o_relu_p    <= 1'b0;
            o_relu_n    <= 1'b0;
            o_dot       <= 1'b0;
        end
    end

endmodule