# dht_anomaly: link the nrvc-compiled DHT11 model (sw/compiled_model.c) and the
# int8 kernel library (sw/nrv_nn). USE_NPU=1 runs the FC layers on the legacy
# 4x4 NPU (sw/nrv_nn/backend_npu_legacy.c overrides the CONTRACTS.md 6 matvec hooks,
# sw/hal/npu.c drives the NPU); default is the portable C kernels.
NRV_SW     := $(SDK)/../sw
EXTRA_SRCS += $(NRV_SW)/compiled_model.c $(NRV_SW)/nrv_nn/nrv_nn.c
APP_INCS   += -I$(NRV_SW)
ifeq ($(USE_NPU),1)
EXTRA_SRCS += $(NRV_SW)/hal/npu.c $(NRV_SW)/nrv_nn/backend_npu_legacy.c
APP_INCS   += -I$(NRV_SW)/hal
APP_DEFS   += -DNRV_USE_NPU
endif
# keep NPU objects apart from the CPU build (build/dht_anomaly-npu/...)
ifeq ($(USE_NPU),1)
BUILD := $(BUILD)-npu
OUT   := $(BUILD)/$(APP_NAME)
endif
