# Add libnrv to an SDK application: put this line in <app>/app.mk
#     include $(SDK)/../sw/nrv/nrv.mk
NRV_LIB    := $(SDK)/../sw/nrv
EXTRA_SRCS += $(NRV_LIB)/nrv.c $(NRV_LIB)/nrv_core.c $(NRV_LIB)/nrv_hw.c $(NRV_LIB)/nrv_loops.c
APP_INCS   += -I$(NRV_LIB)
# the planner is compiled for size; its inner loops ask for -O2 themselves
%nrv_core.c.o: COMMON += -msave-restore -fno-tree-ch -fno-inline-small-functions
%/nrv.c.o: COMMON += -msave-restore
# loops marked with `#pragma nrv` in the C files of the application: make ... NRVCC=0 leaves them plain C
NRVCC ?= 1
