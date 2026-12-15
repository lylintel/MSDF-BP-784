module weight_bit_plane_mem #(
    parameter NUM_NEURONS = 12,    // 神经元数量 (组数)
    parameter INPUT_DIM   = 784,
    parameter SEPARATE_READ_ADDR = 0
)(
    input  wire clk,
    input  wire we,                // 写使能: 高电平写入
    input  wire [2:0] bit_addr,    // 位地址: 0~7 (决定读写8bit权重中的哪一位)
    
    // 宽总线接口 (Flattened)
    // 输入: 当前Bit平面要写入的 9408 bit 数据
    input  wire [NUM_NEURONS*INPUT_DIM-1 : 0] w_data_flat, 
    
    // 输出: 当前Bit平面读出的 9408 bit 数据
    output wire [NUM_NEURONS*INPUT_DIM-1 : 0] r_data_flat,
    input wire [2:0] read_bit_addr
);

    // ============================================================
    // 1. 信号解包 (Unpacking) & 打包 (Packing)
    // ============================================================
    // 为了配合你的 generate 循环，我们先定义二维数组信号
    wire [INPUT_DIM-1 : 0] w_data_2d [0 : NUM_NEURONS-1];
    wire [INPUT_DIM-1 : 0] r_data_2d [0 : NUM_NEURONS-1];

    genvar k;
    generate
        for (k = 0; k < NUM_NEURONS; k = k + 1) begin : PACK_UNPACK
            // 将平铺的输入总线切片，分配给对应的神经元
            assign w_data_2d[k] = w_data_flat[ (k+1)*INPUT_DIM-1 : k*INPUT_DIM ];
            
            // 将各神经元读出的数据拼接回平铺的总线
            assign r_data_flat[ (k+1)*INPUT_DIM-1 : k*INPUT_DIM ] = r_data_2d[k];
        end
    endgenerate

    // ============================================================
    // 2. 核心存储逻辑 (使用 Generate 分离 12 个神经元)
    // ============================================================
    genvar i;
    generate
        // 对应你的需求：将 784*12 分成 12 个循环分别操作
        for (i = 0; i < NUM_NEURONS; i = i + 1) begin : NEURON_BLOCK
            
            // --- 定义存储器 ---
            // 深度为8 (对应8-bit权重的8个位平面)
            // 宽度为784 (该神经元的所有输入权重)
            // FPGA 综合器会自动将其映射为 Distributed RAM (LUTRAM)
            reg [INPUT_DIM-1 : 0] mem_plane [0 : 7];

            // --- 写入逻辑 ---
            always @(posedge clk) begin
                if (we) begin
                    // 写入当前神经元、当前位平面的 784 bit 数据
                    mem_plane[bit_addr] <= w_data_2d[i];
                end
            end

            // --- 读取逻辑 ---
            // 读出当前神经元、当前位平面的 784 bit 数据
            assign r_data_2d[i] = mem_plane[SEPARATE_READ_ADDR ? read_bit_addr : bit_addr];
            
        end
    endgenerate

endmodule