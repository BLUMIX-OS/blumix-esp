cmake_minimum_required(VERSION 3.20.0)

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(blumix_appcpu)

file(GLOB_RECURSE appcpu_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.c")
target_sources(app PRIVATE ${appcpu_sources} ../ipc/iram.S ../ipc/dram.S)
set_source_files_properties(${appcpu_sources} PROPERTIES COMPILE_OPTIONS "-mtext-section-literals")
target_include_directories(app PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../../include")
zephyr_linker_sources(SECTIONS ../ipc/linker_ipc.ld)
