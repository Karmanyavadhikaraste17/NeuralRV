NRV_SW := $(SDK)/../sw

EXTRA_SRCS += $(NRV_SW)/nrv_sys/nrv_sys.c \
              $(NRV_SW)/nrv_sys/nrv_sys_nn_bridge.c \
              $(NRV_SW)/nrv_nn/nrv_nn.c

APP_INCS   += -I$(NRV_SW)/nrv_sys -I$(NRV_SW)/nrv_nn
