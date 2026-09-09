// -----------------------------------------------------------------------
// reg_file.v - 32 x 32-bit register file, x0 hardwired to zero
// -----------------------------------------------------------------------
module reg_file (
    input  wire        clk,
    input  wire        we,
    input  wire [4:0]  ra1,
    input  wire [4:0]  ra2,
    input  wire [4:0]  wa,
    input  wire [31:0] wd,
    output wire [31:0] rd1,
    output wire [31:0] rd2
);
    reg [31:0] regs [0:31];
    integer i;

    initial begin
        for (i = 0; i < 32; i = i + 1)
            regs[i] = 32'd0;
    end

    assign rd1 = (ra1 == 5'd0) ? 32'd0 : regs[ra1];
    assign rd2 = (ra2 == 5'd0) ? 32'd0 : regs[ra2];

    // Write on the FALLING edge (classic "write early / read late within
    // the same clock cycle" register-file technique - Harris & Harris
    // use this exact trick for their pipelined RISC-V designs). This
    // means if the WB stage writes register X on cycle N, an ID-stage
    // read of X that same cycle N correctly sees the NEW value, without
    // needing an extra explicit MEM/WB->ID forwarding path. Purely
    // single-instruction-at-a-time cores (Phase 1/2's cpu_core.v) are
    // unaffected by this - there is never a same-cycle write+read of the
    // same register in a non-pipelined design.
    always @(negedge clk) begin
        if (we && wa != 5'd0)
            regs[wa] <= wd;
    end
endmodule
