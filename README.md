# ARC GNU Toolchains

## Prerequisites

On Ubuntu:

```sh
sudo apt-get install -y --no-install-recommends \
    autoconf automake autotools-dev curl \
    libmpc-dev libmpfr-dev libgmp-dev libexpat1-dev \
    gawk build-essential libncurses-dev bison flex texinfo \
    gperf libtool patchutils bc zlib1g-dev meson ninja-build python3
```

Regenerate `configure` after editing `configure.ac`:

```sh
autoconf
```

## Configure examples

```sh
# ARC64 little-endian Picolibc (default --with-os=baremetal --with-libc=picolibc)
# Tools: arc64-gf-elf-*, alias arc64-elf-*
./configure --target=arc64 --prefix=$PWD/install

# Classic ARC big-endian Newlib
# Tools: arceb-gf-elf-*, alias arceb-elf32-*
./configure --target=arceb --with-libc=newlib --enable-multilib --prefix=$PWD/install

# ARC-V Newlib (riscv64-gf-elf-* plus riscv64-unknown-elf-* aliases)
./configure --target=riscv64 --with-arch=rv64gc --with-abi=lp64d \
  --with-libc=newlib --prefix=$PWD/install

# --target is only the triplet CPU; --with-arch is not required to match XLEN
./configure --target=riscv32 --with-arch=rv64gc --prefix=$PWD/install

# ARC-V Picolibc (explicit)
./configure --target=riscv32 --with-arch=rv32imac --with-abi=ilp32 \
  --with-libc=picolibc --prefix=$PWD/install
```

## Makefile targets

| Target                     | Description                                                              |
|----------------------------|--------------------------------------------------------------------------|
| `all`                      | Build a full toolchain with TCF scripts and aliases                      |
| `check-gcc-baremetal`      | Run the GCC DejaGnu testsuite                                            |
| `check-binutils-baremetal` | Run the binutils, gas and ld testsuites                                  |
| `check-gdb-baremetal`      | Run the GDB testsuite                                                    |
| `check-newlib-baremetal`   | Run the Newlib testsuite                                                 |
| `check-picolibc-baremetal` | Run the Picolibc tests                                                   |
| `check-libc-baremetal`     | Run the check for the configured `--with-libc=` (`newlib` or `picolibc`) |
| `report`                   | Summarize DejaGnu and Picolibc test counts                               |
| `report-filtered`          | Same results with the family allowlist applied                           |
| `openocd`                  | Build and install OpenOCD                                                |
| `qemu`                     | Build and install QEMU                                                   |

### Testing

The `check-*` targets build the toolchain pieces they need, then run the
testsuite on the simulator chosen with `--with-sim=nsim|qemu` (default `nsim`).
With `--enable-qemu` QEMU is built for testing, otherwise `qemu-system-*` is
taken from `PATH` (as `nsimdrv` for nSIM). DejaGnu is built automatically.

The testsuites are run against the installed toolchain by
`scripts/run-baremetal-tests`. The DejaGnu testsuites use the
`sim-<sim>` board (`gdb-<sim>` for GDB); the Picolibc tests are built with
Meson in the non-nano configuration and run through
`scripts/wrapper/<sim>/<triplet>-run`.

- A failing test does not make the target fail, only a testsuite that produces
  no results. The target is recorded as done in `stamps/`, so a repeat run does
  nothing until you remove the stamp (for example `rm stamps/check-gcc-baremetal`)
  or run `make clean`.
- `<tool>.sum` and `<tool>.log` files (gcc, g++, binutils, gas, ld, gdb, newlib,
  picolibc) are written to `build-tests/results`. The Picolibc ones are
  generated from the Meson test log in the DejaGnu format.
- `build-tests/results/<tool>.sh` reproduces a run without `make`: it sets the
  environment and runs `runtest` (serially) or `meson` in the `<tool>`
  directory of the current directory. Its arguments replace `RUNTESTFLAGS`, for
  example `build-tests/results/gcc.sh dg.exp=<test>.c`.
- `report` and `report-filtered` run the matching `check-*` targets first and
  then print the counts. `report` covers gcc, binutils, gdb and the configured libc.
  `report-filtered` covers gcc, binutils and, for `newlib`, newlib.
- Pass extra DejaGnu arguments with `make check-gcc-baremetal RUNTESTFLAGS="dg.exp=<test>.c"`
  (for Picolibc they are `meson test` arguments).
- `CHECK_TARGET_CFLAGS` selects the multilib to test: flags separated by commas,
  for example `make check-gcc-baremetal CHECK_TARGET_CFLAGS=-march=rv32imac,-mabi=ilp32`.
  The default, `no-flags`, tests the compiler defaults. Picolibc is built and
  tested for this multilib only.
- `CHECK_JOBS` sets the number of parallel jobs for the gcc, g++ and Picolibc
  tests (default 1).

For example, this is how I am going to test HS5x from a multilib ARCv3 toolchain:

```bash
./configure --target=arc64 --enable-multilib --disable-gdb --disable-nano --with-languages=c --with-sim=nsim --prefix=$PWD/install
make -j 4
make check-gcc-baremetal RUNTESTFLAGS=arc64.exp CHECK_TARGET_CFLAGS=-mcpu=hs5x CHECK_JOBS=4
```

## Options

### Required

| Option      | Values                                                 |
|-------------|--------------------------------------------------------|
| `--target=` | `arc`, `arceb`, `arc32`, `arc64`, `riscv32`, `riscv64` |

## Shared

| Option                                   | Default           | Notes                                         |
|------------------------------------------|-------------------|-----------------------------------------------|
| `--prefix=`                              | `/usr/local`      | Install root                                  |
| `--with-vendor=`                         | `gf`              | GNU triplet vendor field                      |
| `--with-os={baremetal,linux}`            | `baremetal`       |                                               |
| `--with-libc={picolibc,newlib}`          | `picolibc`        |                                               |
| `--enable-multilib`                      | disabled          |                                               |
| `--with-multilib-list={reduced,release}` | disabled          |                                               |
| `--enable-gdb`                           | enabled           | Build GDB                                     |
| `--enable-nano`                          | disabled          | Build nano libc                               |
| `--enable-openocd`                       | disabled          | Build OpenOCD                                 |
| `--enable-qemu`                          | disabled          | Build QEMU                                    |
| `--with-languages=`                      | `c,c++`           | GCC stage 2 `--enable-languages`              |
| `--with-*-src=`                          | `src/<component>` | Per-component source path                     |
| `--with-sim={nsim,qemu}`                 | `nsim`            | Use a chosen simulator for testing by default |

### ARC Classic

| Option        | Default | Notes                |
|---------------|---------|----------------------|
| `--with-cpu=` |         | e.g. `archs`, `hs6x` |
| `--with-fpu=` |         | `fpus`, `fpud`       |

### ARC-V

| Option                       | Default             | Notes                       |
|------------------------------|---------------------|-----------------------------|
| `--with-arch=`               | `rv32gc` / `rv64gc` |                             |
| `--with-abi=`                | derived from arch   |                             |
| `--with-tune=`               |                     |                             |
| `--with-isa-spec=`           | `20191213`          |                             |
| `--with-cmodel=`             | `medlow`            |                             |
| `--with-multilib-generator=` |                     | Implies `--enable-multilib` |

After install, `*-unknown-elf-*` symlinks are created unless `--with-vendor=unknown`.
