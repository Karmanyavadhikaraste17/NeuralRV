# always_on_vibration - duty-cycled vibration anomaly detection (CWRU bearing faults).
#
#   make APP=examples/always_on_vibration                 INT4 model vibnet_cwru_s_w4, CPU kernels
#   make APP=examples/always_on_vibration MODEL=vibnet_cwru_w4   larger INT4 model (still fits)
#   make APP=examples/always_on_vibration CASCADE=1       bit-plane cascade model vibnet_cwru_s_bp
#                                                         (EXIT / ESCALATE / ACCEPT_CHEAP / SKIP from
#                                                         PMU.ENERGY_LEVEL / POLICY, CONTRACTS.md 5)
#   ... CASCADE=1 VMM=1                                   + bit-plane matvecs on the NPU v2.1 (BP jobs);
#                                                         needs the SoC built with NRV_NPU_V2
# Rebuilding the model: engineer B's flow (models/vibration/train_cwru.py) writes
# models/vibration/build_cwru/<model>/; then run gen_testdata.py here (expected results).
# Model weights + test windows (~8-12 KB) are read as data: DINIT=0, i.e. DMEM is
# preloaded with always_on_vibration.dmem.hex (simulation +dmem=..., FPGA DMEM_INIT_HEX).
NRV_SW      := $(SDK)/../sw
CASCADE     ?= 0
VMM         ?= 0
ifeq ($(CASCADE),1)
MODEL       ?= vibnet_cwru_s_bp
else
MODEL       ?= vibnet_cwru_s_w4
endif
NRV_MODEL_DIR ?= $(SDK)/../models/vibration/build_cwru/$(MODEL)
EXTRA_SRCS  += $(NRV_MODEL_DIR)/$(MODEL).c $(NRV_SW)/nrv_nn/nrv_nn.c
APP_INCS    += -I$(NRV_SW)/nrv_nn -I$(NRV_MODEL_DIR)
APP_DEFS    += -DAPP_MODEL=$(MODEL) -DAPP_MODEL_HDR=\"$(MODEL).h\" -DAPP_CASCADE=$(CASCADE) -DAPP_VMM=$(VMM)
BUILD       := $(BUILD)-$(MODEL)$(if $(filter 1,$(VMM)),-vmm,)
OUT         := $(BUILD)/$(APP_NAME)
DINIT       := 0
