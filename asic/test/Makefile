# Makefile for the cocotb test (Tiny Tapeout template layout).
#   make                      RTL simulation (icarus)
#   make NRV_BASELINE=1       RTL simulation of the INT8-only baseline build
#   make GATES=yes GL_NETLIST=<path/to/final.v> PDK_ROOT=<...>   gate level
SIM ?= icarus
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
PROJECT_SOURCES = tt_um_neuralrv_vmm.v nrv_vmm_core.v nrv_vmm_row.v nrv_icg.v \
                  nrv_requant.v nrv_requant_mc.v nrv_confidence.v

ifneq ($(GATES),yes)
SIM_BUILD = sim_build/rtl$(if $(filter 1,$(NRV_BASELINE)),_base,)
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))
COMPILE_ARGS += -DNRV_ASIC
ifeq ($(NRV_REQUANT_FULL),1)
COMPILE_ARGS += -DNRV_REQUANT_FULL
SIM_BUILD := $(SIM_BUILD)_rqfull
endif
ifeq ($(NRV_BASELINE),1)
COMPILE_ARGS += -DNRV_BASELINE
endif
else
SIM_BUILD = sim_build/gl
COMPILE_ARGS += -DGL_TEST -DFUNCTIONAL -DUSE_POWER_PINS -DSIM -DUNIT_DELAY=\#1
VERILOG_SOURCES += $(PDK_ROOT)/sky130A/libs.ref/sky130_fd_sc_hd/verilog/primitives.v
VERILOG_SOURCES += $(PDK_ROOT)/sky130A/libs.ref/sky130_fd_sc_hd/verilog/sky130_fd_sc_hd.v
GL_NETLIST ?= $(PWD)/gate_level_netlist.v
VERILOG_SOURCES += $(GL_NETLIST)
endif
ifeq ($(DUMP_VCD),1)
COMPILE_ARGS += -DDUMP_VCD
endif
export NRV_BASELINE
COMPILE_ARGS += -I$(SRC_DIR)
VERILOG_SOURCES += $(PWD)/tb.v
TOPLEVEL = tb
COCOTB_TEST_MODULES = test
include $(shell cocotb-config --makefiles)/Makefile.sim
