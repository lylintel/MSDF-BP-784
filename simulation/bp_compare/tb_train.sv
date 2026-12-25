`timescale 1ns/1ps
module tb_train #(
    parameter integer INPUTS=10, HIDDEN=3, SECOND=0, OUTPUTS=1, LR_SHIFT=2
);
    localparam integer LAST = SECOND > 0 ? SECOND : HIDDEN;
    localparam integer TOTAL = (INPUTS+1)*HIDDEN + (HIDDEN+1)*SECOND + (LAST+1)*OUTPUTS;
    localparam integer FORWARD = SECOND > 0 ? 63 : 42;
    reg clk=0, reset=1, load=0, start=0, train=0;
    reg [15:0] address;
    reg signed [8:0] load_word;
    reg [9*INPUTS-1:0] sample;
    reg [OUTPUTS-1:0] target;
    wire [9*OUTPUTS-1:0] scores;
    wire ready, done;
    always #5 clk = ~clk;
    bp_train #(.INPUTS(INPUTS),.HIDDEN(HIDDEN),.SECOND(SECOND),.OUTPUTS(OUTPUTS),.LR_SHIFT(LR_SHIFT)) dut (.*);

    integer vectors, results, count, mode, elapsed, record, index, previous, accepted;
    integer clocks=0, train_cycles=0, infer_cycles=0, interval=0;
    reg [9*OUTPUTS-1:0] expected_scores;
    reg [9*TOTAL-1:0] expected_state;
    always @(posedge clk) clocks <= clocks+1;
    always @(posedge clk) begin
        if (dut.update && ^{dut.hidden_delta,dut.last_delta,dut.output_delta} === 1'bx)
            $fatal(1,"Unknown feedback at record %0d",record);
        if ($test$plusargs("trace") && dut.update && record==1)
            $display("tick=%0d x=%0d delta=%0d old=%0d xy=%b,%b a=%b z=%b%b prefix=%0d",
                dut.tick,$signed(dut.features[8:0]),$signed(dut.hidden_delta[8:0]),
                dut.first_layer.neurons[0].lanes[0].weight,
                dut.first_layer.neurons[0].lanes[0].left,dut.first_layer.neurons[0].lanes[0].right,
                dut.first_layer.neurons[0].lanes[0].addend,
                dut.first_layer.positive[0],dut.first_layer.negative[0],
                dut.first_layer.neurons[0].lanes[0].next_prefix);
    end
    initial begin
        vectors = $fopen("vectors.txt","r");
        results = $fopen("scores.txt","w");
        if (!vectors || !results || $fscanf(vectors,"%d",count)!=1 || count<=0) $fatal(1,"Bad vector header");
        repeat (2) @(negedge clk);
        reset=0;
        previous=-1;
        for (record=0;record<count;record=record+1) begin
            if ($fscanf(vectors,"%d",mode)!=1) $fatal(1,"Missing record %0d",record);
            if (mode==2) begin
                if ($fscanf(vectors,"%h",expected_state)!=1) $fatal(1,"Bad parameter image");
                load=1;
                for (index=0;index<TOTAL;index=index+1) begin
                    address=index;
                    load_word=expected_state[9*index+:9];
                    @(negedge clk);
                end
                load=0;
                previous=-1;
                if (dut.snapshot !== expected_state) $fatal(1,"Parameter load mismatch");
            end else begin
                if ($fscanf(vectors,"%h %h %h %h",sample,target,expected_scores,expected_state)!=4)
                    $fatal(1,"Bad record %0d",record);
                train=mode==1;
                start=1;
                @(negedge clk);
                accepted=clocks;
                if (train && previous>=0) interval=accepted-previous;
                previous=train ? accepted : -1;
                start=0;
                sample='x;
                target='x;
                train=0;
                elapsed=0;
                while (done !== 1'b1 && elapsed<180) begin
                    @(negedge clk);
                    elapsed=elapsed+1;
                end
                if (ready!==1 || done!==1 || elapsed !== (mode==1 ? 2*FORWARD-1+LR_SHIFT : FORWARD))
                    $fatal(1,"Handshake record=%0d elapsed=%0d",record,elapsed);
                if (scores !== expected_scores)
                    $fatal(1,"Scores record=%0d got=%h expected=%h",record,scores,expected_scores);
                if (dut.snapshot !== expected_state)
                    for (index=0;index<TOTAL;index=index+1)
                        if (dut.snapshot[9*index+:9] !== expected_state[9*index+:9])
                            $fatal(1,"State record=%0d index=%0d got=%0d expected=%0d",record,index,$signed(dut.snapshot[9*index+:9]),$signed(expected_state[9*index+:9]));
                if (mode==1) train_cycles=elapsed;
                else infer_cycles=elapsed;
                $fdisplay(results,"%0d %0d %h",record,elapsed,scores);
            end
        end
        $fclose(results);
        $display("BP_COMPARE_PASS records=%0d params=%0d train=%0d inference=%0d interval=%0d",count,TOTAL,train_cycles,infer_cycles,interval);
        $finish;
    end
endmodule