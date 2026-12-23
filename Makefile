#
# wcc-tests-multiarch-ng
#
# Build WCC/wsh with the pinned wcc-installer inside qemu-user Docker images —
# one parameterised Dockerfile for every architecture — then run the SAL
# benchmark in each and aggregate the results next to the real-hardware runs.
#
#   make binfmt                 # once per host boot: register qemu-user handlers
#   make vendor                 # pull mk_sal_bench.sh / expected_sal.tsv / aggregate.py from the multiarch repo
#   make -k -j4 build           # build every image           (logs/build-<arch>.log)
#   make -k -j4 smoke           # functional smoke test in every image
#   make -k -j2 bench           # SAL benchmark -> results/qemu-<arch>/   (slow: emulation)
#   make aggregate              # MATRIX.md + matrix.csv over results/*/
#   make compare                # qemu-vs-real-hardware divergence report -> COMPARE.md
#
#   make build-sparc64 smoke-sparc64 bench-sparc64   # one arch
#   make shell-sh4                                   # debug shell in an image
#   make list                                        # arch -> platform -> base
#
# Use -k so one broken arch does not stop the rest; keep bench parallelism low
# (emulated runs are CPU-bound).

WCC_REF        ?= baffa1f467d83c6b60ded3cb645cbe34f4ae00c9
BASE_OFFICIAL  ?= debian:trixie
BASE_PORTS     ?= polyarch/debian-ports:latest      # pin by @sha256:... for published results
MULTIARCH      ?= ../wcc-sal-benchmark-multiarch
TOTAL_HOURS    ?= 6
ITER           ?= 80

# ---- architecture table -------------------------------------------------
# Official debian:trixie images:
OFFICIAL := amd64 i386 arm64 armhf ppc64el s390x riscv64
# Debian ports (sid) — no trixie image exists for these:
PORTS    := mips64el powerpc ppc64 sparc64 loong64 alpha hppa m68k sh4
ARCHES   := $(OFFICIAL) $(PORTS)

# arch -> docker buildx platform string (as used by the previous repo)
PLAT_amd64    := linux/amd64
PLAT_i386     := linux/386
PLAT_arm64    := linux/arm64/v8
PLAT_armhf    := linux/arm/v7
PLAT_ppc64el  := linux/ppc64le
PLAT_s390x    := linux/s390x
PLAT_riscv64  := linux/riscv64
PLAT_mips64el := linux/mips64le
PLAT_powerpc  := linux/ppc
PLAT_ppc64    := linux/ppc64
PLAT_sparc64  := linux/sparc64
PLAT_loong64  := linux/loong64
PLAT_alpha    := linux/alpha
PLAT_hppa     := linux/hppa
PLAT_m68k     := linux/m68k
PLAT_sh4      := linux/sh4

# arch -> base image (ports arches use debian-ports, everything else trixie)
base = $(if $(filter $*,$(PORTS)),$(BASE_PORTS),$(BASE_OFFICIAL))
IMG  = wcc-ng-$*

UID := $(shell id -u)
GID := $(shell id -g)

.PHONY: all binfmt vendor list build smoke bench aggregate compare clean
all: build

binfmt:
	docker run --privileged --rm tonistiigi/binfmt --install all

vendor:
	@test -f "$(MULTIARCH)/mk_sal_bench.sh" || { echo "!! set MULTIARCH=/path/to/wcc-sal-benchmark-multiarch"; exit 1; }
	cp "$(MULTIARCH)/mk_sal_bench.sh" bench/mk_sal_bench.sh
	cp "$(MULTIARCH)/expected_sal.tsv" expected_sal.tsv
	cp "$(MULTIARCH)/aggregate.py" aggregate.py
	@echo "== vendored mk_sal_bench.sh, expected_sal.tsv, aggregate.py from $(MULTIARCH)"

list:
	@printf '%-10s %-16s %s\n' ARCH PLATFORM BASE; \
	for a in $(ARCHES); do \
	  case " $(PORTS) " in *" $$a "*) b="$(BASE_PORTS)";; *) b="$(BASE_OFFICIAL)";; esac; \
	  p=$$(make -s --no-print-directory _plat ARCH=$$a); \
	  printf '%-10s %-16s %s\n' $$a $$p $$b; \
	done
_plat:; @echo $(PLAT_$(ARCH))

# ---- per-arch rules ------------------------------------------------------
build-%:
	@mkdir -p logs
	docker buildx build --platform=$(PLAT_$*) --build-arg BASE=$(base) \
		--build-arg WCC_REF=$(WCC_REF) -t $(IMG):latest --load . 2>&1 | tee logs/build-$*.log

smoke-%:
	docker run --rm --platform=$(PLAT_$*) $(IMG):latest smoke

bench-%:
	@mkdir -p results/qemu-$*
	docker run --rm --platform=$(PLAT_$*) \
		-v "$(PWD)/results/qemu-$*:/out" \
		-e BOARD=qemu-$* -e BASE_IMAGE="$(base)" -e WCC_COMMIT="$(WCC_REF)" \
		-e HOST_UID=$(UID) -e HOST_GID=$(GID) \
		-e TOTAL_HOURS=$(TOTAL_HOURS) -e ITER=$(ITER) \
		$(IMG):latest

shell-%:
	docker run --rm -it --platform=$(PLAT_$*) $(IMG):latest bash

# ---- fan-out over all arches --------------------------------------------
build:  $(addprefix build-,$(ARCHES))
smoke:  $(addprefix smoke-,$(ARCHES))
bench:  $(addprefix bench-,$(ARCHES))

aggregate:
	python3 aggregate.py

compare:
	python3 compare.py

clean:
	rm -rf logs sal_bench sal_bench.tgz
