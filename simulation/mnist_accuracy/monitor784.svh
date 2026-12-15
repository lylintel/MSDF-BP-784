    integer metrics;
    integer hidden_score [0:11], output_prefix [0:9], hidden_prefix [0:11];
    integer previous_word [0:9527];
    reg [9407:0] bank1_p [0:7], bank1_n [0:7];
    reg [119:0] bank2_p [0:7], bank2_n [0:7];
    reg [9:0] output_active, expected_output;
    reg [11:0] hidden_active, expected_hidden;
    integer changed1, changed2, low1, high1, low2, high2;
    time previous_end = 0;

    initial begin
        metrics = $fopen("metrics.csv", "w");
        if (!metrics || LR_SHIFT < 2 || LR_SHIFT > 5) $fatal(1, "Metrics setup failed");
        $display("BP784 shift=%0d", LR_SHIFT);
        $fwrite(metrics, "frame,hidden_saturated,hidden_gradient,output_gradient,w1_changed,w2_changed,w1_min,w1_max,w2_min,w2_max\n");
    end

    task automatic sample_parameters;
        integer value;
        if (dut.i_weight_we) begin
            bank1_p[dut.i_bit_addr] = dut.w1_write_p;
            bank1_n[dut.i_bit_addr] = dut.w1_write_n;
            if (dut.i_bit_addr == 7) begin
                low1 = 256; high1 = -256;
                for (integer index = 0; index < 9408; index++) begin
                    value = 0;
                    for (integer plane = 0; plane < 8; plane++)
                        value = 2*value + bank1_p[plane][index] - bank1_n[plane][index];
                    if ($isunknown(value) || (dut.initializing && value == 0)) $fatal(1, "Invalid W1");
                    if (value < low1) low1 = value;
                    if (value > high1) high1 = value;
                    if (!dut.initializing && previous_word[index] != value) changed1++;
                    previous_word[index] = value;
                end
            end
        end
        if (dut.w2_write_enable) begin
            bank2_p[dut.i_bit_addr_W2] = dut.w2_write_p;
            bank2_n[dut.i_bit_addr_W2] = dut.w2_write_n;
            if (dut.i_bit_addr_W2 == 7) begin
                low2 = 256; high2 = -256;
                for (integer index = 0; index < 120; index++) begin
                    value = 0;
                    for (integer plane = 0; plane < 8; plane++)
                        value = 2*value + bank2_p[plane][index] - bank2_n[plane][index];
                    if ($isunknown(value) || (dut.initializing && value == 0)) $fatal(1, "Invalid W2");
                    if (value < low2) low2 = value;
                    if (value > high2) high2 = value;
                    if (!dut.initializing && previous_word[9408+index] != value) changed2++;
                    previous_word[9408+index] = value;
                end
            end
        end
    endtask

    task automatic monitor_network;
        integer position;
        position = dut.cnt;
        if (dut.training !== training) $fatal(1, "Freeze timing mismatch");
        if (position == 14) begin
            changed1 = 0; changed2 = 0;
            hidden_active = 0; output_active = 0;
            for (integer index = 0; index < 12; index++) begin
                hidden_score[index] = 0;
                hidden_prefix[index] = 0;
            end
            for (integer index = 0; index < 10; index++) output_prefix[index] = 0;
        end
        if (dut.i_weight_we !== (position < 8 || (training && position >= 90)) ||
            dut.w2_write_enable !== (position < 8 || (training && position >= 70 && position <= 77)))
            $fatal(1, "Parameter write outside scheduled window");
        if (dut.w1_forward_enable || dut.w1_update_read_enable) begin
            if (dut.global_weights_p_flat !== bank1_p[dut.w1_read_addr] || dut.global_weights_n_flat !== bank1_n[dut.w1_read_addr])
                $fatal(1, "W1 data not aligned");
        end
        if (dut.w2_read_enable || dut.i_calc_en) begin
            if (dut.global_weights_p_flat2 !== bank2_p[dut.w2_read_addr] || dut.global_weights_n_flat2 !== bank2_n[dut.w2_read_addr])
                $fatal(1, "W2 data not aligned");
        end
        if (position >= 85 && position <= 92 && dut.w1_replay_input !== images[8*sample_index+position-85])
            $fatal(1, "W1 replay mismatch at frame %0d cnt %0d", frame, position);
        if (position >= 39 && position <= 49) begin
            if (dut.delta_0_ena !== 12'hfff) $fatal(1, "Missing hidden derivative digit at cnt %0d", position);
            for (integer index = 0; index < 12; index++) begin
                hidden_prefix[index] = 2*hidden_prefix[index] + dut.w_hidden_z_p[index] - dut.w_hidden_z_n[index];
                expected_hidden[index] = hidden_prefix[index] > 0 && hidden_prefix[index] < 256;
            end
        end
        if (position >= 42 && position <= 57) begin
            if (dut.w_hidden_dot !== 12'hfff || $isunknown({dut.w_hidden_y_p,dut.w_hidden_y_n})) $fatal(1, "Hidden digit cnt=%0d", position);
            for (integer index = 0; index < 12; index++)
                hidden_score[index] = 2*hidden_score[index] + dut.w_hidden_y_p[index] - dut.w_hidden_y_n[index];
        end
        if (position >= 58 && position <= 64) begin
            if (dut.w_deriv_ena !== 10'h3ff) $fatal(1, "Missing output derivative digit at cnt %0d", position);
            for (integer index = 0; index < 10; index++) begin
                output_prefix[index] = 2*output_prefix[index] + dut.w_output_z_p[index] - dut.w_output_z_n[index];
                expected_output[index] = output_prefix[index] >= 0 && output_prefix[index] <= 16;
            end
        end
        if (position >= 64 && (dut.o_y_dot !== 10'h3ff || dut.w_o_derivative !== expected_output))
            $fatal(1, "Output consumer mismatch frame=%0d cnt=%0d", frame, position);
        if (position >= 83 && (dut.w_back_sum_v !== 12'hfff || dut.w_h_derivative !== expected_hidden))
            $fatal(1, "Hidden consumer mismatch frame=%0d cnt=%0d", frame, position);
        if (position >= 65 && position <= 72) output_active |= dut.w_delta_o_p ^ dut.w_delta_o_n;
        if (position >= 84 && position <= 91) hidden_active |= dut.w_delta_h_p ^ dut.w_delta_h_n;
        if (position == 97) begin
            if (previous_end != 0 && $time-previous_end != 840) $fatal(1, "Frame period changed");
            previous_end = $time;
        end
        sample_parameters();
    endtask

    task automatic write_metrics;
        integer saturated;
        saturated = 0;
        for (integer index = 0; index < 12; index++)
            if (hidden_score[index] == 0 || hidden_score[index] == 32768) saturated++;
        if ($isunknown({hidden_active,output_active})) $fatal(1, "Unknown gradient");
        $fwrite(metrics, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d\n", frame, saturated,
            $countones(hidden_active), $countones(output_active), changed1, changed2, low1, high1, low2, high2);
        if (frame == TRAIN_STEPS + TOTAL) $fclose(metrics);
    endtask