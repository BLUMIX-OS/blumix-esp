ExternalZephyrProject_Add(
    APPLICATION appcpu_fw
    SOURCE_DIR ${CMAKE_CURRENT_LIST_DIR}/src/appcpu
    BOARD doit_esp32_devkit_v1/esp32/appcpu
)

sysbuild_add_dependencies(CONFIGURE ${DEFAULT_IMAGE} appcpu_fw)
sysbuild_add_dependencies(FLASH ${DEFAULT_IMAGE} appcpu_fw)

list(APPEND mcuboot_EXTRA_CONF_FILE "${CMAKE_CURRENT_LIST_DIR}/mcuboot.conf")
list(REMOVE_DUPLICATES mcuboot_EXTRA_CONF_FILE)
set(mcuboot_EXTRA_CONF_FILE "${mcuboot_EXTRA_CONF_FILE}" CACHE INTERNAL
    "Suppress MCUboot serial output for binary UART protocol" FORCE)

# MCUboot's default 256-byte hash buffer reads the PRO_CPU slot through the
# ROM SPI path in many small chunks.  A larger static buffer keeps the same
# validation logic and applies only to the mcuboot image.
list(APPEND mcuboot_EXTRA_CFLAGS "-DMCUBOOT_BOOT_TMPBUF_SZ=16384")
set(mcuboot_EXTRA_CFLAGS "${mcuboot_EXTRA_CFLAGS}" CACHE INTERNAL
    "Use a larger MCUboot image hash staging buffer" FORCE)
