`timescale 1ns / 1ps

module tb_top;
    reg clk;
    reg reset;
    reg riscv_start;

    wire riscv_done;
    wire led;
    wire led_riscv_start;

    // --- KET NOI MODULE TOP ---
    top uut (
        .clk(clk), 
        .reset(reset), 
        .riscv_start(riscv_start), 
        .riscv_done(riscv_done), 
        .led(led), 
        .led_riscv_start(led_riscv_start)
    );

    // --- DONG HO & RESET ---
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // --- UART MONITOR (GHI CHU RA FILE TXT) ---
    integer uart_file;
    integer perf_file;

    reg [63:0] cycle_counter;
    reg [63:0] start_cycle;
    reg [63:0] stop_cycle;
    reg [63:0] elapsed_cycles;
    
    real clk_hz;
    real seconds;
    real coremark_score;
    real coremark_per_mhz;
    initial begin
        uart_file = $fopen("uart_output.txt", "w");
        perf_file = $fopen("coremark_perf.txt", "w");

        cycle_counter  = 0;
        start_cycle    = 0;
        stop_cycle     = 0;
        elapsed_cycles = 0;
    
        clk_hz = 100_000_000.0; 
    end

    integer f_writes;
    initial f_writes = $fopen("all_writes.txt", "w");
    
    always @(posedge clk) begin
        if (uut.dcache_write_req && !uut.dcache_stall) begin
            $fwrite(f_writes, "[Cycle %0d] WRITE addr=%h data=%h\n", cycle_counter, uut.dcache_addr, uut.dcache_write_data);
        end
        
        // original uart check
        if (uut.dcache_write_req && uut.dcache_addr == 18'h10000) begin
            $write("%c", uut.dcache_write_data[7:0]);
            $fwrite(uart_file, "%c", uut.dcache_write_data[7:0]);
        end
        if (cycle_counter % 50000 == 0) begin
            $display("=== Progress: Cycle %0d, PC: %h ===", cycle_counter, uut.RISCV.ID_EX.id_ex_pc_in);
        end
        if (cycle_counter >= 1000000 && cycle_counter < 1000100) begin
            $display("TRACE: Cycle %0d, PC=%h, INSTR=%h", cycle_counter, uut.RISCV.ID_EX.id_ex_pc_in, uut.RISCV.ID_EX.id_ex_instr);
        end
    end
    

    // --- TIEN DO & KET THUC ---
    initial begin
        $display("\n====================================================================================================================================================================");
        $display(" CYCLE |  PC   |  INSTR   | ASSEMBLY                          |   ALU1   |   ALU2   |   IMM    | ALU OUT  |LRU| WR| RD| ADDR  | MEM WRITE| MEM READ | RD | WB DATA  ");
        $display("====================================================================================================================================================================");

        reset = 1;
        riscv_start = 0;
        #100;
        reset = 0;        
        #100;        
        riscv_start = 1;

        // --- CO CHE CHO RISCV_DONE CO TIMEOUT ---
        while (riscv_done !== 1'b1 && $time < 1000000000) begin
            @(posedge clk);
        end

        if (riscv_done === 1'b1) begin
            $display("\n[SUCCESS] CoreMark Asserted Done at Cycle %0d", cycle_count);
            $display("Total simulation time: %t", $time);
        end else begin
            $display("\n[TIMEOUT] Simulation ended by time limit (%t)", $time);
        end

        $finish;
    end
    

    integer cycle_count = 0;
    always @(posedge clk) begin
        if (!reset && riscv_start) begin
            cycle_count = cycle_count + 1;
            
            // $display("%6d | %h | %h | %h | %h | %h | %h | %h | %h | %h | %h | %h | %h | %2d | %h ", 
            //    cycle_count, uut.RISCV.ID_EX.id_ex_pc_in, uut.RISCV.ID_EX.id_ex_instr,
            //     uut.RISCV.id_ex_read_data1, uut.RISCV.id_ex_read_data2, uut.RISCV.id_ex_ext_imm, uut.RISCV.alu_result,
            //     uut.DC.plru[uut.DC.index], uut.dcache_read_req, uut.dcache_write_req,
            //     uut.RISCV.dcache_addr, uut.RISCV.dcache_write_data, uut.RISCV.dcache_read_data,
            //     uut.RISCV.MEM_WB.mem_wb_rd, uut.RISCV.mem_wb_write_data
            // );
        end
    end
    always @(posedge clk) begin
        cycle_counter <= cycle_counter + 1;
    
        // start_time(): software ghi 1 vao 0x10004
        if (uut.dcache_write_req && !uut.dcache_stall &&
            uut.dcache_addr == 18'h10004 &&
            uut.dcache_write_data == 32'd1) begin
    
            start_cycle <= cycle_counter;
            $fdisplay(perf_file, "[TB] CoreMark start at cycle %0d", cycle_counter);
        end
    
        // stop_time(): software ghi 0 vao 0x10004
        if (uut.dcache_write_req && !uut.dcache_stall &&
            uut.dcache_addr == 18'h10004 &&
            uut.dcache_write_data == 32'd0) begin
    
            stop_cycle     <= cycle_counter;
            elapsed_cycles <= cycle_counter - start_cycle;
    
            seconds          = (cycle_counter - start_cycle) / clk_hz;
            coremark_score   = 10.0 / seconds;
            coremark_per_mhz = coremark_score / (clk_hz / 1_000_000.0);
    
            $fdisplay(perf_file, "[TB] CoreMark stop at cycle %0d", cycle_counter);
            $fdisplay(perf_file, "[TB] Elapsed cycles   = %0d", cycle_counter - start_cycle);
            $fdisplay(perf_file, "[TB] Elapsed seconds  = %f", seconds);
            $fdisplay(perf_file, "[TB] CoreMark         = %f", coremark_score);
            $fdisplay(perf_file, "[TB] CoreMark/MHz     = %f", coremark_per_mhz);
            $fdisplay(perf_file, "----------------------------------------");
        end
end

endmodule