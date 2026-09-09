@echo off
make fast
cd ..\sim
vlog ../rtl/*.v tb_soc_top_pipeline.v
vsim -c -novopt -do "run -all; quit" work.tb_soc_top_pipeline
cd ..\sw

