# wcc-tests-multiarch-ng

Build the [Witchcraft Compiler Collection](https://github.com/endrazine/wcc)
in **qemu-user Docker images** for 16 architectures using the pinned
[wcc-installer](https://github.com/endrazine/wcc-installer), then run the **SAL
(Source Annotation Language) fault-injection benchmark** in each image and
compare the results against the real-hardware runs.

This is a clean rewrite of `wcc-tests-multiarch`: **one parameterised
Dockerfile** instead of a dozen hand-written ones, the `wcc-installer` one-liner
instead of a bespoke `make install`, and **no per-arch openlibm hooks** — current
WCC links the system `-lm`, so the old `setup-<arch>.sh` stubs are gone.

## Why this exists

The real-hardware matrix (`wcc-sal-benchmark-multiarch`, DOI
[10.5281/zenodo.25539976](https://doi.org/10.5281/zenodo.25539976)) validated the
SAL oracle on silicon. This repo asks a different question: **how faithfully does
QEMU user-mode emulation reproduce it?** qemu-user emulates the MMU and
synthesizes the guest signal frame in software, so the fault channel each arch's
classifier reads — the x86 page-fault error code, the AArch64 ESR `WnR` bit, the
PowerPC `DSISR`, the faulting PC for the instruction-decode arches — is QEMU's
reconstruction, not the hardware's. Where an emulated row matches its
real-hardware row, emulation is faithful for SAL; where it diverges, that is a
measured **emulation-fidelity** finding (reported in `COMPARE.md`), not a wsh
defect. Building and running wsh is expected to be smooth everywhere; read/write
*classification* is the interesting axis.

## Results — what QEMU reproduces

Six architectures were built and benchmarked under qemu-user and diffed against
their real-hardware twins (`make compare` → `COMPARE.md`). amd64 (and i386) run
**natively** on the amd64 host — binfmt does not emulate the host ISA — so amd64
is the control; the genuinely emulated rows are arm64, s390x, riscv64, ppc64le
and ppc64.

| QEMU box | twin | recall | precision | mode | contra­dictions | under-tags | coverage |
|---|---|---|---|---|---|---|---|
| qemu-amd64 *(native control)* | cfarm13 | 96% | 100% | 98% | 0 | 0 | 0 |
| qemu-s390x | cfarm191 | 88% | 100% | 98% | 0 | 0 | 0 |
| qemu-riscv64 | cfarm95 | 96% | 98% | 98% | 0 | 0 | 2 |
| qemu-mips64el | cfarm230 † | 100% | 98% | 98% | 0 | 1 | 3 |
| qemu-arm64 | cfarm30 | 96% | 94% | 87% | **5** | 0 | 6 |
| qemu-ppc64le / qemu-ppc64 | cfarm29 / cfarm436 | — | — | — | — | — | — |

**Contradictions** = QEMU reports an access direction hardware does not, or the
opposite one — the fault-channel fidelity failure. **Under-tags** = QEMU caught a
*subset* of hardware's directions (a trial/path effect, e.g. `strtok`'s in-place
write). **Coverage** = one side never exercised the function (IFUNC dispatch).
**Only arm64 shows contradictions.** († `qemu-mips64el`'s twin is big-endian
`cfarm230`; the contradictions count is endianness-independent, so the fidelity
signal still holds across the endian mismatch.)

The oracle has two platform-dependent steps, and emulation splits them cleanly:

1. **Fault localization** (`si_addr` → which argument faulted) — reproduced
   faithfully on **every** architecture; QEMU's `si_addr` is byte-exact.
2. **Access classification** (read vs write) — reproduced only where it derives
   from **instruction state** (the PC + faulting opcode, which QEMU reproduces),
   and **not** where it derives from an **architected fault-status register**
   that qemu-user does not synthesize.

That yields three tiers:

- **Faithful — instruction-decode channels (s390x, riscv64, mips64el).** Zero
  **contradictions** — read/write classification identical to hardware.
  mips64el's single under-tag is `strtok` arg1 (`in` vs `in+out`): it caught the
  read and missed the in-place write, the same Inout partial seen across real
  hardware — a coverage/path effect, not a fault-channel error.
- **Degraded — AArch64 ESR `WnR` (arm64).** Faults are caught and localized, but
  5 store/output parameters misclassify: `strtol`/`strtoul` endptr tagged `in`
  (should be `out`), and `strcpy`/`strtod`/`strxfrm` over-tagged `in+out`.
  qemu-user populates an ESR whose `WnR` bit is wrong for stores — detection
  (recall 96%) holds, direction (mode 98%→87%) degrades.
- **Collapsed — PowerPC DSISR (ppc64le, ppc64).** Faults are caught and
  localized (1753 SIGs, `faultaddr` correct) but classification is impossible:
  PPC derives read/write solely from the hardware DSISR store bit with no decode
  fallback, and qemu-user does not reconstruct it. Every trial returns
  `mode=Unknown` → **0 TAGs**. Direct probe:
  `memcpy(0x41414141, 0x42424242, …)` → `[SIGSEGV] Unknown 0x42424242 … mode=0x8`.

**Coverage-only differences are not fidelity failures.** Where QEMU tags a
function that hardware left `-`, that is glibc IFUNC dispatch: the emulated
generic CPU picks base implementations that resolve under their public names,
while real silicon (SVE on cfarm30, etc.) dispatches to hidden variant symbols.
QEMU's values match the golden there — emulation, if anything, closes the
IFUNC-naming gap.

**Takeaway:** the SAL oracle is semantically uniform across platforms, so
running it under qemu-user turns it into a probe of the emulator's trap-ABI
fidelity — faithful for instruction state, unfaithful for architected
fault-status registers (ESR wrong; DSISR absent).

## Base images — not all trixie

Debian ships official container images for only the mainstream architectures.
The architectures in Debian **ports** (unstable-only) have no `trixie` image, so
they use the rolling `polyarch/debian-ports` sid snapshot instead. The Dockerfile
takes the base as a build arg; the Makefile picks it per arch:

| Base | Architectures |
|---|---|
| `debian:trixie` (official) | amd64, i386, arm64, armhf, ppc64el, s390x, riscv64 |
| `polyarch/debian-ports:latest` (sid) | mips64el, powerpc, ppc64, sparc64, loong64, alpha, hppa, m68k, sh4 |

`polyarch/debian-ports:latest` is a moving target. For results you publish, pin
it by digest:

```sh
docker buildx imagetools inspect polyarch/debian-ports:latest
make BASE_PORTS=polyarch/debian-ports@sha256:<digest> -k -j4 build
```

The ports rows also carry a different glibc/gcc from the trixie rows, so keep
that in mind when reading cross-rows.

## Quick start

```sh
make binfmt                     # once per host boot (needs --privileged)
make vendor                     # copy mk_sal_bench.sh / expected_sal.tsv / aggregate.py
                                #   from ../wcc-sal-benchmark-multiarch (set MULTIARCH=... otherwise)
make list                       # arch -> docker platform -> base image
make -k -j4 build               # build all 16 images      (logs/build-<arch>.log)
make -k -j4 smoke               # load libc into wsh and call it from Lua
make -k -j2 bench               # SAL benchmark -> results/qemu-<arch>/   (slow under emulation)
make aggregate                  # MATRIX.md + matrix.csv over results/*/
make compare                    # COMPARE.md: qemu-vs-real divergence
```

One arch at a time: `make build-sparc64 smoke-sparc64 bench-sparc64`. Debug
shell: `make shell-sh4`.

The benchmark driver `mk_sal_bench.sh` is **vendored unchanged** from the
real-hardware repo — comparability depends on scoring the emulated runs with the
exact same driver and `aggregate.py`. The container only ever touches
`mk_sal_bench.sh`; `expected_sal.tsv`/`aggregate.py`/`compare.py` run on the host.
QEMU/emulation provenance is written to a `results/qemu-<arch>/emulation.json`
sidecar, leaving `arch_metadata.json` identical in shape to the hardware bundles.

## Producing the comparison

`compare.py` diffs emulated boxes against real-hardware boxes of the same ISA, so
both must be present when you aggregate:

```sh
make vendor
cp -r ../wcc-sal-benchmark-multiarch/results/* results/   # bring the real-hardware boxes in
make bench                                                # (or bench-<arch> per arch)
make aggregate                                            # scores everything together
make compare                                              # COMPARE.md
```

Emulated arches with no real-hardware counterpart (alpha, hppa, m68k, sh4,
powerpc) are listed separately in `COMPARE.md` as emulation-only data points.

## Pinning

- WCC is pinned by `WCC_REF` (default `baffa1f…`, the commit the 24-machine
  hardware matrix was built from — keep it in lockstep so the comparison is
  apples-to-apples). Override: `make WCC_REF=<commit> build`.
- The installer is pinned to a **`main` commit** (`INSTALLER_REF=463de9c…`),
  **not** the `v1` tag: v1 force-injects `-masm=intel` into CFLAGS for every
  architecture, which only compiles on x86. WCC's own wsh Makefile adds
  `-masm=intel` on x86_64 only, so the main installer builds wsh portably
  everywhere. The build deps are `apt-get install`ed in the Dockerfile (we're
  root), so the installer finds them system-wide instead of using its rootless
  download path.
- `WCC_NO_RUST=1` (the Rust demangler is cosmetic and avoids crates.io on the
  slow emulated/ports arches).

## Layout

```
.
├── Dockerfile            # one parameterised image (ARG BASE, WCC_REF)
├── Makefile              # arch table + buildx/binfmt/bench/aggregate/compare
├── docker/entrypoint.sh  # runs mk_sal_bench.sh -> /out, writes emulation.json
├── tests/smoke.sh        # load libc, call a C function from Lua under emulation
├── compare.py            # qemu-vs-real divergence -> COMPARE.md
├── bench/mk_sal_bench.sh # vendored (make vendor)
├── expected_sal.tsv      # vendored (make vendor)
├── aggregate.py          # vendored (make vendor)
└── results/
    └── qemu-<arch>/       # arch_metadata.json, emulation.json, learnwitch.log, ...
```

## License

Harness code: MIT. Benchmark data: CC-BY-4.0.
WCC/wsh: [MIT](https://github.com/endrazine/wcc/blob/master/LICENSE).
