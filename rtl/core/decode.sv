module decode (
    input logic [31:0]  instr,

    //register addresses from instruction bits
    output logic [4:0]  rs1_addr,
    output logic [4:0]  rs2_addr,
    output logic [4:0]  rd_addr,

    //control signals
    output logic [3:0]  alu_op,
    output logic        alu_src,   //0 = use rs2, 1 = use immediate
    output logic        rd_we,     //register write enable
    output logic        mem_read,  //load from memory
    output logic        mem_write, //store to memory
    output logic        mem_to_reg,//0 = ALU result, 1 = memory data
    output logic        branch,
    output logic        jal,
    output logic        jalr,
    output logic        lui,
    output logic        auipc,

    //sign extended immediate
    output logic [31:0] imm,

    output logic [11:0] csr_addr,   // instr[31:20]
    output logic [1:0]  csr_op,     // 00=none, 01=csrrw, 10=csrrs, 11=csrrc
    output logic        csr_use_imm,// 1 = zimm variant (csrrwi/csrrsi/csrrci)
    output logic        is_ecall,
    output logic        is_mret,
    output logic        is_ebreak,
    output logic        is_illegal,
    output logic        is_fence_i  // fence.i: refetch everything after it
);

    assign rs1_addr = instr[19:15];
    assign rs2_addr = instr[24:20];
    assign rd_addr  = instr[11:7];

    always_comb begin
        alu_op    = 4'd0;
        alu_src   = 0;
        rd_we     = 0;
        mem_read  = 0;
        mem_write = 0;
        mem_to_reg= 0;
        branch    = 0;
        jal       = 0;
        jalr      = 0;
        imm       = 32'b0;
        lui       = 0; 
        auipc     = 0;
        csr_addr    = 12'b0;
        csr_op      = 2'b0;
        csr_use_imm = 0;
        is_ecall    = 0;
        is_mret     = 0;
        is_ebreak   = 0;
        is_illegal  = 0;
        is_fence_i  = 0;
        case(instr[6:0])
            7'b0110011 : // R-type
            begin 
                rd_we = 1; // R-type alwasy writes resutl to rd
                case(instr[14:12])
                    3'b000 : begin
                        if (instr[30] == 0) alu_op = 4'd0;
                        else                alu_op = 4'd1;
                    end
                    3'b111 : alu_op = 4'd2;
                    3'b110 : alu_op = 4'd3;
                    3'b100 : alu_op = 4'd4;
                    3'b001 : alu_op = 4'd5;
                    3'b101 : begin
                        if (instr[30] == 0) alu_op = 4'd6;
                        else                alu_op = 4'd7;
                    end
                    3'b010 : alu_op = 4'd8;
                    3'b011 : alu_op = 4'd9;
                endcase
                // funct7: 0000000, or 0100000 for SUB and SRA. The rest is not RV32I
                // (0000001 is the M extension: MUL, DIV, ...)
                is_illegal = !(instr[31:25] == 7'b0000000 ||
                               (instr[31:25] == 7'b0100000 &&
                                (instr[14:12] == 3'b000 || instr[14:12] == 3'b101)));
            end
            7'b0010011 : begin //I-type arithmetic
                rd_we = 1;
                alu_src = 1;
                imm = {{20{instr[31]}}, instr[31:20]};
                case(instr[14:12])
                    3'b000 : alu_op = 4'd0;
                    3'b111 : alu_op = 4'd2;
                    3'b110 : alu_op = 4'd3;
                    3'b100 : alu_op = 4'd4;
                    3'b001 : alu_op = 4'd5;
                    3'b101 : begin
                        if (instr[30] == 0) alu_op = 4'd6;
                        else                alu_op = 4'd7;
                    end
                    3'b010 : alu_op = 4'd8;
                    3'b011 : alu_op = 4'd9;
                endcase
                // shifts: the bits above the 5-bit shift amount are fixed
                if (instr[14:12] == 3'b001)
                    is_illegal = (instr[31:25] != 7'b0000000);
                if (instr[14:12] == 3'b101)
                    is_illegal = (instr[31:25] != 7'b0000000 && instr[31:25] != 7'b0100000);
            end
            7'b0000011 : begin //I-type loads
                rd_we      = 1;
                alu_src    = 1;
                mem_read   = 1;
                mem_to_reg = 1;
                imm        = {{20{instr[31]}}, instr[31:20]};
                is_illegal = (instr[14:12] == 3'b011 || instr[14:12] == 3'b110 ||
                              instr[14:12] == 3'b111);   // only LB LH LW LBU LHU
            end
            7'b0100011 : begin //S-type
                alu_src = 1;
                mem_write = 1;
                imm = {{20{instr[31]}}, instr[31:25], instr[11:7]};
                is_illegal = (instr[14:12] > 3'b010);    // only SB SH SW
            end
            7'b1100011 : begin //B-type
                branch = 1;
                imm = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
                is_illegal = (instr[14:12] == 3'b010 || instr[14:12] == 3'b011);
            end
            7'b1101111 : begin //J-type JAL
                imm = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};
                rd_we = 1;
                jal = 1;
            end
            7'b1100111 : begin //J-type JALR
                imm = {{20{instr[31]}}, instr[31:20]};
                rd_we = 1;
                jalr = 1;
                alu_src = 1;
                is_illegal = (instr[14:12] != 3'b000);
            end
            7'b0110111 : begin // LUI
                rd_we   = 1;
                lui     = 1;
                alu_src = 1;              // ALU computes 0 + imm
                imm = {instr[31:12], 12'b0};
            end
            7'b0010111 : begin //AUIPC
                rd_we   = 1;
                auipc   = 1;
                alu_src = 1;              // ALU computes pc + imm
                imm = {instr[31:12], 12'b0};
            end
            7'b1110011 : begin // SYSTEM
                csr_addr = instr[31:20];
                case (instr[14:12])
                    3'b001: begin csr_op = 2'd1; rd_we = 1; end // csrrw
                    3'b010: begin csr_op = 2'd2; rd_we = 1; end // csrrs
                    3'b011: begin csr_op = 2'd3; rd_we = 1; end // csrrc
                    3'b101: begin csr_op = 2'd1; rd_we = 1; csr_use_imm = 1; end // csrrwi
                    3'b110: begin csr_op = 2'd2; rd_we = 1; csr_use_imm = 1; end // csrrsi
                    3'b111: begin csr_op = 2'd3; rd_we = 1; csr_use_imm = 1; end // csrrci
                    3'b000: begin
                        case (instr)
                            32'h0000_0073: is_ecall  = 1;
                            32'h0010_0073: is_ebreak = 1;
                            32'h3020_0073: is_mret   = 1;
                            32'h1050_0073: ;                // wfi: executes as a nop
                            default:       is_illegal = 1;  // sret, sfence.vma, ...
                        endcase
                    end
                    default: is_illegal = 1;
                endcase
            end

            7'b0001111 : begin // MISC-MEM
                // fence: no-op (in-order core, single memory port, nothing to order)
                // fence.i: redirect to pc+4 so already-fetched instructions are refetched
                if (instr[14:12] == 3'b001) is_fence_i = 1;
                else if (instr[14:12] != 3'b000) is_illegal = 1;
            end

            // Unknown opcodes, all-zero words, and anything with instr[1:0] != 11
            // (compressed instructions, which this core does not have).
            // Bubbles are all zero too, but they never trap: valid is 0.
            default: is_illegal = 1;
        endcase
    end

endmodule
