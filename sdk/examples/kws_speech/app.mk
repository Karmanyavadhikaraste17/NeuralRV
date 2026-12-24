# kws_speech: real Google Speech Commands keyword spotter (DS-CNN-32, 4-bit pointwise/FC
# weights, 8-bit activations) trained by models/kws_dscnn/run_kws_pc.py and compiled by
# nrvc; weights and C code live in models/kws_dscnn/pretrained/dscnn32_w4.
# USE_NPU=1 runs the matmuls on the legacy 4x4 NPU (sw/hal/npu.c).
NRV_SW     := $(SDK)/../sw
NRV_MODEL  := $(SDK)/../models/kws_dscnn/pretrained/dscnn32_w4
EXTRA_SRCS += $(NRV_MODEL)/dscnn32_w4.c $(NRV_SW)/nrv_nn/nrv_nn.c
APP_INCS   += -I$(NRV_SW)/nrv_nn -I$(NRV_MODEL)
ifeq ($(USE_NPU),1)
EXTRA_SRCS += $(NRV_SW)/hal/npu.c $(NRV_SW)/nrv_nn/backend_npu_legacy.c
APP_INCS   += -I$(NRV_SW)/hal
APP_DEFS   += -DNRV_USE_NPU
BUILD := $(BUILD)-npu
OUT   := $(BUILD)/$(APP_NAME)
endif
# USE_ARRAY=1 runs them through libnrv (sw/nrv): systolic array if the chip has one, else plain C.
ifeq ($(USE_ARRAY),1)
include $(NRV_SW)/nrv/nrv.mk
EXTRA_SRCS += $(NRV_LIB)/nrv_nn_backend.c
APP_DEFS   += -DNRV_USE_ARRAY
BUILD := $(BUILD)-array
OUT   := $(BUILD)/$(APP_NAME)
endif
# ~10 KB of weights + 2 KB of clips: the dinit code would not fit in IMEM, so DMEM is
# preloaded with kws_speech.dmem.hex (simulation: +dmem=...; FPGA: DMEM_INIT_HEX).
DINIT := 0
