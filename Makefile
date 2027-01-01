.NOTPARALLEL:
.DELETE_ON_ERROR:

ifeq ($(findstring cmd.exe,$(SHELL)),cmd.exe)
define find_exe
$(strip $(shell where $(1) >NUL 2>NUL && echo $(1)))
endef
else
define find_exe
$(strip $(shell command -v $(1) >/dev/null 2>&1 && printf '%s' '$(1)'))
endef
endif

define NL


endef

ifeq ($(findstring cmd.exe,$(SHELL)),cmd.exe)
NULL := NUL
RMDIR = @if exist "$(subst /,\,$(1))" rmdir /s /q "$(subst /,\,$(1))"
RMFILE = @if exist "$(subst /,\,$(1))" del /q "$(subst /,\,$(1))"
MKDIR = @if not exist "$(subst /,\,$(1))" mkdir "$(subst /,\,$(1))"
else
NULL := /dev/null
RMDIR = @rm -rf "$(1)"
RMFILE = @rm -f "$(1)"
MKDIR = @mkdir -p "$(1)"
endif

ifeq ($(OS),Windows_NT)
PYTHON := $(or $(call find_exe,python),$(call find_exe,py))
PIP := $(or $(call find_exe,pip),$(call find_exe,pip3))
VENV_PYTHON := $(abspath .venv/Scripts/python.exe)
VENV_PIP := $(abspath .venv/Scripts/pip.exe)
VENV_BIN := $(abspath .venv/Scripts)
else
PYTHON := $(or $(call find_exe,python3),$(call find_exe,python))
PIP := $(or $(call find_exe,pip3),$(call find_exe,pip))
VENV_PYTHON := $(abspath .venv/bin/python)
VENV_PIP := $(abspath .venv/bin/pip)
VENV_BIN := $(abspath .venv/bin)
endif

export PATH := $(VENV_BIN):$(PATH)

DTC := $(call find_exe,dtc)
CMAKE := $(call find_exe,cmake)
CLANG_FORMAT := $(call find_exe,clang-format)
FORMAT_FILES := $(shell find src include -type f \( -name '*.c' -o -name '*.h' \) 2>$(NULL))

QEMU_XTENSA ?= $(abspath .tools/qemu/install/bin/qemu-system-xtensa)
ZEPHYR_BASE := $(abspath ./zephyr)

BOARD_REAL ?= doit_esp32_devkit_v1/esp32/procpu
BOARD_QEMU ?= $(BOARD_REAL)

BUILD_REAL ?= build
BUILD_QEMU ?= build-qemu

QEMU_MCUBOOT_IMAGE := $(BUILD_QEMU)/mcuboot/zephyr/zephyr.bin
QEMU_PROCPU_IMAGE := $(BUILD_QEMU)/blumix-esp/zephyr/zephyr.signed.bin
QEMU_APPCPU_IMAGE := $(BUILD_QEMU)/appcpu_fw/zephyr/zephyr.signed.bin

QEMU_FLASH_MB ?= 4
QEMU_IMAGE := $(BUILD_QEMU)/flash_image.bin

QEMU_BOOT_OFFSET ?= 0x1000

QEMU_CONF := $(abspath boards/qemu.conf)
QEMU_OVERLAY := $(abspath boards/qemu.overlay)
QEMU_CMAKE_ARGS := -DEXTRA_CONF_FILE="$(QEMU_CONF)" \
	$(if $(wildcard boards/qemu.overlay),-DEXTRA_DTC_OVERLAY_FILE="$(QEMU_OVERLAY)",)

PORT ?=

SDK_TOOLCHAIN ?= xtensa-espressif_esp32_zephyr-elf
SDK_INSTALL_DIR ?=

STAMP_DIR := .venv/.stamps
DEPS_STAMP := $(STAMP_DIR)/deps.done
WEST_INIT_MARK := .west/config
WEST_UPDATE_STAMP := $(STAMP_DIR)/west-update.done
BLOBS_STAMP := $(STAMP_DIR)/blobs.done
PACKAGES_STAMP := $(STAMP_DIR)/packages.done
EXPORT_STAMP := $(STAMP_DIR)/export.done
SDK_STAMP := $(STAMP_DIR)/sdk.done
ESPTOOL_STAMP := $(STAMP_DIR)/esptool.done

WEST_DIRS := zephyr modules bootloader tools optional .west

REQUIRED_VARS := PYTHON PIP DTC CMAKE

.PHONY: all setup build qemu-image qemu-tool run run-esp run-snes run-blumix build-real flash monitor update \
		clean distclean ensure-variables ensure-espressif-qemu check-tools westclean \
		resetstamps check-sdk format lint format-check redo-%

all: build

setup: $(SDK_STAMP)


$(STAMP_DIR):
	$(call MKDIR,$@)

$(VENV_PYTHON): | ensure-variables
	@echo [1/8] Creating virtual environment...
	$(PYTHON) -m venv --clear .venv

$(DEPS_STAMP): $(VENV_PYTHON) requirements.txt | $(STAMP_DIR)
	@echo [2/8] Installing base Python dependencies...
	$(VENV_PIP) install -r requirements.txt
	@$(VENV_PYTHON) -c "open('$@', 'w').close()"

$(WEST_INIT_MARK): | $(DEPS_STAMP)
	@echo [3/8] Initializing West workspace...
	$(VENV_PYTHON) -m west init -m https://github.com/zephyrproject-rtos/zephyr .

$(WEST_UPDATE_STAMP): $(WEST_INIT_MARK) | $(STAMP_DIR)
	@echo [4/8] Fetching Zephyr and modules - this may take a few minutes...
	$(VENV_PYTHON) -m west update
	@$(VENV_PYTHON) -c "open('$@', 'w').close()"

$(BLOBS_STAMP): $(WEST_UPDATE_STAMP)
	@echo [5/8] Fetching Espressif binary blobs...
	$(VENV_PYTHON) -m west blobs fetch hal_espressif
	@$(VENV_PYTHON) -c "open('$@', 'w').close()"

$(PACKAGES_STAMP): $(BLOBS_STAMP) $(DEPS_STAMP)
	@echo [6/8] Installing Zephyr Python packages...
	$(VENV_PYTHON) -m west packages pip --install
	@$(VENV_PYTHON) -c "open('$@', 'w').close()"

$(EXPORT_STAMP): $(PACKAGES_STAMP)
	@echo [7/8] Exporting Zephyr CMake package...
	$(VENV_PYTHON) -m west zephyr-export
	@$(VENV_PYTHON) -c "open('$@', 'w').close()"

$(SDK_STAMP): $(EXPORT_STAMP)
	@echo [8/8] Installing Zephyr SDK: $(SDK_TOOLCHAIN)...
	cd "$(ZEPHYR_BASE)" && "$(VENV_PYTHON)" -m west sdk install -t $(SDK_TOOLCHAIN) $(if $(SDK_INSTALL_DIR),--install-dir "$(SDK_INSTALL_DIR)",)
	@$(VENV_PYTHON) -c "open('$@', 'w').close()"

$(ESPTOOL_STAMP): $(PACKAGES_STAMP) | $(STAMP_DIR)
	@$(VENV_PYTHON) -c "import esptool" 2>$(NULL) || $(VENV_PIP) install esptool
	@$(VENV_PYTHON) -c "open('$@', 'w').close()"

ifeq ($(findstring cmd.exe,$(SHELL)),cmd.exe)
build: $(SDK_STAMP)
	@echo Building application for QEMU target $(BOARD_QEMU)...
	@if exist "$(subst /,\,$(BUILD_QEMU)\build.ninja)" ( \
		$(CMAKE) --build $(BUILD_QEMU) \
	) else ( \
		$(VENV_PYTHON) -m west build -d $(BUILD_QEMU) -p auto -b $(BOARD_QEMU) --sysbuild . -- $(QEMU_CMAKE_ARGS) \
	)
	@echo QEMU build complete.
else
build: $(SDK_STAMP)
	@echo Building application for QEMU target $(BOARD_QEMU)...
	@if [ -f "$(BUILD_QEMU)/build.ninja" ]; then \
		$(CMAKE) --build $(BUILD_QEMU); \
	else \
		$(VENV_PYTHON) -m west build -d $(BUILD_QEMU) -p auto -b $(BOARD_QEMU) --sysbuild . -- $(QEMU_CMAKE_ARGS); \
	fi
	@echo QEMU build complete.
endif

qemu-image: build $(ESPTOOL_STAMP)
	@echo Creating $(QEMU_FLASH_MB)MB flash image $(QEMU_IMAGE)...
	$(VENV_PYTHON) -m esptool --chip esp32 merge_bin \
		--flash_mode dio --flash_freq 40m --flash_size $(QEMU_FLASH_MB)MB \
		--fill-flash-size $(QEMU_FLASH_MB)MB \
		-o $(QEMU_IMAGE) \
		$(QEMU_BOOT_OFFSET) $(QEMU_MCUBOOT_IMAGE) \
		0x20000 $(QEMU_PROCPU_IMAGE) \
		0x2c0000 $(QEMU_APPCPU_IMAGE)

qemu-tool:
	@BLUMIX_QEMU_BUILD_DIR="$(abspath .tools/qemu)" scripts/build_qemu.sh

run: setup qemu-tool qemu-image
	@echo Starting QEMU, Blumix client, and SNES stepper - press Ctrl+C to exit...
	$(PYTHON) scripts/run_qemu.py --qemu "$(QEMU_XTENSA)" --image "$(QEMU_IMAGE)"

run-esp: setup qemu-tool qemu-image
	@echo Starting QEMU paused - press Ctrl+C to exit...
	$(PYTHON) scripts/run_qemu.py --qemu "$(QEMU_XTENSA)" --image "$(QEMU_IMAGE)" --esp

run-snes:
	@echo Waiting for QEMU GDB/QMP ports, then starting SNES stepper - press Ctrl+C to exit...
	$(PYTHON) scripts/run_qemu.py --snes

run-blumix:
	@echo Starting Blumix PC client - press Ctrl+C to exit...
	$(PYTHON) -u emulation/blumix.py 2>&1 | tee log.txt

build-real: $(SDK_STAMP)
	@echo Building application for physical hardware $(BOARD_REAL)...
	$(VENV_PYTHON) -m west build -d $(BUILD_REAL) -p always -b $(BOARD_REAL) --sysbuild .
	@echo Hardware build complete.

flash: build-real
	@echo Flashing firmware onto physical ESP32: $(BOARD_REAL)...
	$(VENV_PYTHON) -m west flash -d $(BUILD_REAL) $(if $(PORT),--esp-device $(PORT),)
	@echo Flash complete.

monitor: $(SDK_STAMP)
	@echo Opening Espressif serial monitor - press Ctrl+] to exit...
	$(VENV_PYTHON) -m west espressif monitor $(if $(PORT),-p $(PORT),)

update: $(WEST_INIT_MARK)
	@echo Updating Zephyr modules and blobs...
	$(VENV_PYTHON) -m west update
	$(VENV_PYTHON) -m west blobs fetch hal_espressif
	$(VENV_PYTHON) -m west packages pip --install

clean:
	@echo Cleaning build directories...
	$(call RMDIR,$(BUILD_REAL))
	$(call RMDIR,$(BUILD_QEMU))
	@echo Build directories cleaned.

westclean:
	@echo Cleaning West workspace...
	$(foreach d,$(WEST_DIRS) $(STAMP_DIR),$(call RMDIR,$(d))$(NL))
	@echo West workspace cleaned.

distclean: westclean clean
	@echo Removing .venv...
	$(call RMDIR,.venv)
	@echo Environment reset.

resetstamps:
	$(call RMDIR,$(STAMP_DIR))

redo-%:
	$(call RMFILE,$(STAMP_DIR)/$*.done)

check-sdk:
	-@$(VENV_PYTHON) -m west sdk list >$(NULL) 2>&1 || $(call RMFILE,$(SDK_STAMP))

ensure-variables:
	$(foreach var,$(REQUIRED_VARS),\
		$(if $($(var)),,\
			$(error Error: Tool $(var) not found in PATH. Please read the documentation: https://zephyrproject.org)))

ensure-espressif-qemu:
	@$(PYTHON) -c "import shutil, subprocess, sys; exe = shutil.which(r'$(QEMU_XTENSA)'); \
		sys.exit('Error: qemu-system-xtensa not found in PATH. Install Espressif QEMU: https://github.com/espressif/qemu') if not exe else None; \
		out = subprocess.check_output([exe, '-machine', 'help'], text=True, stderr=subprocess.STDOUT); \
		sys.exit('Error: Found qemu-system-xtensa, but it lacks ESP32 machine support (not Espressif fork).') if 'esp32' not in out else print('Espressif QEMU verified:', exe)"

check-tools: ensure-variables ensure-espressif-qemu
	@echo PYTHON=$(PYTHON) PIP=$(PIP) DTC=$(DTC) CMAKE=$(CMAKE) QEMU_XTENSA=$(QEMU_XTENSA)

format:
	$(if $(CLANG_FORMAT),,$(error Error: clang-format not found in PATH.))
	@echo Formatting source files...
	$(CLANG_FORMAT) -i -style=file $(FORMAT_FILES)
	@echo Source files formatted.

lint:
	$(if $(CLANG_FORMAT),,$(error Error: clang-format not found in PATH.))
	@echo Checking format of source files...
	$(CLANG_FORMAT) --dry-run --Werror -style=file $(FORMAT_FILES)
	@echo Source files format checked.

format-check: lint
