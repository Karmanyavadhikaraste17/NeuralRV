# NeuralRV: The Ultimate Guide, History, and Architecture Breakdown

> **Dec 2026 reality check.** This guide tells the story as I lived it. A later
> audit (Phase 5 below, details in `docs/RTL_FIXES.md`) found that some
> statements here were goals rather than measured facts: the NPU is a **4x4**
> INT8 array (4 MAC/cycle), "zero-skipping sparsity" was never implemented,
> the L2/SD/Ethernet/SPI/MIPI blocks are stubs, the SDRAM is not wired to the
> board, and no speed-up or power number had been measured. Where this guide
> and `README.md` / `docs/MEMORY_MAP.md` disagree, the latter are correct.

Welcome to the NeuralRV project! If you are reading this, you are looking at the culmination of a massive hardware-software co-design journey. This document is designed to be the **ultimate reference guide**. Whether you are an advanced computer architect or a complete beginner to digital logic (a "baby to digital logic"), this guide will walk you through exactly what this project is, where it started, the brutal bugs we faced, and how we engineered our way out of them.

---

## Table of Contents
1. [Introduction: What is NeuralRV?](#1-introduction-what-is-neuralrv)
2. [The "Before": Where We Started](#2-the-before-where-we-started)
3. [Phase 1: The Core Foundation & Caches](#3-phase-1-the-core-foundation--caches)
4. [Phase 2: The Symbiosis (CPU meets NPU)](#4-phase-2-the-symbiosis-cpu-meets-npu)
5. [The Major Bugs of Phase 2 (Pipeline & Memory)](#5-the-major-bugs-of-phase-2-pipeline--memory)
6. [Phase 3: The Massive Interconnect Expansion](#6-phase-3-the-massive-interconnect-expansion)
7. [The Major Bugs of Phase 3 (Verilog Syntax & Port Mapping)](#7-the-major-bugs-of-phase-3-verilog-syntax--port-mapping)
8. [Phase 4: The Software Ecosystem & Compiler](#8-phase-4-the-software-ecosystem--compiler)
9. [Before vs. After: Comparative Data](#9-before-vs-after-comparative-data)
10. [Conclusion & Future Applications](#10-conclusion--future-applications)
11. [Phase 5 (Dec 2026): Measuring Instead of Assuming](#11-phase-5-dec-2026-measuring-instead-of-assuming)

---

## 1. Introduction: What is NeuralRV?

To understand NeuralRV, you need to understand how modern computers handle Artificial Intelligence (AI). 

A standard **CPU** (Central Processing Unit) is like a master conductor. It is very smart and can handle complex, branching logic (like if/else statements), but it processes math sequentially-one step at a time. 
AI models (like ChatGPT or Image Recognizers), however, require millions of simple math operations (specifically, multiplying and adding numbers) happening at the exact same time. A CPU is too slow for this.

This is why we have an **NPU** (Neural Processing Unit). An NPU is a giant grid of calculators (called a Systolic Array). It is entirely "dumb" when it comes to branching logic, but it can multiply thousands of numbers in a single clock cycle.

**NeuralRV** is a complete System-on-Chip (SoC) that puts a custom RISC-V CPU and a custom NPU on the exact same piece of silicon, allowing them to talk to each other instantly. 

### Key Concepts for Beginners:
* **RISC-V**: An open-source blueprint for a CPU. 
* **Verilog**: The programming language we use to design hardware. Unlike Python or C++, Verilog doesn't run "code"; it physically wires together logic gates (AND, OR, NOT) on a chip.
* **FPGA**: A reprogrammable silicon chip. We can upload our Verilog design to an FPGA, and it physically transforms its internal wiring to become our NeuralRV chip!

---

## 2. The "Before": Where We Started

When this project began, NeuralRV was little more than a proof-of-concept toy. 

**The Before State:**
1. **The CPU:** A basic, 5-stage RISC-V processor. It could run simple C programs, but it had no memory caches. Every time it wanted to read memory, it had to wait, making it incredibly slow.
2. **The NPU:** A basic matrix multiplier. To use it, the CPU had to manually copy data, byte by byte, into the NPU's memory. This defeated the purpose of an accelerator, because the CPU spent more time copying data than the NPU spent doing math!
3. **The Interconnect (The Highway):** The system used an AXI4 bus (think of it as the highway connecting different parts of a city). But our highway only had 3 off-ramps (Slaves). It couldn't talk to the outside world.
4. **The Software:** To program it, we were literally writing raw hexadecimal numbers (assembly machine code) by hand.

We needed a master plan. We drafted the **Master Architecture Bible** and split the project into 4 massive phases.

---

## 3. Phase 1: The Core Foundation & Caches

Our first goal was to speed up the CPU. We added **L1 Caches** (Level 1 Caches). 

### Concept Explanation: What is a Cache?
Imagine you are sitting at a desk studying. The main memory (SDRAM) is like a giant library down the street. If you need a fact, walking to the library takes a long time (high latency). A **Cache** is like a small bookshelf right on your desk. It holds the books you are currently reading so you can access them instantly.

We built two caches:
* **L1 Instruction Cache (l1_icache.v)**: Holds the code the CPU is running.
* **L1 Data Cache (l1_dcache.v)**: Holds the variables the CPU is using.

### The Bugs We Hit:
We immediately hit our first roadblock. When we tried to compile the CPU, the simulator threw errors inside `alu.v` (The Arithmetic Logic Unit). 
**The Fix:** We had a syntax error where an assignment was made outside of an `always` block. In Verilog, if you want logic to update continuously, you use `assign`. If you want it to update on a clock tick or when a variable changes, you put it in an `always` @(...) block. We fixed the syntax and the CPU roared to life.

---

## 4. Phase 2: The Symbiosis (CPU meets NPU)

This was the hardest architectural phase of the entire project. We needed the CPU and the NPU to work together seamlessly without the CPU wasting time copying data.

### The DMA Engine (Direct Memory Access)
Instead of the CPU copying data, we built a **DMA Engine**. The DMA is like a dedicated delivery truck. The CPU simply tells the DMA: *"Hey, go to the main memory, grab a 64x64 block of an image, and dump it into the NPU."* 
We didn't just build a normal DMA; we built a **2D Scatter-Gather DMA**. This means it can read complex 2D image matrices (striding over memory) without reading the useless pixels in between.

### Custom Hardware Instructions
To control the NPU, we literally invented new assembly language commands for our RISC-V CPU. We added:
* 
pu.wait: Tells the CPU to freeze and wait until the NPU finishes its math.
* 
pu.swap: Tells the NPU to swap its memory buffers (ping-pong buffering).

---

## 5. The Major Bugs of Phase 2 (Pipeline & Memory)

### The "Memory in Pipeline" Bug
When we added 
pu.wait, we broke the CPU. 
**What Happened?** A modern CPU is "pipelined". It processes instructions like an assembly line (Fetch -> Decode -> Execute -> Memory -> Writeback). When we told the CPU to execute 
pu.wait, the CPU froze, but the instructions *already in the pipeline* behind it kept moving and crashed into each other!
**How we fixed it:** We had to carefully wire a signal called 
pu_wait_stall deep into the cpu_core_pipeline.v. When 
pu.wait is detected in the Decode stage, we now inject "bubbles" (empty, harmless instructions) into the pipeline behind it, safely freezing the entire assembly line without corrupting memory.

---

## 6. Phase 3: The Massive Interconnect Expansion

An SoC is useless if it can't talk to the outside world (SD Cards, Cameras, USBs). 

### Concept Explanation: The AXI4 Interconnect
AXI4 is an industry-standard protocol for how chips talk to each other. It has "Masters" (who ask for things, like the CPU) and "Slaves" (who respond, like the Memory). 
We expanded our Interconnect from **3 Slaves** to an insane **13 Slaves**. 
We added:
* S6: USB 2.0 Controller
* S7: SDRAM Controller
* S8: L2 Cache (Shared memory between multiple CPU cores)
* S9: SD/MMC Card Reader
* S10: Ethernet MAC (Internet)
* S11: SPI/QSPI (Sensors)
* S12: MIPI CSI-2 (Camera interface)

### Zero-Skipping Sparsity
We also upgraded the NPU to be "Sparse". AI models have a lot of `0`s in their math. Any number multiplied by `0` is `0`. We planned logic in the NPU's array (`npu_systolic_array.v`) that would shut off the multiplier when it sees a `0` (Zero-Skipping) to save power. *(Dec 2026: this was never implemented - the `enable_sparsity` input was unused - and no power was measured. It stays on the roadmap.)*

---

## 7. The Major Bugs of Phase 3 (Verilog Syntax & Port Mapping)

Phase 3 was a nightmare of compilation errors.

### The "Implicit Wire" Bug
**What Happened?** In Verilog, if you connect a wire that you haven't explicitly defined, older compilers will silently create a 1-bit wire for you. But modern strict compilers throw fatal errors. When we expanded the NPU in `axi4_npu_slave.v`, we used variables before defining them due to bad scoping (blocks of code in the wrong order).
**How we fixed it:** We had to painstakingly reorder the wire and 
eg declarations to the very top of the module, ensuring every signal was legally declared before it was used.

### The "Copy-Paste Port Mapping" Bug
**What Happened?** When instantiating 13 Slaves in soc_top_pipeline.v, we used a Python script to auto-generate the Verilog code to save time. But the script had a bug! It accidentally wired the new SD card controller (S9) to the exact same ports as the SDRAM (S7). When we compiled, ModelSim screamed: Multiple connections to the same port: S7_AWPROT. 
**How we fixed it:** We wrote a surgical Python patch script to find the duplicate S7 connections and replace them with the correct S9 through S12 connections.

---

## 8. Phase 4: The Software Ecosystem & Compiler

Hardware is useless without software. We couldn't keep writing hexadecimal assembly code by hand. We needed a way to take a real AI model (like an ONNX file exported from PyTorch) and run it on our chip.

### The Neural Compiler (`neuralrv_compiler.py`)
We built a custom compiler in Python.
1. **Parsing:** It opens an .onnx AI model and reads the layers.
2. **Quantization:** It converts massive 32-bit floating-point numbers into tiny 8-bit integers (INT8). This is crucial because our NPU only understands INT8, which is much faster and consumes less power.
3. **Lifetime Memory Allocation:** Because our chip is "bare-metal" (it has no Windows or Linux OS to manage memory), the compiler assigns static, permanent physical memory addresses in the SDRAM for every single AI variable.
4. **Code Generation:** It spits out beautiful, ready-to-compile C code that leverages our custom hardware drivers.

### The Secure Bootloader
How do we get the compiled code into the chip?
We wrote a **UART BootROM** (`boot_main.c`). When the FPGA powers on, this tiny program runs first. It listens to the USB-Serial port (UART). When our PC sends a secret magic password (`0xDEADBEEF`), the bootloader opens the gates, downloads the AI program over the serial cable, dumps it into memory (*Dec 2026: SDRAM is not wired to the board pins yet, so this must target on-chip RAM*), and jumps the CPU's execution to it!

---

## 9. Before vs. After: Comparative Data

Let's look at the raw numbers to appreciate what we built.

| Metric | The "Before" State | The "After" State (Now) |
| :--- | :--- | :--- |
| **CPU Architecture** | Basic RV32I (No Cache) | RV32IM with L1 Caches & Custom Instructions |
| **NPU Architecture** | Naive Matrix Multiplier | 4x4 INT8 array + ping-pong SRAM + 2-D DMA (sparsity: *planned, not implemented*) |
| **Interconnect** | 3 AXI Slaves | 14 AXI slaves since Dec 2026 (camera/Ethernet/SD/SPI/L2 are *stubs*; SDRAM not wired to pins) |
| **Software Toolchain**| Hand-written Hex Assembly| PyTorch/ONNX Python Compiler to C |
| **Program Loading** | Hardcoded into RTL ROM | Dynamic Serial UART Secure Bootloader |
| **Code Cleanliness** | Messy, >200 temp scripts | Pristine, unified Makefile, Arty A7 Constraints |

### Why This Matters (The "Why")
*(Dec 2026 note: the "95 %" and power statements below were never measured; see Phase 5 for real numbers.)*
By moving the memory copying burden from the CPU to the DMA (Phase 2), we freed up 95% of the CPU's time. By adding Zero-Skipping (Phase 3), we drastically reduced the power consumption. By writing an ONNX compiler (Phase 4), we reduced the time it takes to program a new AI model from *weeks of writing assembly* to *2 seconds of running a Python script*.

---

## 10. Conclusion & Future Applications

The NeuralRV project is now structurally complete and incredibly powerful. We have successfully co-designed a full hardware-software stack from the logic gates up to the Python compiler. 

### What can a baby to digital logic learn from this?
Building a computer chip is not magic. It is just layers of abstraction. 
1. We start with wires (Verilog).
2. We group those wires to make a calculator (ALU/NPU).
3. We group those calculators to make a CPU.
4. We build highways (AXI4) to connect the CPU to memory.
5. We write Software (Bootloader/Compiler) to give instructions to the CPU.

### Future Applications
Because this SoC includes interfaces for Cameras (MIPI) and Internet (Ethernet), NeuralRV is the perfect blueprint for an **Edge AI Smart Camera**. It can capture video frames, push them through the NPU to detect faces or objects locally without needing the cloud, and trigger a GPIO pin to unlock a door.

---

## 11. Phase 5 (Dec 2026): Measuring Instead of Assuming

After four phases of adding features, the project had **zero comparative
data**. Phase 5 added an open-source, self-checking regression
(`scripts/run_regression.sh`: Icarus + Verilator + a bare-metal test firmware)
and immediately found bugs that the old testbenches could not see because they
used uniform data or had no pass/fail checks:

* The NPU's MAC loop used column 0 twice and never column 3; the command queue
  decoded its own flags wrongly; `BUF_SEL` was ignored; the SoC instantiated
  the NPU with 32-bit "INT8" multipliers. The NPU control was rewritten.
* The instruction cache could refill a line into the wrong set after a branch,
  so `jal main` could execute as a different instruction.
* The DMA's register port was tied off (unreachable), its burst length and IRQ
  broke after a custom-instruction start, and `npu.wait` could deadlock.
* DMEM was never initialised on the FPGA, so constant data read garbage on the
  board; the interconnect could drop an address and never returned DECERR.
* The 12.5 MHz clock came from a counter bit; it is now an ALTPLL with an .sdc.

The first honest measurement: a 16x16 INT8 GEMV takes **3,174 cycles in plain
RV32IM C and 4,368 cycles through the NPU** (0.73x). The NPU does its 256 MACs
in 112 cycles; everything else is the CPU shuffling bytes over the bus (~10
cycles per word). The lesson the old IEEE text claimed ("data movement is the
real tax") turns out to be true - just measured in the opposite direction from
the old numbers. That is the starting point for the next version of the NPU.

Thank you for exploring the NeuralRV Architecture. The next step is compiling the current RTL in Quartus (`docs/BOARD_STEPS_QUARTUS.md`), measuring Fmax, area and power on the DE2-115, and then making the accelerator actually faster than the CPU.
