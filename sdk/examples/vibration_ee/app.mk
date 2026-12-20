# vibration_ee: bearing-fault 1-D CNN with confidence-based early exit (nrvc output in
# models/vibration/build/vibnet_ee) + the int8 kernel library sw/nrv_nn.
# USE_NPU=1 runs FC/conv matmuls on the legacy 4x4 NPU (sw/hal/npu.c).
NRV_SW     := $(SDK)/../sw
NRV_MODEL  := $(SDK)/../models/vibration/build/vibnet_ee
EXTRA_SRCS += $(NRV_MODEL)/vibnet_ee.c $(NRV_SW)/nrv_nn/nrv_nn.c
APP_INCS   += -I$(NRV_SW)/nrv_nn -I$(NRV_MODEL)
ifeq ($(USE_NPU),1)
EXTRA_SRCS += $(NRV_SW)/hal/npu.c $(NRV_SW)/nrv_nn/backend_npu_legacy.c
APP_INCS   += -I$(NRV_SW)/hal
APP_DEFS   += -DNRV_USE_NPU
BUILD := $(BUILD)-npu
OUT   := $(BUILD)/$(APP_NAME)
endif
# 13 KB of weights/test windows: the dinit code (~2.7x) would not fit in IMEM, so
# this example needs DMEM preloaded with vibration_ee.dmem.hex (simulation:
# +dmem=...; FPGA: DMEM_INIT_HEX). Override with DINIT=1 only for small models.
DINIT := 0
