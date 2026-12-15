`timescale 1ns / 1ps

module bp_784_12_10_test #(
    parameter integer LR_SHIFT = 4,
    parameter integer TRAIN_STEPS = 0
)(
    input wire i_clk, i_rst,
    output wire [9:0] w_loss_error_p, w_loss_error_n,
    output wire [11:0] u_bias_h_p, u_bias_h_n,
    output wire [9:0] u_bias_o_p, u_bias_o_n
);
    localparam INPUT_SIZE = 784;
    localparam HIDDEN_NEURONS = 12;
    localparam OUTPUT_NEURONS = 10;
    localparam W1_SIZE = INPUT_SIZE * HIDDEN_NEURONS;
    localparam W2_SIZE = OUTPUT_NEURONS * HIDDEN_NEURONS;
    localparam EXTRA = LR_SHIFT - 2;
    localparam UPDATE_WIDTH = LR_SHIFT == 5 ? 13 : 12;

    reg [7:0] cnt;
    reg [9:0] base_bram_addr, bram_addr;
    reg [6:0] base_label_addr, label_addr;
    reg [31:0] completed_steps;
    reg i_ena, i_ena_t;
    wire training = TRAIN_STEPS == 0 || completed_steps < TRAIN_STEPS;
    wire frame_rst = i_rst || cnt == 14;
    wire r_rst = i_rst || cnt < 8 || cnt == 87;
    wire r_ena = !r_rst && ((cnt >= 9 && cnt < 87) || cnt >= 93);
    wire [9:0] next_bram_base = base_bram_addr == 792 ? 10'd0 : base_bram_addr + 10'd8;
    wire [783:0] bit_plane_out;
    wire [9:0] label_onehot;
    reg [783:0] i_x;
    reg [9:0] i_t_p;

    always @(posedge i_clk) begin
        if (i_rst) begin
            cnt <= 0;
            base_bram_addr <= 0;
            base_label_addr <= 0;
            completed_steps <= 0;
        end else if (cnt == 97) begin
            cnt <= 14;
            base_bram_addr <= next_bram_base;
            base_label_addr <= base_label_addr == 99 ? 0 : base_label_addr + 1'b1;
            if (TRAIN_STEPS != 0 && training) completed_steps <= completed_steps + 1'b1;
        end else cnt <= cnt + 1'b1;
    end

    always @(posedge i_clk) begin
        if (i_rst) begin
            i_ena <= 0;
            i_ena_t <= 0;
            bram_addr <= 0;
            label_addr <= 0;
            i_x <= 0;
            i_t_p <= 0;
        end else begin
            i_ena <= (cnt >= 6 && cnt <= 14) || cnt >= 82;
            if (cnt >= 6 && cnt <= 13) bram_addr <= base_bram_addr + (cnt - 6);
            else if (cnt >= 82 && cnt <= 89) bram_addr <= base_bram_addr + (cnt - 82);
            else if (cnt >= 90) bram_addr <= next_bram_base + (cnt - 90);
            i_ena_t <= training && (cnt == 58 || cnt == 59);
            label_addr <= base_label_addr;
            i_x <= i_ena ? bit_plane_out : 784'b0;
            i_t_p <= i_ena_t ? label_onehot : 10'b0;
        end
    end
    bram_data_16x100 u_bram_img (.clka(i_clk), .ena(i_ena), .addra(bram_addr), .douta(bit_plane_out));
    bram_lable_16x100 u_bram_lbl (.clka(i_clk), .ena(i_ena_t), .addra(label_addr), .douta(label_onehot));

    function [8:0] initial_weight;
        input integer index;
        reg [31:0] mixed;
        begin
            mixed = (index + 1) * 32'h9e3779b9;
            mixed = (mixed ^ (mixed >> 16)) * 32'h85ebca6b;
            mixed = mixed ^ (mixed >> 13);
            initial_weight[8] = mixed[8];
            initial_weight[7:0] = index < W1_SIZE ? 8'd1 + mixed[0] : 8'd1 + mixed[2:0];
        end
    endfunction

    wire initializing = cnt < 8;
    wire w1_forward_enable = (cnt >= 9 && cnt <= 16) || cnt >= 93;
    wire w1_update_read_enable = cnt >= 85 && cnt <= 92;
    wire w2_read_enable = cnt >= 42 && cnt <= 49;
    wire i_calc_en = cnt >= 65 && cnt <= 72;
    wire i_weight_we = !i_rst && (initializing || (training && cnt >= 90));
    wire w2_write_enable = !i_rst && (initializing || (training && cnt >= 70 && cnt <= 77));
    wire [2:0] w1_read_addr = w1_update_read_enable ? cnt - 85 : cnt >= 93 ? cnt - 93 : cnt - 9;
    wire [2:0] w2_read_addr = i_calc_en ? cnt - 65 : cnt - 42;
    wire [2:0] i_bit_addr = initializing ? cnt[2:0] : cnt - 90;
    wire [2:0] i_bit_addr_W2 = initializing ? cnt[2:0] : cnt - 70;
    wire [W1_SIZE-1:0] global_weights_p_flat, global_weights_n_flat;
    wire [W2_SIZE-1:0] global_weights_p_flat2, global_weights_n_flat2;
    wire [W1_SIZE-1:0] w1_new_flat_p, w1_new_flat_n, w1_write_p, w1_write_n;
    wire [W2_SIZE-1:0] w2_new_flat_p, w2_new_flat_n, w2_write_p, w2_write_n;

    weight_bit_plane_mem #(.NUM_NEURONS(12), .INPUT_DIM(784), .SEPARATE_READ_ADDR(1)) u_mem_weights_p (
        .clk(i_clk), .we(i_weight_we), .bit_addr(i_bit_addr), .read_bit_addr(w1_read_addr),
        .w_data_flat(w1_write_p), .r_data_flat(global_weights_p_flat));
    weight_bit_plane_mem #(.NUM_NEURONS(12), .INPUT_DIM(784), .SEPARATE_READ_ADDR(1)) u_mem_weights_n (
        .clk(i_clk), .we(i_weight_we), .bit_addr(i_bit_addr), .read_bit_addr(w1_read_addr),
        .w_data_flat(w1_write_n), .r_data_flat(global_weights_n_flat));
    weight_bit_plane_mem #(.NUM_NEURONS(10), .INPUT_DIM(12), .SEPARATE_READ_ADDR(1)) u_mem_weights_p2 (
        .clk(i_clk), .we(w2_write_enable), .bit_addr(i_bit_addr_W2), .read_bit_addr(w2_read_addr),
        .w_data_flat(w2_write_p), .r_data_flat(global_weights_p_flat2));
    weight_bit_plane_mem #(.NUM_NEURONS(10), .INPUT_DIM(12), .SEPARATE_READ_ADDR(1)) u_mem_weights_n2 (
        .clk(i_clk), .we(w2_write_enable), .bit_addr(i_bit_addr_W2), .read_bit_addr(w2_read_addr),
        .w_data_flat(w2_write_n), .r_data_flat(global_weights_n_flat2));

    wire [11:0] w_hidden_z_p, w_hidden_z_n, w_hidden_y_p, w_hidden_y_n;
    wire [11:0] w_hidden_valid, w_hidden_dot, w_mma8_frac, w_h_derivative, delta_0_ena;
    wire [9:0] w_output_z_p, w_output_z_n, w_output_y_p, w_output_y_n;
    wire [9:0] w_output_valid, w_output_dot, derivate_valid, w_deriv_ena, w_o_derivative, o_y_dot;
    wire [9:0] w_delta_o_p, w_delta_o_n;
    wire [11:0] w_back_valid, w_back_sum_v, w_back_sum_p, w_back_sum_n, w_delta_h_p, w_delta_h_n;
    wire [7:0] ah_p [0:11], ah_n [0:11];
    wire [7:0] i_bias_h_p [0:11], i_bias_h_n [0:11];
    wire [7:0] i_bias_o_p [0:9], i_bias_o_n [0:9];
    wire w_out_ena = &w_hidden_dot;
    wire o_hidden;
    DFF #(.bit_width(1)) back_start (.i_clk(i_clk), .i_rst(frame_rst), .i_ena(1'b1),
        .i_data(o_y_dot[0]), .o_data(o_hidden));

    wire [43:0] delta_pipe [0:EXTRA];
    assign delta_pipe[0] = {w_delta_h_p, w_delta_h_n, w_delta_o_p, w_delta_o_n};
    wire [11:0] scaled_h_p, scaled_h_n;
    wire [9:0] scaled_o_p, scaled_o_n;
    assign {scaled_h_p, scaled_h_n, scaled_o_p, scaled_o_n} = delta_pipe[EXTRA];
    wire [783:0] w1_replay_input = w1_update_read_enable ? i_x : 784'b0;
    wire [2:0] activation_plane = cnt - 64;
    wire replay_ah = cnt >= 64 && cnt <= 71;
    genvar stage, hidden, output_id, pixel;
    generate
        for (stage = 0; stage < EXTRA; stage = stage + 1) begin : GRADIENT_DELAY
            DFF #(.bit_width(44)) delay (.i_clk(i_clk), .i_rst(frame_rst), .i_ena(1'b1),
                .i_data(delta_pipe[stage]), .o_data(delta_pipe[stage+1]));
        end
        for (hidden = 0; hidden < HIDDEN_NEURONS; hidden = hidden + 1) begin : GEN_HIDDEN
            wire [783:0] current_neuron_w_p = global_weights_p_flat[hidden*784 +: 784];
            wire [783:0] current_neuron_w_n = global_weights_n_flat[hidden*784 +: 784];
            hidden_neuron_784_input u_hidden_neuron (
                .i_clk(i_clk), .i_rst(r_rst), .i_ena(r_ena),
                .i_inputs_p(w1_forward_enable ? i_x : 784'b0), .i_inputs_n(784'b0),
                .i_weights_p(w1_forward_enable ? current_neuron_w_p : 784'b0),
                .i_weights_n(w1_forward_enable ? current_neuron_w_n : 784'b0),
                .i_bias_p(w1_forward_enable && i_bias_h_p[hidden][7-w1_read_addr]),
                .i_bias_n(w1_forward_enable && i_bias_h_n[hidden][7-w1_read_addr]),
                .w_mma8_frac(w_mma8_frac[hidden]), .o_dot2(w_hidden_valid[hidden]), .o_dot3(w_hidden_dot[hidden]),
                .w_sum2_z_p(w_hidden_z_p[hidden]), .w_sum2_z_n(w_hidden_z_n[hidden]),
                .o_output_p(w_hidden_y_p[hidden]), .o_output_n(w_hidden_y_n[hidden]),
                .ah_p(ah_p[hidden]), .ah_n(ah_n[hidden]));
            DFF #(.bit_width(1)) derivative_start (.i_clk(i_clk), .i_rst(frame_rst), .i_ena(1'b1),
                .i_data(w_mma8_frac[hidden]), .o_data(delta_0_ena[hidden]));
            output_DERIVATIVE #(.FRAC_LOOKAHEAD(8), .KEEP_RESULT(1)) u_hidden_deriv (
                .i_clk(i_clk), .i_rst(frame_rst), .i_ena(delta_0_ena[hidden]),
                .i_msdf_p(w_hidden_z_p[hidden]), .i_msdf_n(w_hidden_z_n[hidden]), .o_derivative(w_h_derivative[hidden]));
            wire [9:0] column_p, column_n;
            for (output_id = 0; output_id < OUTPUT_NEURONS; output_id = output_id + 1) begin : COLUMN
                assign column_p[output_id] = global_weights_p_flat2[output_id*12+hidden];
                assign column_n[output_id] = global_weights_n_flat2[output_id*12+hidden];
            end
            hidden_error_calc_node u_hidden_error_node (
                .i_clk(i_clk), .i_rst(frame_rst), .i_calc_en(i_calc_en), .i_mul_ena({OUTPUT_NEURONS{o_hidden}}),
                .i_delta_o_p(w_delta_o_p), .i_delta_o_n(w_delta_o_n), .i_weight_col_p(column_p), .i_weight_col_n(column_n),
                .o_back_sum_p(w_back_sum_p[hidden]), .o_back_sum_n(w_back_sum_n[hidden]),
                .o_deriv_valid(w_back_valid[hidden]), .o_final_dot(w_back_sum_v[hidden]));
            output_GRADIENT u_hidden_grad (
                .i_clk(i_clk), .i_rst(frame_rst), .i_ena(w_back_sum_v[hidden]),
                .i_error_p(w_back_sum_p[hidden]), .i_error_n(w_back_sum_n[hidden]),
                .i_derivative(w_h_derivative[hidden]), .o_delta_p(w_delta_h_p[hidden]), .o_delta_n(w_delta_h_n[hidden]));
            bp784_bias #(.START(82), .INITIAL_WORD(8+hidden)) b1 (
                .clk(i_clk), .reset(i_rst), .frame_reset(frame_rst), .training(training), .cnt(cnt),
                .delta_p(scaled_h_p[hidden]), .delta_n(scaled_h_n[hidden]),
                .digit_p(u_bias_h_p[hidden]), .digit_n(u_bias_h_n[hidden]),
                .word_p(i_bias_h_p[hidden]), .word_n(i_bias_h_n[hidden]));
            for (pixel = 0; pixel < INPUT_SIZE; pixel = pixel + 1) begin : GEN_UPD_W1_IN
                localparam INDEX = hidden*INPUT_SIZE+pixel;
                localparam [8:0] SEED = initial_weight(INDEX);
                assign w1_write_p[INDEX] = initializing ? (!SEED[8] && SEED[7-i_bit_addr]) : w1_new_flat_p[INDEX];
                assign w1_write_n[INDEX] = initializing ? ( SEED[8] && SEED[7-i_bit_addr]) : w1_new_flat_n[INDEX];
                MSDF_MUL_ADD #(.bit_width(UPDATE_WIDTH)) u_upd_w1 (
                    .i_clk(i_clk), .i_rst(frame_rst), .i_ena(training && w_back_sum_v[hidden]),
                    .i_x_p(scaled_h_p[hidden]), .i_x_n(scaled_h_n[hidden]),
                    .i_y_p(w1_replay_input[pixel]), .i_y_n(1'b0),
                    .i_a_p(w1_update_read_enable && current_neuron_w_p[pixel]),
                    .i_a_n(w1_update_read_enable && current_neuron_w_n[pixel]),
                    .o_z_p(w1_new_flat_p[INDEX]), .o_z_n(w1_new_flat_n[INDEX]), .o_unit(), .o_frac(), .o_int());
            end
        end
        for (output_id = 0; output_id < OUTPUT_NEURONS; output_id = output_id + 1) begin : GEN_OUTPUT
            wire [11:0] neuron_w_p2 = global_weights_p_flat2[output_id*12 +: 12];
            wire [11:0] neuron_w_n2 = global_weights_n_flat2[output_id*12 +: 12];
            output_neuron u_output_neuron (
                .i_clk(i_clk), .i_rst(frame_rst), .i_ena(w_out_ena),
                .i_hidden_y_p(w_hidden_y_p), .i_hidden_y_n(w_hidden_y_n),
                .i_weights_p(w2_read_enable ? neuron_w_p2 : 12'b0), .i_weights_n(w2_read_enable ? neuron_w_n2 : 12'b0),
                .i_bias_p(w2_read_enable && i_bias_o_p[output_id][7-w2_read_addr]),
                .i_bias_n(w2_read_enable && i_bias_o_n[output_id][7-w2_read_addr]),
                .w_sum2_z_p(w_output_z_p[output_id]), .w_sum2_z_n(w_output_z_n[output_id]),
                .o_dot2(w_output_valid[output_id]), .derivate_valid(derivate_valid[output_id]),
                .o_final_p(w_output_y_p[output_id]), .o_final_n(w_output_y_n[output_id]), .o_final_dot(w_output_dot[output_id]));
            MSDF_ADD u_loss_sub (
                .i_clk(i_clk), .i_rst(frame_rst), .i_ena(w_output_dot[output_id]), .i_dot(w_output_dot[output_id]),
                .i_x_p(w_output_y_n[output_id]), .i_x_n(w_output_y_p[output_id]),
                .i_y_p(i_t_p[output_id]), .i_y_n(1'b0), .o_valid(), .o_dot(o_y_dot[output_id]),
                .o_z_p(w_loss_error_p[output_id]), .o_z_n(w_loss_error_n[output_id]));
            DFF #(.bit_width(1)) derivative_start (.i_clk(i_clk), .i_rst(frame_rst), .i_ena(1'b1),
                .i_data(derivate_valid[output_id]), .o_data(w_deriv_ena[output_id]));
            output_DERIVATIVE #(.FRAC_LOOKAHEAD(4), .KEEP_RESULT(1), .UNRESOLVED_DEFAULT(1'b1), .DEADLINE_BYPASS(1)) u_out_deriv (
                .i_clk(i_clk), .i_rst(frame_rst), .i_ena(w_deriv_ena[output_id]),
                .i_msdf_p(w_output_z_p[output_id]), .i_msdf_n(w_output_z_n[output_id]), .o_derivative(w_o_derivative[output_id]));
            output_GRADIENT u_out_grad (
                .i_clk(i_clk), .i_rst(frame_rst), .i_ena(o_y_dot[output_id]),
                .i_error_p(w_loss_error_p[output_id]), .i_error_n(w_loss_error_n[output_id]),
                .i_derivative(w_o_derivative[output_id]), .o_delta_p(w_delta_o_p[output_id]), .o_delta_n(w_delta_o_n[output_id]));
            bp784_bias #(.START(63), .INITIAL_WORD(12)) b2 (
                .clk(i_clk), .reset(i_rst), .frame_reset(frame_rst), .training(training), .cnt(cnt),
                .delta_p(scaled_o_p[output_id]), .delta_n(scaled_o_n[output_id]),
                .digit_p(u_bias_o_p[output_id]), .digit_n(u_bias_o_n[output_id]),
                .word_p(i_bias_o_p[output_id]), .word_n(i_bias_o_n[output_id]));
            for (hidden = 0; hidden < HIDDEN_NEURONS; hidden = hidden + 1) begin : GEN_UPD_W2_HID
                localparam INDEX = output_id*HIDDEN_NEURONS+hidden;
                localparam [8:0] SEED = initial_weight(W1_SIZE+INDEX);
                assign w2_write_p[INDEX] = initializing ? (!SEED[8] && SEED[7-i_bit_addr_W2]) : w2_new_flat_p[INDEX];
                assign w2_write_n[INDEX] = initializing ? ( SEED[8] && SEED[7-i_bit_addr_W2]) : w2_new_flat_n[INDEX];
                MSDF_MUL_ADD #(.bit_width(UPDATE_WIDTH)) u_upd_w2 (
                    .i_clk(i_clk), .i_rst(frame_rst), .i_ena(training && cnt >= 63),
                    .i_x_p(scaled_o_p[output_id]), .i_x_n(scaled_o_n[output_id]),
                    .i_y_p(replay_ah && ah_p[hidden][7-activation_plane]), .i_y_n(replay_ah && ah_n[hidden][7-activation_plane]),
                    .i_a_p(i_calc_en && neuron_w_p2[hidden]), .i_a_n(i_calc_en && neuron_w_n2[hidden]),
                    .o_z_p(w2_new_flat_p[INDEX]), .o_z_n(w2_new_flat_n[INDEX]), .o_unit(), .o_frac(), .o_int());
            end
        end
    endgenerate
endmodule

module bp784_bias #(
    parameter integer START = 82,
    parameter [7:0] INITIAL_WORD = 0
)(
    input wire clk, reset, frame_reset, training,
    input wire [7:0] cnt,
    input wire delta_p, delta_n,
    output wire digit_p, digit_n,
    output reg [7:0] word_p, word_n
);
    wire enable = training && cnt >= START;
    wire [2:0] plane = cnt - START;
    wire old_valid = enable && cnt < START+8;
    wire dot;
    reg [6:0] prefix_p, prefix_n;
    reg [3:0] collected;
    MSDF_ADD update_bias (
        .i_clk(clk), .i_rst(frame_reset), .i_ena(enable), .i_dot(enable),
        .i_x_p(old_valid && word_p[7-plane]), .i_x_n(old_valid && word_n[7-plane]),
        .i_y_p(delta_p), .i_y_n(delta_n), .o_z_p(digit_p), .o_z_n(digit_n), .o_valid(), .o_dot(dot));
    always @(posedge clk) begin
        if (reset) begin
            word_p <= INITIAL_WORD;
            word_n <= 0;
        end else if (!frame_reset && training && dot && collected == 7) begin
            word_p <= {prefix_p, digit_p};
            word_n <= {prefix_n, digit_n};
        end
        if (frame_reset) begin
            collected <= 0;
            prefix_p <= 0;
            prefix_n <= 0;
        end else if (training && dot && collected < 8) begin
            prefix_p <= {prefix_p[5:0], digit_p};
            prefix_n <= {prefix_n[5:0], digit_n};
            collected <= collected + 1'b1;
        end
    end
endmodule