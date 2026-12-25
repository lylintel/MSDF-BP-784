`timescale 1ns/1ps
module tb_online #(
    parameter integer INPUTS=10, HIDDEN=3, SECOND=0, OUTPUTS=1, LR_SHIFT=2
);
    localparam integer LAST = SECOND>0 ? SECOND : HIDDEN;
    localparam integer MID_BASE = (INPUTS+1)*HIDDEN;
    localparam integer OUT_BASE = MID_BASE+(HIDDEN+1)*SECOND;
    localparam integer TOTAL = OUT_BASE+(LAST+1)*OUTPUTS;
    localparam integer OUT = INPUTS+HIDDEN+SECOND;
    localparam integer NODES = OUT+OUTPUTS;
    reg clk=0, reset=1, load=0, start=0, train=0;
    reg [15:0] address;
    reg signed [8:0] load_word;
    reg [9*INPUTS-1:0] sample;
    reg [OUTPUTS-1:0] target;
    wire [9*OUTPUTS-1:0] scores;
    wire ready, done;
    online_train #(.INPUTS(INPUTS),.HIDDEN(HIDDEN),.SECOND(SECOND),.OUTPUTS(OUTPUTS),.LR_SHIFT(LR_SHIFT)) dut (.*);
    always #5 clk=~clk;
    integer clocks=0, previous=-1, elapsed, accepted, interval=0, train_cycles=0, infer_cycles=0;
    integer vectors, results, records, record, mode, index, epoch, last_valid;
    integer best_epoch=0, best_loss=2147483647, val_loss=0, gap, largest=0;
    integer changes [0:2];
    integer value [0:NODES-1], delta [0:NODES-1], propagated [0:NODES-1];
    reg [9*TOTAL-1:0] prior, best, image;
    always @(posedge clk) clocks <= clocks+1;

    function automatic integer round_step(input integer numerator);
        integer magnitude;
        begin
            magnitude=((numerator<0 ? -numerator : numerator)+(64<<LR_SHIFT)) >>> (7+LR_SHIFT);
            if (magnitude>128) magnitude=128;
            round_step=numerator<0 ? -magnitude : magnitude;
        end
    endfunction
    task automatic check_prefix(input integer raw, observed, lower, node);
        integer bound, distance;
        begin
            bound=raw>16384 ? 16384 : raw<lower*128 ? lower*128 : raw;
            distance=bound-observed*128;
            if (distance<0) distance=-distance;
            if (observed<lower || observed>128 || distance>128 || ^observed===1'bx)
                $fatal(1,"Prefix record=%0d node=%0d raw=%0d got=%0d floor=%0d",record,node,raw,observed,lower);
            if (distance>largest) largest=distance;
        end
    endtask
    task automatic check_layer(input integer layer, base, src, width, count);
        integer row, col, position, dest, exact, old, expected, actual, error;
        begin
            dest=src+width;
            for (row=0;row<count;row=row+1) begin
                exact=$signed(prior[9*(base+width*count+row)+:9])*128;
                for (col=0;col<width;col=col+1)
                    exact=exact+$signed(prior[9*(base+row*width+col)+:9])*value[src+col];
                check_prefix(exact,value[dest+row],0,dest+row);
                if (mode==1) begin
                    error=dest==OUT ? (target[row] ? 128 : 0)-value[dest+row] : propagated[dest+row];
                    if (value[dest+row]==0 || value[dest+row]==128) error=0;
                    if (delta[dest+row]!==error) $fatal(1,"Delta record=%0d node=%0d expected=%0d got=%0d",record,dest+row,error,delta[dest+row]);
                    for (col=0;col<=width;col=col+1) begin
                        position=base+(col==width ? width*count+row : row*width+col);
                        old=$signed(prior[9*position+:9]);
                        expected=round_step((old<<<(7+LR_SHIFT))+error*(col==width ? 128 : value[src+col]));
                        actual=$signed(dut.snapshot[9*position+:9]);
                        if (actual!==expected) $fatal(1,"Update record=%0d index=%0d old=%0d delta=%0d expected=%0d got=%0d",record,position,old,error,expected,actual);
                        if (col<width && actual!=old) changes[layer]=changes[layer]+1;
                    end
                end
            end
            if (mode==1 && src>0) begin
                for (col=0;col<width;col=col+1) begin
                    exact=0;
                    for (row=0;row<count;row=row+1)
                        exact=exact+$signed(prior[9*(base+row*width+col)+:9])*delta[dest+row];
                    check_prefix(exact,propagated[src+col],-128,src+col);
                end
            end
        end
    endtask
    task automatic capture;
        integer lane;
        begin
            for (lane=0;lane<HIDDEN;lane=lane+1) begin
                if (elapsed>=dut.HACT && elapsed<dut.HACT+8)
                    value[INPUTS+lane]=2*value[INPUTS+lane]+dut.hidden_p[lane]-dut.hidden_n[lane];
                if (elapsed>=dut.HBACK && elapsed<dut.HBACK+8) begin
                    propagated[INPUTS+lane]=2*propagated[INPUTS+lane]+dut.hidden_error_p[lane]-dut.hidden_error_n[lane];
                    delta[INPUTS+lane]=2*delta[INPUTS+lane]+dut.hidden_delta_p[lane]-dut.hidden_delta_n[lane];
                end
            end
            for (lane=0;lane<SECOND;lane=lane+1) begin
                if (elapsed>=dut.LACT && elapsed<dut.LACT+8)
                    value[INPUTS+HIDDEN+lane]=2*value[INPUTS+HIDDEN+lane]+dut.last_p[lane]-dut.last_n[lane];
                if (elapsed>=dut.LBACK && elapsed<dut.LBACK+8) begin
                    propagated[INPUTS+HIDDEN+lane]=2*propagated[INPUTS+HIDDEN+lane]+dut.last_error_p[lane]-dut.last_error_n[lane];
                    delta[INPUTS+HIDDEN+lane]=2*delta[INPUTS+HIDDEN+lane]+dut.last_delta_p[lane]-dut.last_delta_n[lane];
                end
            end
            if (elapsed>=dut.OBACK && elapsed<dut.OBACK+8)
                for (lane=0;lane<OUTPUTS;lane=lane+1)
                    delta[OUT+lane]=2*delta[OUT+lane]+dut.output_delta_p[lane]-dut.output_delta_n[lane];
        end
    endtask
    initial begin
        vectors=$fopen("stimulus.txt","r");
        results=$fopen("online_scores.txt","w");
        if (!vectors || !results || $fscanf(vectors,"%d %h",records,image)!=2) $fatal(1,"Bad stimulus");
        for (index=0;index<3;index=index+1) changes[index]=0;
        repeat (2) @(negedge clk);
        reset=0;
        for (record=0;record<records;record=record+1) begin
            if ($fscanf(vectors,"%d %d %d %h %h",mode,epoch,last_valid,sample,target)!=5) $fatal(1,"Bad record");
            if (record==0 || (mode==3 && last_valid)) begin
                if (mode==3) begin
                    if (!best_epoch) $fatal(1,"No validation checkpoint");
                    image=best;
                end
                load=1;
                for (index=0;index<TOTAL;index=index+1) begin
                    address=index;
                    load_word=image[9*index+:9];
                    @(negedge clk);
                end
                load=0;
                previous=-1;
                #1;
                if (dut.snapshot!==image) $fatal(1,"Load mismatch");
            end
            prior=dut.snapshot;
            for (index=0;index<NODES;index=index+1) begin
                value[index]=index<INPUTS ? $signed(sample[9*index+:9]) : 0;
                delta[index]=0;
                propagated[index]=0;
            end
            if (!ready) $fatal(1,"Not ready");
            train=mode==1;
            start=1;
            @(negedge clk);
            accepted=clocks;
            if (train && previous>=0) begin
                gap=accepted-previous;
                if (interval && gap!=interval) $fatal(1,"Interval changed");
                interval=gap;
            end
            previous=train ? accepted : -1;
            start=0;
            train=0;
            elapsed=0;
            while (done!==1'b1 && elapsed<240) begin
                capture();
                @(negedge clk);
                elapsed=elapsed+1;
            end
            if (ready!==1 || done!==1 || ^scores===1'bx) $fatal(1,"Handshake or unknown score");
            for (index=0;index<OUTPUTS;index=index+1) value[OUT+index]=$signed(scores[9*index+:9]);
            check_layer(0,0,0,INPUTS,HIDDEN);
            if (SECOND>0) check_layer(1,MID_BASE,INPUTS,HIDDEN,SECOND);
            check_layer(SECOND>0 ? 2 : 1,OUT_BASE,OUT-LAST,LAST,OUTPUTS);
            if (mode==1) begin
                if (train_cycles && elapsed!=train_cycles) $fatal(1,"Train timing changed");
                train_cycles=elapsed;
            end else begin
                if (infer_cycles && elapsed!=infer_cycles) $fatal(1,"Inference timing changed");
                infer_cycles=elapsed;
                if (dut.snapshot!==prior) $fatal(1,"Parameter write during inference");
                if (mode==0) begin
                    for (index=0;index<OUTPUTS;index=index+1)
                        val_loss=val_loss+((target[index] ? 128 : 0)-value[OUT+index])**2;
                    if (last_valid) begin
                        if (val_loss<best_loss) begin
                            best_loss=val_loss;
                            best_epoch=epoch;
                            best=dut.snapshot;
                        end
                        val_loss=0;
                    end
                end
            end
            $fdisplay(results,"%0d %0d %h",record,elapsed,scores);
        end
        $fclose(results);
        if (!changes[0] || !changes[1] || (SECOND && !changes[2])) $fatal(1,"Unchanged layer");
        $display("ONLINE_PASS records=%0d params=%0d train=%0d inference=%0d interval=%0d best=%0d maxerr=%0d changes=%0d,%0d,%0d",records,TOTAL,train_cycles,infer_cycles,interval,best_epoch,largest,changes[0],changes[1],changes[2]);
        $finish;
    end
endmodule