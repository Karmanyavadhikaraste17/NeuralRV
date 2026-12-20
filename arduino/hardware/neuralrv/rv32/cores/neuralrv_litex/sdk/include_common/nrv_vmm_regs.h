/*
 * nrv_vmm_regs.h - register map + CFU opcodes of the NeuralRV NPU v2.1
 * (confidence/energy-adaptive VMM with bit-plane partial-sum-reuse escalation,
 * CONTRACTS.md s.5). Hardware: rtl/npu_v2/. Documentation: rtl/npu_v2/README.md.
 * Header-only, no dependencies beyond <stdint.h>. Backward compatible with v2.0:
 * every v2.0 offset/bit keeps its meaning; v2.1 only adds registers and bits.
 */
#ifndef NRV_VMM_REGS_H
#define NRV_VMM_REGS_H
#include <stdint.h>

/* ---- AXI (memory-mapped) accelerator, default N=4, 1 KB WMEM/XMEM ---- */
#ifndef NRV_VMM_BASE
#define NRV_VMM_BASE        0x80003000u   /* SoC slot 4 (replaces legacy NPU) */
#endif
#define NRV_VMM_MEMWIN      0x400u        /* max(1 KB, WMEM, XMEM) */
#define NRV_VMM_WMEM        (NRV_VMM_BASE + 1u * NRV_VMM_MEMWIN)
#define NRV_VMM_XMEM        (NRV_VMM_BASE + 2u * NRV_VMM_MEMWIN)

#define NRV_VMM_REG(off)    (*(volatile uint32_t *)(NRV_VMM_BASE + (off)))
#define NRV_ID          0x000  /* RO 0x4E525632 "NRV2" */
#define NRV_INFO        0x004  /* RO {N[31:24], WMEM words[23:12], XMEM words[11:0]} */
#define NRV_CTRL        0x008
#define NRV_STATUS      0x00C
#define NRV_ROWEN_A     0x010
#define NRV_KT          0x014
#define NRV_WBASE_A     0x018
#define NRV_WBASE_B     0x01C
#define NRV_XBASE       0x020
#define NRV_NOUT_A      0x024
#define NRV_XZP         0x028
#define NRV_YZP         0x02C
#define NRV_ACT_MIN     0x030
#define NRV_ACT_MAX     0x034
#define NRV_ROWEN_B     0x038
#define NRV_NOUT_B      0x03C
#define NRV_THRESH      0x040
#define NRV_BUDGET      0x044
#define NRV_MIN_LEVEL   0x048
#define NRV_ESC_COST    0x04C
#define NRV_MARGIN      0x050
#define NRV_TOP1_IDX    0x054
#define NRV_TOP1_VAL    0x058
#define NRV_TOP2_VAL    0x05C
#define NRV_CONF_PUSH   0x060
#define NRV_CONF_PUSHL  0x064
#define NRV_POFF_A      0x068
#define NRV_POFF_B      0x06C
/* v2.1 */
#define NRV_ENERGY_LEVEL 0x070 /* RW [15:0] energy level written by firmware (ADC / INA226 reading) */
#define NRV_SKIP_LEVEL  0x074  /* RW [15:0] SKIP if CTRL.SKIP_EN and level < SKIP_LEVEL */
#define NRV_DECISION    0x078  /* RO [1:0] code (NRV_DEC_*), [8] valid, [31:16] effective level now */
#define NRV_FEATURES    0x07C  /* RO [31:24]=0x21 (v2.1), [21:16] PD (max BP outputs), b3 DP_RESET,
                                       b2 COUNTERS, b1 PIPE_RECOMB, b0 BP supported */
#define NRV_CNT_SEQ_CYC 0x080
#define NRV_CNT_CORE_CYC 0x084
#define NRV_CNT_MACS    0x088
#define NRV_CNT_GZERO   0x08C
#define NRV_CNT_GROW    0x090
#define NRV_CNT_MODESW  0x094
#define NRV_CNT_WREADS  0x098
#define NRV_CNT_XREADS  0x09C
#define NRV_CNT_TSKIP   0x0A0
#define NRV_CNT_ESCAL   0x0A4
#define NRV_CNT_DEC     0x0A8
#define NRV_CNT_MACS_HI 0x0AC  /* 4-bit MACs issued in BP cheap (hi-plane) passes (2 per lane-op) */
#define NRV_CNT_MACS_LO 0x0B0  /* 4-bit MACs issued in BP escalation (lo-plane) passes */
#define NRV_CNT_BP_ESC  0x0B4  /* BP decisions ESCALATE */
#define NRV_CNT_BP_EXIT 0x0B8  /* BP decisions EXIT */
#define NRV_CNT_BP_ACC  0x0BC  /* BP decisions ACCEPT_CHEAP */
#define NRV_CNT_BP_SKIP 0x0C0  /* BP decisions SKIP */
#define NRV_ACC(c)      (0x100 + 4 * (c))  /* after a BP job: ACCRAM[c] (raw acc, no bias), c < PD */
#define NRV_OUT8(c)     (0x180 + 4 * (c))
#define NRV_BIAS(c)     (0x200 + 4 * (c))
#define NRV_M0(c)       (0x280 + 4 * (c))
#define NRV_SHIFT(c)    (0x300 + 4 * (c))

/* CTRL bits */
#define NRV_CTRL_START      (1u << 0)
#define NRV_CTRL_CLEAR_ACC  (1u << 1)
#define NRV_CTRL_MODE_W4    (1u << 2)
#define NRV_CTRL_ZSKIP      (1u << 3)
#define NRV_CTRL_AUTO_ESC   (1u << 4)
#define NRV_CTRL_SRC_ACC32  (1u << 5)
#define NRV_CTRL_IRQ_EN     (1u << 6)
#define NRV_CTRL_POST       (1u << 7)
#define NRV_CTRL_CNT_CLEAR  (1u << 8)
#define NRV_CTRL_BP         (1u << 9)    /* v2.1 bit-plane job (hi plane WBASE_A, lo plane WBASE_B, C = NOUT_A) */
#define NRV_CTRL_BP_FULL    (1u << 10)   /* always escalate (exact W8A8 result, e.g. hidden layers) */
#define NRV_CTRL_SKIP_EN    (1u << 11)   /* SKIP when level < SKIP_LEVEL (checked at START) */
#define NRV_CTRL_LVL_SRC    (1u << 12)   /* level from the energy_level_in port instead of ENERGY_LEVEL */
#define NRV_CTRL_CNT_OFF    (1u << 13)   /* freeze (and clock-gate) all activity counters */
/* STATUS bits */
#define NRV_ST_BUSY      (1u << 0)
#define NRV_ST_DONE      (1u << 1)   /* write 1 to clear */
#define NRV_ST_EXIT      (1u << 2)
#define NRV_ST_ESCALATE  (1u << 3)
#define NRV_ST_ESCALATED (1u << 4)
#define NRV_ST_MODE_W4   (1u << 5)
#define NRV_ST_PASS_B    (1u << 6)
#define NRV_ST_BP        (1u << 7)   /* last/current job is a bit-plane job */
#define NRV_ST_BP_LO     (1u << 8)   /* BP job escalated (lo-plane pass ran / running) */
/* DECISION codes (CONTRACTS.md s.5) */
#define NRV_DEC_EXIT     0u
#define NRV_DEC_ESCALATE 1u
#define NRV_DEC_ACCEPT   2u          /* ACCEPT_CHEAP (low confidence, no energy to escalate) */
#define NRV_DEC_SKIP     3u
#define NRV_DEC_VALID    (1u << 8)

/* ---- CFU (VexRiscv custom-0, function_id = {funct7, funct3}) ---- */
#define NRV_CFU(f3, f7, a, b) ({ uint32_t _r; \
    __asm__ volatile(".insn r CUSTOM_0, %1, %2, %0, %3, %4" \
                     : "=r"(_r) : "i"(f3), "i"(f7), "r"(a), "r"(b)); _r; })
#define cfu_mac4(x, w)          NRV_CFU(0, 0, (x), (w))   /* acc0 += dot(x-zp, w)   */
#define cfu_mac4_first(x, w)    NRV_CFU(0, 1, (x), (w))   /* acc0  = dot(x-zp, w)   */
#define cfu_mac4_w4(x, w)       NRV_CFU(1, 0, (x), (w))   /* acc0/acc1 += W4A8 dots */
#define cfu_mac4_w4_first(x, w) NRV_CFU(1, 1, (x), (w))
/* v2.1 bit-plane: hi plane products x16 (S16 flag = funct7 bit1); then add the lo plane with
 * cfu_mac4_w4() WITHOUT clear -> acc0/acc1 = exact INT8 dot products of channels 2p / 2p+1 */
#define cfu_mac4_bphi(x, w)       NRV_CFU(1, 2, (x), (w))
#define cfu_mac4_bphi_first(x, w) NRV_CFU(1, 3, (x), (w))
#define cfu_mac4_bplo(x, w)       NRV_CFU(1, 0, (x), (w))
#define cfu_mac4_buf(x)         NRV_CFU(2, 0, (x), 0)     /* weight = WBUF[wptr++]  */
#define cfu_mac4_buf_first(x)   NRV_CFU(2, 1, (x), 0)
#define cfu_mac4_buf_w4(x)      NRV_CFU(2, 2, (x), 0)
#define cfu_mac4_buf_w4_first(x) NRV_CFU(2, 3, (x), 0)
#define cfu_mac4_buf_bphi(x)    NRV_CFU(2, 6, (x), 0)     /* WBUF hi plane, x16 */
#define cfu_mac4_buf_bphi_first(x) NRV_CFU(2, 7, (x), 0)
#define cfu_wbuf_write(i, w)    NRV_CFU(3, 0, (i), (w))
#define cfu_wbuf_setptr(i)      NRV_CFU(3, 1, (i), 0)
#define cfu_wbuf_read(i)        NRV_CFU(3, 2, (i), 0)
#define cfu_wbuf_getptr()       NRV_CFU(3, 3, 0, 0)
#define cfu_get_acc0()          NRV_CFU(4, 0, 0, 0)
#define cfu_get_acc1()          NRV_CFU(4, 1, 0, 0)
#define cfu_set_acc(a0, a1)     NRV_CFU(4, 2, (a0), (a1))
#define cfu_set_xzp(z)          NRV_CFU(4, 3, (z), 0)
#define cfu_set_mult(m0, sh)    NRV_CFU(4, 4, (m0), (sh))
#define cfu_set_out(yzp, mn, mx) NRV_CFU(4, 5, ((uint32_t)(uint8_t)(yzp)) | ((uint32_t)(uint8_t)(mn) << 8) | ((uint32_t)(uint8_t)(mx) << 16), 0)
#define cfu_counter(i)          NRV_CFU(4, 6, (i), 0)     /* 0 macs,1 gated,2 cyc,3 modesw,4 cmds,5 dec,6 esc,
                                                             7 bp-hi lane-ops,8 exits,9 bp escalations,10 accepts,11 skips */
#define cfu_counters_clear()    NRV_CFU(4, 7, 0, 0)
#define cfu_set_policy(i, v)    NRV_CFU(4, 8, (i), (v))   /* 0 thr,1 budget,2 min_level,3 cost */
#define cfu_get_policy(i)       NRV_CFU(4, 9, (i), 0)
#define cfu_set_zskip(on)       NRV_CFU(4, 10, (on), 0)
#define cfu_get_top1()          NRV_CFU(4, 11, 0, 0)
#define cfu_get_top2()          NRV_CFU(4, 12, 0, 0)
#define cfu_set_energy(lvl, skip) NRV_CFU(4, 13, (lvl), (skip)) /* returns previous {skip[31:16], lvl[15:0]} */
#define cfu_bp_skip()           NRV_CFU(4, 14, 0, 0)      /* 1 = SKIP (level < skip level), counted */
#define cfu_bp_decide(force, auto_esc) NRV_CFU(4, 15, ((force) ? 1u : 0u) | ((auto_esc) ? 2u : 0u), 0)
                                                          /* NRV_DEC_EXIT/ESCALATE/ACCEPT from the last CONF decision */
#define cfu_requant(acc, bias)  ((int8_t)NRV_CFU(5, 0, (acc), (bias)))
#define cfu_conf_push(v)        NRV_CFU(6, 0, (v), 0)
#define cfu_conf_push_last(v)   NRV_CFU(6, 1, (v), 0)     /* returns margin */
#define cfu_conf_status()       NRV_CFU(6, 2, 0, 0)       /* {exit[31],esc[30],top1_idx[15:0]} */
#define cfu_id()                NRV_CFU(7, 0, 0, 0)       /* 0x4E524346 "NRCF" */
#define cfu_version()           NRV_CFU(7, 1, 0, 0)       /* 0x21000001: v2.1, bit-plane ops */
#endif
