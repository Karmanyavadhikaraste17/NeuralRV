# =====================================================================
# Benchmark Program: Array Dot Product with Hardware MUL
# Tests: Caches, Branch Predictor, Hardware Multiply
# =====================================================================

_start:
    # Initialize CSRs (just to test they don't crash)
    lui   x1, 0           # mtvec base address 0
    csrrw x0, 0x305, x1   # write mtvec

    # Set up data arrays in memory (0x00000400)
    lui   x2, 0x0
    addi  x2, x2, 0x400   # Array A pointer
    
    # Write 10 elements to array A [1, 2, 3 ... 10]
    # Write 10 elements to array B [10, 9, 8 ... 1]
    li    x3, 10          # loop count
    li    x4, 1           # val A
    li    x5, 10          # val B
    add   x6, x2, x0      # ptr A
    addi  x7, x2, 40      # ptr B (A + 40 bytes)
    
init_loop:
    sw    x4, 0(x6)
    sw    x5, 0(x7)
    addi  x4, x4, 1
    addi  x5, x5, -1
    addi  x6, x6, 4
    addi  x7, x7, 4
    addi  x3, x3, -1
    bne   x3, x0, init_loop
    
    # ---------------------------------------------------------
    # Now calculate Dot Product = sum(A[i] * B[i])
    # ---------------------------------------------------------
    li    x3, 10          # loop count
    add   x6, x2, x0      # ptr A
    addi  x7, x2, 40      # ptr B
    li    x8, 0           # accumulator (sum)
    
dot_loop:
    lw    x4, 0(x6)       # load A[i]
    lw    x5, 0(x7)       # load B[i]
    mul   x9, x4, x5      # multiply A[i] * B[i] (TESTING M-EXT)
    add   x8, x8, x9      # sum += result
    
    addi  x6, x6, 4
    addi  x7, x7, 4
    addi  x3, x3, -1
    bne   x3, x0, dot_loop
    
    # Expected result: 1*10 + 2*9 + 3*8 + 4*7 + 5*6 + 6*5 + 7*4 + 8*3 + 9*2 + 10*1
    # 10 + 18 + 24 + 28 + 30 + 30 + 28 + 24 + 18 + 10 = 220 (0xDC)
    
    # Write result back to memory
    sw    x8, 80(x2)
    
    # Write result to GPIO LEDs to signal testbench
    lui   x7, 0x80000
    sw    x8, 4(x7)       # Write 220 (0xDC) to GPIO LEDs

end_loop:
    j     end_loop

