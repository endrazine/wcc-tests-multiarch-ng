#!/bin/sh
#
# smoke.sh — minimal functional check of the installed wsh under emulation:
# load this image's libc into wsh and call a C function from Lua through the
# QEMU-JIT'd binary. Resolves the libc path per-arch (the multiarch dir name
# differs; some ports arches name it differently).
#
set -eu
WSH="${WSH:-$HOME/wcc-env/wsh}"

LIBC=$(gcc -print-file-name=libc.so.6 2>/dev/null || true)
case "$LIBC" in /*) ;; *) LIBC="" ;; esac
[ -n "$LIBC" ] && [ -e "$LIBC" ] || \
	LIBC=$(ls /lib/*/libc.so.6 /lib64/libc.so.6 /lib/libc.so.6 /lib/*/libc.so.6.* 2>/dev/null | head -n1)
[ -n "$LIBC" ] || { echo "!! smoke: no libc.so.6 found"; exit 1; }
# gcc may hand back the linker-script libc.so; we need the real ELF image.
case "$(file -L "$LIBC" 2>/dev/null)" in
	*ELF*) ;;
	*) LIBC=$(readlink -f "$(dirname "$LIBC")/libc.so.6") ;;
esac

echo "== smoke: $(uname -m)  wsh=$WSH  libc=$LIBC"
cd /tmp
out=$(printf 'loadbin("%s")\nprintf("%%s\\n", "WSH-SMOKE-OK")\nexit(0)\n' "$LIBC" | "$WSH" -q 2>&1) || true
echo "$out"
case "$out" in
	*WSH-SMOKE-OK*) echo "== smoke: PASS"; exit 0 ;;
	*)              echo "== smoke: FAIL"; exit 1 ;;
esac
