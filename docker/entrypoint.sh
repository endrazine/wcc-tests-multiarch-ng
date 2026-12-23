#!/bin/sh
#
# Container entrypoint.
#   (no args) | bench   run the SAL benchmark, copy the bundle to /out
#   smoke               run the functional smoke test (load libc, call from Lua)
#   <cmd ...>           exec anything else (e.g. `bash` for a shell)
#
# The benchmark driver (mk_sal_bench.sh) is byte-identical to the one used on
# real hardware — comparability depends on that, so this entrypoint does NOT
# alter it. QEMU/emulation provenance is written to a SIDECAR (emulation.json)
# that the host-side compare step reads, leaving arch_metadata.json untouched.
set -eu
WSH="${WSH:-$HOME/wcc-env/wsh}"

emit_sidecar() {
	out="$1"
	distro=$( . /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}" )
	printf '{\n' > "$out/emulation.json"
	printf '  "emulation": "qemu-user",\n'            >> "$out/emulation.json"
	printf '  "base_image": "%s",\n' "${BASE_IMAGE:-unknown}"  >> "$out/emulation.json"
	printf '  "distro": "%s",\n'     "$distro"        >> "$out/emulation.json"
	printf '  "wcc_commit": "%s",\n' "${WCC_COMMIT:-unknown}"  >> "$out/emulation.json"
	printf '  "guest_arch": "%s"\n'  "$(uname -m)"    >> "$out/emulation.json"
	printf '}\n' >> "$out/emulation.json"
}

case "${1:-bench}" in
bench)
	[ -d /out ] || { echo "!! mount a results dir on /out (-v \$PWD/results/qemu-<arch>:/out)"; exit 1; }
	mkdir -p /work && cd /work
	rm -rf sal_bench sal_bench.tgz
	OUTDIR=/work/sal_bench WSH="$WSH" \
	BOARD="${BOARD:-qemu-$(uname -m)}" \
	SEED="${SEED:-1234}" ITER="${ITER:-80}" \
	WSH_TIMEOUT="${WSH_TIMEOUT:-10}" TOTAL_HOURS="${TOTAL_HOURS:-6}" \
		sh /opt/ng/bench/mk_sal_bench.sh
	cp -R /work/sal_bench/. /out/
	cp "$HOME/wcc-env/manifest.txt" /out/install_manifest.txt 2>/dev/null || true
	emit_sidecar /out
	# hand the bundle back to the host user (container runs as root)
	if [ -n "${HOST_UID:-}" ]; then
		chown -R "${HOST_UID}:${HOST_GID:-$HOST_UID}" /out 2>/dev/null || true
	fi
	echo "== results in /out (emulation.json sidecar written)"
	;;
smoke)
	exec sh /opt/ng/tests/smoke.sh
	;;
*)
	exec "$@"
	;;
esac
