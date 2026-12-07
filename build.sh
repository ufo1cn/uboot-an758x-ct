#!/bin/sh
# 拉取固定版本的 pbs05/uboot-an758x，叠上本仓库的补丁与 overlay 文件，
# 然后调它自己的 scripts/build-an758x.sh 出 preloader + FIP。
set -eu

board="${1:-hg5585f-ct}"
pin="${PBS05_PIN:-339ff442536a1c215d73df457e92157fe33594e1}"
repo_url="${PBS05_URL:-https://github.com/pbs05/uboot-an758x.git}"
src="${SRC_DIR:-$PWD/src}"
here="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

if [ ! -d "$src/.git" ]; then
	git init -q "$src"
	git -C "$src" remote add origin "$repo_url"
fi

if ! git -C "$src" fetch -q --depth 1 origin "$pin"; then
	echo "pinned commit not fetchable, falling back to main" >&2
	git -C "$src" fetch -q --depth 1 origin main
fi
git -C "$src" checkout -q --detach FETCH_HEAD
head="$(git -C "$src" rev-parse HEAD)"
echo "source commit: $head"
[ "$head" = "$pin" ] || echo "warning: built $head, pinned $pin" >&2

patch_dir="$here/patches"
for p in "$patch_dir"/*.patch; do
	[ -e "$p" ] || continue
	echo "applying $(basename "$p")"
	git -C "$src" apply --verbose "$p"
done

# files/ 是原样覆盖上去的文件（Loong 的 httpd.c、并口 NAND 驱动等），
# 放在补丁之后，因为补丁打的是 pbs05 的原始文件。
if [ -d "$here/files" ]; then
	echo "copying overlay files"
	(cd "$here/files" && find . -type f) | while IFS= read -r f; do
		mkdir -p "$src/${f%/*}"
		cp "$here/files/$f" "$src/$f"
		echo "  $f"
	done
fi

: "${CROSS_COMPILE:=aarch64-linux-gnu-}"
: "${ARM32_CROSS_COMPILE:=arm-none-eabi-}"
: "${MBEDTLS_DIR:?MBEDTLS_DIR is required}"
: "${BUILD_JOBS:=4}"
export CROSS_COMPILE ARM32_CROSS_COMPILE MBEDTLS_DIR BUILD_JOBS

BUILD_ROOT="$PWD/build" OUTPUT_ROOT="$PWD/output" \
	sh "$src/scripts/build-an758x.sh" "$board"
