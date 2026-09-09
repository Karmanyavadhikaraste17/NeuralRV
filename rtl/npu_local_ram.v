// -----------------------------------------------------------------------
// npu_local_ram.v - Dual-Port M9K Ping-Pong Buffer for NPU
//
// Port A: Connected to AXI4 Slave (CPU reads/writes)
// Port B: Connected to NPU Controller (Hardware reads/writes)
//
// Size: 2 KB (512 x 32-bit words).
//   Buffer 0: Word Address 0x000 - 0x0FF
//   Buffer 1: Word Address 0x100 - 0x1FF
// -----------------------------------------------------------------------
module npu_local_ram (
    input  wire        clk,
    
    // Port A (CPU / AXI4)
    input  wire        ena_A,
    input  wire        we_A,
    input  wire [8:0]  addr_A,
    input  wire [31:0] din_A,
    output reg  [31:0] dout_A,
    
    // Port B (NPU Hardware Controller)
    input  wire        ena_B,
    input  wire        we_B,
    input  wire [8:0]  addr_B,
    input  wire [31:0] din_B,
    output reg  [31:0] dout_B
);

    // 512 words of 32-bit data = 2 KB.
    // Inferred as M9K Block RAM in Cyclone IV.
    reg [31:0] ram [0:511];

    always @(posedge clk) begin
        if (ena_A) begin
            if (we_A) begin
                ram[addr_A] <= din_A;
            end
            dout_A <= ram[addr_A];
        end
    end

    always @(posedge clk) begin
        if (ena_B) begin
            if (we_B) begin
                ram[addr_B] <= din_B;
            end
            dout_B <= ram[addr_B];
        end
    end

endmodule
