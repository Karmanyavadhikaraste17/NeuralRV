@echo off
echo Cleaning massive VCD files...
del /S /Q "c:\recent project\recent project\Pipeline\riscv_soc\sim\*.vcd"
del /S /Q "c:\recent project\recent project\Pipeline\riscv_soc\sim\*.wlf"
del /S /Q "c:\recent project\recent project\Pipeline\riscv_soc\sim\wlft*"
echo Done! You freed 12 GB.
pause
