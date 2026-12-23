# syntax=docker/dockerfile:1
#
# wcc-tests-multiarch-ng — one parameterised image for every architecture.
#
# The architecture comes from `docker buildx --platform=...` (QEMU-user via
# binfmt); this file only differs per-arch in its BASE image, because the Debian
# ports architectures have no official `debian:trixie` image:
#   BASE=debian:trixie               official: amd64 i386 arm64 armhf ppc64el s390x riscv64
#   BASE=polyarch/debian-ports:...   ports:    mips64el powerpc ppc64 sparc64 loong64 alpha hppa m68k sh4
#
# wsh is built by the wcc-installer. We install the build deps with apt
# up-front (we are root in the image), so the installer finds bfd.h/libelf/...
# system-wide and does not need its rootless apt-get-download path. We pin the
# installer to a commit of `main`, NOT the `v1` tag: v1 force-injects
# `-masm=intel` into CFLAGS for every arch, which only compiles on x86. WCC's
# own wsh Makefile already adds `-masm=intel` on x86_64 only, so the main
# installer builds wsh portably on every architecture. WCC_NO_RUST=1 keeps the
# cosmetic Rust demangler (and crates.io) out of the slow emulated/ports builds.
ARG BASE=debian:trixie
FROM ${BASE}

# Pinned for reproducibility; override with --build-arg.
ARG WCC_REF=baffa1f467d83c6b60ded3cb645cbe34f4ae00c9
ARG INSTALLER_REF=463de9c002c1b24fd55ade566e63f342a303e1ed
ARG WCC_NO_RUST=1
ENV DEBIAN_FRONTEND=noninteractive

WORKDIR /root

# WCC build dependencies, installed system-wide — the exact set from the WCC
# README (tested on Ubuntu 24.04/26.04, matches Debian trixie). bfd.h lives in
# libbfd-dev, with libsframe split into libsframe-dev on 26.04. clang/cargo are
# not needed here (gcc via build-essential; WCC_NO_RUST=1 skips Rust), and the
# apache2/nginx/openssh from the old fortify-PoC repo are irrelevant to the SAL
# benchmark. `apt-get update` on the moving ports (sid) index can 404 a few
# files, so tolerate a partial update. Kept in its own layer for cache reuse.
RUN (apt-get update || apt-get update || true) && \
    apt-get install -y --no-install-recommends \
        bash curl ca-certificates git build-essential dpkg-dev pkg-config file xxd \
        libbfd-dev uthash-dev libelf-dev libzstd-dev \
        libcapstone-dev libreadline-dev libiberty-dev libgsl-dev zlib1g-dev && \
    for p in libsframe-dev binutils-dev; do \
        apt-get install -y --no-install-recommends "$p" || echo "-- optional: $p unavailable on this base, skipping"; \
    done && \
    rm -rf /var/lib/apt/lists/*

# Build + install wsh via the pinned installer. Rootless by design; running as
# root in the container is fine. Fails the build if wsh is absent.
RUN WCC_REF="${WCC_REF}" WCC_NO_RUST="${WCC_NO_RUST}" \
      bash -c "$(curl -fsSL https://raw.githubusercontent.com/endrazine/wcc-installer/${INSTALLER_REF}/install-wcc.sh)" && \
    test -x "$HOME/wcc-env/wsh"

# Benchmark driver (vendored from wcc-sal-benchmark-multiarch via `make vendor`)
# and the container entrypoint. Only mk_sal_bench.sh runs in the image; scoring
# (aggregate.py / expected_sal.tsv) happens on the host.
COPY bench/mk_sal_bench.sh     /opt/ng/bench/mk_sal_bench.sh
COPY tests/smoke.sh            /opt/ng/tests/smoke.sh
COPY docker/entrypoint.sh      /opt/ng/entrypoint.sh

LABEL org.opencontainers.image.title="wcc-tests-multiarch-ng" \
      org.opencontainers.image.source="https://github.com/endrazine/wcc-tests-multiarch-ng"

WORKDIR /work
ENTRYPOINT ["sh", "/opt/ng/entrypoint.sh"]
