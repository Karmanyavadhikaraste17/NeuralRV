/* =============================================================================
 * ?? DESI HINGLISH TUTORIAL: SOC TOP PIPELINE (The Master Motherboard) ??
 * Yeh file is pure project ki "Motherboard" hai. 
 * Yahan par tumhara CPU, Caches, NPU (AI Hardware), aur saare peripherals 
 * ek saath connect hote hain.
 *
 * Kaise kaam karta hai?
 * 1. Sabse pehle, ek AXI4 Interconnect (bus) define hota hai. Yeh ek highway 
 *    ki tarah hai jahan saare modules data exchange karte hain.
 * 2. CPU apne requests AXI master port par bhejta hai.
 * 3. Arbiter decide karta hai ki kisko pehle access milega (jaise traffic police).
 * 4. Pura address map yahan defined hai. Jaise 0x8000_0000 par GPIO laga hai.
 *    Toh agar software address 0x8000_0000 par write karega, toh hardware yahan 
 *    se GPIO ke slave port me data bhej dega!
 *
 * Yeh samjh lo ki NeuralRV yahan par poora assemble hota hai.
 * ============================================================================= */
// =============================================================================
// Module Name: soc_top_pipeline
// Subsystem:   Top-Level System-on-Chip (SoC) Integration Subsystem
//
// Architectural Purpose:
//   Integrates the complete dual-core pipelined RV32IM processor system with an
//   on-chip neural processing unit (NPU), multi-master AXI4 arbitration hierarchy,
//   centralized 15-slave AXI4 interconnect, split instruction and shared data
//   memories, hardware accelerators, and standard communication peripherals.
//
// Subsystem Architecture & Key Features:
//   1. Dual RV32IM_Zicsr Processor Cores (HART_ID 0 and 1; read mhartid to park hart 1):
//      - CPU0 and CPU1 feature independent 5-stage pipelines (IF, ID, EX, MEM, WB),
//        private 2-way set-associative L1 instruction and data caches, an optional
//        branch predictor (ENABLE_BRANCH_PREDICTOR, default OFF = static not-taken),
//        and hardware mul/div units. No cache coherence between the two cores.
//      - Independent instruction fetch buses allow simultaneous full-speed instruction
//        execution without bus contention.
//   2. Two-Level AXI4 Bus Arbitration Hierarchy:
//      - Level 1 (CPU Arbiter): Arbitrates between CPU0 and CPU1 data masters.
//      - Level 2 (Main Arbiter): Arbitrates among the merged CPU data bus, dedicated
//        NPU DMA master, and USB host master, routing active requests to the crossbar.
//   3. AXI4 Interconnect: 1 master -> 15 slaves (address map below is the RTL
//      decode in axi4_interconnect.v; single source of truth: docs/MEMORY_MAP.md)
//      - S0:  On-Chip Data RAM (DMEM, 32 KB, aliased) [0x0000_0000 - 0x3FFF_FFFF]
//      - S7:  SDRAM bridge (no board pins yet!)    [0x4000_0000 - 0x5FFF_FFFF]
//      - S6:  USB Host Controller                  [0x6000_0000 - 0x6000_0FFF]
//      - S1:  GPIO                                 [0x8000_0000 - 0x8000_0FFF]
//      - S2:  UART                                 [0x8000_1000 - 0x8000_1FFF]
//      - S3:  Timer (mtime/mtimecmp)               [0x8000_2000 - 0x8000_2FFF]
//      - S4:  NPU (4x4 INT8)                       [0x8000_3000 - 0x8000_3FFF]
//      - S5:  8-Digit 7-Segment Display            [0x8000_4000 - 0x8000_4FFF]
//      - S14: Power-management unit (PMU)          [0x8000_5000 - 0x8000_5FFF]
//      - S13: DMA configuration registers          [0x8000_6000 - 0x8000_6FFF]
//      - S8:  L2 Cache (STUB, returns 0xDEADBEEF)  [0x9000_0000 - 0x9FFF_FFFF]
//      - S9:  SD/MMC (STUB)                        [0xA000_0000 - 0xA000_0FFF]
//      - S10: Ethernet MAC (STUB)                  [0xB000_0000 - 0xB000_0FFF]
//      - S11: SPI / QSPI (STUB)                    [0xC000_0000 - 0xC000_0FFF]
//      - S12: MIPI CSI-2 RX (STUB)                 [0xD000_0000 - 0xD000_0FFF]
//      - anything else -> DECERR
//   4. Hardware AI / NPU Subsystem:
//      - 4x4 INT8 weight-stationary MAC array (4 MAC/cycle, row-parallel /
//        column-serial) with 2 KB ping-pong local RAM. Its done pulse is latched
//        in the PLIC-lite (timer slave +0x100) and can raise MEIP (Dec 2026);
//        npu.wait looks at the busy signal of the DMA.
//      - AXI4 DMA engine, programmed through MMIO (S13 @ 0x8000_6000) or triggered
//        by the CPU custom instruction (opcode 0x0B) sideband.
//
// Clock & Reset Domains:
//   clk:   Unified system clock domain.
//   rst_n: Active-low reset (asynchronously asserted inside the IP, released
//          synchronously by rst_sync in fpga_top_pipeline).
//
// Parameters:
//   IMEM_WORDS:   Instruction memory size in 32-bit words (default: 8192 words / 32 KB).
//   DMEM_WORDS:   Data memory size in 32-bit words (default: 8192 words / 32 KB).
//                 NOTE: S0 decodes 1 GB but only DMEM_WORDS*4 bytes exist; the
//                 address is taken modulo the RAM size (aliasing).
//   DMEM_INIT_HEX: DMEM preload image (defaults to FIRMWARE_HEX; see MEMORY_MAP.md).
//   GPIO_WIDTH:   Number of GPIO bidirectional lines (default: 32).
//   ID_WIDTH:     AXI4 transaction transaction identifier width (default: 4).
//   FIRMWARE_HEX: Initial boot memory image file path (default: "program.hex").
//   CLK_FREQ:     System clock frequency in Hertz (default: 100_000_000 Hz).
//   BAUD_RATE:    UART communication baud rate (default: 115200 bps).
//   CACHE_SETS:   L1 cache set count (default: 16 sets).
//   CACHE_WAYS:   L1 cache associativity way count (default: 2 ways).
// =============================================================================
module soc_top_pipeline #(
    parameter IMEM_WORDS    = 8192,
    parameter DMEM_WORDS    = 8192,
    parameter GPIO_WIDTH    = 32,
    parameter ID_WIDTH      = 4,
    parameter FIRMWARE_HEX  = "program.hex",
    parameter CLK_FREQ      = 100_000_000,
    parameter BAUD_RATE     = 115200,
    parameter CACHE_SETS    = 16,
    parameter CACHE_WAYS    = 2,
    // DMEM preload image. Data-side loads of .rodata / .data-LMA (addresses
    // 0x0000_xxxx) are decoded to DMEM, so DMEM must hold a copy of the
    // firmware image. Set to "" to leave DMEM uninitialised.
    parameter DMEM_INIT_HEX = FIRMWARE_HEX
) (
    input  wire clk,
    input  wire rst_n,
    output wire [GPIO_WIDTH-1:0] gpio_oe,
    output wire [GPIO_WIDTH-1:0] gpio_out,
    input  wire [GPIO_WIDTH-1:0] gpio_in,
    output wire uart_tx,
    input  wire uart_rx,
    output wire [6:0] hex0, hex1, hex2, hex3,
    output wire [6:0] hex4, hex5, hex6, hex7,
    output wire uart_irq,
    output wire timer_irq,
    output wire npu_irq,
    output wire [63:0] cycle_count,
    output wire [63:0] instr_count
);

    // =================================================================
    // Internal Wires
    // =================================================================
    // CPU0 IMEM port
    wire [ID_WIDTH-1:0] I0_ARID;   wire [31:0] I0_ARADDR; wire [7:0] I0_ARLEN; wire [2:0] I0_ARSIZE; wire [1:0] I0_ARBURST; wire I0_ARLOCK; wire [3:0] I0_ARCACHE; wire [2:0] I0_ARPROT; wire [3:0] I0_ARQOS; wire I0_ARVALID, I0_ARREADY;
    wire [ID_WIDTH-1:0] I0_RID;    wire [31:0] I0_RDATA;  wire [1:0] I0_RRESP; wire I0_RLAST, I0_RVALID, I0_RREADY;

    // CPU1 IMEM port
    wire [ID_WIDTH-1:0] I1_ARID;   wire [31:0] I1_ARADDR; wire [7:0] I1_ARLEN; wire [2:0] I1_ARSIZE; wire [1:0] I1_ARBURST; wire I1_ARLOCK; wire [3:0] I1_ARCACHE; wire [2:0] I1_ARPROT; wire [3:0] I1_ARQOS; wire I1_ARVALID, I1_ARREADY;
    wire [ID_WIDTH-1:0] I1_RID;    wire [31:0] I1_RDATA;  wire [1:0] I1_RRESP; wire I1_RLAST, I1_RVALID, I1_RREADY;

    // CPU0 D-port
    wire [ID_WIDTH-1:0] M0_AWID; assign M0_AWID = 0;
    wire [31:0] M0_AWADDR;
    wire [7:0] M0_AWLEN;
    wire [2:0] M0_AWSIZE;
    wire [1:0] M0_AWBURST;
    wire M0_AWLOCK; assign M0_AWLOCK = 0;
    wire [3:0] M0_AWCACHE; assign M0_AWCACHE = 0;
    wire [2:0] M0_AWPROT; assign M0_AWPROT = 0;
    wire [3:0] M0_AWQOS; assign M0_AWQOS = 0;
    wire M0_AWVALID;
    wire M0_AWREADY;
    wire [31:0] M0_WDATA;
    wire [3:0] M0_WSTRB;
    wire M0_WLAST;
    wire M0_WVALID;
    wire M0_WREADY;
    wire [ID_WIDTH-1:0] M0_BID;
    wire [1:0] M0_BRESP;
    wire M0_BVALID;
    wire M0_BREADY;
    wire [ID_WIDTH-1:0] M0_ARID; assign M0_ARID = 0;
    wire [31:0] M0_ARADDR;
    wire [7:0] M0_ARLEN;
    wire [2:0] M0_ARSIZE;
    wire [1:0] M0_ARBURST;
    wire M0_ARLOCK; assign M0_ARLOCK = 0;
    wire [3:0] M0_ARCACHE; assign M0_ARCACHE = 0;
    wire [2:0] M0_ARPROT; assign M0_ARPROT = 0;
    wire [3:0] M0_ARQOS; assign M0_ARQOS = 0;
    wire M0_ARVALID;
    wire M0_ARREADY;
    wire [ID_WIDTH-1:0] M0_RID;
    wire [31:0] M0_RDATA;
    wire [1:0] M0_RRESP;
    wire M0_RLAST;
    wire M0_RVALID;
    wire M0_RREADY;

    // CPU1 D-port
    wire [ID_WIDTH-1:0] M1_AWID; assign M1_AWID = 1;
    wire [31:0] M1_AWADDR; wire [7:0] M1_AWLEN; wire [2:0] M1_AWSIZE; wire [1:0] M1_AWBURST;
    wire M1_AWLOCK; assign M1_AWLOCK = 0;
    wire [3:0] M1_AWCACHE; assign M1_AWCACHE = 0;
    wire [2:0] M1_AWPROT; assign M1_AWPROT = 0;
    wire [3:0] M1_AWQOS; assign M1_AWQOS = 0;
    wire M1_AWVALID, M1_AWREADY;
    wire [31:0] M1_WDATA; wire [3:0] M1_WSTRB; wire M1_WLAST; wire M1_WVALID, M1_WREADY;
    wire [ID_WIDTH-1:0] M1_BID; wire [1:0] M1_BRESP; wire M1_BVALID, M1_BREADY;
    wire [ID_WIDTH-1:0] M1_ARID; assign M1_ARID = 1;
    wire [31:0] M1_ARADDR; wire [7:0] M1_ARLEN; wire [2:0] M1_ARSIZE; wire [1:0] M1_ARBURST;
    wire M1_ARLOCK; assign M1_ARLOCK = 0;
    wire [3:0] M1_ARCACHE; assign M1_ARCACHE = 0;
    wire [2:0] M1_ARPROT; assign M1_ARPROT = 0;
    wire [3:0] M1_ARQOS; assign M1_ARQOS = 0;
    wire M1_ARVALID, M1_ARREADY;
    wire [ID_WIDTH-1:0] M1_RID; wire [31:0] M1_RDATA; wire [1:0] M1_RRESP; wire M1_RLAST; wire M1_RVALID, M1_RREADY;

    // DMA Master port (Tied off since we use CPU internal custom instructions)
    wire [ID_WIDTH-1:0] DMA_AWID;
    wire [31:0] DMA_AWADDR;
    wire [7:0] DMA_AWLEN;
    wire [2:0] DMA_AWSIZE;
    wire [1:0] DMA_AWBURST;
    wire DMA_AWVALID;
    wire DMA_AWREADY;
    wire [31:0] DMA_WDATA;
    wire [3:0] DMA_WSTRB;
    wire DMA_WLAST;
    wire DMA_WVALID;
    wire DMA_WREADY;
    wire [ID_WIDTH-1:0] DMA_BID;
    wire [1:0] DMA_BRESP;
    wire DMA_BVALID;
    wire DMA_BREADY;
    wire [ID_WIDTH-1:0] DMA_ARID;
    wire [31:0] DMA_ARADDR;
    wire [7:0] DMA_ARLEN;
    wire [2:0] DMA_ARSIZE;
    wire [1:0] DMA_ARBURST;
    wire DMA_ARVALID;
    wire DMA_ARREADY;
    wire [ID_WIDTH-1:0] DMA_RID;
    wire [31:0] DMA_RDATA;
    wire [1:0] DMA_RRESP;
    wire DMA_RLAST;
    wire DMA_RVALID;
    wire DMA_RREADY;





    // Slave 9
    wire [ID_WIDTH-1:0] S9_AWID;  wire [31:0] S9_AWADDR; wire [7:0] S9_AWLEN; wire [2:0] S9_AWSIZE; wire [1:0] S9_AWBURST; wire S9_AWLOCK; wire [3:0] S9_AWCACHE; wire [2:0] S9_AWPROT; wire [3:0] S9_AWQOS; wire S9_AWVALID, S9_AWREADY;
    wire [31:0] S9_WDATA; wire [3:0] S9_WSTRB; wire S9_WLAST; wire S9_WVALID, S9_WREADY;
    wire [ID_WIDTH-1:0] S9_BID;   wire [1:0] S9_BRESP; wire S9_BVALID, S9_BREADY;
    wire [ID_WIDTH-1:0] S9_ARID;  wire [31:0] S9_ARADDR; wire [7:0] S9_ARLEN; wire [2:0] S9_ARSIZE; wire [1:0] S9_ARBURST; wire S9_ARLOCK; wire [3:0] S9_ARCACHE; wire [2:0] S9_ARPROT; wire [3:0] S9_ARQOS; wire S9_ARVALID, S9_ARREADY;
    wire [ID_WIDTH-1:0] S9_RID;   wire [31:0] S9_RDATA; wire [1:0] S9_RRESP; wire S9_RLAST; wire S9_RVALID, S9_RREADY;

    // Slave 10
    wire [ID_WIDTH-1:0] S10_AWID;  wire [31:0] S10_AWADDR; wire [7:0] S10_AWLEN; wire [2:0] S10_AWSIZE; wire [1:0] S10_AWBURST; wire S10_AWLOCK; wire [3:0] S10_AWCACHE; wire [2:0] S10_AWPROT; wire [3:0] S10_AWQOS; wire S10_AWVALID, S10_AWREADY;
    wire [31:0] S10_WDATA; wire [3:0] S10_WSTRB; wire S10_WLAST; wire S10_WVALID, S10_WREADY;
    wire [ID_WIDTH-1:0] S10_BID;   wire [1:0] S10_BRESP; wire S10_BVALID, S10_BREADY;
    wire [ID_WIDTH-1:0] S10_ARID;  wire [31:0] S10_ARADDR; wire [7:0] S10_ARLEN; wire [2:0] S10_ARSIZE; wire [1:0] S10_ARBURST; wire S10_ARLOCK; wire [3:0] S10_ARCACHE; wire [2:0] S10_ARPROT; wire [3:0] S10_ARQOS; wire S10_ARVALID, S10_ARREADY;
    wire [ID_WIDTH-1:0] S10_RID;   wire [31:0] S10_RDATA; wire [1:0] S10_RRESP; wire S10_RLAST; wire S10_RVALID, S10_RREADY;

    // Slave 11
    wire [ID_WIDTH-1:0] S11_AWID;  wire [31:0] S11_AWADDR; wire [7:0] S11_AWLEN; wire [2:0] S11_AWSIZE; wire [1:0] S11_AWBURST; wire S11_AWLOCK; wire [3:0] S11_AWCACHE; wire [2:0] S11_AWPROT; wire [3:0] S11_AWQOS; wire S11_AWVALID, S11_AWREADY;
    wire [31:0] S11_WDATA; wire [3:0] S11_WSTRB; wire S11_WLAST; wire S11_WVALID, S11_WREADY;
    wire [ID_WIDTH-1:0] S11_BID;   wire [1:0] S11_BRESP; wire S11_BVALID, S11_BREADY;
    wire [ID_WIDTH-1:0] S11_ARID;  wire [31:0] S11_ARADDR; wire [7:0] S11_ARLEN; wire [2:0] S11_ARSIZE; wire [1:0] S11_ARBURST; wire S11_ARLOCK; wire [3:0] S11_ARCACHE; wire [2:0] S11_ARPROT; wire [3:0] S11_ARQOS; wire S11_ARVALID, S11_ARREADY;
    wire [ID_WIDTH-1:0] S11_RID;   wire [31:0] S11_RDATA; wire [1:0] S11_RRESP; wire S11_RLAST; wire S11_RVALID, S11_RREADY;

    // Slave 12
    wire [ID_WIDTH-1:0] S12_AWID;  wire [31:0] S12_AWADDR; wire [7:0] S12_AWLEN; wire [2:0] S12_AWSIZE; wire [1:0] S12_AWBURST; wire S12_AWLOCK; wire [3:0] S12_AWCACHE; wire [2:0] S12_AWPROT; wire [3:0] S12_AWQOS; wire S12_AWVALID, S12_AWREADY;
    wire [31:0] S12_WDATA; wire [3:0] S12_WSTRB; wire S12_WLAST; wire S12_WVALID, S12_WREADY;
    wire [ID_WIDTH-1:0] S12_BID;   wire [1:0] S12_BRESP; wire S12_BVALID, S12_BREADY;
    wire [ID_WIDTH-1:0] S12_ARID;  wire [31:0] S12_ARADDR; wire [7:0] S12_ARLEN; wire [2:0] S12_ARSIZE; wire [1:0] S12_ARBURST; wire S12_ARLOCK; wire [3:0] S12_ARCACHE; wire [2:0] S12_ARPROT; wire [3:0] S12_ARQOS; wire S12_ARVALID, S12_ARREADY;
    wire [ID_WIDTH-1:0] S12_RID;   wire [31:0] S12_RDATA; wire [1:0] S12_RRESP; wire S12_RLAST; wire S12_RVALID, S12_RREADY;

    // CPU Arbiter Output
    wire [ID_WIDTH-1:0] CPU_ARB_AWID; wire [31:0] CPU_ARB_AWADDR; wire [7:0] CPU_ARB_AWLEN; wire [2:0] CPU_ARB_AWSIZE; wire [1:0] CPU_ARB_AWBURST; wire CPU_ARB_AWLOCK; wire [3:0] CPU_ARB_AWCACHE; wire [2:0] CPU_ARB_AWPROT; wire [3:0] CPU_ARB_AWQOS; wire CPU_ARB_AWVALID, CPU_ARB_AWREADY;
    wire [31:0] CPU_ARB_WDATA; wire [3:0] CPU_ARB_WSTRB; wire CPU_ARB_WLAST; wire CPU_ARB_WVALID, CPU_ARB_WREADY;
    wire [ID_WIDTH-1:0] CPU_ARB_BID; wire [1:0] CPU_ARB_BRESP; wire CPU_ARB_BVALID, CPU_ARB_BREADY;
    wire [ID_WIDTH-1:0] CPU_ARB_ARID; wire [31:0] CPU_ARB_ARADDR; wire [7:0] CPU_ARB_ARLEN; wire [2:0] CPU_ARB_ARSIZE; wire [1:0] CPU_ARB_ARBURST; wire CPU_ARB_ARLOCK; wire [3:0] CPU_ARB_ARCACHE; wire [2:0] CPU_ARB_ARPROT; wire [3:0] CPU_ARB_ARQOS; wire CPU_ARB_ARVALID, CPU_ARB_ARREADY;
    wire [ID_WIDTH-1:0] CPU_ARB_RID; wire [31:0] CPU_ARB_RDATA; wire [1:0] CPU_ARB_RRESP; wire CPU_ARB_RLAST; wire CPU_ARB_RVALID, CPU_ARB_RREADY;

    // Main Arbiter Output (to Interconnect)
    wire [ID_WIDTH-1:0] MAIN_AWID; wire [31:0] MAIN_AWADDR; wire [7:0] MAIN_AWLEN; wire [2:0] MAIN_AWSIZE; wire [1:0] MAIN_AWBURST; wire MAIN_AWLOCK; wire [3:0] MAIN_AWCACHE; wire [2:0] MAIN_AWPROT; wire [3:0] MAIN_AWQOS; wire MAIN_AWVALID, MAIN_AWREADY;
    wire [31:0] MAIN_WDATA; wire [3:0] MAIN_WSTRB; wire MAIN_WLAST; wire MAIN_WVALID, MAIN_WREADY;
    wire [ID_WIDTH-1:0] MAIN_BID; wire [1:0] MAIN_BRESP; wire MAIN_BVALID, MAIN_BREADY;
    wire [ID_WIDTH-1:0] MAIN_ARID; wire [31:0] MAIN_ARADDR; wire [7:0] MAIN_ARLEN; wire [2:0] MAIN_ARSIZE; wire [1:0] MAIN_ARBURST; wire MAIN_ARLOCK; wire [3:0] MAIN_ARCACHE; wire [2:0] MAIN_ARPROT; wire [3:0] MAIN_ARQOS; wire MAIN_ARVALID, MAIN_ARREADY;
    wire [ID_WIDTH-1:0] MAIN_RID; wire [31:0] MAIN_RDATA; wire [1:0] MAIN_RRESP; wire MAIN_RLAST; wire MAIN_RVALID, MAIN_RREADY;

    // USB Master (M3) Output
    wire [ID_WIDTH-1:0] USB_AWID; wire [31:0] USB_AWADDR; wire [7:0] USB_AWLEN; wire [2:0] USB_AWSIZE; wire [1:0] USB_AWBURST; wire USB_AWLOCK; wire [3:0] USB_AWCACHE; wire [2:0] USB_AWPROT; wire [3:0] USB_AWQOS; wire USB_AWVALID, USB_AWREADY;
    wire [31:0] USB_WDATA; wire [3:0] USB_WSTRB; wire USB_WLAST; wire USB_WVALID, USB_WREADY;
    wire [ID_WIDTH-1:0] USB_BID; wire [1:0] USB_BRESP; wire USB_BVALID, USB_BREADY;
    wire [ID_WIDTH-1:0] USB_ARID; wire [31:0] USB_ARADDR; wire [7:0] USB_ARLEN; wire [2:0] USB_ARSIZE; wire [1:0] USB_ARBURST; wire USB_ARLOCK; wire [3:0] USB_ARCACHE; wire [2:0] USB_ARPROT; wire [3:0] USB_ARQOS; wire USB_ARVALID, USB_ARREADY;
    wire [ID_WIDTH-1:0] USB_RID; wire [31:0] USB_RDATA; wire [1:0] USB_RRESP; wire USB_RLAST; wire USB_RVALID, USB_RREADY;

    // Tie-off Master
    wire [ID_WIDTH-1:0] ZERO_AWID = 0; wire [31:0] ZERO_AWADDR = 0; wire [7:0] ZERO_AWLEN = 0; wire [2:0] ZERO_AWSIZE = 0; wire [1:0] ZERO_AWBURST = 0; wire ZERO_AWVALID = 0;
    wire [31:0] ZERO_WDATA = 0; wire [3:0] ZERO_WSTRB = 0; wire ZERO_WLAST = 0; wire ZERO_WVALID = 0;
    wire ZERO_BREADY = 0;
    wire [ID_WIDTH-1:0] ZERO_ARID = 0; wire [31:0] ZERO_ARADDR = 0; wire [7:0] ZERO_ARLEN = 0; wire [2:0] ZERO_ARSIZE = 0; wire [1:0] ZERO_ARBURST = 0; wire ZERO_ARVALID = 0;
    wire ZERO_RREADY = 0;

    // The arbiters do not carry LOCK/CACHE/PROT/QOS; drive constants into the
    // interconnect instead of leaving the nets undriven (they were 'z' before).
    assign MAIN_AWLOCK = 1'b0; assign MAIN_AWCACHE = 4'b0011; assign MAIN_AWPROT = 3'b000; assign MAIN_AWQOS = 4'd0;
    assign MAIN_ARLOCK = 1'b0; assign MAIN_ARCACHE = 4'b0011; assign MAIN_ARPROT = 3'b000; assign MAIN_ARQOS = 4'd0;

    // =========================================================================
    // NPU / DMA Co-Processor Sideband Trigger & Configuration Bus
    // =========================================================================
    // Hardware co-processor sideband signals originating from CPU0 and CPU1
    // custom instruction decoders. When either core issues a custom NPU
    // instruction, npu_start_pulse triggers the autonomous DMA engine,
    // passing source, destination, and configuration words without MMIO latency.
    // =========================================================================
    wire npu_start_pulse_0; wire [31:0] custom_dma_src_0; wire [31:0] custom_dma_dst_0; wire [31:0] custom_dma_cfg_0;
    wire npu_start_pulse_1; wire [31:0] custom_dma_src_1; wire [31:0] custom_dma_dst_1; wire [31:0] custom_dma_cfg_1;
    wire npu_start_trigger = npu_start_pulse_0 | npu_start_pulse_1;
    wire [31:0] custom_dma_src = npu_start_pulse_0 ? custom_dma_src_0 : custom_dma_src_1;
    wire [31:0] custom_dma_dst = npu_start_pulse_0 ? custom_dma_dst_0 : custom_dma_dst_1;
    wire [31:0] custom_dma_cfg = npu_start_pulse_0 ? custom_dma_cfg_0 : custom_dma_cfg_1;
    wire dma_irq, dma_busy;
    // Machine external interrupt (MEIP) = UART RX | NPU done | DMA done, each
    // maskable in the PLIC-lite block inside the timer slave (0x8000_2100/_2104).
    // Reset enable = UART only (pre-Dec-2026 behaviour). See docs/MEMORY_MAP.md.
    wire ext_irq_agg;

    // S13: DMA configuration slave (0x8000_6000)
    wire [ID_WIDTH-1:0] S13_AWID;  wire [31:0] S13_AWADDR; wire [7:0] S13_AWLEN; wire [2:0] S13_AWSIZE; wire [1:0] S13_AWBURST;
    wire S13_AWLOCK; wire [3:0] S13_AWCACHE; wire [2:0] S13_AWPROT; wire [3:0] S13_AWQOS;
    wire S13_AWVALID, S13_AWREADY;
    wire [31:0] S13_WDATA; wire [3:0] S13_WSTRB; wire S13_WLAST, S13_WVALID, S13_WREADY;
    wire [ID_WIDTH-1:0] S13_BID;  wire [1:0] S13_BRESP; wire S13_BVALID, S13_BREADY;
    wire [ID_WIDTH-1:0] S13_ARID;  wire [31:0] S13_ARADDR; wire [7:0] S13_ARLEN; wire [2:0] S13_ARSIZE; wire [1:0] S13_ARBURST;
    wire S13_ARLOCK; wire [3:0] S13_ARCACHE; wire [2:0] S13_ARPROT; wire [3:0] S13_ARQOS;
    wire S13_ARVALID, S13_ARREADY;
    wire [ID_WIDTH-1:0] S13_RID;  wire [31:0] S13_RDATA; wire [1:0] S13_RRESP; wire S13_RLAST, S13_RVALID, S13_RREADY;

    // S14: power-management unit (0x8000_5000, Dec 2026)
    wire [ID_WIDTH-1:0] S14_AWID;  wire [31:0] S14_AWADDR; wire [7:0] S14_AWLEN; wire [2:0] S14_AWSIZE; wire [1:0] S14_AWBURST;
    wire S14_AWLOCK; wire [3:0] S14_AWCACHE; wire [2:0] S14_AWPROT; wire [3:0] S14_AWQOS;
    wire S14_AWVALID, S14_AWREADY;
    wire [31:0] S14_WDATA; wire [3:0] S14_WSTRB; wire S14_WLAST, S14_WVALID, S14_WREADY;
    wire [ID_WIDTH-1:0] S14_BID;  wire [1:0] S14_BRESP; wire S14_BVALID, S14_BREADY;
    wire [ID_WIDTH-1:0] S14_ARID;  wire [31:0] S14_ARADDR; wire [7:0] S14_ARLEN; wire [2:0] S14_ARSIZE; wire [1:0] S14_ARBURST;
    wire S14_ARLOCK; wire [3:0] S14_ARCACHE; wire [2:0] S14_ARPROT; wire [3:0] S14_ARQOS;
    wire S14_ARVALID, S14_ARREADY;
    wire [ID_WIDTH-1:0] S14_RID;  wire [31:0] S14_RDATA; wire [1:0] S14_RRESP; wire S14_RLAST, S14_RVALID, S14_RREADY;

    // -------------------------------------------------------------------------
    // Low power (Dec 2026): block clock gates driven by the PMU. FPGA build:
    // gclk = clk (accounting only); `NRV_ASIC: ICG cells (rtl/nrv_clk_gate.v).
    // -------------------------------------------------------------------------
    wire [2:0] blk_clk_en;              // b0 NPU, b1 DMA, b2 SEG7 (after auto-wake)
    wire       clk_npu, clk_dma, clk_seg7;
    wire       cpu0_sleeping, cpu1_sleeping, cpu0_clk_gated, cpu1_clk_gated, cpu1_halt;
    nrv_clk_gate u_cg_npu  (.clk(clk), .en(blk_clk_en[0]), .gclk(clk_npu));
    nrv_clk_gate u_cg_dma  (.clk(clk), .en(blk_clk_en[1]), .gclk(clk_dma));
    nrv_clk_gate u_cg_seg7 (.clk(clk), .en(blk_clk_en[2]), .gclk(clk_seg7));

    // -------------------------------------------------------------------------
    // AXI4 Direct Memory Access (DMA) Master Engine
    // Streams weight matrices and activation feature maps directly between
    // memory and NPU scratchpad RAMs using high-efficiency AXI4 bursts.
    // -------------------------------------------------------------------------
    axi4_dma #(.ID_WIDTH(ID_WIDTH)) u_dma (
        .clk(clk_dma), .rst_n(rst_n),
        // Configuration slave = interconnect S13 @ 0x8000_6000 (FIX Dec 2026:
        // this port used to be tied off, so DMA_* registers in soc.h were unreachable)
        .S_AWID(S13_AWID), .S_AWADDR(S13_AWADDR), .S_AWLEN(S13_AWLEN), .S_AWSIZE(S13_AWSIZE), .S_AWBURST(S13_AWBURST), .S_AWLOCK(S13_AWLOCK), .S_AWCACHE(S13_AWCACHE), .S_AWPROT(S13_AWPROT), .S_AWQOS(S13_AWQOS), .S_AWVALID(S13_AWVALID), .S_AWREADY(S13_AWREADY),
        .S_WDATA(S13_WDATA), .S_WSTRB(S13_WSTRB), .S_WLAST(S13_WLAST), .S_WVALID(S13_WVALID), .S_WREADY(S13_WREADY),
        .S_BID(S13_BID), .S_BRESP(S13_BRESP), .S_BVALID(S13_BVALID), .S_BREADY(S13_BREADY),
        .S_ARID(S13_ARID), .S_ARADDR(S13_ARADDR), .S_ARLEN(S13_ARLEN), .S_ARSIZE(S13_ARSIZE), .S_ARBURST(S13_ARBURST), .S_ARLOCK(S13_ARLOCK), .S_ARCACHE(S13_ARCACHE), .S_ARPROT(S13_ARPROT), .S_ARQOS(S13_ARQOS), .S_ARVALID(S13_ARVALID), .S_ARREADY(S13_ARREADY),
        .S_RID(S13_RID), .S_RDATA(S13_RDATA), .S_RRESP(S13_RRESP), .S_RLAST(S13_RLAST), .S_RVALID(S13_RVALID), .S_RREADY(S13_RREADY),
        
        .M_AWID(DMA_AWID), .M_AWADDR(DMA_AWADDR), .M_AWLEN(DMA_AWLEN), .M_AWSIZE(DMA_AWSIZE), .M_AWBURST(DMA_AWBURST),
        .M_AWVALID(DMA_AWVALID), .M_AWREADY(DMA_AWREADY),
        .M_WDATA(DMA_WDATA), .M_WSTRB(DMA_WSTRB), .M_WLAST(DMA_WLAST), .M_WVALID(DMA_WVALID), .M_WREADY(DMA_WREADY),
        .M_BID(DMA_BID), .M_BRESP(DMA_BRESP), .M_BVALID(DMA_BVALID), .M_BREADY(DMA_BREADY),
        .M_ARID(DMA_ARID), .M_ARADDR(DMA_ARADDR), .M_ARLEN(DMA_ARLEN), .M_ARSIZE(DMA_ARSIZE), .M_ARBURST(DMA_ARBURST),
        .M_ARVALID(DMA_ARVALID), .M_ARREADY(DMA_ARREADY),
        .M_RID(DMA_RID), .M_RDATA(DMA_RDATA), .M_RRESP(DMA_RRESP), .M_RLAST(DMA_RLAST), .M_RVALID(DMA_RVALID), .M_RREADY(DMA_RREADY),
        
        .ctrl_start_override(npu_start_trigger),
        .custom_src(custom_dma_src),
        .custom_dst(custom_dma_dst),
        .custom_cfg(custom_dma_cfg),
        .irq(dma_irq),
        .busy(dma_busy)
    );

    // S0: Data RAM
    wire [ID_WIDTH-1:0] S0_AWID;  wire [31:0] S0_AWADDR; wire [7:0] S0_AWLEN; wire [2:0] S0_AWSIZE; wire [1:0] S0_AWBURST;
    wire S0_AWLOCK; wire [3:0] S0_AWCACHE; wire [2:0] S0_AWPROT; wire [3:0] S0_AWQOS;
    wire S0_AWVALID, S0_AWREADY;
    wire [31:0] S0_WDATA; wire [3:0] S0_WSTRB; wire S0_WLAST, S0_WVALID, S0_WREADY;
    wire [ID_WIDTH-1:0] S0_BID;  wire [1:0] S0_BRESP; wire S0_BVALID, S0_BREADY;
    wire [ID_WIDTH-1:0] S0_ARID;  wire [31:0] S0_ARADDR; wire [7:0] S0_ARLEN; wire [2:0] S0_ARSIZE; wire [1:0] S0_ARBURST;
    wire S0_ARLOCK; wire [3:0] S0_ARCACHE; wire [2:0] S0_ARPROT; wire [3:0] S0_ARQOS;
    wire S0_ARVALID, S0_ARREADY;
    wire [ID_WIDTH-1:0] S0_RID;  wire [31:0] S0_RDATA; wire [1:0] S0_RRESP; wire S0_RLAST, S0_RVALID, S0_RREADY;

    // S1: GPIO
    wire [ID_WIDTH-1:0] S1_AWID;  wire [31:0] S1_AWADDR; wire [7:0] S1_AWLEN; wire [2:0] S1_AWSIZE; wire [1:0] S1_AWBURST;
    wire S1_AWLOCK; wire [3:0] S1_AWCACHE; wire [2:0] S1_AWPROT; wire [3:0] S1_AWQOS;
    wire S1_AWVALID, S1_AWREADY;
    wire [31:0] S1_WDATA; wire [3:0] S1_WSTRB; wire S1_WLAST, S1_WVALID, S1_WREADY;
    wire [ID_WIDTH-1:0] S1_BID;  wire [1:0] S1_BRESP; wire S1_BVALID, S1_BREADY;
    wire [ID_WIDTH-1:0] S1_ARID;  wire [31:0] S1_ARADDR; wire [7:0] S1_ARLEN; wire [2:0] S1_ARSIZE; wire [1:0] S1_ARBURST;
    wire S1_ARLOCK; wire [3:0] S1_ARCACHE; wire [2:0] S1_ARPROT; wire [3:0] S1_ARQOS;
    wire S1_ARVALID, S1_ARREADY;
    wire [ID_WIDTH-1:0] S1_RID;  wire [31:0] S1_RDATA; wire [1:0] S1_RRESP; wire S1_RLAST, S1_RVALID, S1_RREADY;

    // S2: UART
    wire [ID_WIDTH-1:0] S2_AWID;  wire [31:0] S2_AWADDR; wire [7:0] S2_AWLEN; wire [2:0] S2_AWSIZE; wire [1:0] S2_AWBURST;
    wire S2_AWLOCK; wire [3:0] S2_AWCACHE; wire [2:0] S2_AWPROT; wire [3:0] S2_AWQOS;
    wire S2_AWVALID, S2_AWREADY;
    wire [31:0] S2_WDATA; wire [3:0] S2_WSTRB; wire S2_WLAST, S2_WVALID, S2_WREADY;
    wire [ID_WIDTH-1:0] S2_BID;  wire [1:0] S2_BRESP; wire S2_BVALID, S2_BREADY;
    wire [ID_WIDTH-1:0] S2_ARID;  wire [31:0] S2_ARADDR; wire [7:0] S2_ARLEN; wire [2:0] S2_ARSIZE; wire [1:0] S2_ARBURST;
    wire S2_ARLOCK; wire [3:0] S2_ARCACHE; wire [2:0] S2_ARPROT; wire [3:0] S2_ARQOS;
    wire S2_ARVALID, S2_ARREADY;
    wire [ID_WIDTH-1:0] S2_RID;  wire [31:0] S2_RDATA; wire [1:0] S2_RRESP; wire S2_RLAST, S2_RVALID, S2_RREADY;

    // S3: Timer
    wire [ID_WIDTH-1:0] S3_AWID;  wire [31:0] S3_AWADDR; wire [7:0] S3_AWLEN; wire [2:0] S3_AWSIZE; wire [1:0] S3_AWBURST;
    wire S3_AWLOCK; wire [3:0] S3_AWCACHE; wire [2:0] S3_AWPROT; wire [3:0] S3_AWQOS;
    wire S3_AWVALID, S3_AWREADY;
    wire [31:0] S3_WDATA; wire [3:0] S3_WSTRB; wire S3_WLAST, S3_WVALID, S3_WREADY;
    wire [ID_WIDTH-1:0] S3_BID;  wire [1:0] S3_BRESP; wire S3_BVALID, S3_BREADY;
    wire [ID_WIDTH-1:0] S3_ARID;  wire [31:0] S3_ARADDR; wire [7:0] S3_ARLEN; wire [2:0] S3_ARSIZE; wire [1:0] S3_ARBURST;
    wire S3_ARLOCK; wire [3:0] S3_ARCACHE; wire [2:0] S3_ARPROT; wire [3:0] S3_ARQOS;
    wire S3_ARVALID, S3_ARREADY;
    wire [ID_WIDTH-1:0] S3_RID;  wire [31:0] S3_RDATA; wire [1:0] S3_RRESP; wire S3_RLAST, S3_RVALID, S3_RREADY;

    // S4: NPU
    wire [ID_WIDTH-1:0] S4_AWID;  wire [31:0] S4_AWADDR; wire [7:0] S4_AWLEN; wire [2:0] S4_AWSIZE; wire [1:0] S4_AWBURST;
    wire S4_AWLOCK; wire [3:0] S4_AWCACHE; wire [2:0] S4_AWPROT; wire [3:0] S4_AWQOS;
    wire S4_AWVALID, S4_AWREADY;
    wire [31:0] S4_WDATA; wire [3:0] S4_WSTRB; wire S4_WLAST, S4_WVALID, S4_WREADY;
    wire [ID_WIDTH-1:0] S4_BID;  wire [1:0] S4_BRESP; wire S4_BVALID, S4_BREADY;
    wire [ID_WIDTH-1:0] S4_ARID;  wire [31:0] S4_ARADDR; wire [7:0] S4_ARLEN; wire [2:0] S4_ARSIZE; wire [1:0] S4_ARBURST;
    wire S4_ARLOCK; wire [3:0] S4_ARCACHE; wire [2:0] S4_ARPROT; wire [3:0] S4_ARQOS;
    wire S4_ARVALID, S4_ARREADY;
    wire [ID_WIDTH-1:0] S4_RID;  wire [31:0] S4_RDATA; wire [1:0] S4_RRESP; wire S4_RLAST, S4_RVALID, S4_RREADY;
    // S5: 7-Segment Display
    wire [ID_WIDTH-1:0] S5_AWID;  wire [31:0] S5_AWADDR; wire [7:0] S5_AWLEN; wire [2:0] S5_AWSIZE; wire [1:0] S5_AWBURST;
    wire S5_AWLOCK; wire [3:0] S5_AWCACHE; wire [2:0] S5_AWPROT; wire [3:0] S5_AWQOS;
    wire S5_AWVALID, S5_AWREADY;
    wire [31:0] S5_WDATA; wire [3:0] S5_WSTRB; wire S5_WLAST, S5_WVALID, S5_WREADY;
    wire [ID_WIDTH-1:0] S5_BID;  wire [1:0] S5_BRESP; wire S5_BVALID, S5_BREADY;
    wire [ID_WIDTH-1:0] S5_ARID;  wire [31:0] S5_ARADDR; wire [7:0] S5_ARLEN; wire [2:0] S5_ARSIZE; wire [1:0] S5_ARBURST;
    wire S5_ARLOCK; wire [3:0] S5_ARCACHE; wire [2:0] S5_ARPROT; wire [3:0] S5_ARQOS;
    wire S5_ARVALID, S5_ARREADY;
    wire [ID_WIDTH-1:0] S5_RID;  wire [31:0] S5_RDATA; wire [1:0] S5_RRESP; wire S5_RLAST, S5_RVALID, S5_RREADY;

    // Slave 6: USB MMIO
    wire [ID_WIDTH-1:0] S6_AWID;  wire [31:0] S6_AWADDR; wire [7:0] S6_AWLEN; wire [2:0] S6_AWSIZE; wire [1:0] S6_AWBURST;
    wire S6_AWLOCK; wire [3:0] S6_AWCACHE; wire [2:0] S6_AWPROT; wire [3:0] S6_AWQOS;
    wire S6_AWVALID, S6_AWREADY;
    wire [31:0] S6_WDATA; wire [3:0] S6_WSTRB; wire S6_WLAST, S6_WVALID, S6_WREADY;
    wire [ID_WIDTH-1:0] S6_BID;  wire [1:0] S6_BRESP; wire S6_BVALID, S6_BREADY;
    wire [ID_WIDTH-1:0] S6_ARID;  wire [31:0] S6_ARADDR; wire [7:0] S6_ARLEN; wire [2:0] S6_ARSIZE; wire [1:0] S6_ARBURST;
    wire S6_ARLOCK; wire [3:0] S6_ARCACHE; wire [2:0] S6_ARPROT; wire [3:0] S6_ARQOS;
    wire S6_ARVALID, S6_ARREADY;
    wire [ID_WIDTH-1:0] S6_RID;  wire [31:0] S6_RDATA; wire [1:0] S6_RRESP; wire S6_RLAST, S6_RVALID, S6_RREADY;

    // =================================================================

    // S7: SDRAM
    wire [ID_WIDTH-1:0] S7_AWID;  wire [31:0] S7_AWADDR; wire [7:0] S7_AWLEN; wire [2:0] S7_AWSIZE; wire [1:0] S7_AWBURST;
    wire S7_AWLOCK; wire [3:0] S7_AWCACHE; wire [2:0] S7_AWPROT; wire [3:0] S7_AWQOS;
    wire S7_AWVALID, S7_AWREADY;
    wire [31:0] S7_WDATA; wire [3:0] S7_WSTRB; wire S7_WLAST, S7_WVALID, S7_WREADY;
    wire [ID_WIDTH-1:0] S7_BID;  wire [1:0] S7_BRESP; wire S7_BVALID, S7_BREADY;
    wire [ID_WIDTH-1:0] S7_ARID;  wire [31:0] S7_ARADDR; wire [7:0] S7_ARLEN; wire [2:0] S7_ARSIZE; wire [1:0] S7_ARBURST;
    wire S7_ARLOCK; wire [3:0] S7_ARCACHE; wire [2:0] S7_ARPROT; wire [3:0] S7_ARQOS;
    wire S7_ARVALID, S7_ARREADY;
    wire [ID_WIDTH-1:0] S7_RID;  wire [31:0] S7_RDATA; wire [1:0] S7_RRESP; wire S7_RLAST, S7_RVALID, S7_RREADY;

    // S8: L2 Cache
    wire [ID_WIDTH-1:0] S8_AWID;  wire [31:0] S8_AWADDR; wire [7:0] S8_AWLEN; wire [2:0] S8_AWSIZE; wire [1:0] S8_AWBURST;
    wire S8_AWLOCK; wire [3:0] S8_AWCACHE; wire [2:0] S8_AWPROT; wire [3:0] S8_AWQOS;
    wire S8_AWVALID, S8_AWREADY;
    wire [31:0] S8_WDATA; wire [3:0] S8_WSTRB; wire S8_WLAST, S8_WVALID, S8_WREADY;
    wire [ID_WIDTH-1:0] S8_BID;  wire [1:0] S8_BRESP; wire S8_BVALID, S8_BREADY;
    wire [ID_WIDTH-1:0] S8_ARID;  wire [31:0] S8_ARADDR; wire [7:0] S8_ARLEN; wire [2:0] S8_ARSIZE; wire [1:0] S8_ARBURST;
    wire S8_ARLOCK; wire [3:0] S8_ARCACHE; wire [2:0] S8_ARPROT; wire [3:0] S8_ARQOS;
    wire S8_ARVALID, S8_ARREADY;
    wire [ID_WIDTH-1:0] S8_RID;  wire [31:0] S8_RDATA; wire [1:0] S8_RRESP; wire S8_RLAST, S8_RVALID, S8_RREADY;
    
    // SDRAM internal bridge wires
    wire        sdram_req_valid;
    wire        sdram_req_rw;
    wire [24:0] sdram_req_addr;
    wire [7:0]  sdram_req_burst_len;
    wire [31:0] sdram_req_wdata;
    wire [3:0]  sdram_req_wstrb;
    wire        sdram_req_ready;
    wire        sdram_req_wready;
    wire        sdram_resp_valid;
    wire [31:0] sdram_resp_rdata;
    wire        sdram_resp_last;

    // =========================================================================
    // Core Processor & Memory Hierarchy Subsystem
    // =========================================================================

    // -------------------------------------------------------------------------
    // CPU Core 0 (Primary Application Core)
    // 5-stage pipelined RV32I processor with private L1 Harvard caches,
    // hardware branch predictor, MUL/DIV accelerator, and custom co-processor
    // trigger port for the NPU systolic array DMA engine.
    // -------------------------------------------------------------------------
    cpu_core_pipeline #(.ID_WIDTH(ID_WIDTH), .CACHE_SETS(CACHE_SETS), .CACHE_WAYS(CACHE_WAYS), .HART_ID(32'd0)) u_cpu0 (
        .clk(clk), .rst_n(rst_n),
        .M_I_ARID(I0_ARID), .M_I_ARADDR(I0_ARADDR), .M_I_ARLEN(I0_ARLEN), .M_I_ARSIZE(I0_ARSIZE), .M_I_ARBURST(I0_ARBURST), .M_I_ARLOCK(I0_ARLOCK), .M_I_ARCACHE(I0_ARCACHE), .M_I_ARPROT(I0_ARPROT), .M_I_ARQOS(I0_ARQOS), .M_I_ARVALID(I0_ARVALID), .M_I_ARREADY(I0_ARREADY),
        .M_I_RID(I0_RID), .M_I_RDATA(I0_RDATA), .M_I_RRESP(I0_RRESP), .M_I_RLAST(I0_RLAST), .M_I_RVALID(I0_RVALID), .M_I_RREADY(I0_RREADY),
        .M_D_AWADDR(M0_AWADDR), .M_D_AWLEN(M0_AWLEN), .M_D_AWSIZE(M0_AWSIZE), .M_D_AWBURST(M0_AWBURST), .M_D_AWVALID(M0_AWVALID), .M_D_AWREADY(M0_AWREADY),
        .M_D_WDATA(M0_WDATA), .M_D_WSTRB(M0_WSTRB), .M_D_WLAST(M0_WLAST), .M_D_WVALID(M0_WVALID), .M_D_WREADY(M0_WREADY),
        .M_D_BRESP(M0_BRESP), .M_D_BVALID(M0_BVALID), .M_D_BREADY(M0_BREADY), .M_D_BID(M0_BID),
        .M_D_ARADDR(M0_ARADDR), .M_D_ARLEN(M0_ARLEN), .M_D_ARSIZE(M0_ARSIZE), .M_D_ARBURST(M0_ARBURST), .M_D_ARVALID(M0_ARVALID), .M_D_ARREADY(M0_ARREADY),
        .M_D_RDATA(M0_RDATA), .M_D_RRESP(M0_RRESP), .M_D_RLAST(M0_RLAST), .M_D_RVALID(M0_RVALID), .M_D_RREADY(M0_RREADY),
        .ext_irq(ext_irq_agg), .tmr_irq(timer_irq), .dma_busy(dma_busy),
        .cycle_count(cycle_count), .instr_count(instr_count),
        .halt_req(1'b0), .sleeping(cpu0_sleeping), .clk_gated(cpu0_clk_gated),
        .npu_start_pulse(npu_start_pulse_0), .npu_swap_pulse(), .custom_dma_src(custom_dma_src_0), .custom_dma_dst(custom_dma_dst_0), .custom_dma_cfg(custom_dma_cfg_0)
    );

    // -------------------------------------------------------------------------
    // CPU Core 1 (Secondary Coprocessor / Worker Core)
    // Symmetric 5-stage pipelined RV32I core operating synchronously with CPU0,
    // featuring independent instruction fetch and concurrent bus access.
    // -------------------------------------------------------------------------
    cpu_core_pipeline #(.ID_WIDTH(ID_WIDTH), .CACHE_SETS(CACHE_SETS), .CACHE_WAYS(CACHE_WAYS), .HART_ID(32'd1)) u_cpu1 (
        .clk(clk), .rst_n(rst_n) /* Both CPUs run from the same reset */,
        .M_I_ARID(I1_ARID), .M_I_ARADDR(I1_ARADDR), .M_I_ARLEN(I1_ARLEN), .M_I_ARSIZE(I1_ARSIZE), .M_I_ARBURST(I1_ARBURST), .M_I_ARLOCK(I1_ARLOCK), .M_I_ARCACHE(I1_ARCACHE), .M_I_ARPROT(I1_ARPROT), .M_I_ARQOS(I1_ARQOS), .M_I_ARVALID(I1_ARVALID), .M_I_ARREADY(I1_ARREADY),
        .M_I_RID(I1_RID), .M_I_RDATA(I1_RDATA), .M_I_RRESP(I1_RRESP), .M_I_RLAST(I1_RLAST), .M_I_RVALID(I1_RVALID), .M_I_RREADY(I1_RREADY),
        .M_D_AWADDR(M1_AWADDR), .M_D_AWLEN(M1_AWLEN), .M_D_AWSIZE(M1_AWSIZE), .M_D_AWBURST(M1_AWBURST), .M_D_AWVALID(M1_AWVALID), .M_D_AWREADY(M1_AWREADY),
        .M_D_WDATA(M1_WDATA), .M_D_WSTRB(M1_WSTRB), .M_D_WLAST(M1_WLAST), .M_D_WVALID(M1_WVALID), .M_D_WREADY(M1_WREADY),
        .M_D_BRESP(M1_BRESP), .M_D_BVALID(M1_BVALID), .M_D_BREADY(M1_BREADY), .M_D_BID(M1_BID),
        .M_D_ARADDR(M1_ARADDR), .M_D_ARLEN(M1_ARLEN), .M_D_ARSIZE(M1_ARSIZE), .M_D_ARBURST(M1_ARBURST), .M_D_ARVALID(M1_ARVALID), .M_D_ARREADY(M1_ARREADY),
        .M_D_RDATA(M1_RDATA), .M_D_RRESP(M1_RRESP), .M_D_RLAST(M1_RLAST), .M_D_RVALID(M1_RVALID), .M_D_RREADY(M1_RREADY),
        .ext_irq(ext_irq_agg), .tmr_irq(timer_irq), .dma_busy(dma_busy),
        .cycle_count(), .instr_count(),
        .halt_req(cpu1_halt), .sleeping(cpu1_sleeping), .clk_gated(cpu1_clk_gated),
        .npu_start_pulse(npu_start_pulse_1), .npu_swap_pulse(), .custom_dma_src(custom_dma_src_1), .custom_dma_dst(custom_dma_dst_1), .custom_dma_cfg(custom_dma_cfg_1)
    );

    // -------------------------------------------------------------------------
    // Dedicated Instruction Memory (IMEM0 for CPU0) & Shared Data RAM (DMEM)
    // -------------------------------------------------------------------------
    axi4_imem_slave #(.DEPTH_WORDS(IMEM_WORDS), .HEXFILE(FIRMWARE_HEX), .ID_WIDTH(ID_WIDTH)) u_imem0 (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(I0_ARID), .S_AWADDR(32'd0), .S_AWLEN(8'd0), .S_AWSIZE(3'd0), .S_AWBURST(2'd0), .S_AWLOCK(1'b0), .S_AWCACHE(4'd0), .S_AWPROT(3'd0), .S_AWQOS(4'd0), .S_AWVALID(1'b0), .S_AWREADY(),
        .S_WDATA(32'd0), .S_WSTRB(4'd0), .S_WLAST(1'b0), .S_WVALID(1'b0), .S_WREADY(),
        .S_BID(), .S_BRESP(), .S_BVALID(), .S_BREADY(1'b0),
        .S_ARID(I0_ARID), .S_ARADDR(I0_ARADDR), .S_ARLEN(I0_ARLEN), .S_ARSIZE(I0_ARSIZE), .S_ARBURST(I0_ARBURST), .S_ARLOCK(I0_ARLOCK), .S_ARCACHE(I0_ARCACHE), .S_ARPROT(I0_ARPROT), .S_ARQOS(I0_ARQOS), .S_ARVALID(I0_ARVALID), .S_ARREADY(I0_ARREADY),
        .S_RID(I0_RID), .S_RDATA(I0_RDATA), .S_RRESP(I0_RRESP), .S_RLAST(I0_RLAST), .S_RVALID(I0_RVALID), .S_RREADY(I0_RREADY)
    );
    axi4_dmem_slave #(.DEPTH_WORDS(DMEM_WORDS), .ID_WIDTH(ID_WIDTH), .INIT_HEX(DMEM_INIT_HEX)) u_dmem_slave (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S0_AWID), .S_AWADDR(S0_AWADDR), .S_AWLEN(S0_AWLEN), .S_AWSIZE(S0_AWSIZE), .S_AWBURST(S0_AWBURST), 
        .S_AWLOCK(S0_AWLOCK), .S_AWCACHE(S0_AWCACHE), .S_AWPROT(S0_AWPROT), .S_AWQOS(S0_AWQOS), 
        .S_AWVALID(S0_AWVALID), .S_AWREADY(S0_AWREADY),
        .S_WDATA(S0_WDATA), .S_WSTRB(S0_WSTRB), .S_WLAST(S0_WLAST), .S_WVALID(S0_WVALID), .S_WREADY(S0_WREADY),
        .S_BID(S0_BID), .S_BRESP(S0_BRESP), .S_BVALID(S0_BVALID), .S_BREADY(S0_BREADY),
        .S_ARID(S0_ARID), .S_ARADDR(S0_ARADDR), .S_ARLEN(S0_ARLEN), .S_ARSIZE(S0_ARSIZE), .S_ARBURST(S0_ARBURST), 
        .S_ARLOCK(S0_ARLOCK), .S_ARCACHE(S0_ARCACHE), .S_ARPROT(S0_ARPROT), .S_ARQOS(S0_ARQOS), 
        .S_ARVALID(S0_ARVALID), .S_ARREADY(S0_ARREADY),
        .S_RID(S0_RID), .S_RDATA(S0_RDATA), .S_RRESP(S0_RRESP), .S_RLAST(S0_RLAST), .S_RVALID(S0_RVALID), .S_RREADY(S0_RREADY)
    );
    axi4_imem_slave #(.DEPTH_WORDS(IMEM_WORDS), .HEXFILE(FIRMWARE_HEX), .ID_WIDTH(ID_WIDTH)) u_imem1 (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(I1_ARID), .S_AWADDR(32'd0), .S_AWLEN(8'd0), .S_AWSIZE(3'd0), .S_AWBURST(2'd0), .S_AWLOCK(1'b0), .S_AWCACHE(4'd0), .S_AWPROT(3'd0), .S_AWQOS(4'd0), .S_AWVALID(1'b0), .S_AWREADY(),
        .S_WDATA(32'd0), .S_WSTRB(4'd0), .S_WLAST(1'b0), .S_WVALID(1'b0), .S_WREADY(),
        .S_BID(), .S_BRESP(), .S_BVALID(), .S_BREADY(1'b0),
        .S_ARID(I1_ARID), .S_ARADDR(I1_ARADDR), .S_ARLEN(I1_ARLEN), .S_ARSIZE(I1_ARSIZE), .S_ARBURST(I1_ARBURST), .S_ARLOCK(I1_ARLOCK), .S_ARCACHE(I1_ARCACHE), .S_ARPROT(I1_ARPROT), .S_ARQOS(I1_ARQOS), .S_ARVALID(I1_ARVALID), .S_ARREADY(I1_ARREADY),
        .S_RID(I1_RID), .S_RDATA(I1_RDATA), .S_RRESP(I1_RRESP), .S_RLAST(I1_RLAST), .S_RVALID(I1_RVALID), .S_RREADY(I1_RREADY)
    );

    // =========================================================================
    // Two-Level AXI4 Multi-Master Arbitration Fabric
    // =========================================================================

    // -------------------------------------------------------------------------
    // Level 1: CPU Data Bus Arbiter (u_cpu_arbiter)
    // Arbitrates between CPU0 data master (Port M0) and CPU1 data master (Port M1)
    // with fixed priority (hart 1 before hart 0; at level 2 the DMA comes first). The winning request is output as CPU_ARB_*
    // for presentation to the Level 2 main arbiter. Ports M2 and M3 are tied off.
    // -------------------------------------------------------------------------
    axi4_arbiter #(.ID_WIDTH(ID_WIDTH)) u_cpu_arbiter (
        .clk(clk), .rst_n(rst_n),
        .M0_AWID(M0_AWID), .M0_AWADDR(M0_AWADDR), .M0_AWLEN(M0_AWLEN), .M0_AWSIZE(M0_AWSIZE), .M0_AWBURST(M0_AWBURST), .M0_AWVALID(M0_AWVALID), .M0_AWREADY(M0_AWREADY),
        .M0_WDATA(M0_WDATA), .M0_WSTRB(M0_WSTRB), .M0_WLAST(M0_WLAST), .M0_WVALID(M0_WVALID), .M0_WREADY(M0_WREADY),
        .M0_BID(M0_BID), .M0_BRESP(M0_BRESP), .M0_BVALID(M0_BVALID), .M0_BREADY(M0_BREADY),
        .M0_ARID(M0_ARID), .M0_ARADDR(M0_ARADDR), .M0_ARLEN(M0_ARLEN), .M0_ARSIZE(M0_ARSIZE), .M0_ARBURST(M0_ARBURST), .M0_ARVALID(M0_ARVALID), .M0_ARREADY(M0_ARREADY),
        .M0_RID(M0_RID), .M0_RDATA(M0_RDATA), .M0_RRESP(M0_RRESP), .M0_RLAST(M0_RLAST), .M0_RVALID(M0_RVALID), .M0_RREADY(M0_RREADY),
        
        .M1_AWID(M1_AWID), .M1_AWADDR(M1_AWADDR), .M1_AWLEN(M1_AWLEN), .M1_AWSIZE(M1_AWSIZE), .M1_AWBURST(M1_AWBURST), .M1_AWVALID(M1_AWVALID), .M1_AWREADY(M1_AWREADY),
        .M1_WDATA(M1_WDATA), .M1_WSTRB(M1_WSTRB), .M1_WLAST(M1_WLAST), .M1_WVALID(M1_WVALID), .M1_WREADY(M1_WREADY),
        .M1_BID(M1_BID), .M1_BRESP(M1_BRESP), .M1_BVALID(M1_BVALID), .M1_BREADY(M1_BREADY),
        .M1_ARID(M1_ARID), .M1_ARADDR(M1_ARADDR), .M1_ARLEN(M1_ARLEN), .M1_ARSIZE(M1_ARSIZE), .M1_ARBURST(M1_ARBURST), .M1_ARVALID(M1_ARVALID), .M1_ARREADY(M1_ARREADY),
        .M1_RID(M1_RID), .M1_RDATA(M1_RDATA), .M1_RRESP(M1_RRESP), .M1_RLAST(M1_RLAST), .M1_RVALID(M1_RVALID), .M1_RREADY(M1_RREADY),
        
        .M2_AWID(ZERO_AWID), .M2_AWADDR(ZERO_AWADDR), .M2_AWLEN(ZERO_AWLEN), .M2_AWSIZE(ZERO_AWSIZE), .M2_AWBURST(ZERO_AWBURST), .M2_AWVALID(ZERO_AWVALID), .M2_AWREADY(),
        .M2_WDATA(ZERO_WDATA), .M2_WSTRB(ZERO_WSTRB), .M2_WLAST(ZERO_WLAST), .M2_WVALID(ZERO_WVALID), .M2_WREADY(),
        .M2_BID(), .M2_BRESP(), .M2_BVALID(), .M2_BREADY(ZERO_BREADY),
        .M2_ARID(ZERO_ARID), .M2_ARADDR(ZERO_ARADDR), .M2_ARLEN(ZERO_ARLEN), .M2_ARSIZE(ZERO_ARSIZE), .M2_ARBURST(ZERO_ARBURST), .M2_ARVALID(ZERO_ARVALID), .M2_ARREADY(),
        .M2_RID(), .M2_RDATA(), .M2_RRESP(), .M2_RLAST(), .M2_RVALID(), .M2_RREADY(ZERO_RREADY),

        .M3_AWID(ZERO_AWID), .M3_AWADDR(ZERO_AWADDR), .M3_AWLEN(ZERO_AWLEN), .M3_AWSIZE(ZERO_AWSIZE), .M3_AWBURST(ZERO_AWBURST), .M3_AWVALID(ZERO_AWVALID), .M3_AWREADY(),
        .M3_WDATA(ZERO_WDATA), .M3_WSTRB(ZERO_WSTRB), .M3_WLAST(ZERO_WLAST), .M3_WVALID(ZERO_WVALID), .M3_WREADY(),
        .M3_BID(), .M3_BRESP(), .M3_BVALID(), .M3_BREADY(ZERO_BREADY),
        .M3_ARID(ZERO_ARID), .M3_ARADDR(ZERO_ARADDR), .M3_ARLEN(ZERO_ARLEN), .M3_ARSIZE(ZERO_ARSIZE), .M3_ARBURST(ZERO_ARBURST), .M3_ARVALID(ZERO_ARVALID), .M3_ARREADY(),
        .M3_RID(), .M3_RDATA(), .M3_RRESP(), .M3_RLAST(), .M3_RVALID(), .M3_RREADY(ZERO_RREADY),

        .S_AWID(CPU_ARB_AWID), .S_AWADDR(CPU_ARB_AWADDR), .S_AWLEN(CPU_ARB_AWLEN), .S_AWSIZE(CPU_ARB_AWSIZE), .S_AWBURST(CPU_ARB_AWBURST), .S_AWVALID(CPU_ARB_AWVALID), .S_AWREADY(CPU_ARB_AWREADY),
        .S_WDATA(CPU_ARB_WDATA), .S_WSTRB(CPU_ARB_WSTRB), .S_WLAST(CPU_ARB_WLAST), .S_WVALID(CPU_ARB_WVALID), .S_WREADY(CPU_ARB_WREADY),
        .S_BID(CPU_ARB_BID), .S_BRESP(CPU_ARB_BRESP), .S_BVALID(CPU_ARB_BVALID), .S_BREADY(CPU_ARB_BREADY),
        .S_ARID(CPU_ARB_ARID), .S_ARADDR(CPU_ARB_ARADDR), .S_ARLEN(CPU_ARB_ARLEN), .S_ARSIZE(CPU_ARB_ARSIZE), .S_ARBURST(CPU_ARB_ARBURST), .S_ARVALID(CPU_ARB_ARVALID), .S_ARREADY(CPU_ARB_ARREADY),
        .S_RID(CPU_ARB_RID), .S_RDATA(CPU_ARB_RDATA), .S_RRESP(CPU_ARB_RRESP), .S_RLAST(CPU_ARB_RLAST), .S_RVALID(CPU_ARB_RVALID), .S_RREADY(CPU_ARB_RREADY)
    );

    // -------------------------------------------------------------------------
    // Level 2: Main System Arbiter (u_main_arbiter)
    // Arbitrates among the consolidated CPU data bus (M0), high-throughput NPU
    // DMA master (M1), and USB host DMA master (M3). The selected transaction
    // is forwarded to the main AXI4 interconnect crossbar (MAIN_*).
    // -------------------------------------------------------------------------
    axi4_arbiter #(.ID_WIDTH(ID_WIDTH)) u_main_arbiter (
        .clk(clk), .rst_n(rst_n),
        .M0_AWID(CPU_ARB_AWID), .M0_AWADDR(CPU_ARB_AWADDR), .M0_AWLEN(CPU_ARB_AWLEN), .M0_AWSIZE(CPU_ARB_AWSIZE), .M0_AWBURST(CPU_ARB_AWBURST), .M0_AWVALID(CPU_ARB_AWVALID), .M0_AWREADY(CPU_ARB_AWREADY),
        .M0_WDATA(CPU_ARB_WDATA), .M0_WSTRB(CPU_ARB_WSTRB), .M0_WLAST(CPU_ARB_WLAST), .M0_WVALID(CPU_ARB_WVALID), .M0_WREADY(CPU_ARB_WREADY),
        .M0_BID(CPU_ARB_BID), .M0_BRESP(CPU_ARB_BRESP), .M0_BVALID(CPU_ARB_BVALID), .M0_BREADY(CPU_ARB_BREADY),
        .M0_ARID(CPU_ARB_ARID), .M0_ARADDR(CPU_ARB_ARADDR), .M0_ARLEN(CPU_ARB_ARLEN), .M0_ARSIZE(CPU_ARB_ARSIZE), .M0_ARBURST(CPU_ARB_ARBURST), .M0_ARVALID(CPU_ARB_ARVALID), .M0_ARREADY(CPU_ARB_ARREADY),
        .M0_RID(CPU_ARB_RID), .M0_RDATA(CPU_ARB_RDATA), .M0_RRESP(CPU_ARB_RRESP), .M0_RLAST(CPU_ARB_RLAST), .M0_RVALID(CPU_ARB_RVALID), .M0_RREADY(CPU_ARB_RREADY),
        
        .M1_AWID(DMA_AWID), .M1_AWADDR(DMA_AWADDR), .M1_AWLEN(DMA_AWLEN), .M1_AWSIZE(DMA_AWSIZE), .M1_AWBURST(DMA_AWBURST), .M1_AWVALID(DMA_AWVALID), .M1_AWREADY(DMA_AWREADY),
        .M1_WDATA(DMA_WDATA), .M1_WSTRB(DMA_WSTRB), .M1_WLAST(DMA_WLAST), .M1_WVALID(DMA_WVALID), .M1_WREADY(DMA_WREADY),
        .M1_BID(DMA_BID), .M1_BRESP(DMA_BRESP), .M1_BVALID(DMA_BVALID), .M1_BREADY(DMA_BREADY),
        .M1_ARID(DMA_ARID), .M1_ARADDR(DMA_ARADDR), .M1_ARLEN(DMA_ARLEN), .M1_ARSIZE(DMA_ARSIZE), .M1_ARBURST(DMA_ARBURST), .M1_ARVALID(DMA_ARVALID), .M1_ARREADY(DMA_ARREADY),
        .M1_RID(DMA_RID), .M1_RDATA(DMA_RDATA), .M1_RRESP(DMA_RRESP), .M1_RLAST(DMA_RLAST), .M1_RVALID(DMA_RVALID), .M1_RREADY(DMA_RREADY),

        .M2_AWID(ZERO_AWID), .M2_AWADDR(ZERO_AWADDR), .M2_AWLEN(ZERO_AWLEN), .M2_AWSIZE(ZERO_AWSIZE), .M2_AWBURST(ZERO_AWBURST), .M2_AWVALID(ZERO_AWVALID), .M2_AWREADY(),
        .M2_WDATA(ZERO_WDATA), .M2_WSTRB(ZERO_WSTRB), .M2_WLAST(ZERO_WLAST), .M2_WVALID(ZERO_WVALID), .M2_WREADY(),
        .M2_BID(), .M2_BRESP(), .M2_BVALID(), .M2_BREADY(ZERO_BREADY),
        .M2_ARID(ZERO_ARID), .M2_ARADDR(ZERO_ARADDR), .M2_ARLEN(ZERO_ARLEN), .M2_ARSIZE(ZERO_ARSIZE), .M2_ARBURST(ZERO_ARBURST), .M2_ARVALID(ZERO_ARVALID), .M2_ARREADY(),
        .M2_RID(), .M2_RDATA(), .M2_RRESP(), .M2_RLAST(), .M2_RVALID(), .M2_RREADY(ZERO_RREADY),

        .M3_AWID(USB_AWID), .M3_AWADDR(USB_AWADDR), .M3_AWLEN(USB_AWLEN), .M3_AWSIZE(USB_AWSIZE), .M3_AWBURST(USB_AWBURST), .M3_AWVALID(USB_AWVALID), .M3_AWREADY(USB_AWREADY),
        .M3_WDATA(USB_WDATA), .M3_WSTRB(USB_WSTRB), .M3_WLAST(USB_WLAST), .M3_WVALID(USB_WVALID), .M3_WREADY(USB_WREADY),
        .M3_BID(USB_BID), .M3_BRESP(USB_BRESP), .M3_BVALID(USB_BVALID), .M3_BREADY(USB_BREADY),
        .M3_ARID(USB_ARID), .M3_ARADDR(USB_ARADDR), .M3_ARLEN(USB_ARLEN), .M3_ARSIZE(USB_ARSIZE), .M3_ARBURST(USB_ARBURST), .M3_ARVALID(USB_ARVALID), .M3_ARREADY(USB_ARREADY),
        .M3_RID(USB_RID), .M3_RDATA(USB_RDATA), .M3_RRESP(USB_RRESP), .M3_RLAST(USB_RLAST), .M3_RVALID(USB_RVALID), .M3_RREADY(USB_RREADY),
        
        .S_AWID(MAIN_AWID), .S_AWADDR(MAIN_AWADDR), .S_AWLEN(MAIN_AWLEN), .S_AWSIZE(MAIN_AWSIZE), .S_AWBURST(MAIN_AWBURST), .S_AWVALID(MAIN_AWVALID), .S_AWREADY(MAIN_AWREADY),
        .S_WDATA(MAIN_WDATA), .S_WSTRB(MAIN_WSTRB), .S_WLAST(MAIN_WLAST), .S_WVALID(MAIN_WVALID), .S_WREADY(MAIN_WREADY),
        .S_BID(MAIN_BID), .S_BRESP(MAIN_BRESP), .S_BVALID(MAIN_BVALID), .S_BREADY(MAIN_BREADY),
        .S_ARID(MAIN_ARID), .S_ARADDR(MAIN_ARADDR), .S_ARLEN(MAIN_ARLEN), .S_ARSIZE(MAIN_ARSIZE), .S_ARBURST(MAIN_ARBURST), .S_ARVALID(MAIN_ARVALID), .S_ARREADY(MAIN_ARREADY),
        .S_RID(MAIN_RID), .S_RDATA(MAIN_RDATA), .S_RRESP(MAIN_RRESP), .S_RLAST(MAIN_RLAST), .S_RVALID(MAIN_RVALID), .S_RREADY(MAIN_RREADY)
    );

    // =========================================================================
    // High-Performance 15-Slave AXI4 Crossbar Interconnect (u_interconnect)
    // =========================================================================
    // Routes high-speed burst transactions from the active system bus master
    // (MAIN_*) to the target peripheral or memory slave based on high-order
    // 32-bit address decoding. Supports independent concurrent write and read
    // channels with pipelined handshaking.
    //
    // Slave address map: see header of this file / docs/MEMORY_MAP.md.
    // =========================================================================
    axi4_interconnect #(.ID_WIDTH(ID_WIDTH)) u_interconnect (
        .clk(clk), .rst_n(rst_n),
        .M_AWID(MAIN_AWID), .M_AWADDR(MAIN_AWADDR), .M_AWLEN(MAIN_AWLEN), .M_AWSIZE(MAIN_AWSIZE), .M_AWBURST(MAIN_AWBURST), .M_AWLOCK(MAIN_AWLOCK), .M_AWCACHE(MAIN_AWCACHE), .M_AWPROT(MAIN_AWPROT), .M_AWQOS(MAIN_AWQOS), .M_AWVALID(MAIN_AWVALID), .M_AWREADY(MAIN_AWREADY),
        .M_WDATA(MAIN_WDATA), .M_WSTRB(MAIN_WSTRB), .M_WLAST(MAIN_WLAST), .M_WVALID(MAIN_WVALID), .M_WREADY(MAIN_WREADY),
        .M_BID(MAIN_BID), .M_BRESP(MAIN_BRESP), .M_BVALID(MAIN_BVALID), .M_BREADY(MAIN_BREADY),
        .M_ARID(MAIN_ARID), .M_ARADDR(MAIN_ARADDR), .M_ARLEN(MAIN_ARLEN), .M_ARSIZE(MAIN_ARSIZE), .M_ARBURST(MAIN_ARBURST), .M_ARLOCK(MAIN_ARLOCK), .M_ARCACHE(MAIN_ARCACHE), .M_ARPROT(MAIN_ARPROT), .M_ARQOS(MAIN_ARQOS), .M_ARVALID(MAIN_ARVALID), .M_ARREADY(MAIN_ARREADY),
        .M_RID(MAIN_RID), .M_RDATA(MAIN_RDATA), .M_RRESP(MAIN_RRESP), .M_RLAST(MAIN_RLAST), .M_RVALID(MAIN_RVALID), .M_RREADY(MAIN_RREADY),
        
        .S0_AWID(S0_AWID), .S0_AWADDR(S0_AWADDR), .S0_AWLEN(S0_AWLEN), .S0_AWSIZE(S0_AWSIZE), .S0_AWBURST(S0_AWBURST), .S0_AWLOCK(S0_AWLOCK), .S0_AWCACHE(S0_AWCACHE), .S0_AWPROT(S0_AWPROT), .S0_AWQOS(S0_AWQOS), .S0_AWVALID(S0_AWVALID), .S0_AWREADY(S0_AWREADY),
        .S0_WDATA(S0_WDATA), .S0_WSTRB(S0_WSTRB), .S0_WLAST(S0_WLAST), .S0_WVALID(S0_WVALID), .S0_WREADY(S0_WREADY),
        .S0_BID(S0_BID), .S0_BRESP(S0_BRESP), .S0_BVALID(S0_BVALID), .S0_BREADY(S0_BREADY),
        .S0_ARID(S0_ARID), .S0_ARADDR(S0_ARADDR), .S0_ARLEN(S0_ARLEN), .S0_ARSIZE(S0_ARSIZE), .S0_ARBURST(S0_ARBURST), .S0_ARLOCK(S0_ARLOCK), .S0_ARCACHE(S0_ARCACHE), .S0_ARPROT(S0_ARPROT), .S0_ARQOS(S0_ARQOS), .S0_ARVALID(S0_ARVALID), .S0_ARREADY(S0_ARREADY),
        .S0_RID(S0_RID), .S0_RDATA(S0_RDATA), .S0_RRESP(S0_RRESP), .S0_RLAST(S0_RLAST), .S0_RVALID(S0_RVALID), .S0_RREADY(S0_RREADY),
        
        .S1_AWID(S1_AWID), .S1_AWADDR(S1_AWADDR), .S1_AWLEN(S1_AWLEN), .S1_AWSIZE(S1_AWSIZE), .S1_AWBURST(S1_AWBURST), .S1_AWLOCK(S1_AWLOCK), .S1_AWCACHE(S1_AWCACHE), .S1_AWPROT(S1_AWPROT), .S1_AWQOS(S1_AWQOS), .S1_AWVALID(S1_AWVALID), .S1_AWREADY(S1_AWREADY),
        .S1_WDATA(S1_WDATA), .S1_WSTRB(S1_WSTRB), .S1_WLAST(S1_WLAST), .S1_WVALID(S1_WVALID), .S1_WREADY(S1_WREADY),
        .S1_BID(S1_BID), .S1_BRESP(S1_BRESP), .S1_BVALID(S1_BVALID), .S1_BREADY(S1_BREADY),
        .S1_ARID(S1_ARID), .S1_ARADDR(S1_ARADDR), .S1_ARLEN(S1_ARLEN), .S1_ARSIZE(S1_ARSIZE), .S1_ARBURST(S1_ARBURST), .S1_ARLOCK(S1_ARLOCK), .S1_ARCACHE(S1_ARCACHE), .S1_ARPROT(S1_ARPROT), .S1_ARQOS(S1_ARQOS), .S1_ARVALID(S1_ARVALID), .S1_ARREADY(S1_ARREADY),
        .S1_RID(S1_RID), .S1_RDATA(S1_RDATA), .S1_RRESP(S1_RRESP), .S1_RLAST(S1_RLAST), .S1_RVALID(S1_RVALID), .S1_RREADY(S1_RREADY),
        
        .S2_AWID(S2_AWID), .S2_AWADDR(S2_AWADDR), .S2_AWLEN(S2_AWLEN), .S2_AWSIZE(S2_AWSIZE), .S2_AWBURST(S2_AWBURST), .S2_AWLOCK(S2_AWLOCK), .S2_AWCACHE(S2_AWCACHE), .S2_AWPROT(S2_AWPROT), .S2_AWQOS(S2_AWQOS), .S2_AWVALID(S2_AWVALID), .S2_AWREADY(S2_AWREADY),
        .S2_WDATA(S2_WDATA), .S2_WSTRB(S2_WSTRB), .S2_WLAST(S2_WLAST), .S2_WVALID(S2_WVALID), .S2_WREADY(S2_WREADY),
        .S2_BID(S2_BID), .S2_BRESP(S2_BRESP), .S2_BVALID(S2_BVALID), .S2_BREADY(S2_BREADY),
        .S2_ARID(S2_ARID), .S2_ARADDR(S2_ARADDR), .S2_ARLEN(S2_ARLEN), .S2_ARSIZE(S2_ARSIZE), .S2_ARBURST(S2_ARBURST), .S2_ARLOCK(S2_ARLOCK), .S2_ARCACHE(S2_ARCACHE), .S2_ARPROT(S2_ARPROT), .S2_ARQOS(S2_ARQOS), .S2_ARVALID(S2_ARVALID), .S2_ARREADY(S2_ARREADY),
        .S2_RID(S2_RID), .S2_RDATA(S2_RDATA), .S2_RRESP(S2_RRESP), .S2_RLAST(S2_RLAST), .S2_RVALID(S2_RVALID), .S2_RREADY(S2_RREADY),
        
        .S3_AWID(S3_AWID), .S3_AWADDR(S3_AWADDR), .S3_AWLEN(S3_AWLEN), .S3_AWSIZE(S3_AWSIZE), .S3_AWBURST(S3_AWBURST), .S3_AWLOCK(S3_AWLOCK), .S3_AWCACHE(S3_AWCACHE), .S3_AWPROT(S3_AWPROT), .S3_AWQOS(S3_AWQOS), .S3_AWVALID(S3_AWVALID), .S3_AWREADY(S3_AWREADY),
        .S3_WDATA(S3_WDATA), .S3_WSTRB(S3_WSTRB), .S3_WLAST(S3_WLAST), .S3_WVALID(S3_WVALID), .S3_WREADY(S3_WREADY),
        .S3_BID(S3_BID), .S3_BRESP(S3_BRESP), .S3_BVALID(S3_BVALID), .S3_BREADY(S3_BREADY),
        .S3_ARID(S3_ARID), .S3_ARADDR(S3_ARADDR), .S3_ARLEN(S3_ARLEN), .S3_ARSIZE(S3_ARSIZE), .S3_ARBURST(S3_ARBURST), .S3_ARLOCK(S3_ARLOCK), .S3_ARCACHE(S3_ARCACHE), .S3_ARPROT(S3_ARPROT), .S3_ARQOS(S3_ARQOS), .S3_ARVALID(S3_ARVALID), .S3_ARREADY(S3_ARREADY),
        .S3_RID(S3_RID), .S3_RDATA(S3_RDATA), .S3_RRESP(S3_RRESP), .S3_RLAST(S3_RLAST), .S3_RVALID(S3_RVALID), .S3_RREADY(S3_RREADY),
        
        .S4_AWID(S4_AWID), .S4_AWADDR(S4_AWADDR), .S4_AWLEN(S4_AWLEN), .S4_AWSIZE(S4_AWSIZE), .S4_AWBURST(S4_AWBURST), .S4_AWLOCK(S4_AWLOCK), .S4_AWCACHE(S4_AWCACHE), .S4_AWPROT(S4_AWPROT), .S4_AWQOS(S4_AWQOS), .S4_AWVALID(S4_AWVALID), .S4_AWREADY(S4_AWREADY),
        .S4_WDATA(S4_WDATA), .S4_WSTRB(S4_WSTRB), .S4_WLAST(S4_WLAST), .S4_WVALID(S4_WVALID), .S4_WREADY(S4_WREADY),
        .S4_BID(S4_BID), .S4_BRESP(S4_BRESP), .S4_BVALID(S4_BVALID), .S4_BREADY(S4_BREADY),
        .S4_ARID(S4_ARID), .S4_ARADDR(S4_ARADDR), .S4_ARLEN(S4_ARLEN), .S4_ARSIZE(S4_ARSIZE), .S4_ARBURST(S4_ARBURST), .S4_ARLOCK(S4_ARLOCK), .S4_ARCACHE(S4_ARCACHE), .S4_ARPROT(S4_ARPROT), .S4_ARQOS(S4_ARQOS), .S4_ARVALID(S4_ARVALID), .S4_ARREADY(S4_ARREADY),
        .S4_RID(S4_RID), .S4_RDATA(S4_RDATA), .S4_RRESP(S4_RRESP), .S4_RLAST(S4_RLAST), .S4_RVALID(S4_RVALID), .S4_RREADY(S4_RREADY),
        
        .S5_AWID(S5_AWID), .S5_AWADDR(S5_AWADDR), .S5_AWLEN(S5_AWLEN), .S5_AWSIZE(S5_AWSIZE), .S5_AWBURST(S5_AWBURST), .S5_AWLOCK(S5_AWLOCK), .S5_AWCACHE(S5_AWCACHE), .S5_AWPROT(S5_AWPROT), .S5_AWQOS(S5_AWQOS), .S5_AWVALID(S5_AWVALID), .S5_AWREADY(S5_AWREADY),
        .S5_WDATA(S5_WDATA), .S5_WSTRB(S5_WSTRB), .S5_WLAST(S5_WLAST), .S5_WVALID(S5_WVALID), .S5_WREADY(S5_WREADY),
        .S5_BID(S5_BID), .S5_BRESP(S5_BRESP), .S5_BVALID(S5_BVALID), .S5_BREADY(S5_BREADY),
        .S5_ARID(S5_ARID), .S5_ARADDR(S5_ARADDR), .S5_ARLEN(S5_ARLEN), .S5_ARSIZE(S5_ARSIZE), .S5_ARBURST(S5_ARBURST), .S5_ARLOCK(S5_ARLOCK), .S5_ARCACHE(S5_ARCACHE), .S5_ARPROT(S5_ARPROT), .S5_ARQOS(S5_ARQOS), .S5_ARVALID(S5_ARVALID), .S5_ARREADY(S5_ARREADY),
        .S5_RID(S5_RID), .S5_RDATA(S5_RDATA), .S5_RRESP(S5_RRESP), .S5_RLAST(S5_RLAST), .S5_RVALID(S5_RVALID), .S5_RREADY(S5_RREADY),
        
        .S6_AWID(S6_AWID), .S6_AWADDR(S6_AWADDR), .S6_AWLEN(S6_AWLEN), .S6_AWSIZE(S6_AWSIZE), .S6_AWBURST(S6_AWBURST), .S6_AWLOCK(S6_AWLOCK), .S6_AWCACHE(S6_AWCACHE), .S6_AWPROT(S6_AWPROT), .S6_AWQOS(S6_AWQOS), .S6_AWVALID(S6_AWVALID), .S6_AWREADY(S6_AWREADY),
        .S6_WDATA(S6_WDATA), .S6_WSTRB(S6_WSTRB), .S6_WLAST(S6_WLAST), .S6_WVALID(S6_WVALID), .S6_WREADY(S6_WREADY),
        .S6_BID(S6_BID), .S6_BRESP(S6_BRESP), .S6_BVALID(S6_BVALID), .S6_BREADY(S6_BREADY),
        .S6_ARID(S6_ARID), .S6_ARADDR(S6_ARADDR), .S6_ARLEN(S6_ARLEN), .S6_ARSIZE(S6_ARSIZE), .S6_ARBURST(S6_ARBURST), .S6_ARLOCK(S6_ARLOCK), .S6_ARCACHE(S6_ARCACHE), .S6_ARPROT(S6_ARPROT), .S6_ARQOS(S6_ARQOS), .S6_ARVALID(S6_ARVALID), .S6_ARREADY(S6_ARREADY),
        .S6_RID(S6_RID), .S6_RDATA(S6_RDATA), .S6_RRESP(S6_RRESP), .S6_RLAST(S6_RLAST), .S6_RVALID(S6_RVALID), .S6_RREADY(S6_RREADY),
        
        .S7_AWID(S7_AWID), .S7_AWADDR(S7_AWADDR), .S7_AWLEN(S7_AWLEN), .S7_AWSIZE(S7_AWSIZE), .S7_AWBURST(S7_AWBURST), .S7_AWLOCK(S7_AWLOCK), .S7_AWCACHE(S7_AWCACHE), .S7_AWPROT(S7_AWPROT), .S7_AWQOS(S7_AWQOS), .S7_AWVALID(S7_AWVALID), .S7_AWREADY(S7_AWREADY),
        .S7_WDATA(S7_WDATA), .S7_WSTRB(S7_WSTRB), .S7_WLAST(S7_WLAST), .S7_WVALID(S7_WVALID), .S7_WREADY(S7_WREADY),
        .S7_BID(S7_BID), .S7_BRESP(S7_BRESP), .S7_BVALID(S7_BVALID), .S7_BREADY(S7_BREADY),
        .S7_ARID(S7_ARID), .S7_ARADDR(S7_ARADDR), .S7_ARLEN(S7_ARLEN), .S7_ARSIZE(S7_ARSIZE), .S7_ARBURST(S7_ARBURST), .S7_ARLOCK(S7_ARLOCK), .S7_ARCACHE(S7_ARCACHE), .S7_ARPROT(S7_ARPROT), .S7_ARQOS(S7_ARQOS), .S7_ARVALID(S7_ARVALID), .S7_ARREADY(S7_ARREADY),
        .S7_RID(S7_RID), .S7_RDATA(S7_RDATA), .S7_RRESP(S7_RRESP), .S7_RLAST(S7_RLAST), .S7_RVALID(S7_RVALID), .S7_RREADY(S7_RREADY),
        
        .S8_AWID(S8_AWID), .S8_AWADDR(S8_AWADDR), .S8_AWLEN(S8_AWLEN), .S8_AWSIZE(S8_AWSIZE), .S8_AWBURST(S8_AWBURST), .S8_AWLOCK(S8_AWLOCK), .S8_AWCACHE(S8_AWCACHE), .S8_AWPROT(S8_AWPROT), .S8_AWQOS(S8_AWQOS), .S8_AWVALID(S8_AWVALID), .S8_AWREADY(S8_AWREADY),
        .S8_WDATA(S8_WDATA), .S8_WSTRB(S8_WSTRB), .S8_WLAST(S8_WLAST), .S8_WVALID(S8_WVALID), .S8_WREADY(S8_WREADY),
        .S8_BID(S8_BID), .S8_BRESP(S8_BRESP), .S8_BVALID(S8_BVALID), .S8_BREADY(S8_BREADY),
        .S8_ARID(S8_ARID), .S8_ARADDR(S8_ARADDR), .S8_ARLEN(S8_ARLEN), .S8_ARSIZE(S8_ARSIZE), .S8_ARBURST(S8_ARBURST), .S8_ARLOCK(S8_ARLOCK), .S8_ARCACHE(S8_ARCACHE), .S8_ARPROT(S8_ARPROT), .S8_ARQOS(S8_ARQOS), .S8_ARVALID(S8_ARVALID), .S8_ARREADY(S8_ARREADY),
        .S8_RID(S8_RID), .S8_RDATA(S8_RDATA), .S8_RRESP(S8_RRESP), .S8_RLAST(S8_RLAST), .S8_RVALID(S8_RVALID), .S8_RREADY(S8_RREADY),

        .S9_AWID(S9_AWID), .S9_AWADDR(S9_AWADDR), .S9_AWLEN(S9_AWLEN), .S9_AWSIZE(S9_AWSIZE), .S9_AWBURST(S9_AWBURST), .S9_AWLOCK(S9_AWLOCK), .S9_AWCACHE(S9_AWCACHE), .S9_AWPROT(S9_AWPROT), .S9_AWQOS(S9_AWQOS), .S9_AWVALID(S9_AWVALID), .S9_AWREADY(S9_AWREADY),
        .S9_WDATA(S9_WDATA), .S9_WSTRB(S9_WSTRB), .S9_WLAST(S9_WLAST), .S9_WVALID(S9_WVALID), .S9_WREADY(S9_WREADY),
        .S9_BID(S9_BID), .S9_BRESP(S9_BRESP), .S9_BVALID(S9_BVALID), .S9_BREADY(S9_BREADY),
        .S9_ARID(S9_ARID), .S9_ARADDR(S9_ARADDR), .S9_ARLEN(S9_ARLEN), .S9_ARSIZE(S9_ARSIZE), .S9_ARBURST(S9_ARBURST), .S9_ARLOCK(S9_ARLOCK), .S9_ARCACHE(S9_ARCACHE), .S9_ARPROT(S9_ARPROT), .S9_ARQOS(S9_ARQOS), .S9_ARVALID(S9_ARVALID), .S9_ARREADY(S9_ARREADY),
        .S9_RID(S9_RID), .S9_RDATA(S9_RDATA), .S9_RRESP(S9_RRESP), .S9_RLAST(S9_RLAST), .S9_RVALID(S9_RVALID), .S9_RREADY(S9_RREADY),

        .S10_AWID(S10_AWID), .S10_AWADDR(S10_AWADDR), .S10_AWLEN(S10_AWLEN), .S10_AWSIZE(S10_AWSIZE), .S10_AWBURST(S10_AWBURST), .S10_AWLOCK(S10_AWLOCK), .S10_AWCACHE(S10_AWCACHE), .S10_AWPROT(S10_AWPROT), .S10_AWQOS(S10_AWQOS), .S10_AWVALID(S10_AWVALID), .S10_AWREADY(S10_AWREADY),
        .S10_WDATA(S10_WDATA), .S10_WSTRB(S10_WSTRB), .S10_WLAST(S10_WLAST), .S10_WVALID(S10_WVALID), .S10_WREADY(S10_WREADY),
        .S10_BID(S10_BID), .S10_BRESP(S10_BRESP), .S10_BVALID(S10_BVALID), .S10_BREADY(S10_BREADY),
        .S10_ARID(S10_ARID), .S10_ARADDR(S10_ARADDR), .S10_ARLEN(S10_ARLEN), .S10_ARSIZE(S10_ARSIZE), .S10_ARBURST(S10_ARBURST), .S10_ARLOCK(S10_ARLOCK), .S10_ARCACHE(S10_ARCACHE), .S10_ARPROT(S10_ARPROT), .S10_ARQOS(S10_ARQOS), .S10_ARVALID(S10_ARVALID), .S10_ARREADY(S10_ARREADY),
        .S10_RID(S10_RID), .S10_RDATA(S10_RDATA), .S10_RRESP(S10_RRESP), .S10_RLAST(S10_RLAST), .S10_RVALID(S10_RVALID), .S10_RREADY(S10_RREADY),

        .S11_AWID(S11_AWID), .S11_AWADDR(S11_AWADDR), .S11_AWLEN(S11_AWLEN), .S11_AWSIZE(S11_AWSIZE), .S11_AWBURST(S11_AWBURST), .S11_AWLOCK(S11_AWLOCK), .S11_AWCACHE(S11_AWCACHE), .S11_AWPROT(S11_AWPROT), .S11_AWQOS(S11_AWQOS), .S11_AWVALID(S11_AWVALID), .S11_AWREADY(S11_AWREADY),
        .S11_WDATA(S11_WDATA), .S11_WSTRB(S11_WSTRB), .S11_WLAST(S11_WLAST), .S11_WVALID(S11_WVALID), .S11_WREADY(S11_WREADY),
        .S11_BID(S11_BID), .S11_BRESP(S11_BRESP), .S11_BVALID(S11_BVALID), .S11_BREADY(S11_BREADY),
        .S11_ARID(S11_ARID), .S11_ARADDR(S11_ARADDR), .S11_ARLEN(S11_ARLEN), .S11_ARSIZE(S11_ARSIZE), .S11_ARBURST(S11_ARBURST), .S11_ARLOCK(S11_ARLOCK), .S11_ARCACHE(S11_ARCACHE), .S11_ARPROT(S11_ARPROT), .S11_ARQOS(S11_ARQOS), .S11_ARVALID(S11_ARVALID), .S11_ARREADY(S11_ARREADY),
        .S11_RID(S11_RID), .S11_RDATA(S11_RDATA), .S11_RRESP(S11_RRESP), .S11_RLAST(S11_RLAST), .S11_RVALID(S11_RVALID), .S11_RREADY(S11_RREADY),

        .S12_AWID(S12_AWID), .S12_AWADDR(S12_AWADDR), .S12_AWLEN(S12_AWLEN), .S12_AWSIZE(S12_AWSIZE), .S12_AWBURST(S12_AWBURST), .S12_AWLOCK(S12_AWLOCK), .S12_AWCACHE(S12_AWCACHE), .S12_AWPROT(S12_AWPROT), .S12_AWQOS(S12_AWQOS), .S12_AWVALID(S12_AWVALID), .S12_AWREADY(S12_AWREADY),
        .S12_WDATA(S12_WDATA), .S12_WSTRB(S12_WSTRB), .S12_WLAST(S12_WLAST), .S12_WVALID(S12_WVALID), .S12_WREADY(S12_WREADY),
        .S12_BID(S12_BID), .S12_BRESP(S12_BRESP), .S12_BVALID(S12_BVALID), .S12_BREADY(S12_BREADY),
        .S12_ARID(S12_ARID), .S12_ARADDR(S12_ARADDR), .S12_ARLEN(S12_ARLEN), .S12_ARSIZE(S12_ARSIZE), .S12_ARBURST(S12_ARBURST), .S12_ARLOCK(S12_ARLOCK), .S12_ARCACHE(S12_ARCACHE), .S12_ARPROT(S12_ARPROT), .S12_ARQOS(S12_ARQOS), .S12_ARVALID(S12_ARVALID), .S12_ARREADY(S12_ARREADY),
        .S12_RID(S12_RID), .S12_RDATA(S12_RDATA), .S12_RRESP(S12_RRESP), .S12_RLAST(S12_RLAST), .S12_RVALID(S12_RVALID), .S12_RREADY(S12_RREADY),

        .S13_AWID(S13_AWID), .S13_AWADDR(S13_AWADDR), .S13_AWLEN(S13_AWLEN), .S13_AWSIZE(S13_AWSIZE), .S13_AWBURST(S13_AWBURST), .S13_AWLOCK(S13_AWLOCK), .S13_AWCACHE(S13_AWCACHE), .S13_AWPROT(S13_AWPROT), .S13_AWQOS(S13_AWQOS), .S13_AWVALID(S13_AWVALID), .S13_AWREADY(S13_AWREADY),
        .S13_WDATA(S13_WDATA), .S13_WSTRB(S13_WSTRB), .S13_WLAST(S13_WLAST), .S13_WVALID(S13_WVALID), .S13_WREADY(S13_WREADY),
        .S13_BID(S13_BID), .S13_BRESP(S13_BRESP), .S13_BVALID(S13_BVALID), .S13_BREADY(S13_BREADY),
        .S13_ARID(S13_ARID), .S13_ARADDR(S13_ARADDR), .S13_ARLEN(S13_ARLEN), .S13_ARSIZE(S13_ARSIZE), .S13_ARBURST(S13_ARBURST), .S13_ARLOCK(S13_ARLOCK), .S13_ARCACHE(S13_ARCACHE), .S13_ARPROT(S13_ARPROT), .S13_ARQOS(S13_ARQOS), .S13_ARVALID(S13_ARVALID), .S13_ARREADY(S13_ARREADY),
        .S13_RID(S13_RID), .S13_RDATA(S13_RDATA), .S13_RRESP(S13_RRESP), .S13_RLAST(S13_RLAST), .S13_RVALID(S13_RVALID), .S13_RREADY(S13_RREADY),
        .S14_AWID(S14_AWID), .S14_AWADDR(S14_AWADDR), .S14_AWLEN(S14_AWLEN), .S14_AWSIZE(S14_AWSIZE), .S14_AWBURST(S14_AWBURST), .S14_AWLOCK(S14_AWLOCK), .S14_AWCACHE(S14_AWCACHE), .S14_AWPROT(S14_AWPROT), .S14_AWQOS(S14_AWQOS), .S14_AWVALID(S14_AWVALID), .S14_AWREADY(S14_AWREADY),
        .S14_WDATA(S14_WDATA), .S14_WSTRB(S14_WSTRB), .S14_WLAST(S14_WLAST), .S14_WVALID(S14_WVALID), .S14_WREADY(S14_WREADY),
        .S14_BID(S14_BID), .S14_BRESP(S14_BRESP), .S14_BVALID(S14_BVALID), .S14_BREADY(S14_BREADY),
        .S14_ARID(S14_ARID), .S14_ARADDR(S14_ARADDR), .S14_ARLEN(S14_ARLEN), .S14_ARSIZE(S14_ARSIZE), .S14_ARBURST(S14_ARBURST), .S14_ARLOCK(S14_ARLOCK), .S14_ARCACHE(S14_ARCACHE), .S14_ARPROT(S14_ARPROT), .S14_ARQOS(S14_ARQOS), .S14_ARVALID(S14_ARVALID), .S14_ARREADY(S14_ARREADY),
        .S14_RID(S14_RID), .S14_RDATA(S14_RDATA), .S14_RRESP(S14_RRESP), .S14_RLAST(S14_RLAST), .S14_RVALID(S14_RVALID), .S14_RREADY(S14_RREADY)

    );

    // =========================================================================
    // External SDRAM Memory Subsystem (Slave 7)
    // =========================================================================
    // Connects the high-capacity off-chip SDR SDRAM device to the AXI4 bus
    // using an intermediate bridge that translates burst read/write transfers
    // into low-level command cycles (ACTIVATE, READ, WRITE, PRECHARGE, REFRESH).
    // =========================================================================
    axi4_sdram_bridge #(.ID_WIDTH(ID_WIDTH)) u_sdram_bridge (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S7_AWID), .S_AWADDR(S7_AWADDR), .S_AWLEN(S7_AWLEN), .S_AWVALID(S7_AWVALID), .S_AWREADY(S7_AWREADY),
        .S_WDATA(S7_WDATA), .S_WSTRB(S7_WSTRB), .S_WLAST(S7_WLAST), .S_WVALID(S7_WVALID), .S_WREADY(S7_WREADY),
        .S_BID(S7_BID), .S_BRESP(S7_BRESP), .S_BVALID(S7_BVALID), .S_BREADY(S7_BREADY),
        .S_ARID(S7_ARID), .S_ARADDR(S7_ARADDR), .S_ARLEN(S7_ARLEN), .S_ARVALID(S7_ARVALID), .S_ARREADY(S7_ARREADY),
        .S_RID(S7_RID), .S_RDATA(S7_RDATA), .S_RRESP(S7_RRESP), .S_RLAST(S7_RLAST), .S_RVALID(S7_RVALID), .S_RREADY(S7_RREADY),
        
        .req_valid(sdram_req_valid), .req_rw(sdram_req_rw), .req_addr(sdram_req_addr), .req_burst_len(sdram_req_burst_len),
        .req_wdata(sdram_req_wdata), .req_wstrb(sdram_req_wstrb),
        .req_ready(sdram_req_ready), .req_wready(sdram_req_wready),
        .resp_valid(sdram_resp_valid), .resp_rdata(sdram_resp_rdata), .resp_last(sdram_resp_last)
    );

    // =========================================================================
    // Standard I/O Peripheral Slaves (Slaves 1-6)
    // =========================================================================
    // S1: 32-bit Bidirectional GPIO Controller with Tri-State Output Enable
    // S2: Full-Duplex 16550-Compatible UART Controller with TX/RX FIFOs
    // S3: 64-bit Real-Time Counter & Periodic Timer with Maskable Interrupt
    // S4: 4x4 INT8 Systolic Array Neural Processing Unit (NPU) Control
    // S5: 8-Digit Hexadecimal 7-Segment Display Subsystem Driver
    // S6: Full-Speed USB Host Controller with Packet Engine & Dual Master Port
    // =========================================================================
    axi4_gpio_slave #(.ID_WIDTH(ID_WIDTH), .WIDTH(32)) u_gpio (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S1_AWID), .S_AWADDR(S1_AWADDR), .S_AWLEN(S1_AWLEN), .S_AWSIZE(S1_AWSIZE), .S_AWBURST(S1_AWBURST), .S_AWLOCK(S1_AWLOCK), .S_AWCACHE(S1_AWCACHE), .S_AWPROT(S1_AWPROT), .S_AWQOS(S1_AWQOS), .S_AWVALID(S1_AWVALID), .S_AWREADY(S1_AWREADY),
        .S_WDATA(S1_WDATA), .S_WSTRB(S1_WSTRB), .S_WLAST(S1_WLAST), .S_WVALID(S1_WVALID), .S_WREADY(S1_WREADY),
        .S_BID(S1_BID), .S_BRESP(S1_BRESP), .S_BVALID(S1_BVALID), .S_BREADY(S1_BREADY),
        .S_ARID(S1_ARID), .S_ARADDR(S1_ARADDR), .S_ARLEN(S1_ARLEN), .S_ARSIZE(S1_ARSIZE), .S_ARBURST(S1_ARBURST), .S_ARLOCK(S1_ARLOCK), .S_ARCACHE(S1_ARCACHE), .S_ARPROT(S1_ARPROT), .S_ARQOS(S1_ARQOS), .S_ARVALID(S1_ARVALID), .S_ARREADY(S1_ARREADY),
        .S_RID(S1_RID), .S_RDATA(S1_RDATA), .S_RRESP(S1_RRESP), .S_RLAST(S1_RLAST), .S_RVALID(S1_RVALID), .S_RREADY(S1_RREADY),
        .gpio_oe(gpio_oe), .gpio_out(gpio_out), .gpio_in(gpio_in)
    );

    axi4_uart_slave #(.ID_WIDTH(ID_WIDTH), .CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) u_uart (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S2_AWID), .S_AWADDR(S2_AWADDR), .S_AWLEN(S2_AWLEN), .S_AWSIZE(S2_AWSIZE), .S_AWBURST(S2_AWBURST), .S_AWLOCK(S2_AWLOCK), .S_AWCACHE(S2_AWCACHE), .S_AWPROT(S2_AWPROT), .S_AWQOS(S2_AWQOS), .S_AWVALID(S2_AWVALID), .S_AWREADY(S2_AWREADY),
        .S_WDATA(S2_WDATA), .S_WSTRB(S2_WSTRB), .S_WLAST(S2_WLAST), .S_WVALID(S2_WVALID), .S_WREADY(S2_WREADY),
        .S_BID(S2_BID), .S_BRESP(S2_BRESP), .S_BVALID(S2_BVALID), .S_BREADY(S2_BREADY),
        .S_ARID(S2_ARID), .S_ARADDR(S2_ARADDR), .S_ARLEN(S2_ARLEN), .S_ARSIZE(S2_ARSIZE), .S_ARBURST(S2_ARBURST), .S_ARLOCK(S2_ARLOCK), .S_ARCACHE(S2_ARCACHE), .S_ARPROT(S2_ARPROT), .S_ARQOS(S2_ARQOS), .S_ARVALID(S2_ARVALID), .S_ARREADY(S2_ARREADY),
        .S_RID(S2_RID), .S_RDATA(S2_RDATA), .S_RRESP(S2_RRESP), .S_RLAST(S2_RLAST), .S_RVALID(S2_RVALID), .S_RREADY(S2_RREADY),
        .uart_tx(uart_tx), .uart_rx(uart_rx), .irq(uart_irq)
    );

    axi4_timer_slave #(.ID_WIDTH(ID_WIDTH)) u_timer (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S3_AWID), .S_AWADDR(S3_AWADDR), .S_AWLEN(S3_AWLEN), .S_AWSIZE(S3_AWSIZE), .S_AWBURST(S3_AWBURST), .S_AWLOCK(S3_AWLOCK), .S_AWCACHE(S3_AWCACHE), .S_AWPROT(S3_AWPROT), .S_AWQOS(S3_AWQOS), .S_AWVALID(S3_AWVALID), .S_AWREADY(S3_AWREADY),
        .S_WDATA(S3_WDATA), .S_WSTRB(S3_WSTRB), .S_WLAST(S3_WLAST), .S_WVALID(S3_WVALID), .S_WREADY(S3_WREADY),
        .S_BID(S3_BID), .S_BRESP(S3_BRESP), .S_BVALID(S3_BVALID), .S_BREADY(S3_BREADY),
        .S_ARID(S3_ARID), .S_ARADDR(S3_ARADDR), .S_ARLEN(S3_ARLEN), .S_ARSIZE(S3_ARSIZE), .S_ARBURST(S3_ARBURST), .S_ARLOCK(S3_ARLOCK), .S_ARCACHE(S3_ARCACHE), .S_ARPROT(S3_ARPROT), .S_ARQOS(S3_ARQOS), .S_ARVALID(S3_ARVALID), .S_ARREADY(S3_ARREADY),
        .S_RID(S3_RID), .S_RDATA(S3_RDATA), .S_RRESP(S3_RRESP), .S_RLAST(S3_RLAST), .S_RVALID(S3_RVALID), .S_RREADY(S3_RREADY),
        .irq(timer_irq),
        .src_uart_irq(uart_irq), .src_npu_irq(npu_irq), .src_dma_irq(dma_irq),
        .ext_irq(ext_irq_agg)
    );

    // FIX (Dec 2026): DATA_WIDTH was left at the slave's old default of 32, which
    // built 32x32-bit multipliers and a 4-words-per-row buffer layout that did
    // not match soc.h / npu.c (INT8, 1 word per row). INT8 is the contract.
    // Build option (Dec 2026): `define NRV_NPU_V2 (e.g. iverilog -DNRV_NPU_V2, or
    // Quartus "Verilog HDL Input > Macros") replaces the legacy 4x4 NPU in slot 4
    // with the confidence/energy-adaptive VMM of rtl/npu_v2 (same 4 KB window,
    // same port list; register map in rtl/npu_v2/nrv_vmm_regs.h, driver
    // sdk/drivers/vmm.c). Its irq is a level (STATUS.DONE & CTRL.IRQ_EN).
`ifdef NRV_NPU_V2
    nrv_vmm_axi4 #(.ID_WIDTH(ID_WIDTH), .N(4), .WMEM_BYTES(1024), .XMEM_BYTES(1024)) u_npu (
`else
    axi4_npu_slave #(.ID_WIDTH(ID_WIDTH), .ARRAY_SIZE(4), .DATA_WIDTH(8), .ACCUM_WIDTH(32)) u_npu (
`endif
        .clk(clk_npu), .rst_n(rst_n),
        .S_AWID(S4_AWID), .S_AWADDR(S4_AWADDR), .S_AWLEN(S4_AWLEN), .S_AWSIZE(S4_AWSIZE), .S_AWBURST(S4_AWBURST), .S_AWLOCK(S4_AWLOCK), .S_AWCACHE(S4_AWCACHE), .S_AWPROT(S4_AWPROT), .S_AWQOS(S4_AWQOS), .S_AWVALID(S4_AWVALID), .S_AWREADY(S4_AWREADY),
        .S_WDATA(S4_WDATA), .S_WSTRB(S4_WSTRB), .S_WLAST(S4_WLAST), .S_WVALID(S4_WVALID), .S_WREADY(S4_WREADY),
        .S_BID(S4_BID), .S_BRESP(S4_BRESP), .S_BVALID(S4_BVALID), .S_BREADY(S4_BREADY),
        .S_ARID(S4_ARID), .S_ARADDR(S4_ARADDR), .S_ARLEN(S4_ARLEN), .S_ARSIZE(S4_ARSIZE), .S_ARBURST(S4_ARBURST), .S_ARLOCK(S4_ARLOCK), .S_ARCACHE(S4_ARCACHE), .S_ARPROT(S4_ARPROT), .S_ARQOS(S4_ARQOS), .S_ARVALID(S4_ARVALID), .S_ARREADY(S4_ARREADY),
        .S_RID(S4_RID), .S_RDATA(S4_RDATA), .S_RRESP(S4_RRESP), .S_RLAST(S4_RLAST), .S_RVALID(S4_RVALID), .S_RREADY(S4_RREADY),
        .irq(npu_irq)
    );

    axi4_seg7_slave #(.ID_WIDTH(ID_WIDTH)) u_seg7 (
        .clk(clk_seg7), .rst_n(rst_n),
        .S_AWID(S5_AWID), .S_AWADDR(S5_AWADDR), .S_AWLEN(S5_AWLEN), .S_AWSIZE(S5_AWSIZE), .S_AWBURST(S5_AWBURST), .S_AWLOCK(S5_AWLOCK), .S_AWCACHE(S5_AWCACHE), .S_AWPROT(S5_AWPROT), .S_AWQOS(S5_AWQOS), .S_AWVALID(S5_AWVALID), .S_AWREADY(S5_AWREADY),
        .S_WDATA(S5_WDATA), .S_WSTRB(S5_WSTRB), .S_WLAST(S5_WLAST), .S_WVALID(S5_WVALID), .S_WREADY(S5_WREADY),
        .S_BID(S5_BID), .S_BRESP(S5_BRESP), .S_BVALID(S5_BVALID), .S_BREADY(S5_BREADY),
        .S_ARID(S5_ARID), .S_ARADDR(S5_ARADDR), .S_ARLEN(S5_ARLEN), .S_ARSIZE(S5_ARSIZE), .S_ARBURST(S5_ARBURST), .S_ARLOCK(S5_ARLOCK), .S_ARCACHE(S5_ARCACHE), .S_ARPROT(S5_ARPROT), .S_ARQOS(S5_ARQOS), .S_ARVALID(S5_ARVALID), .S_ARREADY(S5_ARREADY),
        .S_RID(S5_RID), .S_RDATA(S5_RDATA), .S_RRESP(S5_RRESP), .S_RLAST(S5_RLAST), .S_RVALID(S5_RVALID), .S_RREADY(S5_RREADY),
        .hex0(hex0), .hex1(hex1), .hex2(hex2), .hex3(hex3), .hex4(hex4), .hex5(hex5), .hex6(hex6), .hex7(hex7)
    );

    // -------------------------------------------------------------------------
    // S14: Power-management unit (0x8000_5000) - clock enables, duty-cycle
    // counters, ENERGY_LEVEL / POLICY for the always-on application (Dec 2026)
    // -------------------------------------------------------------------------
    wire [2:0] blk_activity;
    assign blk_activity[0] = S4_AWVALID | S4_WVALID | S4_ARVALID | S4_BVALID | S4_RVALID;
    assign blk_activity[1] = S13_AWVALID | S13_WVALID | S13_ARVALID | S13_BVALID | S13_RVALID |
                             DMA_AWVALID | DMA_WVALID | DMA_ARVALID | DMA_BVALID | DMA_RVALID |
                             npu_start_trigger;
    assign blk_activity[2] = S5_AWVALID | S5_WVALID | S5_ARVALID | S5_BVALID | S5_RVALID;
    axi4_pmu_slave #(.ID_WIDTH(ID_WIDTH)) u_pmu (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S14_AWID), .S_AWADDR(S14_AWADDR), .S_AWLEN(S14_AWLEN), .S_AWSIZE(S14_AWSIZE), .S_AWBURST(S14_AWBURST), .S_AWLOCK(S14_AWLOCK), .S_AWCACHE(S14_AWCACHE), .S_AWPROT(S14_AWPROT), .S_AWQOS(S14_AWQOS), .S_AWVALID(S14_AWVALID), .S_AWREADY(S14_AWREADY),
        .S_WDATA(S14_WDATA), .S_WSTRB(S14_WSTRB), .S_WLAST(S14_WLAST), .S_WVALID(S14_WVALID), .S_WREADY(S14_WREADY),
        .S_BID(S14_BID), .S_BRESP(S14_BRESP), .S_BVALID(S14_BVALID), .S_BREADY(S14_BREADY),
        .S_ARID(S14_ARID), .S_ARADDR(S14_ARADDR), .S_ARLEN(S14_ARLEN), .S_ARSIZE(S14_ARSIZE), .S_ARBURST(S14_ARBURST), .S_ARLOCK(S14_ARLOCK), .S_ARCACHE(S14_ARCACHE), .S_ARPROT(S14_ARPROT), .S_ARQOS(S14_ARQOS), .S_ARVALID(S14_ARVALID), .S_ARREADY(S14_ARREADY),
        .S_RID(S14_RID), .S_RDATA(S14_RDATA), .S_RRESP(S14_RRESP), .S_RLAST(S14_RLAST), .S_RVALID(S14_RVALID), .S_RREADY(S14_RREADY),
        .cpu0_sleeping(cpu0_sleeping), .cpu1_sleeping(cpu1_sleeping),
        .cpu0_gated(cpu0_clk_gated), .cpu1_gated(cpu1_clk_gated),
        .blk_activity(blk_activity), .blk_clk_en(blk_clk_en), .cpu1_halt(cpu1_halt),
        .energy_level_o(), .mark_o()
    );

    wire usb_irq;
    usb_controller #(.ID_WIDTH(ID_WIDTH)) u_usb (
        .clk(clk), .rst_n(rst_n),
        // Slave port (S6)
        .S_AWID(S6_AWID), .S_AWADDR(S6_AWADDR), .S_AWLEN(S6_AWLEN), .S_AWSIZE(S6_AWSIZE), .S_AWBURST(S6_AWBURST), .S_AWLOCK(S6_AWLOCK), .S_AWCACHE(S6_AWCACHE), .S_AWPROT(S6_AWPROT), .S_AWQOS(S6_AWQOS), .S_AWVALID(S6_AWVALID), .S_AWREADY(S6_AWREADY),
        .S_WDATA(S6_WDATA), .S_WSTRB(S6_WSTRB), .S_WLAST(S6_WLAST), .S_WVALID(S6_WVALID), .S_WREADY(S6_WREADY),
        .S_BID(S6_BID), .S_BRESP(S6_BRESP), .S_BVALID(S6_BVALID), .S_BREADY(S6_BREADY),
        .S_ARID(S6_ARID), .S_ARADDR(S6_ARADDR), .S_ARLEN(S6_ARLEN), .S_ARSIZE(S6_ARSIZE), .S_ARBURST(S6_ARBURST), .S_ARLOCK(S6_ARLOCK), .S_ARCACHE(S6_ARCACHE), .S_ARPROT(S6_ARPROT), .S_ARQOS(S6_ARQOS), .S_ARVALID(S6_ARVALID), .S_ARREADY(S6_ARREADY),
        .S_RID(S6_RID), .S_RDATA(S6_RDATA), .S_RRESP(S6_RRESP), .S_RLAST(S6_RLAST), .S_RVALID(S6_RVALID), .S_RREADY(S6_RREADY),
        
        // Master port (M3)
        .M_AWID(USB_AWID), .M_AWADDR(USB_AWADDR), .M_AWLEN(USB_AWLEN), .M_AWSIZE(USB_AWSIZE), .M_AWBURST(USB_AWBURST), .M_AWLOCK(USB_AWLOCK), .M_AWCACHE(USB_AWCACHE), .M_AWPROT(USB_AWPROT), .M_AWQOS(USB_AWQOS), .M_AWVALID(USB_AWVALID), .M_AWREADY(USB_AWREADY),
        .M_WDATA(USB_WDATA), .M_WSTRB(USB_WSTRB), .M_WLAST(USB_WLAST), .M_WVALID(USB_WVALID), .M_WREADY(USB_WREADY),
        .M_BID(USB_BID), .M_BRESP(USB_BRESP), .M_BVALID(USB_BVALID), .M_BREADY(USB_BREADY),
        .M_ARID(USB_ARID), .M_ARADDR(USB_ARADDR), .M_ARLEN(USB_ARLEN), .M_ARSIZE(USB_ARSIZE), .M_ARBURST(USB_ARBURST), .M_ARLOCK(USB_ARLOCK), .M_ARCACHE(USB_ARCACHE), .M_ARPROT(USB_ARPROT), .M_ARQOS(USB_ARQOS), .M_ARVALID(USB_ARVALID), .M_ARREADY(USB_ARREADY),
        .M_RID(USB_RID), .M_RDATA(USB_RDATA), .M_RRESP(USB_RRESP), .M_RLAST(USB_RLAST), .M_RVALID(USB_RVALID), .M_RREADY(USB_RREADY),
        
        .irq(usb_irq),
        .usb_dp_tx(), .usb_dn_tx(), .usb_tx_en(), .usb_dp_rx(1'b0), .usb_dn_rx(1'b0)
    );

    // NOTE: the SDRAM pins are NOT brought out of soc_top_pipeline/fpga_top yet,
    // so S7 (0x4000_0000) has no memory behind it on the board.
    sdram_controller #(.CLK_FREQ(CLK_FREQ)) u_sdram_controller (
        .clk(clk), .rst_n(rst_n),
        .req_valid(sdram_req_valid), .req_rw(sdram_req_rw), .req_addr(sdram_req_addr), .req_burst_len(sdram_req_burst_len),
        .req_wdata(sdram_req_wdata), .req_wstrb(sdram_req_wstrb),
        .req_ready(sdram_req_ready), .req_wready(sdram_req_wready),
        .resp_valid(sdram_resp_valid), .resp_rdata(sdram_resp_rdata), .resp_last(sdram_resp_last),
        .sdram_cke(), .sdram_cs_n(), .sdram_ras_n(), .sdram_cas_n(),
        .sdram_we_n(), .sdram_ba(), .sdram_addr(), .sdram_dqm(), .sdram_dq()
    );

    // =========================================================================
    // Expansion Peripheral & High-Capacity Cache Stubs (Slaves 8-12)
    // =========================================================================
    // ALL FIVE ARE STUBS: they complete AXI handshakes and return 0xDEADBEEF.
    // S8:  Level-2 MESI Cache Controller Stub       (0x9000_0000 - 0x9FFF_FFFF)
    // S9:  SD/MMC Stub                              (0xA000_0000 - 0xA000_0FFF)
    // S10: Ethernet MAC Stub                        (0xB000_0000 - 0xB000_0FFF)
    // S11: SPI / QSPI Stub                          (0xC000_0000 - 0xC000_0FFF)
    // S12: MIPI CSI-2 RX Stub                       (0xD000_0000 - 0xD000_0FFF)
    // =========================================================================
    wire sd_irq, eth_irq, spi_irq, mipi_irq, l2_irq;
    
    sd_mmc_controller #(.ID_WIDTH(ID_WIDTH)) u_sd (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S9_AWID), .S_AWADDR(S9_AWADDR), .S_AWLEN(S9_AWLEN), .S_AWSIZE(S9_AWSIZE), .S_AWBURST(S9_AWBURST), .S_AWLOCK(S9_AWLOCK), .S_AWCACHE(S9_AWCACHE), .S_AWPROT(S9_AWPROT), .S_AWQOS(S9_AWQOS), .S_AWVALID(S9_AWVALID), .S_AWREADY(S9_AWREADY),
        .S_WDATA(S9_WDATA), .S_WSTRB(S9_WSTRB), .S_WLAST(S9_WLAST), .S_WVALID(S9_WVALID), .S_WREADY(S9_WREADY),
        .S_BID(S9_BID), .S_BRESP(S9_BRESP), .S_BVALID(S9_BVALID), .S_BREADY(S9_BREADY),
        .S_ARID(S9_ARID), .S_ARADDR(S9_ARADDR), .S_ARLEN(S9_ARLEN), .S_ARSIZE(S9_ARSIZE), .S_ARBURST(S9_ARBURST), .S_ARLOCK(S9_ARLOCK), .S_ARCACHE(S9_ARCACHE), .S_ARPROT(S9_ARPROT), .S_ARQOS(S9_ARQOS), .S_ARVALID(S9_ARVALID), .S_ARREADY(S9_ARREADY),
        .S_RID(S9_RID), .S_RDATA(S9_RDATA), .S_RRESP(S9_RRESP), .S_RLAST(S9_RLAST), .S_RVALID(S9_RVALID), .S_RREADY(S9_RREADY),
        .irq(sd_irq)
    );

    eth_mac_controller #(.ID_WIDTH(ID_WIDTH)) u_eth (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S10_AWID), .S_AWADDR(S10_AWADDR), .S_AWLEN(S10_AWLEN), .S_AWSIZE(S10_AWSIZE), .S_AWBURST(S10_AWBURST), .S_AWLOCK(S10_AWLOCK), .S_AWCACHE(S10_AWCACHE), .S_AWPROT(S10_AWPROT), .S_AWQOS(S10_AWQOS), .S_AWVALID(S10_AWVALID), .S_AWREADY(S10_AWREADY),
        .S_WDATA(S10_WDATA), .S_WSTRB(S10_WSTRB), .S_WLAST(S10_WLAST), .S_WVALID(S10_WVALID), .S_WREADY(S10_WREADY),
        .S_BID(S10_BID), .S_BRESP(S10_BRESP), .S_BVALID(S10_BVALID), .S_BREADY(S10_BREADY),
        .S_ARID(S10_ARID), .S_ARADDR(S10_ARADDR), .S_ARLEN(S10_ARLEN), .S_ARSIZE(S10_ARSIZE), .S_ARBURST(S10_ARBURST), .S_ARLOCK(S10_ARLOCK), .S_ARCACHE(S10_ARCACHE), .S_ARPROT(S10_ARPROT), .S_ARQOS(S10_ARQOS), .S_ARVALID(S10_ARVALID), .S_ARREADY(S10_ARREADY),
        .S_RID(S10_RID), .S_RDATA(S10_RDATA), .S_RRESP(S10_RRESP), .S_RLAST(S10_RLAST), .S_RVALID(S10_RVALID), .S_RREADY(S10_RREADY),
        .irq(eth_irq)
    );

    spi_qspi_controller #(.ID_WIDTH(ID_WIDTH)) u_spi (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S11_AWID), .S_AWADDR(S11_AWADDR), .S_AWLEN(S11_AWLEN), .S_AWSIZE(S11_AWSIZE), .S_AWBURST(S11_AWBURST), .S_AWLOCK(S11_AWLOCK), .S_AWCACHE(S11_AWCACHE), .S_AWPROT(S11_AWPROT), .S_AWQOS(S11_AWQOS), .S_AWVALID(S11_AWVALID), .S_AWREADY(S11_AWREADY),
        .S_WDATA(S11_WDATA), .S_WSTRB(S11_WSTRB), .S_WLAST(S11_WLAST), .S_WVALID(S11_WVALID), .S_WREADY(S11_WREADY),
        .S_BID(S11_BID), .S_BRESP(S11_BRESP), .S_BVALID(S11_BVALID), .S_BREADY(S11_BREADY),
        .S_ARID(S11_ARID), .S_ARADDR(S11_ARADDR), .S_ARLEN(S11_ARLEN), .S_ARSIZE(S11_ARSIZE), .S_ARBURST(S11_ARBURST), .S_ARLOCK(S11_ARLOCK), .S_ARCACHE(S11_ARCACHE), .S_ARPROT(S11_ARPROT), .S_ARQOS(S11_ARQOS), .S_ARVALID(S11_ARVALID), .S_ARREADY(S11_ARREADY),
        .S_RID(S11_RID), .S_RDATA(S11_RDATA), .S_RRESP(S11_RRESP), .S_RLAST(S11_RLAST), .S_RVALID(S11_RVALID), .S_RREADY(S11_RREADY),
        .irq(spi_irq)
    );

    mipi_csi2_rx #(.ID_WIDTH(ID_WIDTH)) u_mipi (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S12_AWID), .S_AWADDR(S12_AWADDR), .S_AWLEN(S12_AWLEN), .S_AWSIZE(S12_AWSIZE), .S_AWBURST(S12_AWBURST), .S_AWLOCK(S12_AWLOCK), .S_AWCACHE(S12_AWCACHE), .S_AWPROT(S12_AWPROT), .S_AWQOS(S12_AWQOS), .S_AWVALID(S12_AWVALID), .S_AWREADY(S12_AWREADY),
        .S_WDATA(S12_WDATA), .S_WSTRB(S12_WSTRB), .S_WLAST(S12_WLAST), .S_WVALID(S12_WVALID), .S_WREADY(S12_WREADY),
        .S_BID(S12_BID), .S_BRESP(S12_BRESP), .S_BVALID(S12_BVALID), .S_BREADY(S12_BREADY),
        .S_ARID(S12_ARID), .S_ARADDR(S12_ARADDR), .S_ARLEN(S12_ARLEN), .S_ARSIZE(S12_ARSIZE), .S_ARBURST(S12_ARBURST), .S_ARLOCK(S12_ARLOCK), .S_ARCACHE(S12_ARCACHE), .S_ARPROT(S12_ARPROT), .S_ARQOS(S12_ARQOS), .S_ARVALID(S12_ARVALID), .S_ARREADY(S12_ARREADY),
        .S_RID(S12_RID), .S_RDATA(S12_RDATA), .S_RRESP(S12_RRESP), .S_RLAST(S12_RLAST), .S_RVALID(S12_RVALID), .S_RREADY(S12_RREADY),
        .irq(mipi_irq)
    );

    l2_cache_mesi #(.ID_WIDTH(ID_WIDTH)) u_l2_cache_mesi (
        .clk(clk), .rst_n(rst_n),
        .S_AWID(S8_AWID), .S_AWADDR(S8_AWADDR), .S_AWLEN(S8_AWLEN), .S_AWSIZE(S8_AWSIZE), .S_AWBURST(S8_AWBURST), .S_AWLOCK(S8_AWLOCK), .S_AWCACHE(S8_AWCACHE), .S_AWPROT(S8_AWPROT), .S_AWQOS(S8_AWQOS), .S_AWVALID(S8_AWVALID), .S_AWREADY(S8_AWREADY),
        .S_WDATA(S8_WDATA), .S_WSTRB(S8_WSTRB), .S_WLAST(S8_WLAST), .S_WVALID(S8_WVALID), .S_WREADY(S8_WREADY),
        .S_BID(S8_BID), .S_BRESP(S8_BRESP), .S_BVALID(S8_BVALID), .S_BREADY(S8_BREADY),
        .S_ARID(S8_ARID), .S_ARADDR(S8_ARADDR), .S_ARLEN(S8_ARLEN), .S_ARSIZE(S8_ARSIZE), .S_ARBURST(S8_ARBURST), .S_ARLOCK(S8_ARLOCK), .S_ARCACHE(S8_ARCACHE), .S_ARPROT(S8_ARPROT), .S_ARQOS(S8_ARQOS), .S_ARVALID(S8_ARVALID), .S_ARREADY(S8_ARREADY),
        .S_RID(S8_RID), .S_RDATA(S8_RDATA), .S_RRESP(S8_RRESP), .S_RLAST(S8_RLAST), .S_RVALID(S8_RVALID), .S_RREADY(S8_RREADY),
        .irq(l2_irq)
    );

endmodule


