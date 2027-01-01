cmake_minimum_required(VERSION 3.20.0)

if(NOT BLUMIX_DISABLE_PROCPU_OVERLAY)
    set(EXTRA_DTC_OVERLAY_FILE "${CMAKE_CURRENT_SOURCE_DIR}/boards/procpu_amp.overlay")
endif()

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(blumix_esp)

file(GLOB_RECURSE procpu_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/procpu/*.c")
target_sources(app PRIVATE ${procpu_sources} src/ipc/iram.S src/ipc/dram.S)
target_include_directories(app PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/include")
zephyr_linker_sources(SECTIONS src/ipc/linker_ipc.ld)
zephyr_ld_options(
    -Wl,--wrap=ets_printf
    -Wl,--wrap=esp_rom_printf
    -Wl,--wrap=esp_rom_output_tx_one_char
)

file(GLOB_RECURSE app_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/*.c")
file(GLOB_RECURSE app_headers CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/include/*.h")

find_program(CLANG_FORMAT "clang-format")
if(CLANG_FORMAT)
    add_custom_target(
        format
        COMMAND ${CLANG_FORMAT} -i ${app_sources} ${app_headers}
        COMMENT "Formatting C/H source files in blumix_esp"
    )

    add_custom_target(
        format-check
        COMMAND ${CLANG_FORMAT} --dry-run --Werror ${app_sources} ${app_headers}
        COMMENT "Checking C/H source files formatting"
    )
else()
    message(WARNING "clang-format not found. Format targets will be unavailable.")
endif()
