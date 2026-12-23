#!/bin/bash
#
# Run a testsuite against an installed baremetal or RISC-V Linux toolchain.
# See usage below or run with --help.

set -euo pipefail

SCRIPTS_DIR=$(dirname "$(readlink -f "$0")")
DEJAGNU_CONFIG=$SCRIPTS_DIR/dejagnu/site.exp
WRAPPERS_DIR=$SCRIPTS_DIR/wrapper
CROSSFILES_DIR=$(dirname "$SCRIPTS_DIR")/crossfiles

# Meson options for the Picolibc tests: CONFIGURE_PICOLIBC (the non-nano
# variant) and CONFIGURE_PICOLIBC_COMMON of Makefile.in, which must be kept in
# sync, without the installation directories. The multilib flags are in the
# cross file, so only one variant is built.
PICOLIBC_OPTIONS=(
    -Doptimization=2
    -Dio-c99-formats=true
    -Dio-long-long=true
    -Dio-long-double=true
    -Dio-percent-b=true
    -Dprintf-percent-n=true
    -Dfast-bufio=true
    -Dmb-capable=true
    -Dio-wchar=true
    -Dfast-strcmp=true
    -Dfast-memfuncs=true
    -Dincludedir=include
    -Dsystem-libc=true
    -Dposix-console=true
    -Dwant-math-errno=true
    -Dassert-verbose=true
    -Ddebug=true
    -Dwerror=true
    -Dtests=true
    -Dmultilib=false
)

# CFLAGS_FOR_TARGET and CFLAGS_FOR_TARGET_PICOLIBC of Makefile.in without -O2,
# which is -Doptimization=2.
PICOLIBC_CFLAGS="-ffunction-sections -fno-common -ftls-model=local-exec"

usage() {
    cat <<'EOF'
Usage: run-tests.sh --tool=TOOL --toolchain-dir=DIR --simulator=SIM
                    --mode=MODE --results-dir=DIR [options]

Run a testsuite against an installed baremetal or RISC-V Linux toolchain.

Options:
  --tool=TOOL           binutils, gas, ld, gcc, g++, libstdc++, gdb, newlib
                        (Newlib toolchains) or picolibc (Picolibc toolchains)
  --toolchain-dir=DIR   toolchain installation prefix
  --simulator=SIM       nsim or qemu
  --mode=MODE           dejagnu (sim-nsim or sim-qemu board), wrapper
                        (sim-general board or Meson with a simulator wrapper)
                        or gdb (gdb-nsim or gdb-qemu board, for gdb)
  --results-dir=DIR     where to save the results
  --work-dir=DIR        where to run the testsuites (default: ./work)
  --src=DIR             directory with the binutils, gcc, gdb, newlib and
                        picolibc sources
  --NAME-src=DIR        NAME sources (default: <--src>/NAME), where NAME is
                        binutils, gcc, gdb, newlib or picolibc
  --dejagnu-dir=DIR     DejaGnu installation prefix (default: runtest from PATH)
  --nsim-home-dir=DIR   nSIM installation, NSIM_HOME (default: nsimdrv from
                        PATH)
  --qemu-home-dir=DIR   QEMU installation prefix (default: QEMU from PATH)
  --runtest-flags=ARGS  extra runtest arguments, e.g. 'execute.exp=2000*';
                        extra 'meson test' arguments for picolibc
  -j N, --jobs=N        parallel jobs for gcc, g++, libstdc++ and picolibc
  --oslib=OSLIB         semihost (default) or hostlink (ARC with
                        --simulator=nsim --mode=dejagnu only); baremetal
                        toolchains only
  --allowlist-dir=DIR   allowlist directory for <tool>.filtered.sum
                        (default: scripts/allowlist)
  --enable-filter       generate <tool>.filtered.sum (default)
  --disable-filter      do not generate <tool>.filtered.sum

Multilib options (they must select a multilib of the toolchain unless they are
the compiler defaults):
  --with-cpu=CPU        -mcpu (ARC)
  --with-arch=ARCH      -march (RISC-V)
  --with-abi=ABI        -mabi (RISC-V)
  --with-tune=TUNE      -mtune (RISC-V)
  --with-cmodel=MODEL   -mcmodel (RISC-V)
  --target-cflags=LIST  extra flags separated by commas (e.g. -mfpu=fpud,-mwide)
                        or no-flags (default)

Toolchains are baremetal or Linux (glibc), as the target triplet tells.

DejaGnu testsuites are run out of the source tree with a generated site.exp
and the boards of scripts/dejagnu. --mode=wrapper runs programs on the
sim-general board through scripts/wrapper/{nsim,qemu}/<triplet>-run (user-mode
QEMU for Linux toolchains).

The Picolibc tests are built with Meson from the Picolibc sources and run by
"meson test" through the scripts/wrapper/{nsim,qemu}/<triplet>-run wrappers
(--mode=wrapper).

--results-dir receives <tool>.sum, <tool>.filtered.sum (unless
--disable-filter), <tool>.log, <tool>.site.exp and <tool>.info, or picolibc.sum
(made from the Meson results), picolibc.filtered.sum, picolibc.log,
picolibc.cross.txt and picolibc.info. <tool>.info records simulator, mode,
oslib (empty for Linux), DejaGnu board (or picolibc for Picolibc) and
multilib/--target-cflags as options separated by "/". A failing test does not
make the script fail; it fails only if the testsuite produced no .sum file.
EOF
}

log() {
    echo "run-tests: $*"
}

die() {
    echo "run-tests: error: $*" >&2
    exit 1
}

# Command line

tool=
toolchain_dir=
simulator=
mode=
board=
results_dir=
work_dir=work
src=
binutils_src=
gcc_src=
gdb_src=
newlib_src=
picolibc_src=
dejagnu_dir=
nsim_home_dir=
qemu_home_dir=
runtest_flags=
jobs=1
oslib=
allowlist_dir=
filter=yes
with_cpu=
with_arch=
with_abi=
with_tune=
with_cmodel=
target_cflags=no-flags

parse_args() {
    while [ $# -gt 0 ]; do
        case $1 in
            --tool=*) tool=${1#*=} ;;
            --toolchain-dir=*) toolchain_dir=${1#*=} ;;
            --simulator=*) simulator=${1#*=} ;;
            --mode=*) mode=${1#*=} ;;
            --results-dir=*) results_dir=${1#*=} ;;
            --work-dir=*) work_dir=${1#*=} ;;
            --src=*) src=${1#*=} ;;
            --binutils-src=*) binutils_src=${1#*=} ;;
            --gcc-src=*) gcc_src=${1#*=} ;;
            --gdb-src=*) gdb_src=${1#*=} ;;
            --newlib-src=*) newlib_src=${1#*=} ;;
            --picolibc-src=*) picolibc_src=${1#*=} ;;
            --dejagnu-dir=*) dejagnu_dir=${1#*=} ;;
            --nsim-home-dir=*) nsim_home_dir=${1#*=} ;;
            --qemu-home-dir=*) qemu_home_dir=${1#*=} ;;
            --runtest-flags=*) runtest_flags=${1#*=} ;;
            --jobs=*) jobs=${1#*=} ;;
            -j) [ $# -ge 2 ] || die "-j requires a value"; jobs=$2; shift ;;
            -j*) jobs=${1#-j} ;;
            --oslib=*) oslib=${1#*=} ;;
            --allowlist-dir=*) allowlist_dir=${1#*=} ;;
            --enable-filter) filter=yes ;;
            --disable-filter) filter=no ;;
            --with-cpu=*) with_cpu=${1#*=} ;;
            --with-arch=*) with_arch=${1#*=} ;;
            --with-abi=*) with_abi=${1#*=} ;;
            --with-tune=*) with_tune=${1#*=} ;;
            --with-cmodel=*) with_cmodel=${1#*=} ;;
            --target-cflags=*) target_cflags=${1#*=} ;;
            -h|--help) usage; exit 0 ;;
            *) die "unknown option '$1'; see --help" ;;
        esac
        shift
    done
}

check_args() {
    local option var

    for option in tool toolchain-dir simulator mode results-dir; do
        var=${option//-/_}
        [ -n "${!var}" ] || die "--$option is required"
    done

    case $tool in
        binutils|gas|ld|gcc|g++|libstdc++|gdb|newlib|picolibc) ;;
        *) die "unknown tool '$tool'" ;;
    esac
    case $simulator in
        nsim|qemu) ;;
        *) die "unknown simulator '$simulator'" ;;
    esac
    case $mode in
        dejagnu) board=sim-$simulator ;;
        wrapper) board=sim-general ;;
        gdb)     board=gdb-$simulator ;;
        *) die "unknown mode '$mode'" ;;
    esac
    case $oslib in
        ""|semihost|hostlink) ;;
        *) die "unknown oslib '$oslib'" ;;
    esac

    if [ "$tool" = gdb ] && [ "$mode" != gdb ]; then
        die "--tool=gdb requires --mode=gdb"
    fi
    if [ "$tool" != gdb ] && [ "$mode" = gdb ]; then
        die "--mode=gdb requires --tool=gdb"
    fi
    if [ "$tool" = picolibc ] && [ "$mode" != wrapper ]; then
        die "--tool=picolibc requires --mode=wrapper"
    fi
    if ! [[ $jobs =~ ^[1-9][0-9]*$ ]]; then
        die "--jobs must be a positive number"
    fi

    for var in toolchain_dir results_dir work_dir src binutils_src gcc_src gdb_src \
               newlib_src picolibc_src dejagnu_dir nsim_home_dir qemu_home_dir \
               allowlist_dir; do
        if [ -n "${!var}" ]; then
            printf -v "$var" '%s' "$(realpath -ms -- "${!var}")"
        fi
    done
}

# Print the NAME source tree given by --NAME-src or --src.
source_dir() {
    local var=${1}_src
    if [ -n "${!var}" ]; then
        echo "${!var}"
    elif [ -n "$src" ]; then
        echo "$src/$1"
    else
        die "--src or --$1-src is required"
    fi
}

# Toolchain

# Set bindir, triplet, gcc, tooldir, family ("arc" or "riscv"), category
# ("baremetal" or "linux"), libc ("newlib", "picolibc" or "glibc") and
# newlib_h for --toolchain-dir.
detect_toolchain() {
    local compiler machines=

    bindir=$toolchain_dir/bin
    # Toolchains may also install aliases (e.g. riscv64-elf-gcc); they must
    # report the same triplet. *-tcf-gcc wrappers are skipped.
    for compiler in "$bindir"/*-gcc; do
        if [ -x "$compiler" ] && [[ $compiler != *-tcf-gcc ]]; then
            machines+=$("$compiler" -dumpmachine)$'\n'
        fi
    done
    machines=$(printf '%s' "$machines" | sort -u)
    [ -n "$machines" ] || die "no *-gcc found in $bindir"
    if [ "$(wc -l <<< "$machines")" -ne 1 ]; then
        die "several targets found in $bindir: $(echo $machines)"
    fi

    triplet=$machines
    gcc=$bindir/$triplet-gcc
    [ -x "$gcc" ] || die "$triplet-gcc not found in $bindir"
    tooldir=$toolchain_dir/$triplet

    case $triplet in
        arc*) family=arc ;;
        riscv*) family=riscv ;;
        *) die "unsupported target '$triplet'" ;;
    esac

    newlib_h=$tooldir/include/newlib.h
    if [[ $triplet == *-linux* ]]; then
        category=linux
        # The environment of a Linux triplet is gnu, uclibc or musl. uClibc
        # also installs gnu/libc-version.h.
        [[ $triplet == *-linux-gnu* ]] || die "only glibc is supported for Linux toolchains"
        libc=glibc
    else
        category=baremetal
        if [ -f "$tooldir/include/picolibc.h" ]; then
            libc=picolibc
        elif [ -f "$newlib_h" ]; then
            libc=newlib
        else
            die "neither picolibc.h nor newlib.h found in $tooldir/include"
        fi
    fi
}

# Check the options that depend on the toolchain and set the default oslib of
# baremetal toolchains.
check_toolchain_args() {
    if [ "$tool" = newlib ] || [ "$tool" = picolibc ]; then
        [ "$libc" = "$tool" ] || die "--tool=$tool requires a ${tool^} toolchain"
    fi

    if [ "$category" = linux ]; then
        [ "$family" = riscv ] || die "Linux toolchains are supported only for RISC-V targets"
        [ -z "$oslib" ] || die "--oslib is not supported for Linux toolchains"
        if [ "$simulator" != qemu ] || [ "$mode" != wrapper ]; then
            die "Linux toolchains require --simulator=qemu and --mode=wrapper"
        fi
        return
    fi

    oslib=${oslib:-semihost}
    if [ "$tool" = picolibc ] && [ "$oslib" != semihost ]; then
        die "--tool=picolibc supports only --oslib=semihost"
    fi
    if [ "$oslib" = hostlink ]; then
        [ "$family" = arc ] || die "--oslib=hostlink is supported only for ARC targets"
        if [ "$simulator" != nsim ] || [ "$mode" != dejagnu ]; then
            die "--oslib=hostlink requires --simulator=nsim and --mode=dejagnu"
        fi
    fi
}

# ARCv1/ARCv2 targets, as opposed to ARC64.
is_arc_classic() {
    case ${triplet%%-*} in
        arc|arceb) return 0 ;;
        *) return 1 ;;
    esac
}

# Multilib flags

# Set flags to the multilib flags of --with-* and --target-cflags and
# target_board to the runtest --target_board value.
multilib_flags() {
    local flag parts

    flags=()
    if [ "$family" = arc ]; then
        if [ -n "$with_arch$with_abi$with_tune$with_cmodel" ]; then
            die "--with-arch, --with-abi, --with-tune and --with-cmodel are not supported for ARC targets"
        fi
        if [ -n "$with_cpu" ]; then flags+=("-mcpu=$with_cpu"); fi
    else
        [ -z "$with_cpu" ] || die "--with-cpu is not supported for RISC-V targets"
        if [ -n "$with_arch" ]; then flags+=("-march=$with_arch"); fi
        if [ -n "$with_abi" ]; then flags+=("-mabi=$with_abi"); fi
        if [ -n "$with_tune" ]; then flags+=("-mtune=$with_tune"); fi
        if [ -n "$with_cmodel" ]; then flags+=("-mcmodel=$with_cmodel"); fi
    fi

    IFS=$', \t' read -ra parts <<< "$target_cflags"
    if [ "${parts[*]}" != no-flags ]; then
        for flag in "${parts[@]}"; do
            if [ -n "$flag" ]; then flags+=("$flag"); fi
        done
    fi

    # Multilib flags are separated by '/' in the --target_board value.
    target_board=$board
    for flag in "${flags[@]}"; do
        if [[ $flag == */* || $flag == *" "* ]]; then
            die "invalid multilib flag '$flag'"
        fi
        target_board+=/$flag
    done
}

# Die unless the flags select a multilib of the compiler. GCC silently falls
# back to the default multilib for unknown combinations and then links
# libraries built for other options. Falling back is fine only when the flags
# are the compiler defaults, i.e. do not change the predefined macros.
check_multilib() {
    local selected defaults

    [ ${#flags[@]} -gt 0 ] || return 0
    if ! selected=$("$gcc" "${flags[@]}" -E -dM -x c /dev/null 2>&1); then
        die "the compiler rejects '${flags[*]}':"$'\n'"$selected"
    fi
    defaults=$("$gcc" -E -dM -x c /dev/null)
    if [ "$("$gcc" "${flags[@]}" -print-multi-directory)" = . ] &&
       [ "$(sort <<< "$selected")" != "$(sort <<< "$defaults")" ]; then
        die "'${flags[*]}' does not select a multilib of the toolchain; see ${gcc##*/} -print-multi-lib"
    fi
}

# Check that the selected target configuration is supported by --simulator.
check_target_simulator() {
    local defines

    [ "$family" = arc ] || return 0
    defines=$("$gcc" "${flags[@]}" -E -dM -x c /dev/null)
    if grep -qE '#define __ARC_(FPX_QUARK|FPU_QUARK2)__ ' <<< "$defines"; then
        die "QuarkSE EM is not supported"
    fi
    if [ "$simulator" = qemu ]; then
        if grep -q '#define __BIG_ENDIAN__ ' <<< "$defines"; then
            die "--simulator=qemu is not supported for big-endian ARC"
        fi
        if grep -qE '#define __ARC(600|601|700)__ ' <<< "$defines"; then
            die "--simulator=qemu is not supported for ARC600/ARC700 targets"
        fi
    fi
}

# Environment

# Export the DEJAGNU_* variables the boards need for the toolchain and oslib
# (empty for Linux toolchains).
set_board_env() {
    unset DEJAGNU_CFLAGS DEJAGNU_LDFLAGS DEJAGNU_LDSCRIPT \
          DEJAGNU_NEEDS_STATUS_WRAPPER DEJAGNU_NSIM_HOSTLINK

    case $family/$libc/$oslib in
        arc/newlib/semihost)
            export DEJAGNU_CFLAGS=
            export DEJAGNU_LDFLAGS="-specs=nsim.specs -Wl,-defsym=__DEFAULT_HEAP_SIZE=256M -Wl,-defsym=__DEFAULT_STACK_SIZE=1024M"
            # Semihosting does not pass the exit code to the simulator.
            export DEJAGNU_NEEDS_STATUS_WRAPPER=1
            ;;
        arc/newlib/hostlink)
            export DEJAGNU_CFLAGS=
            export DEJAGNU_LDFLAGS="-specs=hl.specs -Wl,-defsym=__DEFAULT_HEAP_SIZE=256M -Wl,-defsym=__DEFAULT_STACK_SIZE=1024M"
            export DEJAGNU_NSIM_HOSTLINK=1
            ;;
        arc/picolibc/semihost)
            export DEJAGNU_CFLAGS=
            # Move flash off 0x0 so __weak_vector_table does not alias NULL.
            export DEJAGNU_LDFLAGS="-specs=picolibcpp.specs --crt0=semihost --oslib=semihost -Wl,--no-warn-rwx-segments -Wl,-defsym=__flash=0x1000 -Wl,-defsym=__flash_size=256M -Wl,-defsym=__ram=0x40000000 -Wl,-defsym=__ram_size=512M -Wl,-defsym=__stack_size=64M"
            ;;
        arc/picolibc/hostlink)
            export DEJAGNU_CFLAGS=
            export DEJAGNU_LDFLAGS="-specs=picolibcpp.specs --crt0=hl --oslib=hl -Wl,--no-warn-rwx-segments -Wl,-defsym=__flash=0x1000 -Wl,-defsym=__flash_size=256M -Wl,-defsym=__ram=0x40000000 -Wl,-defsym=__ram_size=512M -Wl,-defsym=__stack_size=64M"
            export DEJAGNU_NSIM_HOSTLINK=1
            ;;
        riscv/newlib/semihost)
            export DEJAGNU_CFLAGS=
            export DEJAGNU_LDFLAGS="-specs=semihost.specs -specs=arcv.specs --crt0=no-csr -Wl,-defsym=txtmem_addr=0x80000000 -Wl,-defsym=txtmem_len=32M -Wl,-defsym=datamem_addr=0x82000000 -Wl,-defsym=datamem_len=32M"
            export DEJAGNU_LDSCRIPT="-T arcv.ld"
            ;;
        riscv/picolibc/semihost)
            export DEJAGNU_CFLAGS=
            export DEJAGNU_LDFLAGS="-specs=picolibcpp.specs --crt0=semihost --oslib=semihost -Wl,-defsym=__flash=0x80000000 -Wl,-defsym=__flash_size=32M -Wl,-defsym=__ram=0x82000000 -Wl,-defsym=__ram_size=32M"
            export DEJAGNU_LDSCRIPT="-T picolibcpp.ld"
            ;;
        riscv/glibc/)
            export DEJAGNU_CFLAGS=
            export DEJAGNU_LDFLAGS=
            ;;
        */*/)
            die "Linux toolchains are not supported for $triplet"
            ;;
        *)
            die "--oslib=$oslib is not supported for $triplet"
            ;;
    esac

    # Picolibc for ARCv2 does not fully support small data. The GDB
    # testsuite also builds programs with more small-data objects than the
    # ARC small-data relocation range can hold.
    if is_arc_classic && { [ "$libc" = picolibc ] || [ "$tool" = gdb ]; }; then
        export DEJAGNU_CFLAGS="${DEJAGNU_CFLAGS:+$DEJAGNU_CFLAGS }-mno-sdata"
    fi
}

# Set wrapper to the scripts/wrapper program that runs the toolchain programs
# in --mode=wrapper.
find_wrapper() {
    wrapper=$WRAPPERS_DIR/$simulator/$triplet-run
    [ -x "$wrapper" ] || die "$wrapper not found"
}

# Put the simulator wrappers (for --mode=wrapper), the toolchain, DejaGnu,
# nSIM and QEMU first in PATH.
set_path() {
    local paths=()

    if [ "$mode" = wrapper ]; then
        find_wrapper
        paths+=("$(dirname "$wrapper")")
    fi
    paths+=("$bindir")
    if [ -n "$dejagnu_dir" ]; then
        paths+=("$dejagnu_dir/bin")
    fi
    if [ -n "$nsim_home_dir" ]; then
        [ -x "$nsim_home_dir/bin/nsimdrv" ] || die "bin/nsimdrv not found in $nsim_home_dir"
        paths+=("$nsim_home_dir/bin")
        export NSIM_HOME=$nsim_home_dir
    fi
    if [ -n "$qemu_home_dir" ]; then
        [ -d "$qemu_home_dir/bin" ] || die "bin not found in $qemu_home_dir"
        paths+=("$qemu_home_dir/bin")
    fi
    paths+=("$PATH")
    # The gdb-* boards call ss(8), which is in /usr/sbin on some
    # distributions.
    if [ "$mode" = gdb ]; then
        paths+=(/usr/sbin)
    fi
    PATH=$(IFS=:; echo "${paths[*]}")
}

set_environment() {
    if [ "$tool" != picolibc ]; then
        export DEJAGNU=$DEJAGNU_CONFIG
        export LC_ALL=C
        set_board_env
    fi
    set_path

    if [ "$tool" = picolibc ]; then
        command -v meson > /dev/null || die "meson not found"
        command -v ninja > /dev/null || die "ninja not found"
        if [ "$simulator" = nsim ] && ! command -v nsimdrv > /dev/null; then
            die "nsimdrv not found; use --nsim-home-dir"
        fi
    else
        command -v runtest > /dev/null || die "runtest not found; use --dejagnu-dir"
        if [ "$simulator" = nsim ] &&
           { [ "$mode" = wrapper ] || [ -z "${DEJAGNU_NSIM_EXE+set}" ]; } &&
           ! command -v nsimdrv > /dev/null; then
            die "nsimdrv not found; use --nsim-home-dir"
        fi
    fi
}

# site.exp

# Print a Tcl command that sets variable $1 to $2.
tcl_set() {
    if [[ $2 == *[{}\\]* ]]; then
        die "cannot quote '$2' for Tcl"
    fi
    echo "set $1 {$2}"
}

# Print the value of variable $1 (development or experimental) of
# bfd/development.sh, or true.
development_value() {
    local value
    value=$(sed -n "s/^$1=\([[:alnum:]_]*\).*/\1/p" "$component_src/bfd/development.sh" | tail -n 1)
    echo "${value:-true}"
}

binutils_site_exp() {
    local pair name

    [ -f "$component_src/bfd/development.sh" ] ||
        die "$component_src/bfd/development.sh not found"
    tcl_set development "$(development_value development)"
    tcl_set experimental "$(development_value experimental)"
    tcl_set enable_libctf yes

    # Some programs have no fallback to the installed tools in
    # config/default.exp.
    for pair in AS:as LD:ld NM:nm ADDR2LINE:addr2line AR:ar CXXFILT:c++filt \
                ELFEDIT:elfedit OBJCOPY:objcopy OBJDUMP:objdump RANLIB:ranlib \
                READELF:readelf SIZE:size STRINGS:strings STRIP:strip; do
        tcl_set "${pair%%:*}" "$bindir/$triplet-${pair#*:}"
    done
    tcl_set CC_FOR_TARGET "$gcc"
    tcl_set CXX_FOR_TARGET "$bindir/$triplet-g++"

    if [ "$tool" = binutils ]; then
        # binutils/Makefile.am passes it to runtest with -O0 appended.
        tcl_set CFLAGS_FOR_TARGET "-g -O0"
    elif [ "$tool" = ld ]; then
        # The ld testsuite also uses lowercase variables.
        for name in ld as nm objdump objcopy ar strip size; do
            tcl_set "$name" "$bindir/$triplet-$name"
        done
        # ld passes it to the compiler with -B, so that the tested ld is used.
        if [ -d "$tooldir/bin" ]; then
            tcl_set ld_testsuite_bindir "$tooldir/bin"
        fi
    fi
}

newlib_site_exp() {
    local header=$tooldir/include/_newlib_version.h version=

    if [ -f "$header" ]; then
        version=$(sed -n 's/.*#define[[:space:]]\+_NEWLIB_VERSION[[:space:]]\+"\([^"]*\)".*/\1/p' "$header")
    fi
    if [ -n "$version" ]; then
        tcl_set tool_version "$version"
    fi
}

# Print the local site.exp. The runtest working directory is the current
# directory when site.exp is read, so the same file works in any directory.
site_exp() {
    tcl_set srcdir "$testsuite_dir"
    echo "set tmpdir [pwd]"
    tcl_set target_triplet "$triplet"
    tcl_set target_alias "$triplet"

    case $tool in
        binutils|gas|ld)
            binutils_site_exp
            ;;
        gcc|g++)
            echo "set rootme [pwd]"
            tcl_set libiconv ""
            tcl_set CFLAGS ""
            tcl_set CXXFLAGS ""
            tcl_set GCC_UNDER_TEST "$gcc"
            tcl_set GXX_UNDER_TEST "$bindir/$triplet-g++"
            ;;
        libstdc++)
            tcl_set libiconv ""
            ;;
        newlib)
            newlib_site_exp
            ;;
        gdb)
            tcl_set GDB "$bindir/$triplet-gdb"
            tcl_set enable_libctf yes
            echo 'source $srcdir/lib/append_gdb_boards_dir.exp'
            ;;
    esac
}

# DejaGnu testsuites

# Fix the timestamps of generated files in the GCC sources, which
# gcc.dg/cpp/_Pragma3.c and direct2s.c depend on. gcc_update creates a
# temporary file in the sources, so the timestamps of the source directory
# are restored: Makefile.in rebuilds the toolchain when it is newer.
touch_gcc_files() {
    local stamp

    stamp=$(mktemp)
    touch -r "$component_src" "$stamp"
    if ! (cd "$component_src" && contrib/gcc_update --silent --touch) > /dev/null 2>&1; then
        log "warning: 'contrib/gcc_update --touch' failed in $component_src"
    fi
    touch -r "$stamp" "$component_src" 2> /dev/null || true
    rm -f "$stamp"
}

# Create the files some testsuites expect in the build tree.
prepare_workdir() {
    case $tool in
        gdb)
            # crosstool-NG links GDB statically against a termcap-only ncurses
            # without an 'ansi' fallback, while GDB's TUI harness sets
            # TERM=ansi. Provide a termcap file from the host terminfo database
            # if TERMCAP is not set. Pass -r -T so color capabilities (Co, AF,
            # AB) are not stripped for BSD termcap compatibility/size limits.
            if [ -z "${TERMCAP:-}" ] && command -v infocmp > /dev/null; then
                local termcap=$workdir/termcap term
                for term in ansi ansiw ansis xterm-256color vt100 dumb; do
                    infocmp -C -r -T "$term" 2>/dev/null || true
                done > "$termcap"
                if [ -s "$termcap" ]; then
                    export TERMCAP=$termcap
                fi
            fi
            # gdb/contrib/gdb-add-index.sh defaults OBJCOPY and READELF to the
            # host tools if unset, which fail on cross-target ELF binaries.
            export OBJCOPY="$bindir/$triplet-objcopy"
            export READELF="$bindir/$triplet-readelf"
            # gdb.base/style.exp runs "set data-directory Makefile" expecting
            # a regular file named Makefile in the testsuite build directory.
            touch "$workdir/Makefile"
            ;;
        ld)
            # The test plugins exist only in the ld build tree. With an empty
            # libtool file ld-plugin/plugin.exp skips them instead of failing.
            touch "$workdir/libldtestplug.la"
            ;;
        newlib)
            # Read by newlib.locale/UTF-8.exp through $objdir, which is the
            # current directory.
            mkdir -p "$workdir/targ-include"
            cp "$newlib_h" "$workdir/targ-include/"
            ;;
    esac
}

# Merge the .sum and .log files of the parallel jobs with
# contrib/dg-extract-results.py of GCC.
merge_results() {
    local ext i options parts

    for ext in sum log; do
        parts=()
        for i in $(seq "$jobs"); do
            if [ -f "$workdir/$i/$tool.$ext" ]; then
                parts+=("$workdir/$i/$tool.$ext")
            fi
        done
        [ ${#parts[@]} -gt 0 ] || return 0

        options=()
        if [ "$ext" = log ]; then options=(-L); fi
        python3 "$component_src/contrib/dg-extract-results.py" "${options[@]}" "${parts[@]}" \
            > "$workdir/$tool.$ext" ||
            die "cannot merge $tool.$ext files; see runtest.out in $workdir/*"
    done
}

# Run the runtest command in $jobs processes sharing the tests through
# GCC_RUNTEST_PARALLELIZE_DIR. Each one runs in its own $workdir/<n>
# directory; its output goes to runtest.out there.
run_parallel() {
    local i jobdir pids=()

    log "running ${runtest[*]} in $workdir with $jobs jobs"
    mkdir "$workdir/parallel"
    # Background jobs ignore SIGINT, so stop them if the script is
    # interrupted.
    trap 'kill "${pids[@]}" 2> /dev/null; exit 1' INT TERM
    for i in $(seq "$jobs"); do
        jobdir=$workdir/$i
        mkdir "$jobdir"
        cp "$workdir/site.exp" "$jobdir/"
        (cd "$jobdir" && GCC_RUNTEST_PARALLELIZE_DIR=$workdir/parallel exec "${runtest[@]}") \
            > "$jobdir/runtest.out" 2>&1 &
        pids+=($!)
    done
    wait "${pids[@]}" || true
    trap - INT TERM

    merge_results
}

run_dejagnu() {
    local component subdir

    case $tool in
        binutils) component=binutils subdir=binutils/testsuite ;;
        gas) component=binutils subdir=gas/testsuite ;;
        ld) component=binutils subdir=ld/testsuite ;;
        gcc|g++) component=gcc subdir=gcc/testsuite ;;
        libstdc++) component=gcc subdir=libstdc++-v3/testsuite ;;
        gdb) component=gdb subdir=gdb/testsuite ;;
        newlib) component=newlib subdir=newlib/testsuite ;;
    esac
    component_src=$(source_dir "$component")
    testsuite_dir=$component_src/$subdir
    [ -d "$testsuite_dir" ] || die "$testsuite_dir not found"

    rm -rf "$workdir"
    mkdir -p "$workdir"
    site_exp > "$workdir/site.exp"
    prepare_workdir
    if [ "$tool" = gcc ] || [ "$tool" = g++ ]; then
        touch_gcc_files
    fi

    # A failing test makes runtest exit with a non-zero status.
    runtest=(runtest --tool "$tool" "--target_board=$target_board" "${extra_args[@]}")
    case $tool in
        gcc|g++|libstdc++)
            if [ "$jobs" -gt 1 ]; then
                run_parallel
                return
            fi
            ;;
    esac
    log "running ${runtest[*]} in $workdir"
    (cd "$workdir" && "${runtest[@]}") || true
}

# Picolibc

# Print $1 as a Meson string literal.
meson_string() {
    local value=${1//\\/\\\\}
    printf "'%s'" "${value//\'/\\\'}"
}

# Print the arguments as a Meson array of strings.
meson_array() {
    local item separator= result=[

    for item in "$@"; do
        result+=$separator$(meson_string "$item")
        separator=", "
    done
    echo "$result]"
}

# Print the Meson cross file for the Picolibc tests: the toolchain programs
# with the multilib flags and the simulator wrapper, and the host machine and
# the properties of crossfiles/cross-<cpu>-tests.txt.
cross_file() {
    local template=$CROSSFILES_DIR/cross-${triplet%%-*}-tests.txt name
    # The tests are linked with the Picolibc being tested.
    local cflags=(-nostdlib "${flags[@]}")

    [ -f "$template" ] || die "$template not found"
    # Picolibc for ARCv2 does not fully support small data.
    if is_arc_classic; then cflags+=(-mno-sdata); fi

    echo "[binaries]"
    echo "c = $(meson_array "$gcc" "${cflags[@]}")"
    echo "cpp = $(meson_array "$bindir/$triplet-g++" "${cflags[@]}")"
    for name in ar as nm strip; do
        echo "$name = $(meson_string "$bindir/$triplet-$name")"
    done
    echo "exe_wrapper = $(meson_array "$wrapper")"
    echo
    awk '/^\[/ { keep = ($0 != "[binaries]") } keep' "$template"
}

# Print picolibc.sum in DejaGnu format from the Meson JSON test log $1.
picolibc_sum() {
    local name result status label
    local -A counts=()

    echo "Test run by ${USER:-unknown} on $(date '+%a %b %e %H:%M:%S %Y')"
    echo "Target is $triplet"
    echo
    printf '\t\t=== picolibc tests ===\n\n'
    echo "Schedule of variations:"
    echo "    $target_board"
    echo
    echo "Running target $target_board"

    while IFS=$'\t' read -r name result; do
        case $result in
            OK) status=PASS ;;
            FAIL|TIMEOUT) status=FAIL ;;
            EXPECTEDFAIL) status=XFAIL ;;
            UNEXPECTEDPASS) status=XPASS ;;
            SKIP) status=UNSUPPORTED ;;
            *) status=UNRESOLVED ;;
        esac
        counts[$status]=$(( ${counts[$status]:-0} + 1 ))
        echo "$status: $name"
    done < <(sed -n 's/^{"name": "\([^"]*\)".*", "result": "\([A-Z]*\)".*/\1\t\2/p' "$1" |
             LC_ALL=C sort)

    printf '\n\t\t=== picolibc Summary ===\n\n'
    for status in PASS FAIL XPASS XFAIL UNRESOLVED UNSUPPORTED; do
        [ -n "${counts[$status]:-}" ] || continue
        case $status in
            PASS) label='# of expected passes\t\t' ;;
            FAIL) label='# of unexpected failures\t' ;;
            XPASS) label='# of unexpected successes\t' ;;
            XFAIL) label='# of expected failures\t\t' ;;
            UNRESOLVED) label='# of unresolved testcases\t' ;;
            UNSUPPORTED) label='# of unsupported tests\t\t' ;;
        esac
        printf "$label%s\n" "${counts[$status]}"
    done
}

# Run a command in $workdir and die with a message about $1 if it fails.
run_checked() {
    local what=$1
    shift
    log "running $* in $workdir"
    (cd "$workdir" && "$@") || die "$what failed"
}

run_picolibc() {
    local logdir setup

    picolibc_dir=$(source_dir picolibc)
    [ -f "$picolibc_dir/meson.build" ] || die "$picolibc_dir/meson.build not found"

    rm -rf "$workdir"
    mkdir -p "$workdir"
    find_wrapper
    cross_file > "$workdir/cross.txt"

    setup=(meson setup build "$picolibc_dir" --cross-file cross.txt
           "-Dc_args=$PICOLIBC_CFLAGS" "-Dcpp_args=$PICOLIBC_CFLAGS" "${PICOLIBC_OPTIONS[@]}")
    # CONFIGURE_PICOLIBC_TARGET of Makefile.in.
    case $family in
        arc) setup+=(-Dthread-local-storage=false) ;;
        riscv) setup+=(-Dstrcmp-pair=true) ;;
    esac
    run_checked "meson setup" "${setup[@]}"
    run_checked "building the Picolibc tests" meson compile -C build --jobs "$jobs"

    # A failing test makes meson exit with a non-zero status.
    log "running meson test in $workdir"
    (cd "$workdir" && meson test -C build --num-processes "$jobs" \
         --timeout-multiplier 9 "${extra_args[@]}") || true

    logdir=$workdir/build/meson-logs
    if [ -f "$logdir/testlog.json" ]; then
        picolibc_sum "$logdir/testlog.json" > "$workdir/picolibc.sum"
        # The log contains the environment, which may contain credentials,
        # e.g. in Jenkins.
        grep -v '^Inherited environment:' "$logdir/testlog.txt" > "$workdir/picolibc.log" || true
    fi
}

# Write --results-dir/<tool>.info with the run configuration.
write_run_info() {
    local info_board options= sep=

    if [ "$tool" = picolibc ]; then
        info_board=picolibc
    else
        info_board=$board
    fi
    for flag in "${flags[@]}"; do
        options+=$sep$flag
        sep=/
    done
    cat > "$results_dir/$tool.info" <<EOF
simulator=$simulator
mode=$mode
oslib=$oslib
board=$info_board
options=$options
EOF
}

# Copy the .sum, .log, site.exp and cross.txt files of the work directory to
# --results-dir; the last two are saved as <tool>.site.exp and
# <tool>.cross.txt.
save_results() {
    local name

    mkdir -p "$results_dir"
    write_run_info
    rm -f "$results_dir/$tool.filtered.sum"
    for name in "$tool.sum" "$tool.log"; do
        if [ -f "$workdir/$name" ]; then cp "$workdir/$name" "$results_dir/"; fi
    done
    for name in site.exp cross.txt; do
        if [ -f "$workdir/$name" ]; then cp "$workdir/$name" "$results_dir/$tool.$name"; fi
    done
}

# Filter $results_dir/$tool.sum into $results_dir/$tool.filtered.sum with the
# JSON allowlists.
filter_results() {
    local args=(
        "--tool=$tool"
        "--toolchain=$triplet"
        -o "$results_dir/$tool.filtered.sum"
        "$results_dir/$tool.sum"
    )

    if [ -n "$allowlist_dir" ]; then
        args=("--allowlist-dir=$allowlist_dir" "${args[@]}")
    fi
    python3 "$SCRIPTS_DIR/testsuite-filter" "${args[@]}" ||
        die "cannot filter $tool.sum"
}

main() {
    parse_args "$@"
    check_args
    detect_toolchain
    check_toolchain_args
    multilib_flags
    check_multilib
    check_target_simulator
    set_environment

    log "target $triplet ($category, $libc${oslib:+, $oslib}), simulator $simulator ($mode), board $target_board"
    case $tool in
        gcc|g++|libstdc++|picolibc) ;;
        *) if [ "$jobs" -gt 1 ]; then log "--jobs is ignored for --tool=$tool"; fi ;;
    esac

    # --runtest-flags is split into words as by the shell.
    set -f
    eval "extra_args=($runtest_flags)"
    set +f

    workdir=$work_dir/$tool
    if [ "$tool" = picolibc ]; then
        run_picolibc
    else
        run_dejagnu
    fi
    save_results

    [ -f "$results_dir/$tool.sum" ] || die "no results for $tool"
    python3 "$SCRIPTS_DIR/testsuite-summary" "$tool" "$results_dir/$tool.sum" ||
        die "incomplete results for $tool"
    if [ "$filter" = yes ]; then
        filter_results
        python3 "$SCRIPTS_DIR/testsuite-summary" "$tool" "$results_dir/$tool.filtered.sum" ||
            die "incomplete filtered results for $tool"
    fi
    log "results are in $results_dir"
}

main "$@"
