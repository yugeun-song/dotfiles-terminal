# debug-max: maximum-visibility debugging helpers, the shell half of
# gdb/debug-max.gdb. Sourced by zshrc and bashrc from ~/.config/shell (it was
# ~/.config/debug-max/debug-max.sh, a file no repository owned; install.sh
# retires that copy). Works in both bash and zsh.
# Goal: capture every piece of information that touches a program's execution,
# while keeping your normal shell fast and quiet (heavy capture is opt-in).

# ---------------------------------------------------------------------------
# Always-on, zero-cost global settings
# ---------------------------------------------------------------------------

# Auto-download debug symbols AND source for glibc/libraries/kernel on demand
# (used by gdb, valgrind, eu-*, perf). Keep any value already set by the system.
# Otherwise take the servers the distribution lists, as its own login script
# does, or else elfutils' server, which asks those of the distributions.
if [ -z "${DEBUGINFOD_URLS:-}" ]; then
    DEBUGINFOD_URLS=$(find /etc/debuginfod -name '*.urls' -exec cat {} + 2>/dev/null | tr '\n' ' ')
    export DEBUGINFOD_URLS="${DEBUGINFOD_URLS:-https://debuginfod.elfutils.org/}"
fi
export DEBUGINFOD_PROGRESS=1 # show a progress bar while fetching

# Always keep a core dump when something crashes (systemd-coredump collects it;
# retrieve with `coredumpctl gdb <name>`).
ulimit -c unlimited 2>/dev/null

# Where the on-demand capture helpers write their logs.
export DEBUGMAX_LOGDIR="${DEBUGMAX_LOGDIR:-$HOME/debug-logs}"

# Says which package a helper needs, instead of a bare "command not found".
_debug_needs() {
    command -v "$1" >/dev/null 2>&1 && return 0
    echo "$1 is not installed${2:+; $2}" >&2
    return 127
}

# ---------------------------------------------------------------------------
# debugmax: run a program under maximum PASSIVE instrumentation at once.
#   Usage: debugmax ./prog [args...]
#   Captures, into a timestamped dir under $DEBUGMAX_LOGDIR:
#     - strace.log : every syscall (with decoded fds/paths, timings, timestamps)
#     - ld.<pid>   : every dynamic-linker action (lib search, symbol binding,
#                    relocations, version checks) via LD_DEBUG=all
#   Also enables glibc heap checks + freed/allocated-memory poisoning so
#   use-after-free / uninitialized reads tend to fault instead of passing.
# ---------------------------------------------------------------------------
debugmax() {
    [ $# -eq 0 ] && {
        echo "usage: debugmax <program> [args...]" >&2
        return 2
    }
    _debug_needs strace || return
    local ts base dir
    ts=$(date +%Y%m%d-%H%M%S)
    base=${1##*/}
    dir="$DEBUGMAX_LOGDIR/${base}-${ts}"
    mkdir -p "$dir"
    echo "[debugmax] capturing to $dir" >&2
    LD_DEBUG=all LD_DEBUG_OUTPUT="$dir/ld" LD_SHOW_AUXV=1 \
        MALLOC_CHECK_=3 MALLOC_PERTURB_=165 GLIBC_TUNABLES=glibc.malloc.check=3 \
        strace -f -yy -T -tt -s 4096 -e trace=all -o "$dir/strace.log" "$@"
    local rc=$?
    echo "[debugmax] exit=$rc  (strace: $dir/strace.log)" >&2
    # LD_DEBUG is glibc's: musl (Alpine) and a static program write nothing.
    if [ -n "$(find "$dir" -name 'ld.*' 2>/dev/null)" ]; then
        echo "[debugmax] ld.so: $dir/ld.<pid>" >&2
    else
        echo "[debugmax] no ld.so log: the program is static, or its C library is not glibc" >&2
    fi
    echo "[debugmax] crashed? -> lastcore $base" >&2
    return $rc
}

# ---------------------------------------------------------------------------
# Focused, composable helpers — reach for one when you don't want the full blast
# ---------------------------------------------------------------------------

# Every syscall, fully decoded (fds, sockets, paths), with timing + timestamps.
straceall() { _debug_needs strace && strace -f -yy -T -tt -s 4096 -e trace=all "$@"; }

# Every library call, plus the syscalls underneath them.
ltraceall() { _debug_needs ltrace && ltrace -f -S -s 200 "$@"; }

# Dynamic linker internals only. Override the classes with LD_DEBUG_CLASSES=
# (e.g. bindings, reloc, symbols, versions, scopes, files, statistics).
lddebug() { LD_DEBUG="${LD_DEBUG_CLASSES:-all}" "$@"; }

# What shared objects a binary pulls in, and their load addresses.
loadedlibs() { LD_TRACE_LOADED_OBJECTS=1 "$@"; }

# Hardware/software perf counters + a cache/branch breakdown.
perfstat() { _debug_needs perf "it belongs to one kernel: linux-tools-\$(uname -r) on Ubuntu, built from Microsoft's kernel source in WSL" && perf stat -d -d -d "$@"; }

# Run with ASLR OFF so addresses are reproducible run to run.
norand() { setarch "$(uname -m)" -R "$@"; }

# Open the most recent core dump (or one for NAME) in gdb+pwndbg. Debian and Ubuntu
# do not install systemd-coredump by themselves; without it the kernel's
# core_pattern says where a dump goes.
lastcore() {
    _debug_needs coredumpctl "install systemd-coredump, or look where $(cat /proc/sys/kernel/core_pattern 2>/dev/null) puts them" || return
    coredumpctl gdb "${1:-}"
}

# Full static picture of an ELF: headers, segments, sections, dynamic, relocs,
# symbols, notes/build-id, and DWARF presence.
elfinfo() {
    [ -z "$1" ] && {
        echo "usage: elfinfo <file>" >&2
        return 2
    }
    eu-readelf -a "$1" 2>/dev/null && return
    _debug_needs readelf "it is in binutils" && readelf -aW "$1"
}

# List every debug-max helper.
debughelp() {
    cat <<'EOF'
debug-max helpers:
  debugmax <prog> ...   run under strace + LD_DEBUG=all + heap poisoning, logs saved
  straceall <prog> ...  every syscall, decoded, timed
  ltraceall <prog> ...  every library call (+ syscalls)
  lddebug  <prog> ...   dynamic-linker internals (LD_DEBUG; set LD_DEBUG_CLASSES=)
  loadedlibs <prog>     shared objects pulled in + load addresses
  perfstat <prog> ...   hardware/software perf counters
  norand   <prog> ...   run with ASLR disabled (reproducible addresses)
  lastcore [name]       open latest core dump in gdb+pwndbg
  elfinfo  <file>       full static ELF + DWARF dump
In gdb (pwndbg): checksec, vmmap, telescope, heap/bins/tcache, got, plt, rop,
  pt (page tables), info auxv, info proc all
  linux_kernel preset (GDB_PRESET=linux_kernel gdb, or any Linux Kernel
  session): maxfork, logon, syscatch
EOF
}
