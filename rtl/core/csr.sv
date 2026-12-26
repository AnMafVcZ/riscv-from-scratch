module csr (
    input  logic        clk,
    input  logic        reset,

    // read port (combinational)
    input  logic        access,      // a CSR instruction is in EX
    input  logic [11:0] raddr,
    output logic [31:0] rdata,
    output logic        illegal,     // this access must trap

    // write port
    input  logic [11:0] waddr,
    input  logic [31:0] wdata,
    input  logic [1:0]  wop,     // 01=write, 10=set, 11=clear

    // trap inputs (from pipeline)
    input  logic        trap,       // ecall or illegal instr
    input  logic [31:0] trap_pc,    // PC of the trapping instruction
    input  logic [31:0] trap_cause, // mcause value
    input  logic [31:0] trap_val,   // mtval value

    // mret input
    input  logic        mret,

    // trap output (to PC mux)
    output logic [31:0] mtvec_out,
    output logic [31:0] mepc_out,
    output logic        irq_timer,

    // performance counters
    input  logic        retire      // the instruction in EX will complete
);
    logic [31:0] mstatus_r, mie_r, mtvec_r, mscratch_r;
    logic [31:0] mepc_r, mcause_r, mtval_r, mip_r;
    logic [63:0] mtime_r, mtimecmp_r, instret_r, cycle_r;

    // Fields that exist on a core with only M-mode and only a timer interrupt.
    // Everything else ignores writes and reads as a legal fixed value.
    localparam logic [31:0] MSTATUS_WR  = 32'h0000_0088;  // MPIE, MIE
    localparam logic [31:0] MSTATUS_MPP = 32'h0000_1800;  // previous mode: always M
    localparam logic [31:0] MIE_WR      = 32'h0000_0080;  // MTIE
    localparam logic [31:0] ALIGN4      = 32'hFFFF_FFFC;  // mepc: 4-byte aligned; mtvec: direct mode

    logic exists, is_hpm;

    // hpmcounter3-31, mhpmcounter3-31 (+ high halves) and mhpmevent3-31: all zero
    assign is_hpm = (raddr[4:0] >= 5'd3) &&
                    (raddr[11:5] == 7'h60 || raddr[11:5] == 7'h64 ||   // 0xC03, 0xC83
                     raddr[11:5] == 7'h58 || raddr[11:5] == 7'h5C ||   // 0xB03, 0xB83
                     raddr[11:5] == 7'h19);                            // 0x323

    // Trap on a CSR that does not exist, and on a write to a read-only one.
    // The address itself says read-only: bits 11:10 = 11.
    assign illegal = access && (!exists || (wop != 2'b00 && waddr[11:10] == 2'b11));

    always_comb begin
        exists = 1'b1;
        case (raddr)
            12'hC00, 12'hB00: rdata = cycle_r[31:0];     // cycle / mcycle
            12'hC80, 12'hB80: rdata = cycle_r[63:32];
            12'hC01: rdata = mtime_r[31:0];              // time
            12'hC81: rdata = mtime_r[63:32];
            12'hC02, 12'hB02: rdata = instret_r[31:0];   // instret / minstret
            12'hC82, 12'hB82: rdata = instret_r[63:32];
            12'h321: rdata = mtimecmp_r[31:0];
            12'h322: rdata = mtimecmp_r[63:32];
            12'h300: rdata = mstatus_r;
            12'h301: rdata = 32'h4000_0100;              // misa: RV32I
            12'h304: rdata = mie_r;
            12'h305: rdata = mtvec_r;
            12'h340: rdata = mscratch_r;
            12'h341: rdata = mepc_r;
            12'h342: rdata = mcause_r;
            12'h343: rdata = mtval_r;
            12'h344: rdata = mip_r;
            12'hF11, 12'hF12, 12'hF13,                   // mvendorid, marchid, mimpid
            12'hF14, 12'hF15,                            // mhartid, mconfigptr
            12'h310: rdata = 32'h0;                      // mstatush
            12'h7A0, 12'h7A1, 12'h7A2: rdata = 32'h0;    // tselect, tdata1/2: no triggers
            default: begin
                rdata  = 32'h0;
                exists = is_hpm;
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            mstatus_r  <= MSTATUS_MPP;
            mie_r      <= 32'h0;
            mtvec_r    <= 32'h0;
            mscratch_r <= 32'h0;
            mepc_r     <= 32'h0;
            mcause_r   <= 32'h0;
            mtval_r    <= 32'h0;
            mip_r      <= 32'h0;
            mtime_r    <= 64'h0;
            mtimecmp_r <= 64'hFFFFFFFFFFFFFFFF;
            instret_r  <= 64'h0;
            cycle_r    <= 64'h0;
        end else begin
            cycle_r   <= cycle_r + 1;
            instret_r <= instret_r + {63'b0, retire};
            mtime_r  <= mtime_r + 1;
            mip_r[7] <= (mtime_r + 1 >= mtimecmp_r);


            if (trap) begin
                mepc_r          <= trap_pc;
                mcause_r        <= trap_cause;
                mtval_r         <= trap_val;
                mstatus_r[7]    <= mstatus_r[3]; // MPIE = MIE
                mstatus_r[3]    <= 1'b0;         // clear MIE
            end else if (mret) begin
                mstatus_r[3]    <= mstatus_r[7]; // MIE = MPIE
                mstatus_r[7]    <= 1'b1;         // MPIE = 1
            end else if (wop != 2'b00) begin
                case (waddr)
                    12'h300: mstatus_r  <= ((wop==2'd1 ? wdata : wop==2'd2 ? mstatus_r|wdata : mstatus_r&~wdata) & MSTATUS_WR) | MSTATUS_MPP;
                    12'h304: mie_r      <= (wop==2'd1 ? wdata : wop==2'd2 ? mie_r|wdata   : mie_r&~wdata) & MIE_WR;
                    12'h305: mtvec_r    <= (wop==2'd1 ? wdata : wop==2'd2 ? mtvec_r|wdata : mtvec_r&~wdata) & ALIGN4;
                    12'h340: mscratch_r <= wop==2'd1 ? wdata : wop==2'd2 ? mscratch_r|wdata : mscratch_r&~wdata;
                    12'h341: mepc_r     <= (wop==2'd1 ? wdata : wop==2'd2 ? mepc_r|wdata  : mepc_r&~wdata) & ALIGN4;
                    12'h342: mcause_r   <= wop==2'd1 ? wdata : wop==2'd2 ? mcause_r|wdata   : mcause_r&~wdata;
                    12'h343: mtval_r    <= wop==2'd1 ? wdata : wop==2'd2 ? mtval_r|wdata    : mtval_r&~wdata;
                    // A counter write replaces that cycle's increment.
                    12'hB00: cycle_r   <= {cycle_r[63:32], wop==2'd1 ? wdata : wop==2'd2 ? cycle_r[31:0]|wdata : cycle_r[31:0]&~wdata};
                    12'hB80: cycle_r   <= {wop==2'd1 ? wdata : wop==2'd2 ? cycle_r[63:32]|wdata : cycle_r[63:32]&~wdata, cycle_r[31:0]};
                    12'hB02: instret_r <= {instret_r[63:32], wop==2'd1 ? wdata : wop==2'd2 ? instret_r[31:0]|wdata : instret_r[31:0]&~wdata};
                    12'hB82: instret_r <= {wop==2'd1 ? wdata : wop==2'd2 ? instret_r[63:32]|wdata : instret_r[63:32]&~wdata, instret_r[31:0]};
                    12'h321: mtimecmp_r[31:0]  <= wop==2'd1 ? wdata : wop==2'd2 ? mtimecmp_r[31:0]|wdata  : mtimecmp_r[31:0]&~wdata;
                    12'h322: mtimecmp_r[63:32] <= wop==2'd1 ? wdata : wop==2'd2 ? mtimecmp_r[63:32]|wdata : mtimecmp_r[63:32]&~wdata;
                    default: ;
                endcase
            end
        end
    end

    assign mtvec_out = mtvec_r;
    assign mepc_out  = mepc_r;

    assign irq_timer = mip_r[7] & mie_r[7] & mstatus_r[3];
endmodule
