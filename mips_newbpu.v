module instruction_fetch (
    input flush_temp,
    input [31:0] ex_mem_branch_target, id_ex_jal_target, pc_in, ex_mem_pc_in,
    input id_ex_jalr, id_ex_jal, btb_hit,
    input [31:0] alu_in1, id_ex_ext_imm,
    input predict_taken, actual_taken, bpu_correct,
    input [31:0] predict_target,
    output reg [31:0] pc_out, 
    output [31:0] pc_plus_4,
    output [31:0] instr,
    
    // icache interface
    output icache_read_req,
    output [31:0] icache_addr,
    input [31:0] icache_read_data
);
    // PC update
    always @(*) begin
        if (!bpu_correct && actual_taken) begin
            pc_out = ex_mem_branch_target;
        end 
        
        else if (!bpu_correct && !actual_taken) begin
            pc_out = ex_mem_pc_in + 4;
        end 
        
        else if (id_ex_jalr) begin
            pc_out = (alu_in1 + id_ex_ext_imm) & 32'hFFFF_FFFE;    
        end

        else if (id_ex_jal) begin
            pc_out = id_ex_jal_target;
        end 

        else if (btb_hit && predict_taken) begin
            pc_out = predict_target;
        end
        
        else if (!flush_temp) begin
            pc_out = pc_in + 4;
        end

        else begin
            pc_out = pc_in;
        end
    end
    
    assign icache_read_req = 1'b1;
    assign icache_addr = pc_in;
    assign instr = icache_read_data;
    
    assign pc_plus_4 = pc_in + 4;
endmodule

module instruction_decode (
    input [31:0] if_id_pc_in,
    input [31:0] if_id_instr,
    output [31:0] ext_imm, 
    output reg [4:0] rs1, rs2, rd,
    output reg [2:0] funct3,
    output reg [6:0] opcode, funct7,
    output [31:0] jal_target, branch_target,
    output reg_write, alu_src, mem_write, mem_read, mem_to_reg, 
    output branch, jal, jalr, lui, auipc, mem_unsigned,
    output [1:0] alu_op, mem_size,
    output [3:0] alu_ctrl,
    output md_type,
    output [2:0] md_operation,
    output ecall
);
    reg [19:0] u_imm = 0;
    reg [11:0] i_imm = 0;
    reg [11:0] s_imm = 0;
    reg [11:0] b_imm = 0;
    reg [19:0] j_imm = 0;
    
    always @(*) begin 
        opcode = if_id_instr[6:0];
        funct3 = if_id_instr[14:12];
        funct7 = if_id_instr[31:25];
        rs1 = if_id_instr[19:15];
        rs2 = if_id_instr[24:20];
        rd = if_id_instr[11:7];
        u_imm = if_id_instr[31:12];
        i_imm = if_id_instr[31:20];
        s_imm = {if_id_instr[31:25], if_id_instr[11:7]};
        b_imm = {if_id_instr[31], if_id_instr[7], if_id_instr[30:25], if_id_instr[11:8]};
        j_imm = {if_id_instr[31], if_id_instr[19:12], if_id_instr[20], if_id_instr[30:21]};
    end
    
    // Immediate extension
    wire [31:0] u_imm_ext = {u_imm, 12'b0};
    wire [31:0] i_imm_ext = {{20{i_imm[11]}}, i_imm};
    wire [31:0] s_imm_ext = {{20{s_imm[11]}}, s_imm};
    wire [31:0] b_imm_ext = {{19{b_imm[11]}}, b_imm, 1'b0};
    wire [31:0] j_imm_ext = {{11{j_imm[19]}}, j_imm, 1'b0};
    
    assign ext_imm = (opcode == 7'b0110111 || opcode == 7'b0010111) ? u_imm_ext : // LUI, AUIPC
                     (opcode == 7'b0000011 || opcode == 7'b0010011 || opcode == 7'b1100111) ? i_imm_ext : // Load, I-type ALU, JALR
                     (opcode == 7'b0100011) ? s_imm_ext : // Store
                     (opcode == 7'b1100011) ? b_imm_ext : // Branch
                     (opcode == 7'b1101111) ? j_imm_ext : // JAL
                     32'b0;

    // Mul-div instructions
    assign md_type = (opcode == 7'b0110011 && funct7 == 7'b0000001);

    // jal target
    assign jal_target = if_id_pc_in + j_imm_ext;
    
    // Branch target
    assign branch_target = if_id_pc_in + b_imm_ext;
    
    // ECALL
    assign ecall = (if_id_instr == 32'h00000073);
    
    main_control_unit MCU (
        .opcode(opcode),
        .funct7(funct7),
        .funct3(funct3),
        .reg_write(reg_write),
        .alu_src(alu_src),
        .mem_write(mem_write),
        .mem_read(mem_read),
        .mem_to_reg(mem_to_reg),
        .branch(branch),
        .jal(jal),
        .jalr(jalr),
        .lui(lui),
        .auipc(auipc),
        .mem_unsigned(mem_unsigned),
        .alu_op(alu_op),
        .mem_size(mem_size),
        .md_operation(md_operation)
    );
    
    alu_control_unit ACU (
        .alu_op(alu_op),
        .funct3(funct3),
        .funct7(funct7),
        .opcode(opcode),
        .alu_ctrl(alu_ctrl)
    );
endmodule

module execute (
    input clk, reset,
    input dcache_stall, // <-- TÍN HI?U B?O V? T? CACHE
    input [31:0] alu_in1, alu_in2,
    input [3:0] id_ex_alu_ctrl,
    input [2:0] id_ex_funct3,
    input id_ex_branch,
    input id_ex_lui,
    input id_ex_auipc,
    input id_ex_md_type,
    input [2:0] id_ex_md_operation,
    input [31:0] id_ex_pc_in,
    input [31:0] id_ex_ext_imm,
    output reg [31:0] alu_result,
    output reg branch_taken,
    output md_alu_stall
);  
    wire [31:0] mul_result, div_result;
    wire mul_alu_done, div_alu_done, mul_alu_stall, div_alu_stall;

    multiplier MUL (
        .clk(clk), .reset(reset), .md_type(id_ex_md_type),
        .alu_in1(alu_in1), .alu_in2(alu_in2),
        .md_operation(id_ex_md_operation),
        .md_result(mul_result), .md_alu_stall(mul_alu_stall), .md_alu_done(mul_alu_done)
    );

    divider DIV (
        .clk(clk), .reset(reset), .md_type(id_ex_md_type),
        .alu_in1(alu_in1), .alu_in2(alu_in2),
        .md_operation(id_ex_md_operation),
        .md_result(div_result), .md_alu_stall(div_alu_stall), .md_alu_done(div_alu_done)
    );

    assign md_alu_stall = mul_alu_stall || div_alu_stall;

    // --- M?CH CH?T K?T QU? MDU (LATCH) ?? CH?NG R?T D? LI?U KHI MISS CACHE ---
    reg [31:0] latched_md_result;
    reg md_done_latched;

    always @(posedge clk) begin
        if (reset) begin
            latched_md_result <= 0;
            md_done_latched <= 0;
        end else begin
            if (mul_alu_done) begin
                latched_md_result <= mul_result;
                md_done_latched <= 1'b1;
            end else if (div_alu_done) begin
                latched_md_result <= div_result;
                md_done_latched <= 1'b1;
            end else if (!dcache_stall) begin 
                md_done_latched <= 1'b0;
            end
        end
    end

    always @(*) begin
        branch_taken = 0;
        if (id_ex_lui) begin 
            alu_result = id_ex_ext_imm;
        end
        else if (id_ex_auipc) begin
            alu_result = id_ex_pc_in + id_ex_ext_imm;
        end
        else if (id_ex_md_type) begin // TR? K?T QU? CÓ LATCH
            alu_result = mul_alu_done ? mul_result : 
                         div_alu_done ? div_result : 
                         md_done_latched ? latched_md_result : 32'b0;
        end
        else begin 
            case (id_ex_alu_ctrl)
                4'b0000: alu_result = alu_in1 & alu_in2;  
                4'b0001: alu_result = alu_in1 | alu_in2;  
                4'b0010: alu_result = alu_in1 + alu_in2;  
                4'b0110: begin 
                    alu_result = alu_in1 - alu_in2; 
                    if (id_ex_branch) begin
                        case (id_ex_funct3)
                            3'b000: branch_taken = (alu_result == 0);
                            3'b001: branch_taken = (alu_result != 0);
                            3'b100: branch_taken = ($signed(alu_in1) < $signed(alu_in2));
                            3'b101: branch_taken = ($signed(alu_in1) >= $signed(alu_in2));
                            3'b110: branch_taken = (alu_in1 < alu_in2);
                            3'b111: branch_taken = (alu_in1 >= alu_in2);
                            default: branch_taken = 0;
                        endcase
                    end
                end
                4'b0100: alu_result = alu_in1 ^ alu_in2; 
                4'b0111: alu_result = ($signed(alu_in1) < $signed(alu_in2)) ? 1 : 0; 
                4'b1010: alu_result = (alu_in1 < alu_in2) ? 1 : 0; 
                4'b1000: alu_result = alu_in1 << alu_in2[4:0]; 
                4'b1001: alu_result = alu_in1 >> alu_in2[4:0]; 
                4'b1011: alu_result = $signed(alu_in1) >>> alu_in2[4:0]; 
                default: alu_result = alu_in1 + alu_in2;
            endcase
        end
    end
endmodule

module memory_access (
    input [31:0] ex_mem_alu_result, ex_mem_mem_write_data,
    input ex_mem_mem_write, ex_mem_mem_read,
    output [31:0] mem_read_data,
    
    // dcache interface
    output dcache_read_req,
    output dcache_write_req,
    output [31:0] dcache_addr,
    output [31:0] dcache_write_data,
    input [31:0] dcache_read_data
);
    // dcache connect
    assign dcache_read_req = ex_mem_mem_read;
    assign dcache_write_req = ex_mem_mem_write;
    assign dcache_addr = ex_mem_alu_result;
    assign dcache_write_data = ex_mem_mem_write_data;
    assign mem_read_data = dcache_read_data;
endmodule

module write_back (
    input [31:0] mem_wb_mem_read_data, mem_wb_alu_result,
    input [31:0] mem_wb_pc_plus_4,
    input mem_wb_mem_to_reg, mem_wb_jal, mem_wb_jalr,
    output [31:0] mem_wb_write_data
);
    assign mem_wb_write_data = (mem_wb_jal || mem_wb_jalr) ? mem_wb_pc_plus_4 :
                                mem_wb_mem_to_reg ? mem_wb_mem_read_data : mem_wb_alu_result;
endmodule

module if_id_register (
    input clk, reset,
    input icache_stall, dcache_stall, md_alu_stall, load_use_stall, flush, riscv_start, riscv_done,
    input [31:0] instr,
    input [31:0] pc_plus_4, pc_in,
    input predict_taken, btb_hit,
    input [9:0] bimodal_idx, gshare_idx,
    input bimodal_pred, gshare_pred,
    output reg [31:0] if_id_instr,
    output reg [31:0] if_id_pc_plus_4, if_id_pc_in,
    output reg if_id_predict_taken, if_id_btb_hit,
    output reg [9:0] if_id_bimodal_idx, if_id_gshare_idx,
    output reg if_id_bimodal_pred, if_id_gshare_pred
);
    always @(posedge clk) begin
        if (reset) begin
            if_id_pc_in <= 0;
            if_id_instr <= 0;
            if_id_pc_plus_4 <= 0;
            if_id_predict_taken <= 0;
            if_id_btb_hit <= 0;
            if_id_bimodal_idx <= 0;
            if_id_gshare_idx <= 0;
            if_id_bimodal_pred <= 0;
            if_id_gshare_pred <= 0;
        end 
        else if (riscv_start && !riscv_done) begin            
            // ?U TIÊN 1: Freeze (khi các t?ng sau b? k?t)
            // ?Ã XÓA icache_stall KH?I NHÁNH NÀY!
            if (load_use_stall || dcache_stall || md_alu_stall) begin
                // Không làm gì c?
            end 
            // ?U TIÊN 2: Flush / B?m b?t khí
            else if (flush || icache_stall) begin 
                if_id_pc_in <= 0;
                if_id_instr <= 0;
                if_id_pc_plus_4 <= 0;
                if_id_predict_taken <= 0;
                if_id_btb_hit <= 0;
                if_id_bimodal_idx <= 0;
                if_id_gshare_idx <= 0;
                if_id_bimodal_pred <= 0;
                if_id_gshare_pred <= 0;
            end
            // BÌNH TH??NG
            else begin
                if_id_pc_in <= pc_in;
                if_id_instr <= instr;
                if_id_pc_plus_4 <= pc_plus_4;
                if_id_predict_taken <= predict_taken;
                if_id_btb_hit <= btb_hit;
                if_id_bimodal_idx <= bimodal_idx;
                if_id_gshare_idx <= gshare_idx;
                if_id_bimodal_pred <= bimodal_pred;
                if_id_gshare_pred <= gshare_pred;
            end
        end
    end
endmodule

module id_ex_register (
    input clk, reset,
    input dcache_stall, md_alu_stall, load_use_stall, flush, riscv_start, riscv_done,
    input [31:0] if_id_pc_plus_4, if_id_pc_in,
    input [2:0] funct3,
    input [31:0] read_data1, read_data2, ext_imm, if_id_instr,
    input [4:0] rs1, rs2, rd,
    input reg_write, alu_src, mem_write, mem_read, mem_to_reg, branch, jal, jalr, lui, auipc, mem_unsigned,
    input [1:0] mem_size,
    input [3:0] alu_ctrl,
    input [31:0] branch_target, jal_target,
    input if_id_predict_taken, if_id_btb_hit, ecall,
    input [9:0] if_id_bimodal_idx, if_id_gshare_idx,
    input if_id_bimodal_pred, if_id_gshare_pred,
    output reg [31:0] id_ex_pc_plus_4, id_ex_pc_in,
    output reg [2:0] id_ex_funct3,
    output reg [31:0] id_ex_read_data1, id_ex_read_data2, id_ex_ext_imm, id_ex_instr,
    output reg [4:0] id_ex_rs1, id_ex_rs2, id_ex_rd,
    output reg id_ex_reg_write, id_ex_alu_src, id_ex_mem_write, id_ex_mem_read, id_ex_mem_to_reg, id_ex_branch, id_ex_jal, id_ex_jalr, id_ex_lui, id_ex_auipc, id_ex_mem_unsigned,
    output reg [1:0] id_ex_mem_size,
    output reg [3:0] id_ex_alu_ctrl,
    output reg [31:0] id_ex_branch_target, id_ex_jal_target,
    output reg id_ex_predict_taken, id_ex_btb_hit, id_ex_ecall,
    output reg [9:0] id_ex_bimodal_idx, id_ex_gshare_idx,
    output reg id_ex_bimodal_pred, id_ex_gshare_pred,
    // Mul-div signals
    input md_type,
    input [2:0] md_operation,
    output reg id_ex_md_type,
    output reg [2:0] id_ex_md_operation
);
    always @(posedge clk) begin
        if (reset) begin
            id_ex_pc_plus_4 <= 0;
            id_ex_pc_in <= 0;
            id_ex_funct3 <= 0;
            id_ex_read_data1 <= 0;
            id_ex_read_data2 <= 0;
            id_ex_ext_imm <= 0;
            id_ex_rs1 <= 0;
            id_ex_rs2 <= 0;
            id_ex_rd <= 0;
            id_ex_alu_src <= 0;
            id_ex_mem_write <= 0;
            id_ex_mem_read <= 0;
            id_ex_mem_to_reg <= 0;
            id_ex_reg_write <= 0;
            id_ex_branch <= 0;
            id_ex_jal <= 0;
            id_ex_jalr <= 0;
            id_ex_lui <= 0;
            id_ex_auipc <= 0;
            id_ex_mem_unsigned <= 0;
            id_ex_mem_size <= 0;
            id_ex_alu_ctrl <= 0;
            id_ex_branch_target <= 0;
            id_ex_jal_target <= 0;
            id_ex_predict_taken <= 0;
            id_ex_btb_hit <= 0;
            id_ex_bimodal_idx <= 0;
            id_ex_gshare_idx <= 0;
            id_ex_bimodal_pred <= 0;
            id_ex_gshare_pred <= 0;
            id_ex_instr <= 0;
            id_ex_ecall <= 0;
            id_ex_md_type <= 0;
            id_ex_md_operation <= 0;
        end 
        
        else if (riscv_start && !riscv_done) begin
            if (dcache_stall) begin
                // Không làm gì c? (Freeze)
            end  
            else if (flush) begin
                id_ex_reg_write <= 0;
                id_ex_mem_write <= 0;
                id_ex_mem_read <= 0;
                id_ex_mem_to_reg <= 0;
                id_ex_branch <= 0;
                id_ex_jal <= 0;
                id_ex_jalr <= 0;
                id_ex_lui <= 0;
                id_ex_auipc <= 0;
                id_ex_pc_in <= 0;
                id_ex_predict_taken <= 0;
                id_ex_btb_hit <= 0;
                id_ex_bimodal_idx <= 0;
                id_ex_gshare_idx <= 0;
                id_ex_bimodal_pred <= 0;
                id_ex_gshare_pred <= 0;
                id_ex_instr <= 0;
                id_ex_md_type <= 0; // T?t tín hi?u MDU ?? tránh ch?y nh?m
            end
            
            // ?U TIÊN 3: ?óng b?ng t?ng ID khi MDU (Nhân/Chia) ?ang b?n tính toán ? t?ng EX
            else if (md_alu_stall) begin
                // Không làm gì c? (Freeze)
            end
            
            else if (load_use_stall) begin
                id_ex_reg_write <= 0;
                id_ex_mem_write <= 0;
                id_ex_mem_read <= 0;
                id_ex_mem_to_reg <= 0;
                id_ex_branch <= 0;
                id_ex_jal <= 0;
                id_ex_jalr <= 0;
                id_ex_lui <= 0;
                id_ex_auipc <= 0;
                id_ex_pc_in <= 0;
                id_ex_predict_taken <= 0;
                id_ex_btb_hit <= 0;
                id_ex_bimodal_idx <= 0;
                id_ex_gshare_idx <= 0;
                id_ex_bimodal_pred <= 0;
                id_ex_gshare_pred <= 0;
                id_ex_instr <= 0;
                id_ex_md_type <= 0;
            end 

                     
            else begin
                id_ex_pc_plus_4 <= if_id_pc_plus_4;
                id_ex_pc_in <= if_id_pc_in;
                id_ex_funct3 <= funct3;
                id_ex_read_data1 <= read_data1;
                id_ex_read_data2 <= read_data2;
                id_ex_ext_imm <= ext_imm;
                id_ex_branch_target <= branch_target;
                id_ex_jal_target <= jal_target;
                id_ex_rs1 <= rs1;
                id_ex_rs2 <= rs2;
                id_ex_rd <= rd;
                id_ex_alu_src <= alu_src;
                id_ex_mem_write <= mem_write;
                id_ex_mem_read <= mem_read;
                id_ex_mem_to_reg <= mem_to_reg;
                id_ex_reg_write <= reg_write;
                id_ex_branch <= branch;
                id_ex_jal <= jal;
                id_ex_jalr <= jalr;
                id_ex_lui <= lui;
                id_ex_auipc <= auipc;
                id_ex_mem_unsigned <= mem_unsigned;
                id_ex_mem_size <= mem_size;
                id_ex_alu_ctrl <= alu_ctrl;
                id_ex_predict_taken <= if_id_predict_taken;
                id_ex_btb_hit <= if_id_btb_hit;
                id_ex_bimodal_idx <= if_id_bimodal_idx;
                id_ex_gshare_idx <= if_id_gshare_idx;
                id_ex_bimodal_pred <= if_id_bimodal_pred;
                id_ex_gshare_pred <= if_id_gshare_pred;
                id_ex_instr <= if_id_instr;
                id_ex_ecall <= ecall;
                id_ex_md_type <= md_type;
                id_ex_md_operation <= md_operation;
            end
        end
    end
endmodule

module ex_mem_register (
    input clk, reset,
    input dcache_stall, md_alu_stall, flush, riscv_start, riscv_done,
    input [31:0] alu_result, id_ex_ext_imm, id_ex_instr,
    input [31:0] id_ex_branch_target, id_ex_pc_plus_4, id_ex_pc_in,
    input [4:0] id_ex_rd,
    input id_ex_mem_write, id_ex_mem_read, id_ex_mem_to_reg, id_ex_reg_write, id_ex_branch, branch_taken, id_ex_jal, id_ex_jalr, id_ex_mem_unsigned,
    input [1:0] id_ex_mem_size,
    input [31:0] id_ex_read_data2,
    input [31:0] mem_write_data,
    input id_ex_predict_taken, id_ex_btb_hit, id_ex_ecall,
    input [9:0] id_ex_bimodal_idx, id_ex_gshare_idx,
    input id_ex_bimodal_pred, id_ex_gshare_pred,
    output reg [31:0] ex_mem_alu_result, ex_mem_instr,
    output reg [4:0] ex_mem_rd,
    output reg [31:0] ex_mem_branch_target, ex_mem_pc_plus_4, ex_mem_pc_in,
    output reg ex_mem_mem_write, ex_mem_mem_read, ex_mem_mem_to_reg, ex_mem_reg_write, ex_mem_branch, ex_mem_branch_taken, ex_mem_jal, ex_mem_jalr, ex_mem_mem_unsigned,
    output reg [1:0] ex_mem_mem_size,
    output reg [31:0] ex_mem_mem_write_data,
    output reg ex_mem_predict_taken, ex_mem_btb_hit, ex_mem_ecall,
    output reg [9:0] ex_mem_bimodal_idx, ex_mem_gshare_idx,
    output reg ex_mem_bimodal_pred, ex_mem_gshare_pred
);
    always @(posedge clk) begin
        if (reset) begin
            ex_mem_alu_result <= 0;
            ex_mem_mem_write_data <= 0;
            ex_mem_rd <= 0;
            ex_mem_branch_target <= 0;
            ex_mem_pc_plus_4 <= 0;
            ex_mem_pc_in <= 0;
            ex_mem_branch <= 0;
            ex_mem_branch_taken <= 0;
            ex_mem_mem_write <= 0;
            ex_mem_mem_read <= 0;
            ex_mem_mem_to_reg <= 0;
            ex_mem_reg_write <= 0;
            ex_mem_jal <= 0;
            ex_mem_jalr <= 0;
            ex_mem_mem_unsigned <= 0;
            ex_mem_mem_size <= 0;
            ex_mem_predict_taken <= 0;
            ex_mem_btb_hit <= 0;
            ex_mem_bimodal_idx <= 0;
            ex_mem_gshare_idx <= 0;
            ex_mem_bimodal_pred <= 0;
            ex_mem_gshare_pred <= 0;
            ex_mem_instr <= 0;
            ex_mem_ecall <= 0;
        end 
        
        else if (riscv_start && !riscv_done) begin
            // ?U TIÊN 1: Freeze - ?óng b?ng b?o v? l?nh Store/Load
            if (dcache_stall) begin
                // Không làm gì c?
            end
            // ?U TIÊN 2: Bubble 
            else if (flush || md_alu_stall) begin 
                ex_mem_reg_write <= 0; ex_mem_mem_write <= 0; ex_mem_mem_read <= 0;
                ex_mem_mem_to_reg <= 0; ex_mem_branch <= 0; ex_mem_jal <= 0;
                ex_mem_jalr <= 0; ex_mem_pc_in <= 0; ex_mem_predict_taken <= 0;
                ex_mem_btb_hit <= 0; ex_mem_instr <= 0;
                ex_mem_bimodal_idx <= 0; ex_mem_gshare_idx <= 0;
                ex_mem_bimodal_pred <= 0; ex_mem_gshare_pred <= 0;
            end

            else begin
                ex_mem_alu_result <= alu_result;
                ex_mem_rd <= id_ex_rd;
                ex_mem_branch_target <= id_ex_branch_target;
                ex_mem_pc_plus_4 <= id_ex_pc_plus_4;
                ex_mem_pc_in <= id_ex_pc_in;
                ex_mem_branch <= id_ex_branch;
                ex_mem_branch_taken <= branch_taken;
                ex_mem_jal <= id_ex_jal;
                ex_mem_jalr <= id_ex_jalr;
                ex_mem_mem_unsigned <= id_ex_mem_unsigned;
                ex_mem_mem_write <= id_ex_mem_write;
                ex_mem_mem_read <= id_ex_mem_read;
                ex_mem_mem_to_reg <= id_ex_mem_to_reg;
                ex_mem_reg_write <= id_ex_reg_write;
                ex_mem_mem_size <= id_ex_mem_size;
                ex_mem_mem_write_data <= mem_write_data;
                ex_mem_predict_taken <= id_ex_predict_taken;
                ex_mem_btb_hit <= id_ex_btb_hit;
                ex_mem_bimodal_idx <= id_ex_bimodal_idx;
                ex_mem_gshare_idx <= id_ex_gshare_idx;
                ex_mem_bimodal_pred <= id_ex_bimodal_pred;
                ex_mem_gshare_pred <= id_ex_gshare_pred;
                ex_mem_instr <= id_ex_instr;
                ex_mem_ecall <= id_ex_ecall;
            end
        end
    end
endmodule

module mem_wb_register (
    input clk, reset,
    input dcache_stall, riscv_start, riscv_done,
    input [31:0] mem_read_data,
    input [31:0] ex_mem_pc_plus_4,
    input ex_mem_mem_to_reg, ex_mem_reg_write, ex_mem_jal, ex_mem_jalr,
    input [31:0] ex_mem_alu_result,
    input [4:0] ex_mem_rd,
    input ex_mem_ecall,
    output reg [31:0] mem_wb_mem_read_data,
    output reg [31:0] mem_wb_pc_plus_4,
    output reg mem_wb_mem_to_reg, mem_wb_reg_write, mem_wb_jal, mem_wb_jalr,
    output reg [31:0] mem_wb_alu_result,
    output reg [4:0] mem_wb_rd,
    output reg mem_wb_ecall
);
    always @(posedge clk) begin
        if (reset) begin
            mem_wb_mem_read_data <= 0;
            mem_wb_alu_result <= 0;
            mem_wb_rd <= 0;
            mem_wb_mem_to_reg <= 0;
            mem_wb_reg_write <= 0;
            mem_wb_pc_plus_4 <= 0;
            mem_wb_jal <= 0;
            mem_wb_jalr <= 0;
            mem_wb_ecall <= 0;
        end 
        
        else if (riscv_start && !riscv_done) begin
            if (dcache_stall) begin
            end 
            
            else begin
                mem_wb_mem_read_data <= mem_read_data;
                mem_wb_pc_plus_4 <= ex_mem_pc_plus_4;
                mem_wb_alu_result <= ex_mem_alu_result;
                mem_wb_rd <= ex_mem_rd;
                mem_wb_mem_to_reg <= ex_mem_mem_to_reg;
                mem_wb_reg_write <= ex_mem_reg_write;
                mem_wb_jal <= ex_mem_jal;
                mem_wb_jalr <= ex_mem_jalr;
                mem_wb_ecall <= ex_mem_ecall;
            end
        end
    end    
endmodule

module main_control_unit (
    input [6:0] opcode, funct7,
    input [2:0] funct3,
    output reg reg_write, alu_src, mem_write, mem_read, mem_to_reg, branch, jal, jalr, lui, auipc, mem_unsigned,
    output reg [1:0] alu_op, mem_size,
    // Mul-div signals
    output reg [2:0] md_operation
);
    always @(*) begin 
        reg_write = 0;
        alu_src = 0;
        mem_write = 0;
        mem_read = 0;
        mem_to_reg = 0;
        branch = 0;
        jal = 0;
        jalr = 0;
        lui = 0;
        auipc = 0;
        alu_op = 2'b00;
        mem_size = 2'b00;
        mem_unsigned = 0;
        md_operation = 3'b000;
        
        case (opcode)
            7'b0110011: begin // R-type
                reg_write = 1;
                alu_op = 2'b10;
                if (funct7 == 7'b0000001) begin
                    case (funct3)
                        3'b000: md_operation = 3'b000; // MUL
                        3'b001: md_operation = 3'b001; // MULH
                        3'b010: md_operation = 3'b010; // MULHSU
                        3'b011: md_operation = 3'b011; // MULHU
                        3'b100: md_operation = 3'b100; // DIV
                        3'b101: md_operation = 3'b101; // DIVU
                        3'b110: md_operation = 3'b110; // REM
                        3'b111: md_operation = 3'b111; // REMU
                        default: md_operation = 3'b000;
                    endcase
                end
            end
            7'b0010011: begin // I-type (ALU)
                reg_write = 1;
                alu_src = 1;
                alu_op = 2'b10;
            end
            7'b0000011: begin // Load
                alu_src = 1;
                mem_read = 1;
                mem_to_reg = 1;
                reg_write = 1;
                alu_op = 2'b00;
                case (funct3)
                    3'b000: begin // LB
                        mem_size = 2'b10;
                        mem_unsigned = 0;
                    end
                    3'b001: begin // LH
                        mem_size = 2'b01;
                        mem_unsigned = 0;
                    end
                    3'b010: begin // LW
                        mem_size = 2'b00;
                        mem_unsigned = 0;
                    end
                    3'b100: begin // LBU
                        mem_size = 2'b10;
                        mem_unsigned = 1;
                    end
                    3'b101: begin // LHU
                        mem_size = 2'b01;
                        mem_unsigned = 1;
                    end
                    default: begin
                        mem_size = 2'b00;
                        mem_unsigned = 0;
                    end
                endcase
            end
            7'b0100011: begin // Store
                alu_src = 1;
                mem_write = 1;
                alu_op = 2'b00;
                case (funct3)
                    3'b000: mem_size = 2'b10; // SB
                    3'b001: mem_size = 2'b01; // SH
                    3'b010: mem_size = 2'b00; // SW
                    default: mem_size = 2'b00;
                endcase
            end
            7'b1100011: begin // Branch
                branch = 1;
                alu_op = 2'b01;
            end
            7'b0110111: begin // LUI
                lui = 1;
                reg_write = 1;
            end
            7'b0010111: begin // AUIPC
                auipc = 1;
                reg_write = 1;
            end
            7'b1101111: begin // JAL
                jal = 1;
                reg_write = 1;
            end
            7'b1100111: begin // JALR
                jalr = 1;
                reg_write = 1;
                alu_src = 1;
            end
            7'b1110011: begin 
                reg_write = 0;
                mem_write = 0;
                alu_op    = 2'b00;
            end
            default: begin

            end
        endcase
    end
endmodule

module alu_control_unit (
    input [1:0] alu_op,
    input [2:0] funct3,
    input [6:0] funct7, opcode,
    output reg [3:0] alu_ctrl
);
    always @(*) begin
        case (alu_op)
            2'b00: alu_ctrl = 4'b0010; // add (for loads/stores)
            2'b01: alu_ctrl = 4'b0110; // subtract (for branches)
            2'b10: begin // R-type and I-type
                if (opcode == 7'b0010011) begin // I-type
                    case (funct3)
                        3'b000: alu_ctrl = 4'b0010; // ADDI
                        3'b010: alu_ctrl = 4'b0111; // SLTI
                        3'b011: alu_ctrl = 4'b1010; // SLTIU
                        3'b100: alu_ctrl = 4'b0100; // XORI
                        3'b110: alu_ctrl = 4'b0001; // ORI
                        3'b111: alu_ctrl = 4'b0000; // ANDI
                        3'b001: alu_ctrl = 4'b1000; // SLLI
                        3'b101: alu_ctrl = (funct7[5] ? 4'b1011 : 4'b1001); // SRAI/SRLI
                        default: alu_ctrl = 4'b0010;
                    endcase
                end else begin // R-type
                    case (funct3)
                        3'b000: alu_ctrl = (funct7[5] ? 4'b0110 : 4'b0010); // SUB/ADD
                        3'b001: alu_ctrl = 4'b1000; // SLL
                        3'b010: alu_ctrl = 4'b0111; // SLT
                        3'b011: alu_ctrl = 4'b1010; // SLTU
                        3'b100: alu_ctrl = 4'b0100; // XOR
                        3'b101: alu_ctrl = (funct7[5] ? 4'b1011 : 4'b1001); // SRA/SRL
                        3'b110: alu_ctrl = 4'b0001; // OR
                        3'b111: alu_ctrl = 4'b0000; // AND
                        default: alu_ctrl = 4'b0010;
                    endcase
                end
            end
            default: alu_ctrl = 4'b0010;
        endcase
    end
endmodule

module forwarding_unit (
    input [31:0] id_ex_read_data1, id_ex_read_data2, id_ex_ext_imm,
    input [4:0] id_ex_rs1, id_ex_rs2,
    input ex_mem_reg_write, mem_wb_reg_write, id_ex_alu_src,
    input [4:0] ex_mem_rd, mem_wb_rd,
    input [31:0] ex_mem_alu_result, mem_wb_write_data,
    output [31:0] alu_in1, alu_in2, mem_write_data
);
    reg [1:0] forward_a = 0;
    reg [1:0] forward_b = 0;
    
    always @(*) begin
        forward_a = 2'b00;
        forward_b = 2'b00;
        
        // EX hazard
        if (ex_mem_reg_write && (ex_mem_rd != 0) && (ex_mem_rd == id_ex_rs1)) begin
            forward_a = 2'b10;
        end
        // MEM hazard
        else if (mem_wb_reg_write && (mem_wb_rd != 0) && (mem_wb_rd == id_ex_rs1) && 
                !(ex_mem_reg_write && (ex_mem_rd != 0) && (ex_mem_rd == id_ex_rs1))) begin
            forward_a = 2'b01;
        end
        
        // EX hazard
        if (ex_mem_reg_write && (ex_mem_rd != 0) && (ex_mem_rd == id_ex_rs2)) begin
            forward_b = 2'b10;
        end
        // MEM hazard
        else if (mem_wb_reg_write && (mem_wb_rd != 0) && (mem_wb_rd == id_ex_rs2) && 
                !(ex_mem_reg_write && (ex_mem_rd != 0) && (ex_mem_rd == id_ex_rs2))) begin
            forward_b = 2'b01;
        end
    end
    
    // ALU input
    assign alu_in1 = ((forward_a == 2'b00) ? id_ex_read_data1 :
                         (forward_a == 2'b01) ? mem_wb_write_data :
                         ex_mem_alu_result);
        
    assign alu_in2 = (id_ex_alu_src) ? id_ex_ext_imm : mem_write_data;
                         
    assign mem_write_data = ((forward_b == 2'b00) ? id_ex_read_data2 :
                         (forward_b == 2'b01) ? mem_wb_write_data :
                         ex_mem_alu_result);
endmodule

module pipeline_control_unit (
    input [6:0] opcode,
    input [2:0] funct3,
    input [4:0] rs1, rs2,
    input id_ex_mem_read, 
    input id_ex_jal, id_ex_jalr,
    input [4:0] id_ex_rd,
    input bpu_correct,
    output reg load_use_stall, flush_branch, flush_jump
);
    reg load_use_hazard = 0;

    always @(*) begin
        load_use_stall= 0;
        flush_branch = 0;
        flush_jump = 0;
        load_use_hazard = 0;

        // Load-use hazard detection
        if (id_ex_mem_read && (id_ex_rd != 0)) begin
            case (opcode)
                7'b0110011: begin  // R-type
                    if ((id_ex_rd == rs1) || (id_ex_rd == rs2)) load_use_hazard = 1;
                end
                7'b0010011: begin  // I-type (ALU)
                    if (id_ex_rd == rs1) load_use_hazard = 1;
                end
                7'b0000011: begin  // Load
                    if (id_ex_rd == rs1) load_use_hazard = 1;
                end
                7'b0100011: begin  // Store
                    if ((id_ex_rd == rs1) || (id_ex_rd == rs2)) load_use_hazard = 1;
                end
                7'b1100011: begin  // Branch
                    if ((id_ex_rd == rs1) || (id_ex_rd == rs2)) load_use_hazard = 1;
                end
                7'b1100111: begin  // JALR
                    if (id_ex_rd == rs1) load_use_hazard = 1;
                end
            endcase
        end

        // Flush
        flush_branch = !bpu_correct;
        flush_jump = id_ex_jal || id_ex_jalr;

        // Load use stall
        load_use_stall= load_use_hazard && !flush_branch && !flush_jump;
    end
endmodule

module branch_prediction_unit (
    input clk, reset,
    input [31:0] pc_in, ex_mem_pc_in,
    input ex_mem_branch, ex_mem_branch_taken, ex_mem_predict_taken, ex_mem_btb_hit,
    input [31:0] ex_mem_branch_target,
    // Tournament update signals from pipeline
    input [9:0] ex_mem_bimodal_idx,
    input [9:0] ex_mem_gshare_idx,
    input ex_mem_bimodal_pred,
    input ex_mem_gshare_pred,
    // Outputs
    output bpu_correct, predict_taken, btb_hit, actual_taken,
    output [31:0] predict_target,
    // Tournament prediction signals to pipeline
    output [9:0] if_bimodal_idx,
    output [9:0] if_gshare_idx,
    output if_bimodal_pred,
    output if_gshare_pred
);
    assign actual_taken = ex_mem_branch && ex_mem_branch_taken;
    assign bpu_correct = (ex_mem_predict_taken == actual_taken);
    wire [1:0] update_btb = ((!ex_mem_btb_hit && ex_mem_branch && actual_taken) || 
                            (ex_mem_btb_hit && ex_mem_branch && !ex_mem_predict_taken && actual_taken)) ? 2'b01 :
                            ((ex_mem_btb_hit && !ex_mem_branch) ? 2'b10 : 2'b00);

    branch_target_buffer BTB (
        .clk(clk),
        .reset(reset),
        .pc_in(pc_in),
        .ex_mem_pc_in(ex_mem_pc_in),
        .update_btb(update_btb), 
        .actual_target(ex_mem_branch_target),
        .predict_target(predict_target),
        .btb_hit(btb_hit)
    );

    // Tournament Predictor (replaces Bimodal BHT)
    wire tp_predict_taken;
    tournament_predictor TP (
        .clk(clk), 
        .reset(reset),
        .if_pc(pc_in),
        .if_predict_taken(tp_predict_taken),
        .if_bimodal_pred(if_bimodal_pred),
        .if_gshare_pred(if_gshare_pred),
        .if_bimodal_idx(if_bimodal_idx),
        .if_gshare_idx(if_gshare_idx),
        .ex_branch_en(ex_mem_branch),
        .ex_actual_taken(actual_taken),
        .ex_bimodal_idx(ex_mem_bimodal_idx),
        .ex_gshare_idx(ex_mem_gshare_idx),
        .ex_bimodal_pred(ex_mem_bimodal_pred),
        .ex_gshare_pred(ex_mem_gshare_pred)
    );
    
    // Gate prediction: only predict taken if BTB has a valid target
    assign predict_taken = btb_hit ? tp_predict_taken : 1'b0;
endmodule

module branch_target_buffer (
    input clk, reset,
    input [31:0] pc_in, ex_mem_pc_in,
    input [1:0] update_btb,
    input [31:0] actual_target,
    output [31:0] predict_target,
    output btb_hit
);
    parameter ENTRY = 256;
    parameter INDEX = 8;
    parameter TAG = 22;
    parameter TARGET_ADDR = 30;

    wire [29:0] lookup_address = pc_in[31:2];
    wire [TAG-1:0] lookup_tag = lookup_address[29:8];
    wire [INDEX-1:0] lookup_index = lookup_address[7:0];

    wire [29:0] update_address = ex_mem_pc_in[31:2];
    wire [TAG-1:0] update_tag = update_address[29:8];
    wire [INDEX-1:0] update_index = update_address[7:0];
    
    reg [TAG-1:0] tags [0:ENTRY-1];
    reg [TARGET_ADDR-1:0] targets [0:ENTRY-1];
    reg valids [0:ENTRY-1];

    assign btb_hit = valids[lookup_index] && (tags[lookup_index] == lookup_tag);
    assign predict_target = btb_hit ? {targets[lookup_index], 2'b00} : (pc_in + 4);
    
    integer i;
    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < ENTRY; i = i + 1) begin
                valids[i] <= 1'b0;
                tags[i] <= {TAG{1'b0}};
                targets[i] <= {TARGET_ADDR{1'b0}};
            end
        end else begin
            if (update_btb == 2'b01) begin // New or update entry
                tags[update_index] <= update_tag;
                targets[update_index] <= actual_target[31:2];
                valids[update_index] <= 1'b1;
            end else if (update_btb == 2'b10) begin // Clear entry
                tags[update_index] <= 0;
                targets[update_index] <= 0;
                valids[update_index] <= 0;
            end
        end
    end
endmodule

module tournament_predictor #(
    parameter INDEX_BITS = 10  
)
(
    input wire clk,
    input wire reset,

    // ==========================================
    // IF Stage (Prediction)
    // ==========================================
    input  wire [31:0] if_pc,
    output wire        if_predict_taken,
    
    output wire        if_bimodal_pred,   
    output wire        if_gshare_pred,    

    output wire [INDEX_BITS-1:0] if_bimodal_idx,
    output wire [INDEX_BITS-1:0] if_gshare_idx,

    // ==========================================
    // EX/MEM Stage (Update)
    // ==========================================
    input  wire        ex_branch_en,
    input  wire        ex_actual_taken,
    
    input  wire [INDEX_BITS-1:0] ex_bimodal_idx,
    input  wire [INDEX_BITS-1:0] ex_gshare_idx,
    input  wire        ex_bimodal_pred,
    input  wire        ex_gshare_pred
);

    localparam TABLE_SIZE = 1 << INDEX_BITS;

    // 2-bit saturating counter states (generic for all PHTs)
    // For bimodal/gshare PHT: 0 direction = Not Taken, 1 direction = Taken
    // For choice PHT:         0 direction = Bimodal,   1 direction = Gshare
    localparam STRONG_0 = 2'b00;
    localparam WEAK_0   = 2'b01;
    localparam WEAK_1   = 2'b10;
    localparam STRONG_1 = 2'b11;

    // 3 PHT tables and GHR
    reg [1:0] bimodal_pht [0:TABLE_SIZE-1];
    reg [1:0] gshare_pht  [0:TABLE_SIZE-1];
    reg [1:0] choice_pht  [0:TABLE_SIZE-1]; // bit[1]: 0 = choose Bimodal, 1 = choose Gshare
    
    reg [INDEX_BITS-1:0] ghr;

    integer i;

    // ==========================================
    // IF Stage Logic (Read & Predict)
    // ==========================================
    
    assign if_bimodal_idx = if_pc[INDEX_BITS+1 : 2];
    assign if_gshare_idx  = if_pc[INDEX_BITS+1 : 2] ^ ghr;
    
    wire [INDEX_BITS-1:0] if_choice_idx = if_pc[INDEX_BITS+1 : 2];

    assign if_bimodal_pred = bimodal_pht[if_bimodal_idx][1];
    assign if_gshare_pred  = gshare_pht[if_gshare_idx][1];
    
    wire choice_bit = choice_pht[if_choice_idx][1]; // 0 = Bimodal, 1 = Gshare

    assign if_predict_taken = choice_bit ? if_gshare_pred : if_bimodal_pred;

    // ==========================================
    // EX/MEM Stage Logic (Update)
    // ==========================================
    wire [INDEX_BITS-1:0] ex_choice_idx = ex_bimodal_idx;
    
    always @(posedge clk) begin
        if (reset) begin
            ghr <= 0;
            for (i = 0; i < TABLE_SIZE; i = i + 1) begin
                bimodal_pht[i] <= WEAK_0;
                gshare_pht[i]  <= WEAK_0;
                choice_pht[i]  <= WEAK_0; // Init: slightly favor Bimodal
            end
        end else if (ex_branch_en) begin
            
            // 1. Update Bimodal PHT
            if (ex_actual_taken) begin
                if (bimodal_pht[ex_bimodal_idx] != STRONG_1) bimodal_pht[ex_bimodal_idx] <= bimodal_pht[ex_bimodal_idx] + 1;
            end else begin
                if (bimodal_pht[ex_bimodal_idx] != STRONG_0) bimodal_pht[ex_bimodal_idx] <= bimodal_pht[ex_bimodal_idx] - 1;
            end

            // 2. Update Gshare PHT
            if (ex_actual_taken) begin
                if (gshare_pht[ex_gshare_idx] != STRONG_1) gshare_pht[ex_gshare_idx] <= gshare_pht[ex_gshare_idx] + 1;
            end else begin
                if (gshare_pht[ex_gshare_idx] != STRONG_0) gshare_pht[ex_gshare_idx] <= gshare_pht[ex_gshare_idx] - 1;
            end

            // 3. Update Choice PHT (arbiter: who was correct?)
            if (ex_bimodal_pred != ex_gshare_pred) begin
                if (ex_gshare_pred == ex_actual_taken) begin
                    // Gshare correct -> increase trust in Gshare (toward STRONG_1)
                    if (choice_pht[ex_choice_idx] != STRONG_1) choice_pht[ex_choice_idx] <= choice_pht[ex_choice_idx] + 1;
                end else begin
                    // Bimodal correct -> decrease trust in Gshare (toward STRONG_0)
                    if (choice_pht[ex_choice_idx] != STRONG_0) choice_pht[ex_choice_idx] <= choice_pht[ex_choice_idx] - 1;
                end
            end

            // 4. Update GHR
            ghr <= {ghr[INDEX_BITS-2:0], ex_actual_taken};
        end
    end

endmodule

// instruction_memory and data_memory modules removed - using unified AXI RAM

module register_file (
    input clk, reset,
    input [4:0] read_reg1, read_reg2,
    input mem_wb_reg_write,
    input [4:0] mem_wb_rd,
    input [31:0] mem_wb_write_data,
    output [31:0] read_data1, read_data2
);
    reg [31:0] regfile [0:31];
    
    // Internal forwarding: if WB is writing to the same register being read,
    // forward the write data instead of reading stale value from register file
    // assign read_data1 = (read_reg1 == 0) ? 0 : 
    //                     (mem_wb_reg_write && (mem_wb_rd == read_reg1)) ? mem_wb_write_data :
    //                     regfile[read_reg1];
    // assign read_data2 = (read_reg2 == 0) ? 0 : 
    //                     (mem_wb_reg_write && (mem_wb_rd == read_reg2)) ? mem_wb_write_data :
    //                     regfile[read_reg2];
    assign read_data1 = (read_reg1 == 0) ? 0 : regfile[read_reg1];
    assign read_data2 = (read_reg2 == 0) ? 0 : regfile[read_reg2];
    // s?a ? ?ây 1
    
    integer i;
    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 32; i = i + 1) begin
                regfile[i] <= 0;
            end
            // Set sp (x2) address
            regfile[2] <= 131072;
            regfile[0] <= 0;
        end 
        
        else begin
            if (mem_wb_reg_write) begin
                if (mem_wb_rd != 0) begin
                    regfile[mem_wb_rd] <= mem_wb_write_data;
                end
            end
        end
    end
endmodule

module instruction_cache (
    input clk,
    input reset,
    input flush,
    input predict_taken,
    input btb_hit,
    input [31:0] predict_target,
    input cpu_read_req,
    input [31:0] cpu_addr,
    output reg [31:0] cpu_read_data,
    output reg icache_hit,
    output reg icache_stall,
    
    // AXI Read Address Channel
    output wire [3:0]  m_axi_arid,
    output reg  [31:0] m_axi_araddr,
    output wire [7:0]  m_axi_arlen,
    output wire [2:0]  m_axi_arsize,
    output wire [1:0]  m_axi_arburst,
    output reg         m_axi_arvalid,
    input  wire        m_axi_arready,
    output wire [3:0]  m_axi_arcache,
    output wire [2:0]  m_axi_arprot,
    
    // AXI Read Data Channel
    input  wire [3:0]  m_axi_rid,
    input  wire [31:0] m_axi_rdata,
    input  wire [1:0]  m_axi_rresp,
    input  wire        m_axi_rlast,
    input  wire        m_axi_rvalid,
    output reg         m_axi_rready
);
    parameter integer CACHE_SIZE_BYTES = 8192;
    parameter integer LINE_BYTES = 16;
    parameter integer WAYS = 2;
    parameter integer SETS = CACHE_SIZE_BYTES / (LINE_BYTES * WAYS); // 256 sets
    parameter integer INDEX_BITS = 8;
    parameter integer TAG_BITS = 20;  // 32 - 8 - 4 = 20 bits for tag

    // AXI constants
    assign m_axi_arid    = 4'b0000;   // ICache ID = 0
    assign m_axi_arlen   = 8'd3;      // 4 beats (128 bits = 4 x 32 bits)
    assign m_axi_arcache = 4'b0011;   // Normal Non-cacheable Bufferable
    assign m_axi_arprot  = 3'b000;
    assign m_axi_arsize  = 3'b010;    // 4 bytes per beat
    assign m_axi_arburst = 2'b01;     // INCR burst

    reg                 valid1 [0:SETS-1];
    reg                 valid2 [0:SETS-1];
    reg [TAG_BITS-1:0]  tag1   [0:SETS-1];
    reg [TAG_BITS-1:0]  tag2   [0:SETS-1];
    reg [127:0]         data1  [0:SETS-1];
    reg [127:0]         data2  [0:SETS-1];
    reg                 plru   [0:SETS-1];

    reg [31:0] miss_addr;
    reg        miss_way;
    reg [27:0] pf_addr_reg;  // Line address for prefetch

    reg        pb_valid;
    reg [27:0] pb_addr;
    reg [127:0] pb_data;

    localparam IDLE          = 3'b000;
    localparam AR_REQ        = 3'b001;
    localparam R_WAIT        = 3'b010;
    localparam PF_AR_REQ     = 3'b011;
    localparam PF_R_WAIT     = 3'b100;

    reg [2:0] state, next_state;
    reg [127:0] fetch_buffer;
    reg [1:0] beat_count;

    wire [TAG_BITS-1:0]  req_tag      = cpu_addr[31:12];
    wire [INDEX_BITS-1:0] req_index   = cpu_addr[11:4];
    wire [1:0]            req_word    = cpu_addr[3:2];
    wire [27:0]           req_line    = cpu_addr[31:4];

    wire way0_hit = valid1[req_index] && (tag1[req_index] == req_tag);
    wire way1_hit = valid2[req_index] && (tag2[req_index] == req_tag);
    wire cache_hit = way0_hit || way1_hit;
    wire pb_hit = pb_valid && (pb_addr == req_line);

    wire replace_way = !valid1[req_index] ? 1'b0 :
                       !valid2[req_index] ? 1'b1 :
                       plru[req_index];

    wire [27:0] seq_pf_line = req_line + 28'd1;
    wire [27:0] br_pf_line  = predict_target[31:4];
    wire use_branch_pf = predict_taken && btb_hit;
    wire [27:0] pf_candidate_line = use_branch_pf ? br_pf_line : seq_pf_line;
    wire [TAG_BITS-1:0] pf_candidate_tag = pf_candidate_line[27:8];
    wire [INDEX_BITS-1:0] pf_candidate_index = pf_candidate_line[7:0];
    wire pf_line_in_cache = (valid1[pf_candidate_index] && (tag1[pf_candidate_index] == pf_candidate_tag)) ||
                            (valid2[pf_candidate_index] && (tag2[pf_candidate_index] == pf_candidate_tag));
    wire pf_line_in_pb = pb_valid && (pb_addr == pf_candidate_line);
    wire prefetch_needed = cpu_read_req && (cache_hit || pb_hit) &&
                           (pf_candidate_line != req_line) &&
                           !pf_line_in_cache && !pf_line_in_pb;

    function [31:0] select_word_from_line;
        input [127:0] line;
        input [1:0] word_sel;
        begin
            case (word_sel)
                2'b00: select_word_from_line = line[31:0];
                2'b01: select_word_from_line = line[63:32];
                2'b10: select_word_from_line = line[95:64];
                default: select_word_from_line = line[127:96];
            endcase
        end
    endfunction

    reg cache_write_en;
    reg cache_write_way;
    reg [INDEX_BITS-1:0] cache_write_index;
    reg [TAG_BITS-1:0] cache_write_tag;
    reg [127:0] cache_write_line;
    reg cache_touch_en;
    reg cache_touch_way;
    reg [INDEX_BITS-1:0] cache_touch_index;
    reg pb_fill_en;
    reg pb_clear_en;

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            miss_addr <= 32'b0;
            miss_way <= 1'b0;
            pf_addr_reg <= 28'b0;
            pb_valid <= 1'b0;
            pb_addr <= 28'b0;
            pb_data <= 128'b0;
            fetch_buffer <= 128'b0;
            beat_count <= 2'b0;
            for (i = 0; i < SETS; i = i + 1) begin
                valid1[i] <= 1'b0;
                valid2[i] <= 1'b0;
                tag1[i] <= {TAG_BITS{1'b0}};
                tag2[i] <= {TAG_BITS{1'b0}};
                data1[i] <= 128'b0;
                data2[i] <= 128'b0;
                plru[i] <= 1'b0;
            end
        end else begin
            state <= next_state;

            // Beat counter for burst read
            if (state == R_WAIT || state == PF_R_WAIT) begin
                if (m_axi_rvalid && m_axi_rready) begin
                    beat_count <= beat_count + 1;
                    case (beat_count)
                        2'b00: fetch_buffer[31:0]   <= m_axi_rdata;
                        2'b01: fetch_buffer[63:32]  <= m_axi_rdata;
                        2'b10: fetch_buffer[95:64]  <= m_axi_rdata;
                        2'b11: fetch_buffer[127:96] <= m_axi_rdata;
                    endcase
                end
            end else begin
                beat_count <= 2'b0;
            end

            if (state == IDLE && cpu_read_req && !cache_hit && !pb_hit) begin
                miss_addr <= cpu_addr;
                miss_way <= replace_way;
            end

            if (state == IDLE && prefetch_needed)
                pf_addr_reg <= pf_candidate_line;

            if (cache_touch_en)
                plru[cache_touch_index] <= ~cache_touch_way;

            if (cache_write_en) begin
                if (!cache_write_way) begin
                    valid1[cache_write_index] <= 1'b1;
                    tag1[cache_write_index] <= cache_write_tag;
                    data1[cache_write_index] <= cache_write_line;
                end else begin
                    valid2[cache_write_index] <= 1'b1;
                    tag2[cache_write_index] <= cache_write_tag;
                    data2[cache_write_index] <= cache_write_line;
                end
                plru[cache_write_index] <= ~cache_write_way;
            end

            if (pb_clear_en)
                pb_valid <= 1'b0;

            if (pb_fill_en) begin
                pb_valid <= 1'b1;
                pb_addr <= pf_addr_reg;
                pb_data <= {m_axi_rdata, fetch_buffer[95:0]};
                
            end
        end
    end

    always @(posedge clk) begin
        // if (icache_stall) $display("[ICache] Stall! state=%0d next_state=%0d req_line=%h addr=%h req=%b", state, next_state, cpu_addr[31:4], cpu_addr, cpu_read_req);
    end

    always @(*) begin
        next_state = state;
        m_axi_araddr = 32'b0;
        m_axi_arvalid = 1'b0;
        m_axi_rready = 1'b0;
        cpu_read_data = 32'b0;
        icache_hit = 1'b0;
        icache_stall = 1'b0;

        cache_write_en = 1'b0;
        cache_write_way = 1'b0;
        cache_write_index = {INDEX_BITS{1'b0}};
        cache_write_tag = {TAG_BITS{1'b0}};
        cache_write_line = 128'b0;
        cache_touch_en = 1'b0;
        cache_touch_way = 1'b0;
        cache_touch_index = {INDEX_BITS{1'b0}};
        pb_fill_en = 1'b0;
        pb_clear_en = 1'b0;

        if (1'b0) begin
            // flush logic removed from FSM
        end else case (state)
            IDLE: begin
                if (cpu_read_req) begin
                    if (cache_hit) begin
                        icache_hit = 1'b1;
                        cpu_read_data = way0_hit ? select_word_from_line(data1[req_index], req_word)
                                                 : select_word_from_line(data2[req_index], req_word);
                        cache_touch_en = 1'b1;
                        cache_touch_way = way1_hit;
                        cache_touch_index = req_index;

                        if (!flush && prefetch_needed) begin
                            next_state = PF_AR_REQ;
                        end
                    end else if (pb_hit) begin
                        icache_hit = 1'b1;
                        cpu_read_data = select_word_from_line(pb_data, req_word);
                        cache_write_en = 1'b1;
                        cache_write_way = replace_way;
                        cache_write_index = req_index;
                        cache_write_tag = req_tag;
                        cache_write_line = pb_data;
                        pb_clear_en = 1'b1;

                        if (!flush && prefetch_needed) begin
                            next_state = PF_AR_REQ;
                        end
                    end else begin
                        icache_stall = 1'b1;
                        next_state = AR_REQ;
                    end
                end
            end

            AR_REQ: begin
                icache_stall = 1'b1;
                m_axi_araddr = {miss_addr[31:4], 4'b0000};
                m_axi_arvalid = 1'b1;
                if (m_axi_arready) next_state = R_WAIT;
            end

            R_WAIT: begin
                icache_stall = 1'b1;
                m_axi_rready = 1'b1;
                if (m_axi_rvalid && m_axi_rlast) begin
                    // Always write the fetched line into cache (useful data)
                    cache_write_en = 1'b1;
                    cache_write_way = miss_way;
                    cache_write_index = miss_addr[11:4];
                    cache_write_tag = miss_addr[31:12];
                    cache_write_line = {m_axi_rdata, fetch_buffer[95:0]};
                    
                    // Only deliver data if the address still matches
                    // (flush may have redirected PC to a different address)
                    if (miss_addr[31:4] == cpu_addr[31:4]) begin
                        cpu_read_data = select_word_from_line({m_axi_rdata, fetch_buffer[95:0]}, cpu_addr[3:2]);
                        icache_hit = 1'b1;
                        icache_stall = 1'b0;
                    end
                    next_state = IDLE;
                end
            end

            PF_AR_REQ: begin
                if (cpu_read_req) begin
                    if (cache_hit) begin
                        icache_hit = 1'b1;
                        cpu_read_data = way0_hit ? select_word_from_line(data1[req_index], req_word)
                                                 : select_word_from_line(data2[req_index], req_word);
                    end else if (pb_hit) begin
                        icache_hit = 1'b1;
                        cpu_read_data = select_word_from_line(pb_data, req_word);
                    end else begin
                        icache_stall = 1'b1;
                    end
                end
                m_axi_araddr = {pf_addr_reg, 4'b0000};
                m_axi_arvalid = 1'b1;
                if (m_axi_arready) next_state = PF_R_WAIT;
            end

            PF_R_WAIT: begin
                if (cpu_read_req) begin
                    if (cache_hit) begin
                        icache_hit = 1'b1;
                        cpu_read_data = way0_hit ? select_word_from_line(data1[req_index], req_word)
                                                 : select_word_from_line(data2[req_index], req_word);
                    end else if (pb_hit) begin
                        icache_hit = 1'b1;
                        cpu_read_data = select_word_from_line(pb_data, req_word);
                    end else begin
                        icache_stall = 1'b1;
                    end
                end
                m_axi_rready = 1'b1;
                if (m_axi_rvalid && m_axi_rlast) begin
                    pb_fill_en = 1'b1;
                    next_state = IDLE;
                end
            end

            default: begin
                next_state = IDLE;
            end
        endcase
    end
endmodule

module data_cache (
    input clk,
    input reset,
    
    // CPU interface
    input cpu_read_req,
    input cpu_write_req,
    input [31:0] cpu_addr,
    input [31:0] cpu_write_data,
    input mem_unsigned,
    input [1:0] mem_size,
    output reg [31:0] cpu_read_data,
    output reg dcache_hit,
    output reg dcache_stall,
    
    // AXI Master Read Address Channel
    output reg [3:0] m_axi_arid,
    output reg [31:0] m_axi_araddr,
    output reg [7:0] m_axi_arlen,
    output reg [2:0] m_axi_arsize,
    output reg [1:0] m_axi_arburst,
    output reg m_axi_arvalid,
    input m_axi_arready,
    output reg [3:0] m_axi_arcache,
    output reg [2:0] m_axi_arprot,
    
    // AXI Master Read Data Channel
    input [3:0] m_axi_rid,
    input [31:0] m_axi_rdata,
    input [1:0] m_axi_rresp,
    input m_axi_rlast,
    input m_axi_rvalid,
    output reg m_axi_rready,
    
    // AXI Master Write Address Channel
    output reg [3:0] m_axi_awid,
    output reg [31:0] m_axi_awaddr,
    output reg [7:0] m_axi_awlen,
    output reg [2:0] m_axi_awsize,
    output reg [1:0] m_axi_awburst,
    output reg m_axi_awvalid,
    input m_axi_awready,
    output reg [3:0] m_axi_awcache,
    output reg [2:0] m_axi_awprot,
    
    // AXI Master Write Data Channel
    output reg [31:0] m_axi_wdata,
    output reg [3:0] m_axi_wstrb,
    output reg m_axi_wlast,
    output reg m_axi_wvalid,
    input m_axi_wready,
    
    // AXI Master Write Response Channel
    input [3:0] m_axi_bid,
    input [1:0] m_axi_bresp,
    input m_axi_bvalid,
    output reg m_axi_bready
);
    parameter integer CACHE_SIZE_BYTES = 8192;
    parameter integer LINE_BYTES = 16;
    parameter integer WAYS = 4;
    parameter integer SETS = CACHE_SIZE_BYTES / (LINE_BYTES * WAYS); // 128 sets
    parameter integer INDEX_BITS = 7;
    parameter integer TAG_BITS = 21;  // For 32-bit addresses: 32 - 7 (index) - 4 (offset) = 21
    parameter integer WBUF_ENTRIES = 8;
    localparam integer WBUF_INDEX_BITS = 3;

    reg valid1 [0:SETS-1], valid2 [0:SETS-1], valid3 [0:SETS-1], valid4 [0:SETS-1];
    reg [3:0] word_valid1 [0:SETS-1], word_valid2 [0:SETS-1], word_valid3 [0:SETS-1], word_valid4 [0:SETS-1];
    reg [TAG_BITS-1:0] tag1 [0:SETS-1], tag2 [0:SETS-1], tag3 [0:SETS-1], tag4 [0:SETS-1];
    reg [127:0] data1 [0:SETS-1], data2 [0:SETS-1], data3 [0:SETS-1], data4 [0:SETS-1];
    reg [2:0] plru [0:SETS-1];

    // Main FSM states
    localparam [2:0] IDLE     = 3'b000,
                     AR_REQ   = 3'b001,
                     R_WAIT   = 3'b010;
    reg [2:0] state, next_state;

    // Consumer FSM states (for write buffer drain via AXI)
    localparam [2:0] CONS_IDLE  = 3'b000,
                     AW_REQ     = 3'b001,
                     W_REQ      = 3'b010,
                     B_WAIT     = 3'b011;
    reg [2:0] cons_state, cons_next_state;

    // AXI burst state
    reg [1:0] beat_count;
    reg [127:0] fetch_buffer;
    reg [1:0] cons_beat_count;
    reg cons_aw_done;

    reg miss_is_write;
    reg [31:0] miss_addr;
    reg [31:0] miss_wdata;
    reg [1:0] miss_size;
    reg miss_unsigned;
    reg [1:0] miss_target_way;

    // Write buffer entry: {addr[31:0], mask[3:0], data[127:0]} = 164 bits
    reg [163:0] wbuf_mem [0:WBUF_ENTRIES-1];
    reg [WBUF_INDEX_BITS:0] wbuf_wptr, wbuf_rptr;
    reg [WBUF_ENTRIES-1:0] wbuf_valid;
    reg wbuf_push, wbuf_pop;
    reg [163:0] wbuf_wdata;

    wire wbuf_full = (wbuf_wptr[WBUF_INDEX_BITS] != wbuf_rptr[WBUF_INDEX_BITS]) &&
                     (wbuf_wptr[WBUF_INDEX_BITS-1:0] == wbuf_rptr[WBUF_INDEX_BITS-1:0]);
    wire wbuf_empty = (wbuf_wptr == wbuf_rptr);
    wire [163:0] wbuf_head = wbuf_mem[wbuf_rptr[WBUF_INDEX_BITS-1:0]];
    wire [31:0]  wbuf_head_addr = wbuf_head[163:132];
    wire [3:0]   wbuf_head_mask = wbuf_head[131:128];
    wire [127:0] wbuf_head_data = wbuf_head[127:0];

    wire [TAG_BITS-1:0] tag = cpu_addr[31:11];
    wire [INDEX_BITS-1:0] index = cpu_addr[10:4];
    wire [1:0] word_sel = cpu_addr[3:2];
    wire [1:0] byte_offset = cpu_addr[1:0];
    wire [31:0] line_addr = {cpu_addr[31:4], 4'b0000};
    wire [31:0] word_aligned_addr = {cpu_addr[31:2], 2'b00};
    wire [31:0] wbuf_search_addr = (state == R_WAIT && miss_is_write) ? {miss_addr[31:4], 4'b0000} : line_addr;

    wire line_hit0 = valid1[index] && (tag1[index] == tag);
    wire line_hit1 = valid2[index] && (tag2[index] == tag);
    wire line_hit2 = valid3[index] && (tag3[index] == tag);
    wire line_hit3 = valid4[index] && (tag4[index] == tag);
    wire store_line_hit = line_hit0 || line_hit1 || line_hit2 || line_hit3;

    wire read_hit0 = line_hit0 && word_valid1[index][word_sel];
    wire read_hit1 = line_hit1 && word_valid2[index][word_sel];
    wire read_hit2 = line_hit2 && word_valid3[index][word_sel];
    wire read_hit3 = line_hit3 && word_valid4[index][word_sel];
    wire read_hit = read_hit0 || read_hit1 || read_hit2 || read_hit3;

    function [31:0] select_word_from_line;
        input [127:0] line;
        input [1:0] word_sel_f;
        begin
            case (word_sel_f)
                2'b00: select_word_from_line = line[31:0];
                2'b01: select_word_from_line = line[63:32];
                2'b10: select_word_from_line = line[95:64];
                default: select_word_from_line = line[127:96];
            endcase
        end
    endfunction

    function [127:0] put_word_into_line;
        input [127:0] line;
        input [1:0] word_sel_f;
        input [31:0] word_data;
        reg [127:0] tmp;
        begin
            tmp = line;
            case (word_sel_f)
                2'b00: tmp[31:0] = word_data;
                2'b01: tmp[63:32] = word_data;
                2'b10: tmp[95:64] = word_data;
                default: tmp[127:96] = word_data;
            endcase
            put_word_into_line = tmp;
        end
    endfunction

    function [127:0] expand_word_to_line;
        input [31:0] word_data;
        input [1:0] word_sel_f;
        begin
            expand_word_to_line = put_word_into_line(128'b0, word_sel_f, word_data);
        end
    endfunction

    function [127:0] apply_mask_to_line;
        input [127:0] base_line;
        input [127:0] wr_line;
        input [3:0] wr_mask;
        reg [127:0] tmp;
        begin
            tmp = base_line;
            if (wr_mask[0]) tmp[31:0] = wr_line[31:0];
            if (wr_mask[1]) tmp[63:32] = wr_line[63:32];
            if (wr_mask[2]) tmp[95:64] = wr_line[95:64];
            if (wr_mask[3]) tmp[127:96] = wr_line[127:96];
            apply_mask_to_line = tmp;
        end
    endfunction

    function [31:0] read_data_with_size;
        input [31:0] data;
        input [1:0] size;
        input [1:0] offset;
        input unsigned_flag;
        begin
            case (size)
                2'b00: read_data_with_size = data;
                2'b01: begin
                    if (offset[1] == 1'b0)
                        read_data_with_size = unsigned_flag ? {16'b0, data[15:0]} : {{16{data[15]}}, data[15:0]};
                    else
                        read_data_with_size = unsigned_flag ? {16'b0, data[31:16]} : {{16{data[31]}}, data[31:16]};
                end
                2'b10: begin
                    case (offset)
                        2'b00: read_data_with_size = unsigned_flag ? {24'b0, data[7:0]}   : {{24{data[7]}}, data[7:0]};
                        2'b01: read_data_with_size = unsigned_flag ? {24'b0, data[15:8]}  : {{24{data[15]}}, data[15:8]};
                        2'b10: read_data_with_size = unsigned_flag ? {24'b0, data[23:16]} : {{24{data[23]}}, data[23:16]};
                        default: read_data_with_size = unsigned_flag ? {24'b0, data[31:24]} : {{24{data[31]}}, data[31:24]};
                    endcase
                end
                default: read_data_with_size = data;
            endcase
        end
    endfunction

    function [31:0] write_data_with_size;
        input [31:0] original_data;
        input [31:0] write_data_f;
        input [1:0] size;
        input [1:0] offset;
        reg [31:0] result;
        begin
            result = original_data;
            case (size)
                2'b00: result = write_data_f;
                2'b01: begin
                    if (offset[1] == 1'b0) result[15:0]  = write_data_f[15:0];
                    else                   result[31:16] = write_data_f[15:0];
                end
                2'b10: begin
                    case (offset)
                        2'b00: result[7:0]   = write_data_f[7:0];
                        2'b01: result[15:8]  = write_data_f[7:0];
                        2'b10: result[23:16] = write_data_f[7:0];
                        2'b11: result[31:24] = write_data_f[7:0];
                    endcase
                end
            endcase
            write_data_with_size = result;
        end
    endfunction

    function [1:0] select_replacement_way;
        input [2:0] plru_bits;
        begin
            if (plru_bits[0] == 1'b0)
                select_replacement_way = (plru_bits[1] == 1'b0) ? 2'b00 : 2'b01;
            else
                select_replacement_way = (plru_bits[2] == 1'b0) ? 2'b10 : 2'b11;
        end
    endfunction

    function [2:0] update_plru;
        input [2:0] old_plru;
        input [1:0] accessed_way;
        reg [2:0] new_plru;
        begin
            new_plru = old_plru;
            case (accessed_way)
                2'b00: begin new_plru[0] = 1'b1; new_plru[1] = 1'b1; end
                2'b01: begin new_plru[0] = 1'b1; new_plru[1] = 1'b0; end
                2'b10: begin new_plru[0] = 1'b0; new_plru[2] = 1'b1; end
                2'b11: begin new_plru[0] = 1'b0; new_plru[2] = 1'b0; end
            endcase
            update_plru = new_plru;
        end
    endfunction

    reg [1:0] target_way;
    reg [127:0] target_line;
    reg [3:0] target_word_valid;
    reg [31:0] target_word;
    wire target_word_is_valid = target_word_valid[word_sel];
    reg [1:0] replacement_way;

    reg [127:0] merged_fill_line;
    integer m;
    reg [WBUF_INDEX_BITS:0] merge_ptr;
    integer wb;
    reg wbuf_merge_hit;
    reg [WBUF_INDEX_BITS-1:0] wbuf_merge_idx;
    reg [WBUF_INDEX_BITS:0] wbuf_scan_ptr;

    reg cache_write_en;
    reg [1:0] cache_write_way;
    reg [INDEX_BITS-1:0] cache_write_index;
    reg [TAG_BITS-1:0] cache_write_tag;
    reg [127:0] cache_write_line;
    reg [3:0] cache_write_word_valid;
    reg cache_touch_en;
    reg [1:0] cache_touch_way;
    reg [INDEX_BITS-1:0] cache_touch_index;

    wire store_needs_read = cpu_write_req && (mem_size != 2'b00) && (!store_line_hit || !target_word_is_valid);
    wire read_needs_fill = cpu_read_req && !read_hit;
    wire pending_cpu_miss = read_needs_fill || store_needs_read;

    always @(*) begin
        replacement_way = !valid1[index] ? 2'b00 :
                          !valid2[index] ? 2'b01 :
                          !valid3[index] ? 2'b10 :
                          !valid4[index] ? 2'b11 :
                          select_replacement_way(plru[index]);

        if (line_hit0) begin
            target_way = 2'b00; target_line = data1[index]; target_word_valid = word_valid1[index];
        end else if (line_hit1) begin
            target_way = 2'b01; target_line = data2[index]; target_word_valid = word_valid2[index];
        end else if (line_hit2) begin
            target_way = 2'b10; target_line = data3[index]; target_word_valid = word_valid3[index];
        end else if (line_hit3) begin
            target_way = 2'b11; target_line = data4[index]; target_word_valid = word_valid4[index];
        end else begin
            target_way = replacement_way; target_line = 128'b0; target_word_valid = 4'b0000;
        end
        target_word = select_word_from_line(target_line, word_sel);
    end

    always @(*) begin
        // When rlast fires, fetch_buffer[127:96] hasn't updated yet (sequential).
        // Concatenate m_axi_rdata directly as the 4th word, matching icache pattern.
        if (state == R_WAIT && m_axi_rvalid && m_axi_rlast)
            merged_fill_line = {m_axi_rdata, fetch_buffer[95:0]};
        else
            merged_fill_line = fetch_buffer;
        for (m = 0; m < WBUF_ENTRIES; m = m + 1) begin
            merge_ptr = wbuf_rptr + m;
            if (wbuf_valid[merge_ptr[WBUF_INDEX_BITS-1:0]] && (wbuf_mem[merge_ptr[WBUF_INDEX_BITS-1:0]][163:132] == {miss_addr[31:4], 4'b0000})) begin
                merged_fill_line = apply_mask_to_line(merged_fill_line,
                                                     wbuf_mem[merge_ptr[WBUF_INDEX_BITS-1:0]][127:0],
                                                     wbuf_mem[merge_ptr[WBUF_INDEX_BITS-1:0]][131:128]);
            end
        end
    end

    always @(*) begin
        wbuf_merge_hit = 1'b0;
        wbuf_merge_idx = {WBUF_INDEX_BITS{1'b0}};
        for (wb = 0; wb < WBUF_ENTRIES; wb = wb + 1) begin
            wbuf_scan_ptr = wbuf_wptr - 1'b1 - wb;
            if (!wbuf_merge_hit &&
                wbuf_valid[wbuf_scan_ptr[WBUF_INDEX_BITS-1:0]] &&
                (wbuf_mem[wbuf_scan_ptr[WBUF_INDEX_BITS-1:0]][163:132] == wbuf_search_addr)) begin
                wbuf_merge_hit = 1'b1;
                wbuf_merge_idx = wbuf_scan_ptr[WBUF_INDEX_BITS-1:0];
            end
        end
    end

    wire wbuf_push_ok = !wbuf_full || wbuf_merge_hit;

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            cons_state <= CONS_IDLE;
            beat_count <= 2'b00;
            fetch_buffer <= 128'b0;
            cons_beat_count <= 2'b00;
            cons_aw_done <= 1'b0;
            miss_is_write <= 1'b0;
            miss_addr <= 32'b0;
            miss_wdata <= 32'b0;
            miss_size <= 2'b00;
            miss_unsigned <= 1'b0;
            miss_target_way <= 2'b00;
            wbuf_wptr <= {(WBUF_INDEX_BITS+1){1'b0}};
            wbuf_rptr <= {(WBUF_INDEX_BITS+1){1'b0}};
            wbuf_valid <= {WBUF_ENTRIES{1'b0}};
            for (i = 0; i < SETS; i = i + 1) begin
                valid1[i] <= 1'b0; valid2[i] <= 1'b0; valid3[i] <= 1'b0; valid4[i] <= 1'b0;
                word_valid1[i] <= 4'b0000; word_valid2[i] <= 4'b0000; word_valid3[i] <= 4'b0000; word_valid4[i] <= 4'b0000;
                tag1[i] <= {TAG_BITS{1'b0}}; tag2[i] <= {TAG_BITS{1'b0}}; tag3[i] <= {TAG_BITS{1'b0}}; tag4[i] <= {TAG_BITS{1'b0}};
                data1[i] <= 128'b0; data2[i] <= 128'b0; data3[i] <= 128'b0; data4[i] <= 128'b0;
                plru[i] <= 3'b000;
            end
        end else begin
            state <= next_state;
            cons_state <= cons_next_state;

            // Beat counter for read bursts
            if (state == IDLE) begin
                beat_count <= 2'b00;
            end else if (state == R_WAIT && m_axi_rvalid && m_axi_rready) begin
                beat_count <= beat_count + 1'b1;
                case (beat_count)
                    2'b00: fetch_buffer[31:0]   <= m_axi_rdata;
                    2'b01: fetch_buffer[63:32]  <= m_axi_rdata;
                    2'b10: fetch_buffer[95:64]  <= m_axi_rdata;
                    2'b11: fetch_buffer[127:96] <= m_axi_rdata;
                endcase
            end

            // Consumer beat counter for write bursts
            if (cons_state == CONS_IDLE) begin
                cons_beat_count <= 2'b00;
                cons_aw_done <= 1'b0;
            end else if (cons_state == AW_REQ && m_axi_awready && m_axi_awvalid) begin
                cons_aw_done <= 1'b1;
            end else if (cons_state == W_REQ && m_axi_wready && m_axi_wvalid) begin
                cons_beat_count <= cons_beat_count + 1'b1;
            end

            if (state == IDLE && cons_state == CONS_IDLE) begin
                if (cpu_read_req && !read_hit) begin
                    miss_is_write <= 1'b0;
                    miss_addr <= cpu_addr;
                    miss_wdata <= 32'b0;
                    miss_size <= mem_size;
                    miss_unsigned <= mem_unsigned;
                    miss_target_way <= target_way;
                end else if (store_needs_read && !wbuf_full) begin
                    miss_is_write <= 1'b1;
                    miss_addr <= cpu_addr;
                    miss_wdata <= cpu_write_data;
                    miss_size <= mem_size;
                    miss_unsigned <= mem_unsigned;
                    miss_target_way <= target_way;
                end
            end

            if (cache_touch_en)
                plru[cache_touch_index] <= update_plru(plru[cache_touch_index], cache_touch_way);

            if (cache_write_en) begin
                case (cache_write_way)
                    2'b00: begin valid1[cache_write_index] <= 1'b1; tag1[cache_write_index] <= cache_write_tag; data1[cache_write_index] <= cache_write_line; word_valid1[cache_write_index] <= cache_write_word_valid; end
                    2'b01: begin valid2[cache_write_index] <= 1'b1; tag2[cache_write_index] <= cache_write_tag; data2[cache_write_index] <= cache_write_line; word_valid2[cache_write_index] <= cache_write_word_valid; end
                    2'b10: begin valid3[cache_write_index] <= 1'b1; tag3[cache_write_index] <= cache_write_tag; data3[cache_write_index] <= cache_write_line; word_valid3[cache_write_index] <= cache_write_word_valid; end
                    2'b11: begin valid4[cache_write_index] <= 1'b1; tag4[cache_write_index] <= cache_write_tag; data4[cache_write_index] <= cache_write_line; word_valid4[cache_write_index] <= cache_write_word_valid; end
                endcase
                plru[cache_write_index] <= update_plru(plru[cache_write_index], cache_write_way);
            end

            if (wbuf_push) begin
                if (wbuf_merge_hit) begin
                    wbuf_mem[wbuf_merge_idx][131:128] <= wbuf_mem[wbuf_merge_idx][131:128] | wbuf_wdata[131:128];
                    wbuf_mem[wbuf_merge_idx][127:0] <= apply_mask_to_line(wbuf_mem[wbuf_merge_idx][127:0], wbuf_wdata[127:0], wbuf_wdata[131:128]);
                end else if (!wbuf_full) begin
                    wbuf_mem[wbuf_wptr[WBUF_INDEX_BITS-1:0]] <= wbuf_wdata;
                    wbuf_valid[wbuf_wptr[WBUF_INDEX_BITS-1:0]] <= 1'b1;
                    wbuf_wptr <= wbuf_wptr + 1'b1;
                end
            end
            if (wbuf_pop && !wbuf_empty) begin
                wbuf_valid[wbuf_rptr[WBUF_INDEX_BITS-1:0]] <= 1'b0;
                wbuf_rptr <= wbuf_rptr + 1'b1;
            end
        end
    end

    reg [31:0] updated_word;
    reg [127:0] updated_line;
    reg [3:0] updated_word_valid;
    reg [127:0] fill_line_after_store;
    
    // Word selection from wbuf for write bursts
    reg [31:0] cons_write_word;
    always @(*) begin
        case (cons_beat_count)
            2'b00: cons_write_word = wbuf_head_data[31:0];
            2'b01: cons_write_word = wbuf_head_data[63:32];
            2'b10: cons_write_word = wbuf_head_data[95:64];
            2'b11: cons_write_word = wbuf_head_data[127:96];
        endcase
    end
    
    // Strobe for current beat
    wire [3:0] cons_write_strb = (wbuf_head_mask[cons_beat_count]) ? 4'b1111 : 4'b0000;
    
    always @(*) begin
        next_state = state;
        cons_next_state = cons_state;
        
        // AXI Read Address Channel defaults
        m_axi_arid = 4'b0001;  // DCache ID = 1
        m_axi_araddr = 32'b0;
        m_axi_arlen = 8'd3;  // 4 beats
        m_axi_arsize = 3'b010;  // 4 bytes
        m_axi_arburst = 2'b01;  // INCR
        m_axi_arvalid = 1'b0;
        m_axi_arcache = 4'b0011;  // Normal Non-cacheable Bufferable
        m_axi_arprot = 3'b000;
        
        // AXI Read Data Channel defaults
        m_axi_rready = 1'b0;
        
        // AXI Write Address Channel defaults
        m_axi_awid = 4'b0001;  // DCache ID = 1
        m_axi_awaddr = 32'b0;
        m_axi_awlen = 8'd3;  // 4 beats
        m_axi_awsize = 3'b010;  // 4 bytes
        m_axi_awburst = 2'b01;  // INCR
        m_axi_awvalid = 1'b0;
        m_axi_awcache = 4'b0011;
        m_axi_awprot = 3'b000;
        
        // AXI Write Data Channel defaults
        m_axi_wdata = 32'b0;
        m_axi_wstrb = 4'b0000;
        m_axi_wlast = 1'b0;
        m_axi_wvalid = 1'b0;
        
        // AXI Write Response Channel defaults
        m_axi_bready = 1'b0;
        
        cpu_read_data = 32'b0;
        dcache_hit = 1'b0;
        dcache_stall = 1'b0;
        cache_write_en = 1'b0;
        cache_write_way = 2'b00;
        cache_write_index = {INDEX_BITS{1'b0}};
        cache_write_tag = {TAG_BITS{1'b0}};
        cache_write_line = 128'b0;
        cache_write_word_valid = 4'b0000;
        cache_touch_en = 1'b0;
        cache_touch_way = 2'b00;
        cache_touch_index = {INDEX_BITS{1'b0}};
        wbuf_push = 1'b0;
        wbuf_pop = 1'b0;
        wbuf_wdata = 164'b0;
        updated_word = 32'b0;
        updated_line = 128'b0;
        updated_word_valid = 4'b0000;
        fill_line_after_store = 128'b0;

        case (state)
            IDLE: begin
                if (cpu_read_req) begin
                    if (read_hit) begin
                        dcache_hit = 1'b1;
                        cpu_read_data = read_data_with_size(target_word, mem_size, byte_offset, mem_unsigned);
                        cache_touch_en = 1'b1;
                        cache_touch_way = target_way;
                        cache_touch_index = index;
                    end else begin
                        dcache_stall = 1'b1;
                        if (cons_state == CONS_IDLE)
                            next_state = AR_REQ;
                    end
                end else if (cpu_write_req) begin
                    if (store_line_hit && (mem_size == 2'b00 || target_word_is_valid)) begin
                        if (wbuf_push_ok) begin
                            dcache_hit = 1'b1;
                            updated_word = (mem_size == 2'b00) ? cpu_write_data : write_data_with_size(target_word, cpu_write_data, mem_size, byte_offset);
                            updated_line = put_word_into_line(target_line, word_sel, updated_word);
                            updated_word_valid = target_word_valid | (4'b0001 << word_sel);
                            cache_write_en = 1'b1;
                            cache_write_way = target_way;
                            cache_write_index = index;
                            cache_write_tag = tag;
                            cache_write_line = updated_line;
                            cache_write_word_valid = updated_word_valid;
                            wbuf_push = 1'b1;
                            wbuf_wdata = {line_addr, (4'b0001 << word_sel), expand_word_to_line(updated_word, word_sel)};
                        end else begin
                            dcache_stall = 1'b1;
                        end
                    end else if (!store_line_hit && mem_size == 2'b00) begin
                        if (wbuf_push_ok) begin
                            dcache_hit = 1'b1;
                            cache_write_en = 1'b1;
                            cache_write_way = target_way;
                            cache_write_index = index;
                            cache_write_tag = tag;
                            cache_write_line = expand_word_to_line(cpu_write_data, word_sel);
                            cache_write_word_valid = (4'b0001 << word_sel);
                            wbuf_push = 1'b1;
                            wbuf_wdata = {line_addr, (4'b0001 << word_sel), expand_word_to_line(cpu_write_data, word_sel)};
                        end else begin
                            dcache_stall = 1'b1;
                        end
                    end else begin
                        dcache_stall = 1'b1;
                        if (cons_state == CONS_IDLE && !wbuf_full)
                            next_state = AR_REQ;
                    end
                end
            end

            AR_REQ: begin
                dcache_stall = 1'b1;
                m_axi_araddr = {miss_addr[31:4], 4'b0000};
                m_axi_arvalid = 1'b1;
                if (m_axi_arready)
                    next_state = R_WAIT;
            end

            R_WAIT: begin
                dcache_stall = 1'b1;
                m_axi_rready = 1'b1;
                if (m_axi_rvalid && m_axi_rlast) begin
                    if (miss_is_write) begin
                        updated_word = write_data_with_size(select_word_from_line(merged_fill_line, miss_addr[3:2]), miss_wdata, miss_size, miss_addr[1:0]);
                        fill_line_after_store = put_word_into_line(merged_fill_line, miss_addr[3:2], updated_word);
                        cache_write_en = 1'b1;
                        cache_write_way = miss_target_way;
                        cache_write_index = miss_addr[10:4];
                        cache_write_tag = miss_addr[31:11];
                        cache_write_line = fill_line_after_store;
                        cache_write_word_valid = 4'b1111;
                        wbuf_push = 1'b1;
                        wbuf_wdata = {{miss_addr[31:4], 4'b0000}, (4'b0001 << miss_addr[3:2]), expand_word_to_line(updated_word, miss_addr[3:2])};
                    end else begin
                        cache_write_en = 1'b1;
                        cache_write_way = miss_target_way;
                        cache_write_index = miss_addr[10:4];
                        cache_write_tag = miss_addr[31:11];
                        cache_write_line = merged_fill_line;
                        cache_write_word_valid = 4'b1111;
                        cpu_read_data = read_data_with_size(select_word_from_line(merged_fill_line, miss_addr[3:2]), miss_size, miss_addr[1:0], miss_unsigned);
                        dcache_hit = 1'b1;
                    end
                    dcache_stall = 1'b0;
                    next_state = IDLE;
                end
            end
            
            default: next_state = IDLE;
        endcase

        // Consumer FSM for write buffer drain via AXI
        case (cons_state)
            CONS_IDLE: begin
                if (!wbuf_empty && (state == IDLE) && (!pending_cpu_miss || wbuf_full))
                    cons_next_state = AW_REQ;
            end
            
            AW_REQ: begin
                m_axi_awaddr = wbuf_head_addr;
                m_axi_awvalid = !cons_aw_done;
                // Start W channel immediately (AW and W can overlap)
                m_axi_wdata = cons_write_word;
                m_axi_wstrb = cons_write_strb;
                m_axi_wlast = (cons_beat_count == 2'b11);
                m_axi_wvalid = 1'b1;
                if (m_axi_awready || cons_aw_done)
                    cons_next_state = W_REQ;
            end
            
            W_REQ: begin
                m_axi_wdata = cons_write_word;
                m_axi_wstrb = cons_write_strb;
                m_axi_wlast = (cons_beat_count == 2'b11);
                m_axi_wvalid = 1'b1;
                if (m_axi_wready && m_axi_wlast)
                    cons_next_state = B_WAIT;
            end
            
            B_WAIT: begin
                m_axi_bready = 1'b1;
                if (m_axi_bvalid) begin
                    wbuf_pop = 1'b1;
                    cons_next_state = CONS_IDLE;
                end
            end
            
            default: cons_next_state = CONS_IDLE;
        endcase
    end
endmodule

module riscv_pipeline (
    input clk,
    input reset,
    input riscv_start,
    output reg riscv_done,
    
    // ICache interface
    output icache_read_req,
    output [31:0] icache_addr,
    input [31:0] icache_read_data,
    input icache_hit,
    input icache_stall,
    
    // DCache interface
    output dcache_read_req,
    output dcache_write_req,
    output [31:0] dcache_addr,
    output [31:0] dcache_write_data,
    input [31:0] dcache_read_data,
    input dcache_hit,
    input dcache_stall,

    output flush_top,
    output [1:0] mem_size_top,
    output mem_unsigned_top,

    // BPU
    output predict_taken_out,      // Trích xu?t t? BPU
    output btb_hit_out,            // Trích xu?t t? BPU
    output [31:0] predict_target_out
);
    // Instruction Fetch signals
    wire [31:0] pc_in, pc_out;
    wire [31:0] pc_plus_4;
    wire [31:0] instr;

    // Branch Prediction signals
    wire predict_taken, bpu_correct, btb_hit, actual_taken;
    wire [31:0] predict_target;
    // Tournament predictor signals
    wire [9:0] if_bimodal_idx, if_gshare_idx;
    wire if_bimodal_pred, if_gshare_pred;
    wire [9:0] if_id_bimodal_idx, if_id_gshare_idx;
    wire if_id_bimodal_pred, if_id_gshare_pred;
    wire [9:0] id_ex_bimodal_idx, id_ex_gshare_idx;
    wire id_ex_bimodal_pred, id_ex_gshare_pred;
    wire [9:0] ex_mem_bimodal_idx, ex_mem_gshare_idx;
    wire ex_mem_bimodal_pred, ex_mem_gshare_pred;
    assign predict_taken_out = predict_taken;
    assign btb_hit_out = btb_hit;
    assign predict_target_out = predict_target;
    
    // IF/ID Pipeline signals
    wire [31:0] if_id_instr;
    wire [31:0] if_id_pc_plus_4, if_id_pc_in;
    wire if_id_predict_taken, if_id_btb_hit;
    
    // Instruction Decode signals
    wire [31:0] read_data1, read_data2, ext_imm;
    wire [4:0] rs1, rs2, rd;
    wire [2:0] funct3;
    wire [6:0] opcode, funct7;
    wire [31:0] jal_target, branch_target;
    wire reg_write, alu_src, mem_write, mem_read, mem_to_reg;
    wire branch, jal, jalr, lui, auipc, mem_unsigned;
    wire [1:0] alu_op, mem_size;
    wire [3:0] alu_ctrl;
    wire ecall;
    wire md_type;
    wire [2:0] md_operation;
    
    // ID/EX Pipeline signals
    wire [31:0] id_ex_pc_plus_4, id_ex_pc_in;
    wire [2:0] id_ex_funct3;
    wire [31:0] id_ex_instr;
    wire [31:0] id_ex_read_data1, id_ex_read_data2, id_ex_ext_imm;
    wire [4:0] id_ex_rs1, id_ex_rs2, id_ex_rd;
    wire id_ex_reg_write, id_ex_alu_src;
    wire id_ex_mem_write, id_ex_mem_read, id_ex_mem_to_reg;
    wire id_ex_branch, id_ex_jal, id_ex_jalr, id_ex_lui, id_ex_auipc, id_ex_mem_unsigned;
    wire [1:0] id_ex_mem_size;
    wire [3:0] id_ex_alu_ctrl;
    wire [31:0] id_ex_branch_target, id_ex_jal_target;
    wire id_ex_predict_taken, id_ex_btb_hit;
    wire id_ex_ecall;
    wire id_ex_md_type;
    wire [2:0] id_ex_md_operation;
    
    // Forwarding Unit signals
    wire [31:0] alu_in1, alu_in2, mem_write_data;
    
    // Execute signals
    wire [31:0] alu_result;
    wire branch_taken;
    
    // EX/MEM Pipeline signals
    wire [31:0] ex_mem_instr;
    wire [31:0] ex_mem_alu_result, ex_mem_mem_write_data;
    wire [31:0] ex_mem_branch_target, ex_mem_pc_plus_4, ex_mem_pc_in;
    wire [4:0] ex_mem_rd;
    wire ex_mem_mem_write, ex_mem_mem_read, ex_mem_mem_to_reg, ex_mem_branch, ex_mem_branch_taken, ex_mem_jal, ex_mem_jalr, ex_mem_mem_unsigned;
    wire ex_mem_reg_write;
    wire [1:0] ex_mem_mem_size;
    wire ex_mem_predict_taken, ex_mem_btb_hit;
    wire ex_mem_ecall;

    // Memory Access signals
    wire [31:0] mem_read_data;
    
    // MEM/WB Pipeline signals
    wire [31:0] mem_wb_mem_read_data, mem_wb_alu_result;
    wire [31:0] mem_wb_pc_plus_4;
    wire mem_wb_mem_to_reg, mem_wb_reg_write, mem_wb_jal, mem_wb_jalr;
    wire [4:0] mem_wb_rd;
    wire mem_wb_ecall;
    
    // Write Back signals
    wire [31:0] mem_wb_write_data;
    
    // Pipeline Control signals
    wire load_use_stall, flush_branch, flush_jump, md_alu_stall;

    // Register File signals
    wire [31:0] read_data1_temp, read_data2_temp;

    // PC register
    reg [31:0] pc_reg = 32'h00020000;
    always @(posedge clk) begin
        if (reset) begin
            pc_reg <= 32'h00020000;
        end else if (riscv_start && !riscv_done) begin
            if (flush_branch || flush_jump) begin
                pc_reg <= pc_out;
            end else if (!load_use_stall && !icache_stall && !dcache_stall && !md_alu_stall) begin
                pc_reg <= pc_out;
            end
        end
    end
    assign pc_in = pc_reg;

    // Flush signal register
    reg flush_temp = 0;
    always @(posedge clk) begin
        if (reset) begin
            flush_temp <= 0;
        end else if (riscv_start && !riscv_done) begin
            flush_temp <= flush_branch || flush_jump;
        end
    end

    assign flush_top = flush_temp;
    assign mem_size_top = ex_mem_mem_size;
    assign mem_unsigned_top = ex_mem_mem_unsigned;

    // Instruction Fetch
    instruction_fetch IF (
        .flush_temp(flush_temp),
        .ex_mem_branch_target(ex_mem_branch_target),
        .id_ex_jal_target(id_ex_jal_target),
        .pc_in(pc_in), 
        .ex_mem_pc_in(ex_mem_pc_in),
        .id_ex_jalr(id_ex_jalr), 
        .id_ex_jal(id_ex_jal),
        .btb_hit(btb_hit && !flush_temp), 
        .alu_in1(alu_in1),
        .id_ex_ext_imm(id_ex_ext_imm),
        .predict_taken(predict_taken), 
        .actual_taken(actual_taken),
        .bpu_correct(bpu_correct), 
        .predict_target(predict_target),
        .pc_out(pc_out), 
        .pc_plus_4(pc_plus_4), 
        .instr(instr),
        .icache_read_req(icache_read_req),
        .icache_addr(icache_addr),
        .icache_read_data(icache_read_data)
    );
    
    // IF/ID Pipeline Register
    if_id_register IF_ID (
        .clk(clk),
        .reset(reset),
        .icache_stall(icache_stall),
        .dcache_stall(dcache_stall),
        .md_alu_stall(md_alu_stall),
        .load_use_stall(load_use_stall),
        .flush(flush_branch || flush_jump || flush_temp),
        .riscv_start(riscv_start),
        .riscv_done(riscv_done),
        .instr(instr),
        .pc_plus_4(pc_plus_4),
        .pc_in(pc_in),
        .predict_taken(predict_taken),
        .btb_hit(btb_hit),
        .bimodal_idx(if_bimodal_idx),
        .gshare_idx(if_gshare_idx),
        .bimodal_pred(if_bimodal_pred),
        .gshare_pred(if_gshare_pred),
        .if_id_instr(if_id_instr),
        .if_id_pc_plus_4(if_id_pc_plus_4),
        .if_id_pc_in(if_id_pc_in),
        .if_id_predict_taken(if_id_predict_taken),
        .if_id_btb_hit(if_id_btb_hit),
        .if_id_bimodal_idx(if_id_bimodal_idx),
        .if_id_gshare_idx(if_id_gshare_idx),
        .if_id_bimodal_pred(if_id_bimodal_pred),
        .if_id_gshare_pred(if_id_gshare_pred)
    );
    
    // Instruction Decode
    instruction_decode ID (
        .if_id_pc_in(if_id_pc_in),
        .if_id_instr(if_id_instr),
        .ext_imm(ext_imm),
        .rs1(rs1),
        .rs2(rs2),
        .rd(rd),
        .funct3(funct3),
        .opcode(opcode),
        .funct7(funct7),
        .jal_target(jal_target),
        .branch_target(branch_target),
        .reg_write(reg_write),
        .alu_src(alu_src),
        .mem_write(mem_write),
        .mem_read(mem_read),
        .mem_to_reg(mem_to_reg),
        .branch(branch),
        .jal(jal),
        .jalr(jalr),
        .lui(lui),
        .auipc(auipc),
        .mem_unsigned(mem_unsigned),
        .alu_op(alu_op),
        .mem_size(mem_size),
        .alu_ctrl(alu_ctrl),
        .ecall(ecall),
        .md_type(md_type),
        .md_operation(md_operation)
    );
    
    // Register File
    register_file RF(
        .clk(clk),
        .reset(reset),
        .read_reg1(rs1),
        .read_reg2(rs2),
        .mem_wb_reg_write(mem_wb_reg_write),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_write_data(mem_wb_write_data),
        .read_data1(read_data1_temp), 
        .read_data2(read_data2_temp)
    );
    
    // Forwarding from MEM/WB to ID
    assign read_data1 = (rs1 != 0 && rs1 == mem_wb_rd && mem_wb_reg_write) 
                    ? mem_wb_write_data : read_data1_temp;

    assign read_data2 = (rs2 != 0 && rs2 == mem_wb_rd && mem_wb_reg_write)
                    ? mem_wb_write_data : read_data2_temp;
    
    // ID/EX Pipeline Register
    id_ex_register ID_EX (
        .clk(clk),
        .reset(reset),
        .dcache_stall(dcache_stall),
        .md_alu_stall(md_alu_stall),
        .load_use_stall(load_use_stall),
        .flush(flush_branch || flush_jump),
        .riscv_start(riscv_start),
        .riscv_done(riscv_done),
        .if_id_pc_plus_4(if_id_pc_plus_4),
        .if_id_pc_in(if_id_pc_in),
        .funct3(funct3),
        .read_data1(read_data1),
        .read_data2(read_data2),
        .ext_imm(ext_imm),
        .rs1(rs1),
        .rs2(rs2),
        .rd(rd),
        .reg_write(reg_write),
        .alu_src(alu_src),
        .mem_write(mem_write),
        .mem_read(mem_read),
        .mem_to_reg(mem_to_reg),
        .branch(branch),
        .jal(jal),
        .jalr(jalr),
        .lui(lui),
        .auipc(auipc),
        .mem_unsigned(mem_unsigned),
        .mem_size(mem_size),
        .alu_ctrl(alu_ctrl),
        .branch_target(branch_target),
        .jal_target(jal_target),
        .if_id_predict_taken(if_id_predict_taken),
        .if_id_btb_hit(if_id_btb_hit),
        .if_id_bimodal_idx(if_id_bimodal_idx),
        .if_id_gshare_idx(if_id_gshare_idx),
        .if_id_bimodal_pred(if_id_bimodal_pred),
        .if_id_gshare_pred(if_id_gshare_pred),
        .ecall(ecall),
        .md_type(md_type),
        .md_operation(md_operation),
        .if_id_instr(if_id_instr),
        .id_ex_pc_plus_4(id_ex_pc_plus_4),
        .id_ex_pc_in(id_ex_pc_in),
        .id_ex_funct3(id_ex_funct3),
        .id_ex_read_data1(id_ex_read_data1),
        .id_ex_read_data2(id_ex_read_data2),
        .id_ex_ext_imm(id_ex_ext_imm),
        .id_ex_rs1(id_ex_rs1),
        .id_ex_rs2(id_ex_rs2),
        .id_ex_rd(id_ex_rd),
        .id_ex_reg_write(id_ex_reg_write),
        .id_ex_alu_src(id_ex_alu_src),
        .id_ex_mem_write(id_ex_mem_write),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_mem_to_reg(id_ex_mem_to_reg),
        .id_ex_branch(id_ex_branch),
        .id_ex_jal(id_ex_jal),
        .id_ex_jalr(id_ex_jalr),
        .id_ex_lui(id_ex_lui),
        .id_ex_auipc(id_ex_auipc),
        .id_ex_mem_unsigned(id_ex_mem_unsigned),
        .id_ex_mem_size(id_ex_mem_size),
        .id_ex_alu_ctrl(id_ex_alu_ctrl),
        .id_ex_branch_target(id_ex_branch_target),
        .id_ex_jal_target(id_ex_jal_target),
        .id_ex_predict_taken(id_ex_predict_taken),
        .id_ex_btb_hit(id_ex_btb_hit),
        .id_ex_bimodal_idx(id_ex_bimodal_idx),
        .id_ex_gshare_idx(id_ex_gshare_idx),
        .id_ex_bimodal_pred(id_ex_bimodal_pred),
        .id_ex_gshare_pred(id_ex_gshare_pred),
        .id_ex_ecall(id_ex_ecall),
        .id_ex_md_type(id_ex_md_type),
        .id_ex_md_operation(id_ex_md_operation),
        .id_ex_instr(id_ex_instr)
    );
    
    // Forwarding Unit
    forwarding_unit FU (
        .id_ex_read_data1(id_ex_read_data1),
        .id_ex_read_data2(id_ex_read_data2),
        .id_ex_ext_imm(id_ex_ext_imm),
        .id_ex_rs1(id_ex_rs1),
        .id_ex_rs2(id_ex_rs2),
        .ex_mem_reg_write(ex_mem_reg_write),
        .mem_wb_reg_write(mem_wb_reg_write),
        .id_ex_alu_src(id_ex_alu_src),
        .ex_mem_rd(ex_mem_rd),
        .mem_wb_rd(mem_wb_rd),
        .ex_mem_alu_result(ex_mem_alu_result),
        .mem_wb_write_data(mem_wb_write_data),
        .alu_in1(alu_in1),
        .alu_in2(alu_in2),
        .mem_write_data(mem_write_data)
    );
    
    // Execute Stage
    execute EX (
        .clk(clk),
        .reset(reset),
        .dcache_stall(dcache_stall),
        .alu_in1(alu_in1),
        .alu_in2(alu_in2),
        .id_ex_alu_ctrl(id_ex_alu_ctrl),
        .id_ex_funct3(id_ex_funct3),
        .id_ex_branch(id_ex_branch),
        .id_ex_lui(id_ex_lui),
        .id_ex_auipc(id_ex_auipc),
        .id_ex_md_type(id_ex_md_type),
        .id_ex_md_operation(id_ex_md_operation),
        .id_ex_pc_in(id_ex_pc_in),
        .id_ex_ext_imm(id_ex_ext_imm),
        .alu_result(alu_result),
        .branch_taken(branch_taken),
        .md_alu_stall(md_alu_stall)
    );
    
    // EX/MEM Pipeline Register
    ex_mem_register EX_MEM (
        .clk(clk),
        .reset(reset),
        .dcache_stall(dcache_stall),
        .md_alu_stall(md_alu_stall),
        .flush(flush_branch),
        .riscv_start(riscv_start),
        .riscv_done(riscv_done),
        .alu_result(alu_result),
        .id_ex_read_data2(id_ex_read_data2),
        .id_ex_ext_imm(id_ex_ext_imm),
        .id_ex_rd(id_ex_rd),
        .id_ex_pc_plus_4(id_ex_pc_plus_4),
        .id_ex_pc_in(id_ex_pc_in),
        .id_ex_branch_target(id_ex_branch_target),
        .id_ex_mem_write(id_ex_mem_write),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_mem_to_reg(id_ex_mem_to_reg),
        .id_ex_reg_write(id_ex_reg_write),
        .id_ex_branch(id_ex_branch),
        .branch_taken(branch_taken),
        .id_ex_jal(id_ex_jal),
        .id_ex_jalr(id_ex_jalr),
        .id_ex_mem_unsigned(id_ex_mem_unsigned),
        .id_ex_mem_size(id_ex_mem_size),
        .mem_write_data(mem_write_data),
        .id_ex_predict_taken(id_ex_predict_taken),
        .id_ex_btb_hit(id_ex_btb_hit),
        .id_ex_bimodal_idx(id_ex_bimodal_idx),
        .id_ex_gshare_idx(id_ex_gshare_idx),
        .id_ex_bimodal_pred(id_ex_bimodal_pred),
        .id_ex_gshare_pred(id_ex_gshare_pred),
        .id_ex_ecall(id_ex_ecall),
        .id_ex_instr(id_ex_instr),
        .ex_mem_alu_result(ex_mem_alu_result),
        .ex_mem_mem_write_data(ex_mem_mem_write_data),
        .ex_mem_rd(ex_mem_rd),
        .ex_mem_pc_plus_4(ex_mem_pc_plus_4),
        .ex_mem_pc_in(ex_mem_pc_in),
        .ex_mem_branch_target(ex_mem_branch_target),
        .ex_mem_mem_write(ex_mem_mem_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .ex_mem_mem_to_reg(ex_mem_mem_to_reg),
        .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_branch(ex_mem_branch),
        .ex_mem_branch_taken(ex_mem_branch_taken),
        .ex_mem_jal(ex_mem_jal),
        .ex_mem_jalr(ex_mem_jalr),
        .ex_mem_mem_unsigned(ex_mem_mem_unsigned),
        .ex_mem_mem_size(ex_mem_mem_size),
        .ex_mem_predict_taken(ex_mem_predict_taken),
        .ex_mem_btb_hit(ex_mem_btb_hit),
        .ex_mem_bimodal_idx(ex_mem_bimodal_idx),
        .ex_mem_gshare_idx(ex_mem_gshare_idx),
        .ex_mem_bimodal_pred(ex_mem_bimodal_pred),
        .ex_mem_gshare_pred(ex_mem_gshare_pred),
        .ex_mem_ecall(ex_mem_ecall),
        .ex_mem_instr(ex_mem_instr)
    );
    
    // Memory Access Stage
    memory_access MEM (
        .ex_mem_alu_result(ex_mem_alu_result),
        .ex_mem_mem_write_data(ex_mem_mem_write_data),
        .ex_mem_mem_write(ex_mem_mem_write),
        .ex_mem_mem_read(ex_mem_mem_read),
        .mem_read_data(mem_read_data),
        .dcache_read_req(dcache_read_req),
        .dcache_write_req(dcache_write_req),
        .dcache_addr(dcache_addr),
        .dcache_write_data(dcache_write_data),
        .dcache_read_data(dcache_read_data)
    );
    
    // MEM/WB Pipeline Register
    mem_wb_register MEM_WB (
        .clk(clk),
        .reset(reset),
        .dcache_stall(dcache_stall),
        .riscv_start(riscv_start),
        .riscv_done(riscv_done),
        .mem_read_data(mem_read_data),
        .ex_mem_pc_plus_4(ex_mem_pc_plus_4),
        .ex_mem_mem_to_reg(ex_mem_mem_to_reg),
        .ex_mem_reg_write(ex_mem_reg_write),
        .ex_mem_jal(ex_mem_jal),
        .ex_mem_jalr(ex_mem_jalr),
        .ex_mem_alu_result(ex_mem_alu_result),
        .ex_mem_rd(ex_mem_rd),
        .ex_mem_ecall(ex_mem_ecall),
        .mem_wb_mem_read_data(mem_wb_mem_read_data),
        .mem_wb_pc_plus_4(mem_wb_pc_plus_4),
        .mem_wb_mem_to_reg(mem_wb_mem_to_reg),
        .mem_wb_reg_write(mem_wb_reg_write),
        .mem_wb_jal(mem_wb_jal),
        .mem_wb_jalr(mem_wb_jalr),
        .mem_wb_alu_result(mem_wb_alu_result),
        .mem_wb_rd(mem_wb_rd),
        .mem_wb_ecall(mem_wb_ecall)
    );
    
    // Write Back Stage
    write_back WB (
        .mem_wb_mem_read_data(mem_wb_mem_read_data),
        .mem_wb_alu_result(mem_wb_alu_result),
        .mem_wb_pc_plus_4(mem_wb_pc_plus_4),
        .mem_wb_mem_to_reg(mem_wb_mem_to_reg),
        .mem_wb_jal(mem_wb_jal),
        .mem_wb_jalr(mem_wb_jalr),
        .mem_wb_write_data(mem_wb_write_data)
    );
    
    // Pipeline Control Unit
    pipeline_control_unit PCU (
        .opcode(opcode),
        .funct3(funct3),
        .rs1(rs1),
        .rs2(rs2),
        .id_ex_mem_read(id_ex_mem_read),
        .id_ex_jal(id_ex_jal),
        .id_ex_jalr(id_ex_jalr),
        .id_ex_rd(id_ex_rd),
        .bpu_correct(bpu_correct),
        .load_use_stall(load_use_stall),
        .flush_branch(flush_branch),
        .flush_jump(flush_jump)
    );
    
    // Branch Prediction Unit (Tournament)
    branch_prediction_unit BPU (
        .clk(clk),
        .reset(reset),
        .pc_in(pc_in), 
        .ex_mem_pc_in(ex_mem_pc_in),
        .ex_mem_branch(ex_mem_branch),
        .ex_mem_branch_taken(ex_mem_branch_taken),
        .ex_mem_predict_taken(ex_mem_predict_taken),
        .ex_mem_btb_hit(ex_mem_btb_hit),
        .ex_mem_branch_target(ex_mem_branch_target),
        .ex_mem_bimodal_idx(ex_mem_bimodal_idx),
        .ex_mem_gshare_idx(ex_mem_gshare_idx),
        .ex_mem_bimodal_pred(ex_mem_bimodal_pred),
        .ex_mem_gshare_pred(ex_mem_gshare_pred),
        .bpu_correct(bpu_correct),
        .predict_taken(predict_taken),
        .btb_hit(btb_hit),
        .actual_taken(actual_taken),
        .predict_target(predict_target),
        .if_bimodal_idx(if_bimodal_idx),
        .if_gshare_idx(if_gshare_idx),
        .if_bimodal_pred(if_bimodal_pred),
        .if_gshare_pred(if_gshare_pred)
    );
    
    // Control logic
    always @(posedge clk) begin
        if (reset) begin
            riscv_done <= 1'b0;
        end else if (riscv_start) begin
            if (mem_wb_ecall) begin
                riscv_done <= 1'b1;
            end
        end
    end
endmodule

module top (
    input clk,
    input reset,
    input riscv_start,
    output riscv_done,
    output led,
    output led_riscv_start
);
    // Pipeline to Cache interfaces (32-bit addresses)
    wire icache_read_req, icache_hit, icache_stall;
    wire [31:0] icache_addr;
    wire [31:0] icache_read_data;

    wire dcache_read_req, dcache_write_req, dcache_hit, dcache_stall;
    wire [31:0] dcache_addr;
    wire [31:0] dcache_write_data, dcache_read_data;

    // ICache AXI Master signals
    wire [3:0]  ic_axi_arid;
    wire [31:0] ic_axi_araddr;
    wire [7:0]  ic_axi_arlen;
    wire [2:0]  ic_axi_arsize;
    wire [1:0]  ic_axi_arburst;
    wire        ic_axi_arvalid;
    wire        ic_axi_arready;
    wire [3:0]  ic_axi_arcache;
    wire [2:0]  ic_axi_arprot;
    wire [3:0]  ic_axi_rid;
    wire [31:0] ic_axi_rdata;
    wire [1:0]  ic_axi_rresp;
    wire        ic_axi_rlast;
    wire        ic_axi_rvalid;
    wire        ic_axi_rready;

    // DCache AXI Master signals
    wire [3:0]  dc_axi_arid;
    wire [31:0] dc_axi_araddr;
    wire [7:0]  dc_axi_arlen;
    wire [2:0]  dc_axi_arsize;
    wire [1:0]  dc_axi_arburst;
    wire        dc_axi_arvalid;
    wire        dc_axi_arready;
    wire [3:0]  dc_axi_arcache;
    wire [2:0]  dc_axi_arprot;
    wire [3:0]  dc_axi_rid;
    wire [31:0] dc_axi_rdata;
    wire [1:0]  dc_axi_rresp;
    wire        dc_axi_rlast;
    wire        dc_axi_rvalid;
    wire        dc_axi_rready;
    wire [3:0]  dc_axi_awid;
    wire [31:0] dc_axi_awaddr;
    wire [7:0]  dc_axi_awlen;
    wire [2:0]  dc_axi_awsize;
    wire [1:0]  dc_axi_awburst;
    wire        dc_axi_awvalid;
    wire        dc_axi_awready;
    wire [3:0]  dc_axi_awcache;
    wire [2:0]  dc_axi_awprot;
    wire [31:0] dc_axi_wdata;
    wire [3:0]  dc_axi_wstrb;
    wire        dc_axi_wlast;
    wire        dc_axi_wvalid;
    wire        dc_axi_wready;
    wire [3:0]  dc_axi_bid;
    wire [1:0]  dc_axi_bresp;
    wire        dc_axi_bvalid;
    wire        dc_axi_bready;

    // Unified RAM AXI Slave signals
    wire [4:0]  ram_axi_awid;
    wire [31:0] ram_axi_awaddr;
    wire [7:0]  ram_axi_awlen;
    wire [2:0]  ram_axi_awsize;
    wire [1:0]  ram_axi_awburst;
    wire        ram_axi_awlock;
    wire [3:0]  ram_axi_awcache;
    wire [2:0]  ram_axi_awprot;
    wire [3:0]  ram_axi_awqos;
    wire [3:0]  ram_axi_awregion;
    wire        ram_axi_awvalid;
    wire        ram_axi_awready;
    wire [31:0] ram_axi_wdata;
    wire [3:0]  ram_axi_wstrb;
    wire        ram_axi_wlast;
    wire        ram_axi_wvalid;
    wire        ram_axi_wready;
    wire [4:0]  ram_axi_bid;
    wire [1:0]  ram_axi_bresp;
    wire        ram_axi_bvalid;
    wire        ram_axi_bready;
    wire [4:0]  ram_axi_arid;
    wire [31:0] ram_axi_araddr;
    wire [7:0]  ram_axi_arlen;
    wire [2:0]  ram_axi_arsize;
    wire [1:0]  ram_axi_arburst;
    wire        ram_axi_arlock;
    wire [3:0]  ram_axi_arcache;
    wire [2:0]  ram_axi_arprot;
    wire [3:0]  ram_axi_arqos;
    wire [3:0]  ram_axi_arregion;
    wire        ram_axi_arvalid;
    wire        ram_axi_arready;
    wire [4:0]  ram_axi_rid;
    wire [31:0] ram_axi_rdata;
    wire [1:0]  ram_axi_rresp;
    wire        ram_axi_rlast;
    wire        ram_axi_rvalid;
    wire        ram_axi_rready;

    wire flush_top;
    wire mem_unsigned_top;
    wire [1:0] mem_size_top;
    wire predict_taken_top, btb_hit_top;
    wire [31:0] predict_target_top;

    reg [31:0] result;

    reg [2:0] reset_sync = 3'b111;
    wire sync_reset;
    wire aresetn = ~sync_reset;

    always @(posedge clk) begin
        reset_sync <= {reset_sync[1:0], reset};
    end

    assign sync_reset = reset_sync[2];
    assign led_riscv_start = riscv_start;

    // MMIO check (using 32-bit address)
    wire is_mmio = (dcache_addr == 32'h00010000);
    wire valid_mmio_write = dcache_write_req && !is_mmio;
    wire valid_mmio_read  = dcache_read_req  && !is_mmio;
    wire cpu_dcache_hit   = is_mmio ? 1'b1 : dcache_hit;
    wire cpu_dcache_stall = is_mmio ? 1'b0 : dcache_stall;

    riscv_pipeline RISCV (
        .clk(clk),
        .reset(sync_reset),
        .riscv_start(riscv_start),
        .riscv_done(riscv_done),
        .icache_read_req(icache_read_req),
        .icache_addr(icache_addr),
        .icache_read_data(icache_read_data),
        .icache_hit(icache_hit),
        .icache_stall(icache_stall),
        .dcache_read_req(dcache_read_req),
        .dcache_write_req(dcache_write_req),
        .dcache_addr(dcache_addr),
        .dcache_write_data(dcache_write_data),
        .dcache_read_data(dcache_read_data),
        .dcache_hit(cpu_dcache_hit),
        .dcache_stall(cpu_dcache_stall),
        .flush_top(flush_top),
        .mem_size_top(mem_size_top),
        .mem_unsigned_top(mem_unsigned_top),
        .predict_taken_out(predict_taken_top),
        .btb_hit_out(btb_hit_top),
        .predict_target_out(predict_target_top)
    );

    instruction_cache IC (
        .clk(clk),
        .reset(sync_reset),
        .flush(flush_top),
        .predict_taken(predict_taken_top),
        .btb_hit(btb_hit_top),
        .predict_target(predict_target_top),
        .cpu_read_req(icache_read_req),
        .cpu_addr(icache_addr),
        .cpu_read_data(icache_read_data),
        .icache_hit(icache_hit),
        .icache_stall(icache_stall),
        // AXI Read Address Channel
        .m_axi_arid(ic_axi_arid),
        .m_axi_araddr(ic_axi_araddr),
        .m_axi_arlen(ic_axi_arlen),
        .m_axi_arsize(ic_axi_arsize),
        .m_axi_arburst(ic_axi_arburst),
        .m_axi_arvalid(ic_axi_arvalid),
        .m_axi_arready(ic_axi_arready),
        .m_axi_arcache(ic_axi_arcache),
        .m_axi_arprot(ic_axi_arprot),
        // AXI Read Data Channel
        .m_axi_rid(ic_axi_rid),
        .m_axi_rdata(ic_axi_rdata),
        .m_axi_rresp(ic_axi_rresp),
        .m_axi_rlast(ic_axi_rlast),
        .m_axi_rvalid(ic_axi_rvalid),
        .m_axi_rready(ic_axi_rready)
    );

    data_cache DC (
        .clk(clk),
        .reset(sync_reset),
        .cpu_read_req(valid_mmio_read),
        .cpu_write_req(valid_mmio_write),
        .cpu_addr(dcache_addr),
        .cpu_write_data(dcache_write_data),
        .mem_unsigned(mem_unsigned_top),
        .mem_size(mem_size_top),
        .cpu_read_data(dcache_read_data),
        .dcache_hit(dcache_hit),
        .dcache_stall(dcache_stall),
        // AXI Read Address Channel
        .m_axi_arid(dc_axi_arid),
        .m_axi_araddr(dc_axi_araddr),
        .m_axi_arlen(dc_axi_arlen),
        .m_axi_arsize(dc_axi_arsize),
        .m_axi_arburst(dc_axi_arburst),
        .m_axi_arvalid(dc_axi_arvalid),
        .m_axi_arready(dc_axi_arready),
        .m_axi_arcache(dc_axi_arcache),
        .m_axi_arprot(dc_axi_arprot),
        // AXI Read Data Channel
        .m_axi_rid(dc_axi_rid),
        .m_axi_rdata(dc_axi_rdata),
        .m_axi_rresp(dc_axi_rresp),
        .m_axi_rlast(dc_axi_rlast),
        .m_axi_rvalid(dc_axi_rvalid),
        .m_axi_rready(dc_axi_rready),
        // AXI Write Address Channel
        .m_axi_awid(dc_axi_awid),
        .m_axi_awaddr(dc_axi_awaddr),
        .m_axi_awlen(dc_axi_awlen),
        .m_axi_awsize(dc_axi_awsize),
        .m_axi_awburst(dc_axi_awburst),
        .m_axi_awvalid(dc_axi_awvalid),
        .m_axi_awready(dc_axi_awready),
        .m_axi_awcache(dc_axi_awcache),
        .m_axi_awprot(dc_axi_awprot),
        // AXI Write Data Channel
        .m_axi_wdata(dc_axi_wdata),
        .m_axi_wstrb(dc_axi_wstrb),
        .m_axi_wlast(dc_axi_wlast),
        .m_axi_wvalid(dc_axi_wvalid),
        .m_axi_wready(dc_axi_wready),
        // AXI Write Response Channel
        .m_axi_bid(dc_axi_bid),
        .m_axi_bresp(dc_axi_bresp),
        .m_axi_bvalid(dc_axi_bvalid),
        .m_axi_bready(dc_axi_bready)
    );

    // Simple 2x1 AXI Interconnect (ICache + DCache ? Unified RAM)
    axi_interconnect_2x1 AXI_XBAR (
        .clk(clk),
        .aresetn(aresetn),
        // Master 0: ICache (read-only)
        .s0_axi_arid(ic_axi_arid),
        .s0_axi_araddr(ic_axi_araddr),
        .s0_axi_arlen(ic_axi_arlen),
        .s0_axi_arsize(ic_axi_arsize),
        .s0_axi_arburst(ic_axi_arburst),
        .s0_axi_arvalid(ic_axi_arvalid),
        .s0_axi_arready(ic_axi_arready),
        .s0_axi_arcache(ic_axi_arcache),
        .s0_axi_arprot(ic_axi_arprot),
        .s0_axi_rid(ic_axi_rid),
        .s0_axi_rdata(ic_axi_rdata),
        .s0_axi_rresp(ic_axi_rresp),
        .s0_axi_rlast(ic_axi_rlast),
        .s0_axi_rvalid(ic_axi_rvalid),
        .s0_axi_rready(ic_axi_rready),
        // Master 1: DCache (read/write)
        .s1_axi_arid(dc_axi_arid),
        .s1_axi_araddr(dc_axi_araddr),
        .s1_axi_arlen(dc_axi_arlen),
        .s1_axi_arsize(dc_axi_arsize),
        .s1_axi_arburst(dc_axi_arburst),
        .s1_axi_arvalid(dc_axi_arvalid),
        .s1_axi_arready(dc_axi_arready),
        .s1_axi_arcache(dc_axi_arcache),
        .s1_axi_arprot(dc_axi_arprot),
        .s1_axi_rid(dc_axi_rid),
        .s1_axi_rdata(dc_axi_rdata),
        .s1_axi_rresp(dc_axi_rresp),
        .s1_axi_rlast(dc_axi_rlast),
        .s1_axi_rvalid(dc_axi_rvalid),
        .s1_axi_rready(dc_axi_rready),
        .s1_axi_awid(dc_axi_awid),
        .s1_axi_awaddr(dc_axi_awaddr),
        .s1_axi_awlen(dc_axi_awlen),
        .s1_axi_awsize(dc_axi_awsize),
        .s1_axi_awburst(dc_axi_awburst),
        .s1_axi_awvalid(dc_axi_awvalid),
        .s1_axi_awready(dc_axi_awready),
        .s1_axi_awcache(dc_axi_awcache),
        .s1_axi_awprot(dc_axi_awprot),
        .s1_axi_wdata(dc_axi_wdata),
        .s1_axi_wstrb(dc_axi_wstrb),
        .s1_axi_wlast(dc_axi_wlast),
        .s1_axi_wvalid(dc_axi_wvalid),
        .s1_axi_wready(dc_axi_wready),
        .s1_axi_bid(dc_axi_bid),
        .s1_axi_bresp(dc_axi_bresp),
        .s1_axi_bvalid(dc_axi_bvalid),
        .s1_axi_bready(dc_axi_bready),
        // Slave: Unified RAM
        .m_axi_awid(ram_axi_awid),
        .m_axi_awaddr(ram_axi_awaddr),
        .m_axi_awlen(ram_axi_awlen),
        .m_axi_awsize(ram_axi_awsize),
        .m_axi_awburst(ram_axi_awburst),
        .m_axi_awlock(ram_axi_awlock),
        .m_axi_awcache(ram_axi_awcache),
        .m_axi_awprot(ram_axi_awprot),
        .m_axi_awqos(ram_axi_awqos),
        .m_axi_awregion(ram_axi_awregion),
        .m_axi_awvalid(ram_axi_awvalid),
        .m_axi_awready(ram_axi_awready),
        .m_axi_wdata(ram_axi_wdata),
        .m_axi_wstrb(ram_axi_wstrb),
        .m_axi_wlast(ram_axi_wlast),
        .m_axi_wvalid(ram_axi_wvalid),
        .m_axi_wready(ram_axi_wready),
        .m_axi_bid(ram_axi_bid),
        .m_axi_bresp(ram_axi_bresp),
        .m_axi_bvalid(ram_axi_bvalid),
        .m_axi_bready(ram_axi_bready),
        .m_axi_arid(ram_axi_arid),
        .m_axi_araddr(ram_axi_araddr),
        .m_axi_arlen(ram_axi_arlen),
        .m_axi_arsize(ram_axi_arsize),
        .m_axi_arburst(ram_axi_arburst),
        .m_axi_arlock(ram_axi_arlock),
        .m_axi_arcache(ram_axi_arcache),
        .m_axi_arprot(ram_axi_arprot),
        .m_axi_arqos(ram_axi_arqos),
        .m_axi_arregion(ram_axi_arregion),
        .m_axi_arvalid(ram_axi_arvalid),
        .m_axi_arready(ram_axi_arready),
        .m_axi_rid(ram_axi_rid),
        .m_axi_rdata(ram_axi_rdata),
        .m_axi_rresp(ram_axi_rresp),
        .m_axi_rlast(ram_axi_rlast),
        .m_axi_rvalid(ram_axi_rvalid),
        .m_axi_rready(ram_axi_rready)
    );

    // Unified AXI RAM (256KB @ 0x8000_0000)
    axi_ram #(
        .ADDR_WIDTH(32),
        .DATA_WIDTH(32),
        .ID_WIDTH(5),
        .ADDR_MASK(32'h0007_FFFF),  // 512KB mask
        .MEM_DEPTH(131072),          // 512KB / 4 = 131072 words
        .INIT_FILE("unified_mem.hex")
    ) UNIFIED_RAM (
        .clk(clk),
        .rst_n(aresetn),
        // Write Address
        .s_axi_awid(ram_axi_awid),
        .s_axi_awaddr(ram_axi_awaddr),
        .s_axi_awlen(ram_axi_awlen),
        .s_axi_awsize(ram_axi_awsize),
        .s_axi_awburst(ram_axi_awburst),
        .s_axi_awlock(ram_axi_awlock),
        .s_axi_awcache(ram_axi_awcache),
        .s_axi_awprot(ram_axi_awprot),
        .s_axi_awqos(ram_axi_awqos),
        .s_axi_awregion(ram_axi_awregion),
        .s_axi_awvalid(ram_axi_awvalid),
        .s_axi_awready(ram_axi_awready),
        // Write Data
        .s_axi_wdata(ram_axi_wdata),
        .s_axi_wstrb(ram_axi_wstrb),
        .s_axi_wlast(ram_axi_wlast),
        .s_axi_wvalid(ram_axi_wvalid),
        .s_axi_wready(ram_axi_wready),
        // Write Response
        .s_axi_bid(ram_axi_bid),
        .s_axi_bresp(ram_axi_bresp),
        .s_axi_bvalid(ram_axi_bvalid),
        .s_axi_bready(ram_axi_bready),
        // Read Address
        .s_axi_arid(ram_axi_arid),
        .s_axi_araddr(ram_axi_araddr),
        .s_axi_arlen(ram_axi_arlen),
        .s_axi_arsize(ram_axi_arsize),
        .s_axi_arburst(ram_axi_arburst),
        .s_axi_arlock(ram_axi_arlock),
        .s_axi_arcache(ram_axi_arcache),
        .s_axi_arprot(ram_axi_arprot),
        .s_axi_arqos(ram_axi_arqos),
        .s_axi_arregion(ram_axi_arregion),
        .s_axi_arvalid(ram_axi_arvalid),
        .s_axi_arready(ram_axi_arready),
        // Read Data
        .s_axi_rid(ram_axi_rid),
        .s_axi_rdata(ram_axi_rdata),
        .s_axi_rresp(ram_axi_rresp),
        .s_axi_rlast(ram_axi_rlast),
        .s_axi_rvalid(ram_axi_rvalid),
        .s_axi_rready(ram_axi_rready)
    );

    always @(posedge clk or posedge sync_reset) begin
        if (sync_reset) begin
            result <= 0;
        end else if (dcache_write_req && dcache_addr == 32'h0) begin
            result <= dcache_write_data;
        end
    end

    assign led = (result == 32'd55) ? 1'b1 : 1'b0;
endmodule

module multiplier (
    input         clk,
    input         reset,

    input         md_type,          // 1: instruction thu?c M-extension
    input  [31:0] alu_in1,          // rs1
    input  [31:0] alu_in2,          // rs2
    input  [2:0]  md_operation,     // 000: MUL, 001: MULH, 010: MULHSU, 011: MULHU

    output [31:0] md_result,    // k?t qu? MUL*
    output        md_alu_stall, // 1: ?ang b?n, yêu c?u stall pipeline
    output        md_alu_done   // 1: k?t qu? valid (1 chu k?)
);

    localparam BITS_PER_CYCLE = 32;   // x? lý 4 bit m?i chu k?
    
    // Decode lo?i MUL* 
    wire mul_inst_w  = md_type & (~md_operation[2]);  // 0xx => MUL group
    wire is_mul      = mul_inst_w && (md_operation == 3'b000);
    wire is_mulh     = mul_inst_w && (md_operation == 3'b001);
    wire is_mulhsu   = mul_inst_w && (md_operation == 3'b010);
    wire is_mulhu    = mul_inst_w && (md_operation == 3'b011);
    
    // State machine
    localparam [1:0] STATE_IDLE = 2'b00;
    localparam [1:0] STATE_BUSY = 2'b01;
    
    reg [1:0] state, state_next;
    
    // Internal registers
    reg [31:0] a_val, a_val_next;        // giá tr? A (?ã x? lý signed/unsigned)
    reg [31:0] b_val, b_val_next;        // giá tr? B (?ã x? lý signed/unsigned)
    reg        a_signed_flag, a_signed_flag_next;  // c? ch? ??nh A có signed không
    reg        b_signed_flag, b_signed_flag_next;  // c? ch? ??nh B có signed không
    reg [2:0]  opcode_reg, opcode_reg_next;        // l?u md_operation
    
    // Datapath cho multiplication
    reg [63:0] multiplicand, multiplicand_next;  // A m? r?ng 64-bit
    reg [31:0] multiplier, multiplier_next;      // B (32-bit)
    reg [63:0] product, product_next;            // tích tích l?y
    reg [5:0]  counter, counter_next;            // ??m s? bit ?ã x? lý
    
    // Output registers
    reg [31:0] md_result_reg;
    reg [31:0] md_result_next;
    reg        md_alu_stall_next;
    reg        md_alu_done_next;
    
    // Start condition
    wire start_mul = (state == STATE_IDLE) && mul_inst_w;
    
    // Khai báo các bi?n t?m
    reg [63:0] prod_temp;
    reg [63:0] mcand_temp;
    reg [31:0] mplier_temp;
    reg [5:0]  count_temp;
    
    // Bi?n t?m cho signed multiplication
    reg signed [63:0] signed_product;
    reg        result_sign;  // d?u c?a k?t qu?
        
    always @* begin
        // Default values
        state_next = state;
        a_val_next = a_val;
        b_val_next = b_val;
        a_signed_flag_next = a_signed_flag;
        b_signed_flag_next = b_signed_flag;
        multiplicand_next = multiplicand;
        multiplier_next = multiplier;
        product_next = product;
        counter_next = counter;
        opcode_reg_next = opcode_reg;
        
        md_result_next = md_result_reg;
        md_alu_stall_next = 1'b0;
        md_alu_done_next = 1'b0;
        
        // Temporary variables v?i giá tr? m?c ??nh
        prod_temp = 64'b0;
        mcand_temp = 64'b0;
        mplier_temp = 32'b0;
        count_temp = 6'b0;
        signed_product = 64'b0;
        result_sign = 1'b0;
        
        case (state)
            // STATE_IDLE: ch? l?nh nhân
            STATE_IDLE: begin
                if (start_mul) begin
                    // L?u opcode
                    opcode_reg_next = md_operation;
                    
                    // Xác ??nh signed/unsigned cho t?ng l?nh
                    case (md_operation)
                        3'b000: begin // MUL: c? hai unsigned cho phép nhân, ch? l?y 32-bit th?p
                            a_val_next = alu_in1;
                            b_val_next = alu_in2;
                            a_signed_flag_next = 1'b0;
                            b_signed_flag_next = 1'b0;
                        end
                        3'b001: begin // MULH: signed × signed
                            a_val_next = alu_in1;
                            b_val_next = alu_in2;
                            a_signed_flag_next = 1'b1;
                            b_signed_flag_next = 1'b1;
                        end
                        3'b010: begin // MULHSU: signed × unsigned
                            a_val_next = alu_in1;
                            b_val_next = alu_in2;
                            a_signed_flag_next = 1'b1;
                            b_signed_flag_next = 1'b0;
                        end
                        3'b011: begin // MULHU: unsigned × unsigned
                            a_val_next = alu_in1;
                            b_val_next = alu_in2;
                            a_signed_flag_next = 1'b0;
                            b_signed_flag_next = 1'b0;
                        end
                        default: begin
                            a_val_next = alu_in1;
                            b_val_next = alu_in2;
                            a_signed_flag_next = 1'b0;
                            b_signed_flag_next = 1'b0;
                        end
                    endcase
                    
                    // Chuy?n ??i giá tr? sang d?ng làm vi?c (tính tr? tuy?t ??i n?u c?n)
                    // Kh?i t?o datapath cho multiplication
                    if (a_signed_flag_next && a_val_next[31]) begin
                        // A signed và âm -> l?y giá tr? tuy?t ??i
                        multiplicand_next = {32'b0, -a_val_next};  // m? r?ng 64-bit
                    end else begin
                        // A unsigned ho?c d??ng
                        multiplicand_next = {32'b0, a_val_next};  // m? r?ng 64-bit
                    end
                    
                    if (b_signed_flag_next && b_val_next[31]) begin
                        // B signed và âm -> l?y giá tr? tuy?t ??i
                        multiplier_next = -b_val_next;
                    end else begin
                        // B unsigned ho?c d??ng
                        multiplier_next = b_val_next;
                    end
                    
                    product_next = 64'b0;    // tích ban ??u = 0
                    counter_next = 6'b0;     // reset counter
                    
                    // Stall pipeline
                    md_alu_stall_next = 1'b1;
                    state_next = STATE_BUSY;
                end
            end
            
            // STATE_BUSY: x? lý multiplication
            STATE_BUSY: begin
                md_alu_stall_next = 1'b1;  // v?n ?ang tính toán
                
                // Kh?i t?o bi?n t?m t? các giá tr? hi?n t?i
                prod_temp = product;
                mcand_temp = multiplicand;
                mplier_temp = multiplier;
                count_temp = counter;
                
                // X? lý 4 bit m?i chu k?
                begin : PROCESS_BITS
                    integer i;
                    for (i = 0; i < BITS_PER_CYCLE; i = i + 1) begin
                        if (count_temp < 32) begin
                            // Ki?m tra bit LSB c?a multiplier
                            if (mplier_temp[0]) begin
                                // N?u bit = 1, c?ng multiplicand vào product
                                prod_temp = prod_temp + mcand_temp;
                            end
                            
                            // D?ch ph?i multiplier, d?ch trái multiplicand
                            mplier_temp = mplier_temp >> 1;
                            mcand_temp = mcand_temp << 1;
                            count_temp = count_temp + 1;
                        end
                    end
                end
                
                // C?p nh?t giá tr? sau khi x? lý
                product_next = prod_temp;
                multiplier_next = mplier_temp;
                multiplicand_next = mcand_temp;
                counter_next = count_temp;
                
                // Ki?m tra xem ?ã x? lý xong ch?a (32 bit)
                if (count_temp >= 32) begin
                    // ?ã x? lý xong 32 bit
                    md_alu_stall_next = 1'b0;  // không còn stall
                    md_alu_done_next = 1'b1;   // báo done
                    state_next = STATE_IDLE;
                    
                    // Xác ??nh d?u c?a k?t qu? d?a trên opcode và giá tr? g?c
                    result_sign = 1'b0;
                    if (opcode_reg == 3'b001) begin // MULH: signed × signed
                        // D?u = a_sign XOR b_sign
                        result_sign = (a_val[31] & a_signed_flag) ^ (b_val[31] & b_signed_flag);
                    end else if (opcode_reg == 3'b010) begin // MULHSU: signed × unsigned
                        // D?u ch? ph? thu?c vào A (vì B unsigned luôn d??ng)
                        result_sign = a_val[31] & a_signed_flag;
                    end
                    // MUL và MULHU luôn cho k?t qu? d??ng
                    
                    // ?i?u ch?nh d?u cho k?t qu? n?u c?n
                    if (result_sign) begin
                        // K?t qu? âm, l?y bù 2
                        signed_product = -product_next;
                    end else begin
                        // K?t qu? d??ng
                        signed_product = product_next;
                    end
                    
                    // Xu?t k?t qu? theo opcode
                    case (opcode_reg)
                        3'b000: begin // MUL: l?y 32-bit th?p
                            // MUL ch? c?n l?y 32-bit th?p, không quan tâm d?u
                            md_result_next = product_next[31:0];
                        end
                        3'b001: begin // MULH: signed × signed, l?y 32-bit cao
                            md_result_next = signed_product[63:32];
                        end
                        3'b010: begin // MULHSU: signed × unsigned, l?y 32-bit cao
                            md_result_next = signed_product[63:32];
                        end
                        3'b011: begin // MULHU: unsigned × unsigned, l?y 32-bit cao
                            md_result_next = product_next[63:32];
                        end
                        default: begin
                            md_result_next = 32'b0;
                        end
                    endcase
                end
            end
            
            default: begin
                state_next = STATE_IDLE;
            end
        endcase
    end
    
    always @(posedge clk) begin
        if (reset) begin
            // Reset t?t c? registers
            state <= STATE_IDLE;
            
            a_val <= 32'b0;
            b_val <= 32'b0;
            a_signed_flag <= 1'b0;
            b_signed_flag <= 1'b0;
            
            multiplicand <= 64'b0;
            multiplier <= 32'b0;
            product <= 64'b0;
            counter <= 6'b0;
            opcode_reg <= 3'b0;
            md_result_reg <= 32'b0;
        end else begin
            // Update t?t c? registers
            state <= state_next;
            
            a_val <= a_val_next;
            b_val <= b_val_next;
            a_signed_flag <= a_signed_flag_next;
            b_signed_flag <= b_signed_flag_next;
            
            multiplicand <= multiplicand_next;
            multiplier <= multiplier_next;
            product <= product_next;
            counter <= counter_next;
            opcode_reg <= opcode_reg_next;
            md_result_reg <= md_result_next;
        end
    end

    assign md_alu_done = md_alu_done_next;
    assign md_alu_stall = md_alu_stall_next;
    assign md_result = md_result_next;

endmodule

module divider (
    input         clk,
    input         reset,
    input         md_type,          // 1: có l?nh M h?p l?
    input  [31:0] alu_in1,          // dividend (rs1)
    input  [31:0] alu_in2,          // divisor  (rs2)
    input  [2:0]  md_operation,     // 100:DIV, 101:DIVU, 110:REM, 111:REMU

    output [31:0] md_result,
    output        md_alu_stall,
    output        md_alu_done
);

    localparam BITS_PER_CYCLE = 4;

    // Decode
    wire is_div_op = md_operation[2];
    wire is_div    = is_div_op && (md_operation[1:0] == 2'b00); // 100
    wire is_divu   = is_div_op && (md_operation[1:0] == 2'b01); // 101
    wire is_rem    = is_div_op && (md_operation[1:0] == 2'b10); // 110
    wire is_remu   = is_div_op && (md_operation[1:0] == 2'b11); // 111

    wire signed_op = is_div | is_rem;
    wire div_inst  = is_div | is_divu;  // 1: DIV/DIVU, 0: REM/REMU

    // State
    localparam STATE_IDLE = 2'b00;
    localparam STATE_BUSY = 2'b01;

    reg [1:0] state;

    // Internal registers
    reg [31:0] dividend_orig;

    reg [31:0] dividend_abs;
    reg [31:0] divisor_abs;

    reg [31:0] quotient;
    reg [31:0] remainder;
    reg [31:0] mask;          // start t? 0x8000_0000

    reg        invert_res;    // DIV: ??o d?u th??ng, REM: ??o d?u ph?n d?
    reg        div_inst_q;    // 1: DIV*, 0: REM*
    
    // Temporary variables for processing (combinational)
    reg [31:0] rem_tmp;
    reg [31:0] quo_tmp;
    reg [31:0] mask_tmp;

    integer step;

    // Output registers
    reg [31:0] md_result_reg;
    
    // Next-state signals for outputs (combinational)
    reg [31:0] md_result_next;
    reg        md_alu_stall_next;
    reg        md_alu_done_next;

    // Start: ch? nh?n l?nh khi IDLE
    wire start_div = (state == STATE_IDLE) && md_type && is_div_op;

    //  SEQUENTIAL PART: c?p nh?t state + register n?i b? + output
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state         <= STATE_IDLE;

            md_result_reg <= 32'd0;

            dividend_orig <= 32'd0;
            dividend_abs  <= 32'd0;
            divisor_abs   <= 32'd0;

            quotient      <= 32'd0;
            remainder     <= 32'd0;
            mask          <= 32'd0;

            invert_res    <= 1'b0;
            div_inst_q    <= 1'b0;
        end else begin
            // Update md_result_reg
            md_result_reg <= md_result_next;

            case (state)
                // IDLE: Wait for start_div
                STATE_IDLE: begin
                    if (start_div) begin
                        // save values for processing
                        dividend_orig <= alu_in1;

                        // absolute value n?u là phép chia signed
                        if (signed_op) begin
                            dividend_abs <= alu_in1[31] ? -alu_in1 : alu_in1;
                            divisor_abs  <= alu_in2[31] ? -alu_in2 : alu_in2;
                        end else begin
                            dividend_abs <= alu_in1;
                            divisor_abs  <= alu_in2;
                        end

                        // INIT state for division
                        quotient  <= 32'd0;
                        remainder <= 32'd0;
                        mask      <= 32'h8000_0000;

                        // Flag ?? invert k?t qu? sau này
                        invert_res <= (is_div && (alu_in1[31] ^ alu_in2[31]) && (alu_in2 != 32'd0))
                                   || (is_rem && alu_in1[31]);
                        
                        div_inst_q  <= div_inst;

                        state       <= STATE_BUSY;
                    end
                end

                // BUSY: m?i clock x? lý BITS_PER_CYCLE bit
                STATE_BUSY: begin
                    // commit state cho l?n l?p ti?p theo
                    remainder <= rem_tmp;
                    quotient  <= quo_tmp;
                    mask      <= mask_tmp;

                    // k?t thúc khi mask == 0 (?ã x? lý xong 32 bit)
                    if (mask_tmp == 32'd0) begin
                        state <= STATE_IDLE;
                    end
                end

                default: begin
                    state <= STATE_IDLE;
                end
            endcase
        end
    end

    //  COMBINATIONAL PART: tính *_next + x? lý thu?t toán chia
    always @(*) begin
        // M?c ??nh: gi? nguyên result, clear done,
        // stall = 0 khi không b?n
        md_result_next     = md_result_reg;
        md_alu_stall_next  = 1'b0;
        md_alu_done_next   = 1'b0;

        // copy state t?m cho thu?t toán
        rem_tmp  = remainder;
        quo_tmp  = quotient;
        mask_tmp = mask;

        case (state)
            // STATE_IDLE
            STATE_IDLE: begin
                if (start_div) begin
                    // b?t ??u chia -> yêu c?u stall t? cycle sau
                    md_alu_stall_next = 1'b1;
                    md_alu_done_next  = 1'b0;
                    // md_result_next gi? nguyên cho t?i khi xong
                end
            end
            // STATE_BUSY
            STATE_BUSY: begin
                // N?u divisor_abs == 0 thì b? qua x? lý vòng for
                // (?? tránh l?p vô h?n trong m?t ý t??ng, th?c t? v?n ch?y
                // nh?ng k?t qu? s? ???c x? lý riêng ? cu?i)

                for (step = 0; step < BITS_PER_CYCLE; step = step + 1) begin
                    if (mask_tmp != 32'd0) begin
                        // shift remainder và n?p bit ti?p theo c?a dividend
                        if (dividend_abs & mask_tmp)
                            rem_tmp = (rem_tmp << 1) | 1'b1;
                        else
                            rem_tmp = (rem_tmp << 1);

                        // so sánh / tr?
                        if (rem_tmp >= divisor_abs && divisor_abs != 32'd0) begin
                            rem_tmp = rem_tmp - divisor_abs;
                            quo_tmp = quo_tmp | mask_tmp;
                        end

                        mask_tmp = mask_tmp >> 1;
                    end
                end

                // ?ang b?n => stall
                md_alu_stall_next = 1'b1;
                md_alu_done_next  = 1'b0;

                // Khi mask_tmp ?ã v? 0 sau vòng for -> k?t thúc phép chia
                if (mask_tmp == 32'd0) begin
                    md_alu_stall_next = 1'b0;
                    md_alu_done_next  = 1'b1;

                    if (divisor_abs == 32'd0) begin
                        // divide by 0
                        if (div_inst_q) begin
                            // DIV/DIVU: x/0 -> -1 (RISC-V spec)
                            md_result_next = 32'hFFFF_FFFF;
                        end else begin
                            // REM/REMU: x%0 -> dividend (RISC-V spec)
                            md_result_next = dividend_orig;
                        end
                    end else begin
                        if (div_inst_q) begin
                            // result là quotient
                            md_result_next = invert_res ? -quo_tmp : quo_tmp;
                        end else begin
                            // result là remainder
                            md_result_next = invert_res ? -rem_tmp : rem_tmp;
                        end
                    end
                end
            end
        endcase
    end
    
    // Assign outputs
    assign md_result = md_result_next;
    assign md_alu_stall = md_alu_stall_next;
    assign md_alu_done = md_alu_done_next;

endmodule

// ============================================================================
// AXI Interconnect 2x1 (2 Masters: ICache + DCache ? 1 Slave: Unified RAM)
// Simple round-robin arbiter for read and write channels
// ============================================================================
module axi_interconnect_2x1 #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter ID_WIDTH_IN = 4,
    parameter ID_WIDTH_OUT = 5  // ID_WIDTH_IN + 1 for master ID
)(
    input wire clk,
    input wire aresetn,
    
    // Master 0 (ICache) - Read only
    input  wire [ID_WIDTH_IN-1:0]   s0_axi_arid,
    input  wire [ADDR_WIDTH-1:0]    s0_axi_araddr,
    input  wire [7:0]               s0_axi_arlen,
    input  wire [2:0]               s0_axi_arsize,
    input  wire [1:0]               s0_axi_arburst,
    input  wire                     s0_axi_arvalid,
    output wire                     s0_axi_arready,
    input  wire [3:0]               s0_axi_arcache,
    input  wire [2:0]               s0_axi_arprot,
    output wire [ID_WIDTH_IN-1:0]   s0_axi_rid,
    output wire [DATA_WIDTH-1:0]    s0_axi_rdata,
    output wire [1:0]               s0_axi_rresp,
    output wire                     s0_axi_rlast,
    output wire                     s0_axi_rvalid,
    input  wire                     s0_axi_rready,
    
    // Master 1 (DCache) - Read/Write
    input  wire [ID_WIDTH_IN-1:0]   s1_axi_arid,
    input  wire [ADDR_WIDTH-1:0]    s1_axi_araddr,
    input  wire [7:0]               s1_axi_arlen,
    input  wire [2:0]               s1_axi_arsize,
    input  wire [1:0]               s1_axi_arburst,
    input  wire                     s1_axi_arvalid,
    output wire                     s1_axi_arready,
    input  wire [3:0]               s1_axi_arcache,
    input  wire [2:0]               s1_axi_arprot,
    output wire [ID_WIDTH_IN-1:0]   s1_axi_rid,
    output wire [DATA_WIDTH-1:0]    s1_axi_rdata,
    output wire [1:0]               s1_axi_rresp,
    output wire                     s1_axi_rlast,
    output wire                     s1_axi_rvalid,
    input  wire                     s1_axi_rready,
    input  wire [ID_WIDTH_IN-1:0]   s1_axi_awid,
    input  wire [ADDR_WIDTH-1:0]    s1_axi_awaddr,
    input  wire [7:0]               s1_axi_awlen,
    input  wire [2:0]               s1_axi_awsize,
    input  wire [1:0]               s1_axi_awburst,
    input  wire                     s1_axi_awvalid,
    output wire                     s1_axi_awready,
    input  wire [3:0]               s1_axi_awcache,
    input  wire [2:0]               s1_axi_awprot,
    input  wire [DATA_WIDTH-1:0]    s1_axi_wdata,
    input  wire [(DATA_WIDTH/8)-1:0] s1_axi_wstrb,
    input  wire                     s1_axi_wlast,
    input  wire                     s1_axi_wvalid,
    output wire                     s1_axi_wready,
    output wire [ID_WIDTH_IN-1:0]   s1_axi_bid,
    output wire [1:0]               s1_axi_bresp,
    output wire                     s1_axi_bvalid,
    input  wire                     s1_axi_bready,
    
    // Slave (Unified RAM)
    output wire [ID_WIDTH_OUT-1:0]  m_axi_awid,
    output wire [ADDR_WIDTH-1:0]    m_axi_awaddr,
    output wire [7:0]               m_axi_awlen,
    output wire [2:0]               m_axi_awsize,
    output wire [1:0]               m_axi_awburst,
    output wire                     m_axi_awlock,
    output wire [3:0]               m_axi_awcache,
    output wire [2:0]               m_axi_awprot,
    output wire [3:0]               m_axi_awqos,
    output wire [3:0]               m_axi_awregion,
    output wire                     m_axi_awvalid,
    input  wire                     m_axi_awready,
    output wire [DATA_WIDTH-1:0]    m_axi_wdata,
    output wire [(DATA_WIDTH/8)-1:0] m_axi_wstrb,
    output wire                     m_axi_wlast,
    output wire                     m_axi_wvalid,
    input  wire                     m_axi_wready,
    input  wire [ID_WIDTH_OUT-1:0]  m_axi_bid,
    input  wire [1:0]               m_axi_bresp,
    input  wire                     m_axi_bvalid,
    output wire                     m_axi_bready,
    output wire [ID_WIDTH_OUT-1:0]  m_axi_arid,
    output wire [ADDR_WIDTH-1:0]    m_axi_araddr,
    output wire [7:0]               m_axi_arlen,
    output wire [2:0]               m_axi_arsize,
    output wire [1:0]               m_axi_arburst,
    output wire                     m_axi_arlock,
    output wire [3:0]               m_axi_arcache,
    output wire [2:0]               m_axi_arprot,
    output wire [3:0]               m_axi_arqos,
    output wire [3:0]               m_axi_arregion,
    output wire                     m_axi_arvalid,
    input  wire                     m_axi_arready,
    input  wire [ID_WIDTH_OUT-1:0]  m_axi_rid,
    input  wire [DATA_WIDTH-1:0]    m_axi_rdata,
    input  wire [1:0]               m_axi_rresp,
    input  wire                     m_axi_rlast,
    input  wire                     m_axi_rvalid,
    output wire                     m_axi_rready
);

    // =========================================================================
    // Read Channel Arbitration (Round-robin between S0 and S1)
    // =========================================================================
    reg ar_grant;  // 0 = S0 (ICache), 1 = S1 (DCache)
    reg ar_busy;
    
    always @(posedge clk) begin
        if (!aresetn) begin
            ar_grant <= 1'b0;
            ar_busy <= 1'b0;
        end else begin
            if (!ar_busy) begin
                // Arbiter selects next master
                if (ar_grant == 1'b0 && s1_axi_arvalid)
                    ar_grant <= 1'b1;
                else if (ar_grant == 1'b1 && s0_axi_arvalid)
                    ar_grant <= 1'b0;
                else if (s0_axi_arvalid)
                    ar_grant <= 1'b0;
                else if (s1_axi_arvalid)
                    ar_grant <= 1'b1;
                    
                // Start transaction
                if ((ar_grant == 1'b0 && s0_axi_arvalid) || 
                    (ar_grant == 1'b1 && s1_axi_arvalid) ||
                    (s0_axi_arvalid || s1_axi_arvalid))
                    ar_busy <= 1'b1;
            end else begin
                // Wait for transaction to complete
                if (m_axi_rvalid && m_axi_rready && m_axi_rlast)
                    ar_busy <= 1'b0;
            end
        end
    end
    
    // Read Address Channel Mux
    wire ar_sel = ar_busy ? ar_grant : 
                  (ar_grant == 1'b0 && s0_axi_arvalid) ? 1'b0 :
                  (s1_axi_arvalid) ? 1'b1 : ar_grant;
    
    assign m_axi_arid    = ar_sel ? {1'b1, s1_axi_arid} : {1'b0, s0_axi_arid};
    assign m_axi_araddr  = ar_sel ? s1_axi_araddr : s0_axi_araddr;
    assign m_axi_arlen   = ar_sel ? s1_axi_arlen : s0_axi_arlen;
    assign m_axi_arsize  = ar_sel ? s1_axi_arsize : s0_axi_arsize;
    assign m_axi_arburst = ar_sel ? s1_axi_arburst : s0_axi_arburst;
    assign m_axi_arlock  = 1'b0;
    assign m_axi_arcache = ar_sel ? s1_axi_arcache : s0_axi_arcache;
    assign m_axi_arprot  = ar_sel ? s1_axi_arprot : s0_axi_arprot;
    assign m_axi_arqos   = 4'b0;
    assign m_axi_arregion = 4'b0;
    assign m_axi_arvalid = ar_sel ? s1_axi_arvalid : s0_axi_arvalid;
    
    assign s0_axi_arready = !ar_sel && m_axi_arready;
    assign s1_axi_arready = ar_sel && m_axi_arready;
    
    // Read Data Channel Demux
    wire r_sel = m_axi_rid[ID_WIDTH_OUT-1];  // MSB indicates master
    
    assign s0_axi_rid    = m_axi_rid[ID_WIDTH_IN-1:0];
    assign s0_axi_rdata  = m_axi_rdata;
    assign s0_axi_rresp  = m_axi_rresp;
    assign s0_axi_rlast  = m_axi_rlast;
    assign s0_axi_rvalid = !r_sel && m_axi_rvalid;
    
    assign s1_axi_rid    = m_axi_rid[ID_WIDTH_IN-1:0];
    assign s1_axi_rdata  = m_axi_rdata;
    assign s1_axi_rresp  = m_axi_rresp;
    assign s1_axi_rlast  = m_axi_rlast;
    assign s1_axi_rvalid = r_sel && m_axi_rvalid;
    
    assign m_axi_rready = r_sel ? s1_axi_rready : s0_axi_rready;
    
    // =========================================================================
    // Write Channel (Only S1 = DCache has write capability)
    // =========================================================================
    assign m_axi_awid    = {1'b1, s1_axi_awid};
    assign m_axi_awaddr  = s1_axi_awaddr;
    assign m_axi_awlen   = s1_axi_awlen;
    assign m_axi_awsize  = s1_axi_awsize;
    assign m_axi_awburst = s1_axi_awburst;
    assign m_axi_awlock  = 1'b0;
    assign m_axi_awcache = s1_axi_awcache;
    assign m_axi_awprot  = s1_axi_awprot;
    assign m_axi_awqos   = 4'b0;
    assign m_axi_awregion = 4'b0;
    assign m_axi_awvalid = s1_axi_awvalid;
    assign s1_axi_awready = m_axi_awready;
    
    assign m_axi_wdata  = s1_axi_wdata;
    assign m_axi_wstrb  = s1_axi_wstrb;
    assign m_axi_wlast  = s1_axi_wlast;
    assign m_axi_wvalid = s1_axi_wvalid;
    assign s1_axi_wready = m_axi_wready;
    
    assign s1_axi_bid   = m_axi_bid[ID_WIDTH_IN-1:0];
    assign s1_axi_bresp = m_axi_bresp;
    assign s1_axi_bvalid = m_axi_bvalid;
    assign m_axi_bready = s1_axi_bready;

endmodule

// ============================================================================
// AXI RAM - Unified Memory
// Supports burst reads and writes with byte strobes
// ============================================================================
module axi_ram #(
    parameter ADDR_WIDTH        = 32,
    parameter DATA_WIDTH        = 32,
    parameter ID_WIDTH          = 5,
    parameter ADDR_MASK         = 32'h0007_FFFF,
    parameter MEM_DEPTH         = 131072,
    parameter INIT_FILE         = ""
)(
    input  wire                     clk,
    input  wire                     rst_n,

    // Write Address Channel
    input  wire [ID_WIDTH-1:0]      s_axi_awid,
    input  wire [ADDR_WIDTH-1:0]    s_axi_awaddr,
    input  wire [7:0]               s_axi_awlen,
    input  wire [2:0]               s_axi_awsize,
    input  wire [1:0]               s_axi_awburst,
    input  wire                     s_axi_awlock,
    input  wire [3:0]               s_axi_awcache,
    input  wire [2:0]               s_axi_awprot,
    input  wire [3:0]               s_axi_awqos,
    input  wire [3:0]               s_axi_awregion,
    input  wire                     s_axi_awvalid,
    output reg                      s_axi_awready,

    // Write Data Channel
    input  wire [DATA_WIDTH-1:0]    s_axi_wdata,
    input  wire [(DATA_WIDTH/8)-1:0]s_axi_wstrb,
    input  wire                     s_axi_wlast,
    input  wire                     s_axi_wvalid,
    output reg                      s_axi_wready,

    // Write Response Channel
    output reg  [ID_WIDTH-1:0]      s_axi_bid,
    output reg  [1:0]               s_axi_bresp,
    output reg                      s_axi_bvalid,
    input  wire                     s_axi_bready,

    // Read Address Channel
    input  wire [ID_WIDTH-1:0]      s_axi_arid,
    input  wire [ADDR_WIDTH-1:0]    s_axi_araddr,
    input  wire [7:0]               s_axi_arlen,
    input  wire [2:0]               s_axi_arsize,
    input  wire [1:0]               s_axi_arburst,
    input  wire                     s_axi_arlock,
    input  wire [3:0]               s_axi_arcache,
    input  wire [2:0]               s_axi_arprot,
    input  wire [3:0]               s_axi_arqos,
    input  wire [3:0]               s_axi_arregion,
    input  wire                     s_axi_arvalid,
    output reg                      s_axi_arready,

    // Read Data Channel
    output reg  [ID_WIDTH-1:0]      s_axi_rid,
    output wire [DATA_WIDTH-1:0]    s_axi_rdata,
    output reg  [1:0]               s_axi_rresp,
    output reg                      s_axi_rlast,
    output reg                      s_axi_rvalid,
    input  wire                     s_axi_rready
);

    // Block RAM: Separated into instruction and data blocks to match Harvard
    (* ram_style = "block" *) reg [DATA_WIDTH-1:0] mem_inst [0:65535];
    (* ram_style = "block" *) reg [DATA_WIDTH-1:0] mem_data [0:65535];
    reg [DATA_WIDTH-1:0] rdata_out;

    wire                      bram_we;
    wire [ADDR_WIDTH-1:0]     bram_waddr;
    wire [DATA_WIDTH-1:0]     bram_wdata;
    wire [(DATA_WIDTH/8)-1:0] bram_wstrb;
    wire                      bram_re;
    wire [ADDR_WIDTH-1:0]     bram_raddr;

    // Initialize memory from files
    integer mem_init_i;
    initial begin
        // Initialize all memory to zero (matching golden data_memory behavior)
        for (mem_init_i = 0; mem_init_i < 65536; mem_init_i = mem_init_i + 1) begin
            mem_inst[mem_init_i] = 32'h00000000;
            mem_data[mem_init_i] = 32'h00000000;
        end
        $readmemh("dmem.mem", mem_data);
        $readmemh("imem.mem", mem_inst);
    end

    // Synchronous Write
    always @(posedge clk) begin
        if (bram_we) begin
            if (bram_wstrb[0]) mem_data[bram_waddr][7:0]   <= bram_wdata[7:0];
            if (bram_wstrb[1]) mem_data[bram_waddr][15:8]  <= bram_wdata[15:8];
            if (bram_wstrb[2]) mem_data[bram_waddr][23:16] <= bram_wdata[23:16];
            if (bram_wstrb[3]) mem_data[bram_waddr][31:24] <= bram_wdata[31:24];
        end
    end

    

    assign s_axi_rdata = rdata_out;

    // Write Channel FSM
    localparam W_IDLE = 2'd0, W_DATA = 2'd1, W_RESP = 2'd2;
    reg [1:0]            w_state;
    reg [ADDR_WIDTH-1:0] aw_addr_reg;
    reg [2:0]            aw_size_reg;

    always @(posedge clk) begin
        if (!rst_n) begin
            w_state       <= W_IDLE;
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bresp   <= 2'b00;
            s_axi_bid     <= 0;
            aw_addr_reg   <= 0;
            aw_size_reg   <= 0;
        end else begin
            case (w_state)
                W_IDLE: begin
                    s_axi_awready <= 1'b1;
                    if (s_axi_awvalid && s_axi_awready) begin
                        aw_addr_reg   <= s_axi_awaddr;
                        aw_size_reg   <= s_axi_awsize;
                        s_axi_bid     <= s_axi_awid;
                        s_axi_awready <= 1'b0;
                        s_axi_wready  <= 1'b1;
                        w_state       <= W_DATA;
                    end
                end
                W_DATA: begin
                    if (s_axi_wvalid && s_axi_wready) begin
                        aw_addr_reg <= aw_addr_reg + (1 << aw_size_reg);
                        if (s_axi_wlast) begin
                            s_axi_wready <= 1'b0;
                            s_axi_bvalid <= 1'b1;
                            s_axi_bresp  <= 2'b00;
                            w_state      <= W_RESP;
                        end
                    end
                end
                W_RESP: begin
                    if (s_axi_bready && s_axi_bvalid) begin
                        s_axi_bvalid <= 1'b0;
                        w_state      <= W_IDLE;
                    end
                end
                default: w_state <= W_IDLE;
            endcase
        end
    end

    assign bram_we    = (w_state == W_DATA) && s_axi_wvalid && s_axi_wready;
    // Standard memory mapping (no arbitrary write shifts)
    wire [ADDR_WIDTH-1:0] base_bram_waddr = (aw_addr_reg & ADDR_MASK) >> 2;
    assign bram_waddr = base_bram_waddr;
    assign bram_wdata = s_axi_wdata;
    assign bram_wstrb = s_axi_wstrb;

    // Read Channel FSM
    localparam R_IDLE = 2'd0, R_FETCH = 2'd1, R_DATA = 2'd2;
    reg [1:0]            r_state;
    reg [ADDR_WIDTH-1:0] ar_addr_reg;
    reg [7:0]            ar_len_reg;
    reg [2:0]            ar_size_reg;
    reg [7:0]            r_count;

    always @(posedge clk) begin
        if (!rst_n) begin
            r_state       <= R_IDLE;
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rlast   <= 1'b0;
            s_axi_rresp   <= 2'b00;
            s_axi_rid     <= 0;
            ar_addr_reg   <= 0;
            ar_len_reg    <= 0;
            ar_size_reg   <= 0;
            r_count       <= 0;
        end else begin
            case (r_state)
                R_IDLE: begin
                    s_axi_arready <= 1'b1;
                    if (s_axi_arvalid && s_axi_arready) begin
                        ar_addr_reg   <= s_axi_araddr;
                        ar_len_reg    <= s_axi_arlen;
                        ar_size_reg   <= s_axi_arsize;
                        s_axi_rid     <= s_axi_arid;
                        r_count       <= 8'd0;
                        s_axi_arready <= 1'b0;
                        r_state       <= R_FETCH;
                    end
                end
                R_FETCH: begin
                    s_axi_rvalid <= 1'b1;
                    s_axi_rresp  <= 2'b00;
                    s_axi_rlast  <= (r_count == ar_len_reg);
                    r_state      <= R_DATA;
                end
                R_DATA: begin
                    if (s_axi_rvalid && s_axi_rready) begin
                        
                        if (s_axi_rlast) begin
                            s_axi_rvalid <= 1'b0;
                            s_axi_rlast  <= 1'b0;
                            r_state      <= R_IDLE;
                        end else begin
                            r_count     <= r_count + 1;
                            ar_addr_reg <= ar_addr_reg + (1 << ar_size_reg);
                            s_axi_rvalid <= 1'b0;
                            r_state      <= R_FETCH;
                        end
                    end
                end
                default: r_state <= R_IDLE;
            endcase
        end
    end

    wire is_idle_read   = (r_state == R_IDLE) && s_axi_arvalid && s_axi_arready;
    wire is_active_read = (r_state == R_DATA) && s_axi_rvalid && s_axi_rready && !s_axi_rlast;
    
    assign bram_re    = is_idle_read || is_active_read;
    wire [ADDR_WIDTH-1:0] current_raddr = is_idle_read ? s_axi_araddr : (ar_addr_reg + (1 << ar_size_reg));
    
    // Harvard emu using AXI request ID (bit 4 defines Master: 0=ICache, 1=DCache)
    wire current_is_dcache = is_idle_read ? s_axi_arid[4] : s_axi_rid[4];
    
    // Golden model offsets ICache by subtracting 0x20000
    wire [ADDR_WIDTH-1:0] inst_addr = ((current_raddr - 32'h00020000) & ADDR_MASK) >> 2;
    wire [ADDR_WIDTH-1:0] data_addr = (current_raddr & ADDR_MASK) >> 2;
    
    assign bram_raddr = (!current_is_dcache) ? inst_addr : data_addr;

    // Write address decoding (DCache only, ICache never writes)
    assign bram_waddr = (aw_addr_reg & ADDR_MASK) >> 2;

    // Synchronous Read logic needs current_is_dcache!
    always @(posedge clk) begin
        if (bram_re) begin
            if (!current_is_dcache) begin
                rdata_out <= mem_inst[bram_raddr];
            end else begin
                rdata_out <= mem_data[bram_raddr];
            end
        end
    end

endmodule