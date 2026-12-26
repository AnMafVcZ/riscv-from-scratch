// Simulation wrapper: rv32i_core plus instruction and data memory.
// Not for synthesis (loads a hex file, memories read without a clock).
module rv32i_top #(
    parameter int          MEM_WORDS  = 16384,           // 64 KB each for imem/dmem
    parameter logic [31:0] RESET_ADDR = 32'h8000_0000    // riscv-tests link address
) (
    input  logic        clk,
    input  logic        reset,
    output logic [31:0] debug_dmem0,

    // debug / testbench observation ports
    output logic        dbg_retire,           // one instruction retired this cycle
    output logic        dbg_store,            // store in MEM this cycle
    output logic [31:0] dbg_store_addr,
    output logic [31:0] dbg_store_data        // as sent to memory (byte lanes placed)
);

localparam int AW = $clog2(MEM_WORDS);       // word-address width

logic [31:0] imem_addr, imem_rdata;
logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
logic        dmem_re, dmem_we;
logic [3:0]  dmem_be;

rv32i_core #(.RESET_ADDR(RESET_ADDR)) u_core (
    .clk        (clk),
    .reset      (reset),
    .imem_addr  (imem_addr),
    .imem_rdata (imem_rdata),
    .dmem_addr  (dmem_addr),
    .dmem_re    (dmem_re),
    .dmem_we    (dmem_we),
    .dmem_be    (dmem_be),
    .dmem_wdata (dmem_wdata),
    .dmem_rdata (dmem_rdata),
    .retire     (dbg_retire)
);

// memories
// Both memories are loaded with the same program image (code + data),
// so the address space behaves like one unified memory. Addresses alias
// modulo the memory size, so 0x8000_0000 (riscv-tests) maps to index 0.
logic [31:0] imem [0:MEM_WORDS-1];
logic [31:0] dmem [0:MEM_WORDS-1] /*verilator public*/;
initial begin
    string hex_file;
    if (!$value$plusargs("HEX=%s", hex_file))
        hex_file = "../tests/hello_word.hex";
    $readmemh(hex_file, imem);
    $readmemh(hex_file, dmem);
end

assign imem_rdata = imem[imem_addr[AW+1:2]];
assign dmem_rdata = dmem[dmem_addr[AW+1:2]];

// Stores write both memories so the instruction side sees code written by
// the program (needed for fence.i / self-modifying code).
always_ff @(posedge clk) begin
    if (dmem_we) begin
        for (int i = 0; i < 4; i++) begin
            if (dmem_be[i]) dmem[dmem_addr[AW+1:2]][8*i +: 8] <= dmem_wdata[8*i +: 8];
            if (dmem_be[i]) imem[dmem_addr[AW+1:2]][8*i +: 8] <= dmem_wdata[8*i +: 8];
        end
    end
end

assign debug_dmem0    = dmem[0];
assign dbg_store      = dmem_we;
assign dbg_store_addr = dmem_addr;
assign dbg_store_data = dmem_wdata;

endmodule
