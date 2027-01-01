#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
tools_root="${BLUMIX_QEMU_BUILD_DIR:-$repo_root/.tools/qemu}"
source_dir="$tools_root/source"
prefix_dir="$tools_root/install"
patch_file="$repo_root/qemu/esp32-gpio.patch"
revision="7411393a2f61e6f0b05af00276d30780769e0839"
marker="$tools_root/.blumix-gpio-patch"

if [[ -x "$prefix_dir/bin/qemu-system-xtensa" && -f "$marker" ]] && \
   cmp -s "$marker" "$patch_file"; then
	printf 'Using patched QEMU: %s\n' "$prefix_dir/bin/qemu-system-xtensa"
	exit 0
fi

mkdir -p "$tools_root"
if [[ ! -d "$source_dir/.git" ]]; then
	git clone --filter=blob:none https://github.com/espressif/qemu.git "$source_dir"
fi
if [[ "$(git -C "$source_dir" rev-parse HEAD)" != "$revision" ]]; then
	git -C "$source_dir" fetch --depth 1 origin "$revision"
	git -C "$source_dir" checkout --detach "$revision"
	git -C "$source_dir" reset --hard "$revision"
	git -C "$source_dir" clean -fdx
	git -C "$source_dir" apply "$patch_file"
else
	tmp_patch="$tools_root/current.patch"
	git -C "$source_dir" diff --binary > "$tmp_patch"
	if ! cmp -s "$tmp_patch" "$patch_file"; then
		git -C "$source_dir" reset --hard "$revision"
		git -C "$source_dir" clean -fdx
		git -C "$source_dir" apply "$patch_file"
	fi
	rm -f "$tmp_patch"
fi

cd "$source_dir"
if ! command -v pkg-config >/dev/null; then
	printf 'QEMU build requires pkg-config. Install it with your system package manager.\n' >&2
	exit 1
fi
if ! pkg-config --exists libgcrypt || ! pkg-config --exists slirp; then
	printf 'QEMU build requires native development packages for libgcrypt and libslirp (4.7 or newer).\n' >&2
	printf 'Debian/Ubuntu: libgcrypt20-dev libslirp-dev\n' >&2
	printf 'Fedora/openSUSE: libgcrypt-devel libslirp-devel\n' >&2
	printf 'Arch Linux: libgcrypt libslirp\n' >&2
	exit 1
fi
./configure --target-list=xtensa-softmmu --prefix="$prefix_dir" --disable-werror --enable-gcrypt
make -j"$(getconf _NPROCESSORS_ONLN)"
make install
cp "$patch_file" "$marker"
printf 'Built patched QEMU: %s\n' "$prefix_dir/bin/qemu-system-xtensa"
