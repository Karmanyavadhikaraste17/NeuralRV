# NeuralRV SDK - CMake build (alternative to the Makefile).
#   cmake -S sdk -B build-cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE=sdk/cmake/neuralrv-toolchain.cmake
#   cmake --build build-cmake            -> every example: <name>.elf/.imem.hex/.bin
# In your own project: add_subdirectory(path/to/sdk) then
#   nrv_add_executable(myapp main.c other.c)
cmake_minimum_required(VERSION 3.20)
project(neuralrv_sdk C CXX ASM)

set(NRV_CLK_HZ 25000000 CACHE STRING "system clock (fpga_top CLK_HZ)")
set(NRV_BAUD 115200 CACHE STRING "UART baud")
find_package(Python3 REQUIRED COMPONENTS Interpreter)

if(NOT NRV_LIBC)
  execute_process(COMMAND ${CMAKE_C_COMPILER} -print-file-name=picolibc.specs
                  OUTPUT_VARIABLE _spec OUTPUT_STRIP_TRAILING_WHITESPACE)
  if(_spec STREQUAL "picolibc.specs")
    set(NRV_LIBC newlib)
  else()
    set(NRV_LIBC picolibc)
  endif()
endif()
if(NRV_LIBC STREQUAL "picolibc")
  set(_specs --specs=picolibc.specs)
  set(_libflags -DPICOLIBC_INTEGER_PRINTF_SCANF)
else()
  set(_specs --specs=nano.specs)
  set(_libflags "")
endif()

set(NRV_SDK ${CMAKE_CURRENT_LIST_DIR})
set(_arch -march=rv32im_zicsr -mabi=ilp32)
add_library(neuralrv_sdk STATIC
  ${NRV_SDK}/startup/crt0.S ${NRV_SDK}/startup/trap.c ${NRV_SDK}/startup/startup.c
  ${NRV_SDK}/startup/syscalls.c ${NRV_SDK}/startup/dinit_stub.S
  ${NRV_SDK}/drivers/gpio.c ${NRV_SDK}/drivers/uart.c ${NRV_SDK}/drivers/timer.c
  ${NRV_SDK}/drivers/seg7.c ${NRV_SDK}/drivers/npu.c ${NRV_SDK}/drivers/dma.c
  ${NRV_SDK}/drivers/dht11.c)
target_include_directories(neuralrv_sdk PUBLIC ${NRV_SDK}/include)
target_compile_definitions(neuralrv_sdk PUBLIC NRV_CLK_HZ=${NRV_CLK_HZ}UL NRV_UART_BAUD=${NRV_BAUD}UL)
target_compile_options(neuralrv_sdk PUBLIC ${_arch} ${_specs} -Os -g -ffunction-sections -fdata-sections
  -fno-common -Wall -Wextra -Wno-unused-parameter
  $<$<COMPILE_LANGUAGE:CXX>:-fno-exceptions -fno-rtti -fno-threadsafe-statics>)

# nrv_add_executable(<name> <sources...>) - two-pass link through tools/nrv_link.py
function(nrv_add_executable name)
  add_library(${name}_objs OBJECT ${ARGN})
  target_link_libraries(${name}_objs PUBLIC neuralrv_sdk)
  set(_out ${CMAKE_CURRENT_BINARY_DIR}/${name}.elf)
  add_custom_command(OUTPUT ${_out} ${CMAKE_CURRENT_BINARY_DIR}/${name}.imem.hex
    COMMAND ${Python3_EXECUTABLE} ${NRV_SDK}/tools/nrv_link.py --cc ${CMAKE_C_COMPILER}
            --asflags "-march=rv32im_zicsr -mabi=ilp32" --out ${_out} --
            ${_arch} ${_specs} ${_libflags} -nostartfiles -T ${NRV_SDK}/ld/neuralrv.ld
            -Wl,--gc-sections -Wl,--no-warn-rwx-segments -Wl,-u,_start
            $<TARGET_OBJECTS:${name}_objs>
            -Wl,--start-group $<TARGET_FILE:neuralrv_sdk> -lc -lm -lgcc -Wl,--end-group
    DEPENDS ${name}_objs neuralrv_sdk $<TARGET_OBJECTS:${name}_objs>
    COMMAND_EXPAND_LISTS VERBATIM)
  add_custom_target(${name} ALL DEPENDS ${_out})
endfunction()

if(CMAKE_CURRENT_SOURCE_DIR STREQUAL CMAKE_SOURCE_DIR)
  file(GLOB _examples LIST_DIRECTORIES true ${NRV_SDK}/examples/*)
  foreach(_ex ${_examples})
    # examples with an app.mk (extra model / nrv_nn sources) are Makefile-only
    if(IS_DIRECTORY ${_ex} AND NOT EXISTS ${_ex}/app.mk)
      get_filename_component(_n ${_ex} NAME)
      file(GLOB _srcs ${_ex}/*.c ${_ex}/*.cpp)
      nrv_add_executable(${_n} ${_srcs})
      target_include_directories(${_n}_objs PRIVATE ${_ex})
    endif()
  endforeach()
endif()
