cmake_minimum_required(VERSION 3.20.0)

list(APPEND QEMU_EXTRA_FLAGS
  -chardev socket,id=uart0,host=127.0.0.1,port=5555,server=on,wait=off
  -serial chardev:uart0
  -qtest tcp:127.0.0.1:5556,server,nowait
)

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(blumix_esp)

file(GLOB_RECURSE app_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/*.c")
file(GLOB_RECURSE app_headers CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/*.h")

target_sources(app PRIVATE ${app_sources})
target_include_directories(app PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")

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
