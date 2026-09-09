# =====================================================================
# NPU AI Demo: Hardware Matrix Multiply on Systolic Array
#
# This firmware demonstrates the RISC-V CPU offloading heavy AI
# computation to the on-chip NPU (Systolic Array accelerator).
#
# Flow:
#   1. Clear NPU accumulators
#   2. Load a 4x4 INT8 weight matrix into the systolic array
#   3. Stream an activation vector through the array
#   4. Enable the NPU for hardware matrix-multiply-accumulate
#   5. Read results back from NPU
#   6. Compute the same operation in SOFTWARE (for speed comparison)
#   7. Write results to GPIO LEDs + UART serial output
#
# Memory Map:
#   NPU_BASE   = 0x8000_3000
#   UART_BASE  = 0x8000_1000
#   GPIO_BASE  = 0x8000_0000
# =====================================================================

_start:
    # ------------------------------------------------------------------
    # STEP 0: Set up base address pointers
    # ------------------------------------------------------------------
    lui   x10, 0x80003       # x10 = NPU_BASE
    lui   x11, 0x80001       # x11 = UART_BASE
    lui   x12, 0x80000       # x12 = GPIO_BASE

    # ------------------------------------------------------------------
    # STEP 1: Clear NPU accumulators
    # ------------------------------------------------------------------
    li    x13, 4             # CTRL bit[2] = clear_accum
    sw    x13, 0(x10)
    li    x13, 0
    sw    x13, 0(x10)        # Deassert

    # ------------------------------------------------------------------
    # STEP 2: Load 4x4 Weight Matrix
    #
    # Systolic array shifts rows DOWN on each load_weights pulse.
    # Load LAST row first:
    #   Row 0: [1, 2, 3, 4]    (last loaded)
    #   Row 1: [4, 3, 2, 1]
    #   Row 2: [1, 1, 1, 1]
    #   Row 3: [2, 3, 1, 4]    (first loaded = OUTPUT row)
    #
    # Packed [col3|col2|col1|col0] as 32-bit INT8
    # ------------------------------------------------------------------

    # Load Row 3: [2, 3, 1, 4] -> 0x04010302
    li    x14, 0x04010302
    sw    x14, 8(x10)
    li    x13, 2
    sw    x13, 0(x10)
    li    x13, 0
    sw    x13, 0(x10)

    # Load Row 2: [1, 1, 1, 1] -> 0x01010101
    li    x14, 0x01010101
    sw    x14, 8(x10)
    li    x13, 2
    sw    x13, 0(x10)
    li    x13, 0
    sw    x13, 0(x10)

    # Load Row 1: [4, 3, 2, 1] -> 0x01020304
    li    x14, 0x01020304
    sw    x14, 8(x10)
    li    x13, 2
    sw    x13, 0(x10)
    li    x13, 0
    sw    x13, 0(x10)

    # Load Row 0: [1, 2, 3, 4] -> 0x04030201
    li    x14, 0x04030201
    sw    x14, 8(x10)
    li    x13, 2
    sw    x13, 0(x10)
    li    x13, 0
    sw    x13, 0(x10)

    # ------------------------------------------------------------------
    # STEP 3: Load Activation Vector
    # Activation: [5, 3, 7, 2] packed [row3|row2|row1|row0] -> 0x02070305
    # ------------------------------------------------------------------
    li    x14, 0x02070305
    sw    x14, 12(x10)

    # ------------------------------------------------------------------
    # STEP 4: Enable NPU for computation
    # ------------------------------------------------------------------
    li    x13, 1
    sw    x13, 0(x10)

    # Wait for NPU to compute
    li    x15, 50
npu_wait:
    addi  x15, x15, -1
    bne   x15, x0, npu_wait

    # Disable NPU
    li    x13, 0
    sw    x13, 0(x10)

    # ------------------------------------------------------------------
    # STEP 5: Read NPU hardware results
    # ------------------------------------------------------------------
    lw    x20, 16(x10)       # RESULT_0
    lw    x21, 20(x10)       # RESULT_1
    lw    x22, 24(x10)       # RESULT_2
    lw    x23, 28(x10)       # RESULT_3

    # ------------------------------------------------------------------
    # STEP 6: Software dot product for comparison
    # weights_row3=[2,3,1,4], activation=[5,3,7,2]
    # = 2*5 + 3*3 + 1*7 + 4*2 = 10+9+7+8 = 34
    # ------------------------------------------------------------------
    li    x24, 2
    li    x25, 5
    mul   x26, x24, x25
    li    x24, 3
    li    x25, 3
    mul   x27, x24, x25
    add   x26, x26, x27
    li    x24, 1
    li    x25, 7
    mul   x27, x24, x25
    add   x26, x26, x27
    li    x24, 4
    li    x25, 2
    mul   x27, x24, x25
    add   x26, x26, x27     # x26 = 34 (SW result)

    # ------------------------------------------------------------------
    # STEP 7: Write NPU RESULT_0 to GPIO LEDs
    # ------------------------------------------------------------------
    sw    x20, 4(x12)

    # ------------------------------------------------------------------
    # STEP 8: Send results via UART
    # UART TX: write byte to UART_BASE + 0x00
    # ------------------------------------------------------------------

    # Send 'N'
    li    x28, 0x4E
    sw    x28, 0(x11)
    li    x15, 200
delay1:
    addi  x15, x15, -1
    bne   x15, x0, delay1

    # Send 'P'
    li    x28, 0x50
    sw    x28, 0(x11)
    li    x15, 200
delay2:
    addi  x15, x15, -1
    bne   x15, x0, delay2

    # Send 'U'
    li    x28, 0x55
    sw    x28, 0(x11)
    li    x15, 200
delay3:
    addi  x15, x15, -1
    bne   x15, x0, delay3

    # Send '='
    li    x28, 0x3D
    sw    x28, 0(x11)
    li    x15, 200
delay4:
    addi  x15, x15, -1
    bne   x15, x0, delay4

    # Send RESULT_0 as 2-digit hex
    # High nibble
    srli  x28, x20, 4
    andi  x28, x28, 0xF
    addi  x29, x0, 10
    blt   x28, x29, hex1_digit
    addi  x28, x28, 55
    j     hex1_send
hex1_digit:
    addi  x28, x28, 48
hex1_send:
    sw    x28, 0(x11)
    li    x15, 200
delay5:
    addi  x15, x15, -1
    bne   x15, x0, delay5

    # Low nibble
    andi  x28, x20, 0xF
    addi  x29, x0, 10
    blt   x28, x29, hex2_digit
    addi  x28, x28, 55
    j     hex2_send
hex2_digit:
    addi  x28, x28, 48
hex2_send:
    sw    x28, 0(x11)
    li    x15, 200
delay6:
    addi  x15, x15, -1
    bne   x15, x0, delay6

    # Send newline
    li    x28, 0x0A
    sw    x28, 0(x11)
    li    x15, 200
delay7:
    addi  x15, x15, -1
    bne   x15, x0, delay7

    # Send 'O'
    li    x28, 0x4F
    sw    x28, 0(x11)
    li    x15, 200
delay8:
    addi  x15, x15, -1
    bne   x15, x0, delay8

    # Send 'K'
    li    x28, 0x4B
    sw    x28, 0(x11)
    li    x15, 200
delay9:
    addi  x15, x15, -1
    bne   x15, x0, delay9

    # Send newline
    li    x28, 0x0A
    sw    x28, 0(x11)

    # ------------------------------------------------------------------
    # DONE: Infinite halt loop
    # ------------------------------------------------------------------
end_loop:
    j     end_loop
