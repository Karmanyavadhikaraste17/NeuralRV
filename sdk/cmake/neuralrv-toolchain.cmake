# CMake toolchain file for NeuralRV (RV32IM_Zicsr bare metal).
#   cmake -S sdk -B build-cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE=sdk/cmake/neuralrv-toolchain.cmake
# Optional: -DNRV_CROSS=riscv64-unknown-elf-  -DNRV_LIBC=picolibc|newlib  -DNRV_CLK_HZ=25000000
set(CMAKE_SYSTEM_NAME Generic)
set(CMAKE_SYSTEM_PROCESSOR riscv32)
if(NOT NRV_CROSS)
  find_program(_nrv_xpack riscv-none-elf-gcc)
  if(_nrv_xpack)
    set(NRV_CROSS riscv-none-elf-)
  else()
    set(NRV_CROSS riscv64-unknown-elf-)
  endif()
endif()
set(NRV_CROSS ${NRV_CROSS} CACHE STRING "toolchain prefix")
set(CMAKE_C_COMPILER   ${NRV_CROSS}gcc)
set(CMAKE_CXX_COMPILER ${NRV_CROSS}g++)
set(CMAKE_ASM_COMPILER ${NRV_CROSS}gcc)
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
