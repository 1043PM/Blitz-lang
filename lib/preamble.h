// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
// This header is compiled INTO every binary Blitz produces, so it can reach a
// third party's disk with no LICENSE beside it. That is why it carries the
// identifier and src/ does not. The exception waives Apache 4(a)/4(b)/4(d) for
// these portions once they are embedded — a Blitz-built binary owes nothing.

// Included once per unit. A unit reads it through a precompiled prefix
// (tools/pch.sh) and then reaches its own `#include <preamble.h>`: the guard
// is what makes that second inclusion empty instead of a redefinition of every
// type and function below.
#ifndef BLITZ_PREAMBLE_H
#define BLITZ_PREAMBLE_H

// `blitz:public` in a comment on the line that defines a name lets a C header
// the program binds use it. Every other name a lib/ header defines at file
// scope is the runtime's own, and such a header that writes one is refused
// (E_EXTERN_STD_PRIVATE; src/extern_header.blz reads this file), but for the
// functions std/ declares `pub`. What is marked is the C a wrapper is written
// in (docs/ai/skills/05_c_library_wrapping.md). `blitz:libc` marks a name of the
// platform's that is supplied here where it has none: it is no name of the
// runtime's, so a header may use it and an `@extern` may bind it, which it may
// no name that lib/ defines (E_FFI_REDECL).

// _GNU_SOURCE exposes glibc's memmem() — SIMD-optimized substring search.
// Defined before any include so <string.h> picks it up.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE  // blitz:public
#endif
// A Blitz time is an i64 on every target, and the runtime hands it to the C
// library as a time_t (gmtime_r, timegm, a stat's mtime). On a 32-bit target
// glibc's time_t is 32 bits unless _TIME_BITS is 64, which in turn needs
// _FILE_OFFSET_BITS 64. Without them, a date past 2038 or before 1901 wraps
// into another one. Defined before any include; the assertion after <time.h>
// refuses a C library that has no 64-bit time_t.
#ifndef _FILE_OFFSET_BITS
#define _FILE_OFFSET_BITS 64  // blitz:public
#endif
#ifndef _TIME_BITS
#define _TIME_BITS 64  // blitz:public
#endif
// ── Whose the runtime is ────────────────────────────────────────────
// A program is one C unit, and the runtime is `static` in it: with neither
// macro below, each word is what it stands for. A program compiled as several
// units needs one owner of the runtime instead. One object, compiled with
// BLITZ_UNIT_RUNTIME, defines every variable and function here with external
// linkage; each unit, compiled with BLITZ_UNIT_PROGRAM, declares the variables
// `extern` and holds the functions as C99 `inline` definitions, which give no
// code of their own: a call is inlined or reaches the owner's.
//   __BLZ_FN    a function          __BLZ_FNS    one that is not `inline`
//   __BLZ_STATE a file's variable   __BLZ_GLOBAL one a program's C may name
//   __BLZ_INIT  its initializer     __BLZ_CTOR, __BLZ_DTOR  run once, by the owner
//   __BLZ_KEEPS(head, body)  a function with a `static` that changes. A unit gets
//               its prototype alone: a body it could inline would bring a `static`
//               of its own.
// An `always_inline` function keeps `static`: its code is wherever it is called,
// and it has no state. tools/lint_runtime_owner.sh holds all else to these.
// External linkage puts a name before every object the program links, a C
// library's too, so a name outside `__blitz_` has another one for the linker:
// lib/preamble_unit_names.h, written by tools/unit_names.py.
#if defined(BLITZ_UNIT_RUNTIME)
#define __BLZ_FN
#define __BLZ_FNS
#define __BLZ_STATE
#define __BLZ_GLOBAL
#define __BLZ_KEEPS(head, ...) head __VA_ARGS__
#define __BLZ_INIT(...) = __VA_ARGS__
#define __BLZ_CTOR __attribute__((constructor))
#define __BLZ_DTOR __attribute__((destructor))
#elif defined(BLITZ_UNIT_PROGRAM)
#define __BLZ_FN inline
#define __BLZ_FNS inline
#define __BLZ_STATE extern
#define __BLZ_GLOBAL extern
#define __BLZ_KEEPS(head, ...) head;
#define __BLZ_INIT(...)
#define __BLZ_CTOR
#define __BLZ_DTOR
#else
#define __BLZ_FN static inline
#define __BLZ_FNS static
#define __BLZ_STATE static
#define __BLZ_GLOBAL
#define __BLZ_KEEPS(head, ...) static inline head __VA_ARGS__
#define __BLZ_INIT(...) = __VA_ARGS__
#define __BLZ_CTOR __attribute__((constructor))
#define __BLZ_DTOR __attribute__((destructor))
#endif
// What the platform provides, decided once and read wherever the runtime needs
// it. A WASI module (wasm32-wasip1) has no processes, no sockets it can open, no
// threads and no SIGPIPE. The compiler rejects a program that reaches the effect
// each of the first three serves (Target_lacks, src/effect_kinds.blz), and
// tools/lint_wasm_target.sh checks that what is left out here is exactly what
// those effects reach.
#if !defined(_WIN32) && !defined(__wasi__)
#define BLZ_HAS_FORK 1        // fork, waitpid, shared mmap, mkdtemp: a process per test
#define BLZ_HAS_SIGPIPE 1     // a write to a closed pipe raises SIGPIPE, which kills unless ignored
#endif
// A build `blz run` (without --release) or `blz test` makes is asked to retire
// what an `unkept` free frees (-DBLITZ_UNKEPT_RETIRE; "What an `unkept` free
// retires", below). It can where memory is mapped and protected by the page;
// the two measurement builds retire everything their own way.
#if defined(BLITZ_UNKEPT_RETIRE) && defined(BLZ_HAS_FORK) && !defined(BLITZ_DANGLE_SCAN) && !defined(BLITZ_ASAN_POISON)
#define __BLZ_RETIRES 1
#endif
// A build that leaves a dead handle where an arena was moved from ("A moved
// arena", below): every checked build, and the one whose runs say whether a
// program is safe (tools/asan_truth.py).
#if defined(BLITZ_PTR_TAGS) || defined(BLITZ_UNKEPT_RETIRE) || defined(BLITZ_ASAN_POISON)
#define __BLZ_MOVES 1
#endif
#ifndef __wasi__
#define BLZ_HAS_PROCESSES 1   // start another program: the `proc` effect
#define BLZ_HAS_SOCKETS 1     // socket, bind, listen: the `net` effect
#define BLZ_HAS_THREADS 1     // pthread_create: the `sync` effect
#endif
#include <stdlib.h>
#include <stdbool.h>
#include <math.h>
#include <stdio.h>
// `stdin`, `stdout` and `stderr` are names a program may give a field (std/'s own
// ProcessOutput.stdout), and C lets them be macros for any expression: musl's is
// `(stdout)`, which makes `out.stdout` no C at all. Here each is a variable of that
// name. glibc and musl declare one behind the macro; Apple's macro is another plain
// name, which a field takes as well.
#if defined(__linux__) || defined(__wasi__)
#undef stdin
#undef stdout
#undef stderr
#elif defined(_WIN32)
__BLZ_FNS FILE* __blitz_std_stream(int i) { return i == 0 ? stdin : i == 1 ? stdout : stderr; }
#undef stdin
#undef stdout
#undef stderr
__BLZ_STATE FILE *stdin, *stdout, *stderr;  // blitz:libc
// Before anything uses one: a constructor that does calls it first
// (__blitz_std_open says why it has no priority).
__BLZ_CTOR __BLZ_FNS void __blitz_std_streams(void) {
    stdin = __blitz_std_stream(0); stdout = __blitz_std_stream(1); stderr = __blitz_std_stream(2);
}
#endif
#include <stdarg.h>
#include <string.h>
#include <time.h>
_Static_assert(sizeof(time_t) == 8, "Blitz needs a 64-bit time_t: a time is an i64 on every target");
#include <pthread.h>
#ifdef __APPLE__
#include <limits.h>   // PTHREAD_STACK_MIN: POSIX's <limits.h> constant, which glibc's <pthread.h> also declares
#endif
#include <errno.h>
// The chain that reached a stop (R70 R1) is read off the stack with
// the platform's unwinder and named by the driver from the binary's debug
// information (tools/stop_chain.sh). On Linux the unwinder is the
// toolchain's, _Unwind_Backtrace, which libgcc and LLVM's libunwind both
// provide, whatever the libc (glibc's backtrace() is itself a wrapper over it,
// and musl has no <execinfo.h> at all); a fault is a signal, handled on an
// alternate stack. On Windows it is the system's, CaptureStackBackTrace; a
// fault is a structured exception, handled by the process's unhandled-exception
// filter on the stack the thread's guarantee keeps for it.
// On macOS the unwinder is the system's libunwind, behind the same
// _Unwind_Backtrace, and a fault is a signal as on Linux; the image starts at
// the executable's Mach-O header (the linker's _mh_execute_header) and the
// driver names an address with atos.
//
// Only a build its driver asked for it has it (-DBLITZ_STOP_CHAIN, which
// `blz run` and `blz test` pass beside -g): the startup hook that installs the
// handlers is reachable in every program that contains it, so in a build
// nobody will name a chain for it would be 6 to 10 KB that the link cannot drop.
#if defined(BLITZ_STOP_CHAIN) && (defined(__linux__) || defined(_WIN32) || defined(__APPLE__))
#define BLZ_HAS_STOP_CHAIN 1  // an unwinder, and a handler for a fault: the chain under a stop
#endif
#if defined(BLZ_HAS_SIGPIPE) || (defined(BLZ_HAS_STOP_CHAIN) && defined(_WIN32))
#include <signal.h>   // SIGPIPE; on Windows, the C runtime's SIGABRT, which is how abort() ends
#endif
#if defined(BLZ_HAS_STOP_CHAIN) && !defined(_WIN32)
// Only these two beyond what the runtime already includes: every name a header
// declares is a name no Blitz program may declare (T046, src/c_env.blz), and
// <link.h> alone would have taken 3,271 of them (all of <elf.h>). <unwind.h>
// adds three beyond the names C reserves (gcc's LIBGCC2_UNWIND_ATTRIBUTE,
// _sleb128_t, _uleb128_t), which src/c_env.blz holds like any other.
#include <unwind.h>
#include <sys/mman.h>
#endif
#include <sys/time.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#if defined(BLITZ_UNIT_RUNTIME) || defined(BLITZ_UNIT_PROGRAM)
#include <preamble_unit_names.h>   // after the platform's macros above, which its conditions read
#endif
#ifdef _WIN32
#include <windows.h>
#include <io.h>
#include <sddl.h>    // ConvertStringSecurityDescriptorToSecurityDescriptorA: an owner-only file's DACL
#include <aclapi.h>  // GetSecurityInfo: the DACL FileStat.mode is read from
// The errno a Win32 call's failure is, so a leaf's Error reads as the same
// call's on POSIX (strerror of it): the codes a path or a handle fails with.
// Another code is EIO — a failure, never a success.
__BLZ_FN int __blitz_win_errno(DWORD e) {
    switch (e) {
    case ERROR_FILE_EXISTS: case ERROR_ALREADY_EXISTS: return EEXIST;
    case ERROR_FILE_NOT_FOUND: case ERROR_PATH_NOT_FOUND: case ERROR_INVALID_DRIVE:
    case ERROR_INVALID_NAME: case ERROR_BAD_NETPATH: case ERROR_BAD_PATHNAME: return ENOENT;
    case ERROR_ACCESS_DENIED: case ERROR_SHARING_VIOLATION: case ERROR_LOCK_VIOLATION:
    case ERROR_WRITE_PROTECT: case ERROR_PRIVILEGE_NOT_HELD: return EACCES;
    case ERROR_FILENAME_EXCED_RANGE: return ENAMETOOLONG;
    case ERROR_DIRECTORY: return ENOTDIR;
    case ERROR_NOT_ENOUGH_MEMORY: case ERROR_OUTOFMEMORY: return ENOMEM;
    case ERROR_DISK_FULL: case ERROR_HANDLE_DISK_FULL: return ENOSPC;
    case ERROR_TOO_MANY_OPEN_FILES: return EMFILE;
    case ERROR_INVALID_PARAMETER: return EINVAL;
    default: return EIO;
    }
}
// The POSIX the runtime calls that the Windows C runtime spells another way or
// lacks: one definition each, so every call site below stays the POSIX call.
// O_NOINHERIT is the CRT's close-on-exec: a child the process starts does not
// inherit the descriptor.
#ifndef O_CLOEXEC
#define O_CLOEXEC O_NOINHERIT  // blitz:libc
#endif
// winpthreads has no minimum; Windows reserves a thread's stack in units of the
// allocation granularity, 64 KiB, so a smaller request is that anyway.
#ifndef PTHREAD_STACK_MIN
#define PTHREAD_STACK_MIN 65536  // blitz:libc
#endif
// The CRT has no vdprintf/dprintf: the text is formatted into a buffer — on
// the stack when it fits, else one allocation sized by a first pass — and
// written to the descriptor in one call, as dprintf writes it.
__BLZ_FN int vdprintf(int fd, const char* fmt, va_list ap) {  // blitz:libc
    va_list again;
    va_copy(again, ap);
    const int n = vsnprintf(NULL, 0, fmt, again);
    va_end(again);
    if (n < 0) return n;
    char small[1024];
    char* buf = (size_t)n < sizeof small ? small : (char*)malloc((size_t)n + 1);
    if (buf == NULL) return -1;
    vsnprintf(buf, (size_t)n + 1, fmt, ap);
    const int w = _write(fd, buf, (unsigned)n);
    if (buf != small) free(buf);
    return w;
}
__BLZ_FN int dprintf(int fd, const char* fmt, ...) {  // blitz:libc
    va_list ap;
    va_start(ap, fmt);
    const int n = vdprintf(fd, fmt, ap);
    va_end(ap);
    return n;
}
// truncate: the file opened for writing, cut to `len` by _chsize_s.
__BLZ_FN int truncate(const char* path, off_t len) {  // blitz:libc

    const int fd = _open(path, _O_WRONLY | _O_BINARY);
    if (fd < 0) return -1;
    const errno_t e = _chsize_s(fd, (long long)len);
    _close(fd);
    if (e != 0) { errno = e; return -1; }
    return 0;
}
// realpath's contract — the canonical absolute path of a file that EXISTS,
// links resolved — is GetFinalPathNameByHandle's of the file opened (a
// directory too, which needs FILE_FLAG_BACKUP_SEMANTICS), less the `\\?\`
// prefix it answers with. NULL with errno set otherwise, as realpath.
__BLZ_FN char* realpath(const char* path, char* resolved) {  // blitz:libc
    HANDLE h = CreateFileA(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
                           OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    if (h == INVALID_HANDLE_VALUE) { errno = __blitz_win_errno(GetLastError()); return NULL; }
    char tmp[4096];
    const DWORD n = GetFinalPathNameByHandleA(h, tmp, sizeof tmp, FILE_NAME_NORMALIZED);
    CloseHandle(h);
    if (n == 0 || n >= sizeof tmp) { errno = ENAMETOOLONG; return NULL; }
    const char* p = tmp;
    if (strncmp(p, "\\\\?\\UNC\\", 8) == 0) { p += 6; tmp[6] = '\\'; }
    else if (strncmp(p, "\\\\?\\", 4) == 0) p += 4;
    char* out = resolved != NULL ? resolved : (char*)malloc(4096);
    if (out == NULL) { errno = ENOMEM; return NULL; }
    memcpy(out, p, strlen(p) + 1);
    return out;
}
#else
#include <unistd.h>
#ifdef BLZ_HAS_FORK
#include <poll.h>        // Process_rawEnded, Process_rawGather
#include <sys/select.h>  // pselect: the reaper of a program that was started
#include <sys/socket.h>  // the pair a program and that reaper talk over
#include <sys/wait.h>    // waitid: how it ended
#ifdef __linux__
#include <asm/unistd.h>  // the __NR_ numbers: every name it defines is reserved (`__`)
#endif
#endif
#endif
// Bit k: the program was begun with its standard stream k closed.
__BLZ_STATE int __blitz_std_closed __BLZ_INIT(0);
#ifdef BLZ_HAS_FORK
// Before anything is opened (a constructor that opens a file calls it first: a
// priority is no order, gcc drops it from a precompiled header): a program begun
// with one of the standard three closed (`>&-`) has the null device there. Left
// closed, the number goes to the next descriptor that anything opens (a file, a
// pipe, the socket of a started program), and what is printed goes into that.
// It is open the wrong way round, to write for the input and to read for the
// others, so using it is the error it was (EBADF) and no output is lost unsaid.
__BLZ_CTOR __BLZ_FNS void __blitz_std_open(void) {
    for (int fd = 0; fd < 3; fd++) {
        if (fcntl(fd, F_GETFD) >= 0 || errno != EBADF) continue;
        __blitz_std_closed |= 1 << fd;
        if (open("/dev/null", fd == 0 ? O_WRONLY : O_RDONLY) != fd) return;
    }
}
#endif

// --- Blitz Runtime Preamble ---
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef int8_t i8;  // blitz:public
typedef int16_t i16;  // blitz:public
typedef int32_t i32;  // blitz:public
typedef int64_t i64;  // blitz:public
typedef uint8_t u8;  // blitz:public
typedef uint16_t u16;  // blitz:public
typedef uint32_t u32;  // blitz:public
typedef uint64_t u64;  // blitz:public
typedef float f32;  // blitz:public
typedef double f64;  // blitz:public
typedef void* ptr;  // blitz:public

// The alignment an arena allocation gets when the CALLER HAS NO TYPE to read it
// off — a raw byte buffer, a hand-computed size. Every typed path passes the
// type's own `_Alignof` instead (see `arena_alloc_aligned`), because a fixed
// constant over-aligns: at 16 a 24-byte node consumed 32, and since a
// bump-allocating workload is bound by pages touched, the 33% of wasted bytes
// was 33% of wasted wall clock (measured: 116.7ms -> 88.4ms on 10M nodes).
//
// The fallback itself is DERIVED rather than typed in: it is the widest
// alignment any Blitz scalar can require, computed by the C compiler from the
// scalar set below. Adding a wider scalar to Blitz updates this without anyone
// having to remember that a number here needs bumping. (Note `max_align_t` is
// NOT the right derivation — it is 16 on x86-64 solely because of
// `long double`, a type Blitz does not have.)
// EVIDENCE(memint-align): the fallback alignment is derived from the widest scalars
typedef union { i64 i; u64 u; f64 f; void* p; } BlitzMaxScalar;
#define BLITZ_ALIGN ((int64_t)_Alignof(BlitzMaxScalar))

// ── stdout buffering: by what stdout is (R70 R6.3, D8) ──────────────
// A terminal gets every byte at once, as it has since db23ce95 made stdout
// unbuffered for the concurrency demos: a prompt with no newline shows, and a
// demo animates. Anything else — a pipe, a file, the test runner — is fully
// buffered through a buffer of the runtime's own, which costs one write(2)
// per 64 KiB instead of one per println (1M println to a file: 2.06 s → 0.04 s,
// ROADMAP "Buffered stdout"). The order of the program's output and a report
// of its stop is kept by the one stop helper, which flushes stdout first
// (__blitz_overflow_abort); the test harness flushes before it forks and when
// a child ends, so each test's output reaches the pipe as its own. What the
// buffer holds when a SIGNAL ends the program is lost — the handler may not
// flush (The chain) — and D8 accepts that cost; Stdout_flush() is the author's
// tool where it matters. A STOP a fault handler finds is no signal's end: the
// stop runs outside the handler and flushes ("The stop point").
//
// A test's child is the one exception, by the same reasoning: its lines are
// the evidence beside the test's `ok`/`FAILED` line, and the author's limit
// (BLITZ_TEST_TIMEOUT) may end it from outside, where nothing can flush — so
// where the program would be fully buffered the child is LINE-buffered, and a
// test that hung keeps what it printed up to its last newline. A terminal
// stays unbuffered there too.
__BLZ_STATE char __blitz_stdout_buf[1 << 16];
__BLZ_STATE int __blitz_stdout_tty __BLZ_INIT(0);
#ifdef _WIN32
__BLZ_FN int __blitz_stdout_isatty(void) { return _isatty(1); }
#else
__BLZ_FN int __blitz_stdout_isatty(void) { return isatty(1); }
#endif
__BLZ_CTOR
__BLZ_FN void __blitz_stdout_buffering(void) {
#ifdef _WIN32
    __blitz_std_streams();
#endif
    __blitz_stdout_tty = __blitz_stdout_isatty() != 0;
    if (__blitz_stdout_tty) {
        setvbuf(stdout, NULL, _IONBF, 0);
    } else {
        setvbuf(stdout, __blitz_stdout_buf, _IOFBF, sizeof __blitz_stdout_buf);
    }
}
__BLZ_FN void __blitz_stdout_test_child(void) {
    if (!__blitz_stdout_tty) setvbuf(stdout, __blitz_stdout_buf, _IOLBF, sizeof __blitz_stdout_buf);
}

// ── The chain — which calls reached a stop (R70 R1) ─────────────────
// A stop names its own site; what it cannot name is how the program got there,
// and a signal (a null dereference, a runaway recursion) names nothing at all:
// the shell reports the line of the launcher that started the program. So when
// the driver asks (`blz run` and `blz test` set BLITZ_CRASH_FILE), every stop
// also records the return addresses on its stack, and the driver names them
// from the binary's debug information (blz_stop_chain, blitz.sh) and prints
// the `called from` lines beneath the stop.
//
// The record goes to the SIDE FILE the driver named, never to the program's
// stderr: capturing stderr would change Stderr_isTTY() and the order of the two
// streams, and inside a `test` the stop's report is the text `stops "<text>"`
// is matched against. A binary run on its own (no BLITZ_CRASH_FILE) installs
// nothing, and one built without -DBLITZ_STOP_CHAIN contains none of this.
//
// The signal handler runs on a stack of its own (the thread's is the thing
// that overflowed) and calls only async-signal-safe functions: open, write,
// close, sigaction, raise, pause — and the unwinder, which glibc's own
// backtrace() calls from a handler the same way. It never calls fflush, so
// stdout a program buffered is lost on a signal. The unwinder is run once at
// startup, so whatever it sets up on first use (its search of the loaded
// images' unwind tables) is set up before any stop needs it.
//
// The frame buffer is sized from the stack it describes — a frame is at least
// a return address at 16-byte stack alignment, so a stack of S bytes holds at
// most S/16 of them — and is reserved untouched (MAP_NORESERVE): the pages a
// 174,618-frame recursion needs are touched only when it happens. Each thread
// has its own buffer and alternate stack, made by __blitz_chain_thread_enter
// (the main thread at startup, a task in the spawn trampoline) and unmapped
// when the task's body returns.
//
// The record, one per stop, appended:
//   R                 a record begins
//   H <text>          a signal's headline phrase (a stop wrote its own report)
//   L <words>         what introduces the first Blitz frame instead of
//                     "called from": a budget stop's chain is where the cap
//                     was crossed, not where the crossing was found
//                     (`crossed by the allocation in`, R70 R3)
//   O                 the signal is a stack overflow
//   F <hex> <n>       n consecutive frames at this offset from the start of
//                     the program's image (the faulting instruction itself,
//                     else the return address minus one, so it names the call
//                     and not what follows it). The start is the linker's
//                     __executable_start (ELF) or __ImageBase (PE), which the
//                     driver reads from the binary's symbol table: the same
//                     symbol on both sides, so the offset is right wherever
//                     the image was loaded
//   X <n>             n consecutive frames below the program's image
//   E <frames> [cut]  the record ends; `cut` when the buffer was full
//   N <name> / C <row> / T <text>   added by the test harness: the test, its
//                     table row, and the report it printed
// Codegen-internal: named by no Blitz source.
__attribute__((noreturn, cold, format(printf, 1, 2))) __BLZ_FN void __blitz_stopf(const char* fmt, ...);
#ifdef BLZ_HAS_FORK
// A signal handler the runtime relies on is installed, or the program stops
// where it was to be installed, naming the signal and what the handler is
// for: a program that ran on without it would meet the event the handler is
// there for with the kernel's default action, and end with no word of why.
// `where` is the stop's place — the runtime part that installs it, or the
// site of the free whose memory the handler is for. Defined with the stop,
// below. tools/lint_signal_install.sh holds every other sigaction and signal
// call in the runtime to a checked result.
#define __BLZ_HANDLER(where, sig, sa, gives) __blitz_handler_install((where), (sig), #sig, (sa), (gives))
__BLZ_FN void __blitz_handler_install(const char* where, int sig, const char* name, const struct sigaction* sa, const char* gives);
// The end of a handler that ends the program by its signal: back to the
// default action, and raise it again — it is blocked while the handler runs
// and is delivered on return. Where the default action cannot be restored,
// raising it would only run the handler again (a fault re-executes), so the
// program ends with the status a shell reports for that signal, and says so.
// Async-signal-safe: sigaction, raise, write, _exit.
__BLZ_FN void __blitz_signal_end(int sig) {
    struct sigaction dfl;
    memset(&dfl, 0, sizeof dfl);
    dfl.sa_handler = SIG_DFL;
    if (sigaction(sig, &dfl, NULL) == 0) { raise(sig); return; }
    char m[160] = "runtime: the default action of signal ";
    size_t n = strlen(m);
    char d[12];
    int k = 0;
    for (unsigned v = (unsigned)sig; k == 0 || v != 0; v /= 10) d[k++] = (char)('0' + (int)(v % 10));
    while (k > 0) m[n++] = d[--k];
    const char tail[] = " could not be restored, so the program ends with status 128 + that signal, not by it\n";
    memcpy(m + n, tail, sizeof tail - 1);
    (void)!write(2, m, n + sizeof tail - 1);
    _exit(128 + sig);  // ends-process: a signal's end the kernel cannot give it; the shell's status for that signal stands in
}
#endif
// A file's bytes as they are, no \r beside a \n: only Windows has to be asked.
#ifdef _WIN32
#define __BLZ_O_BINARY O_BINARY
#else
#define __BLZ_O_BINARY 0
#endif
#ifdef BLZ_HAS_STOP_CHAIN
__BLZ_STATE char* __blitz_chain_path __BLZ_INIT(NULL);          // NULL: no driver asked for the chain
// Where the program's own image starts, from the linker.
#ifdef _WIN32
extern IMAGE_DOS_HEADER __ImageBase;
#define __BLZ_IMAGE_START ((uintptr_t)&__ImageBase)
#elif defined(__APPLE__)
extern char _mh_execute_header[];                // the executable's Mach-O header
#define __BLZ_IMAGE_START ((uintptr_t)_mh_execute_header)
#else
extern char __executable_start[];
#define __BLZ_IMAGE_START ((uintptr_t)__executable_start)
#endif
// The names the program's frames are spelled by, by C symbol (the section
// `.blitz.frames`, emitted at the end of the program by
// CodeGen_emit_frame_names, read by the driver with objcopy). Referenced from
// the startup hook only so the link keeps it; weak, so C emitted without one
// still links. A Mach-O section is named `<segment>,<section>`, sixteen
// characters at most each.
extern const char __blitz_frames[] __attribute__((weak));
#ifdef __APPLE__
#define __BLZ_FRAMES_SECTION "__DATA,__blitz_frames"
#else
#define __BLZ_FRAMES_SECTION ".blitz.frames"
#endif
__BLZ_STATE uintptr_t __blitz_chain_page __BLZ_INIT(4096);
__BLZ_STATE size_t __blitz_chain_alt __BLZ_INIT(0);             // bytes of alternate signal stack per thread
__BLZ_STATE volatile int __blitz_chain_busy __BLZ_INIT(0);      // one record at a time; the first stop wins
__BLZ_STATE __thread void* __blitz_chain_region __BLZ_INIT(NULL);
__BLZ_STATE __thread size_t __blitz_chain_region_size __BLZ_INIT(0);
__BLZ_STATE __thread void** __blitz_chain_frames __BLZ_INIT(NULL);
__BLZ_STATE __thread size_t __blitz_chain_cap __BLZ_INIT(0);
__BLZ_STATE __thread uintptr_t __blitz_chain_stack_end __BLZ_INIT(0);   // lowest address of the thread's stack, guard included

struct __blitz_chain_out { int fd; size_t n; char buf[512]; };
__BLZ_FN void __blitz_chain_flush(struct __blitz_chain_out* o) {
    size_t off = 0;
    while (off < o->n) {
        const ssize_t w = write(o->fd, o->buf + off, o->n - off);
        if (w < 0) { if (errno == EINTR) continue; break; }
        off += (size_t)w;
    }
    o->n = 0;
}
__BLZ_FN void __blitz_chain_put(struct __blitz_chain_out* o, const char* s) {
    for (; *s != '\0'; s++) {
        if (o->n == sizeof o->buf) __blitz_chain_flush(o);
        o->buf[o->n++] = *s;
    }
}
__BLZ_FN void __blitz_chain_num(struct __blitz_chain_out* o, uint64_t v, unsigned base) {
    char d[24];
    int n = 0;
    do { d[n++] = "0123456789abcdef"[v % base]; v /= base; } while (v != 0);
    char s[25];
    int k = 0;
    while (n > 0) s[k++] = d[--n];
    s[k] = '\0';
    __blitz_chain_put(o, s);
}
__BLZ_FN void __blitz_chain_run(struct __blitz_chain_out* o, uintptr_t v, uint64_t run) {
    if (v == 0) { __blitz_chain_put(o, "X "); }
    else { __blitz_chain_put(o, "F "); __blitz_chain_num(o, v, 16); __blitz_chain_put(o, " "); }
    __blitz_chain_num(o, run, 10);
    __blitz_chain_put(o, "\n");
}
// `n` frames from `start` — the faulting instruction itself when `exact` — and
// whether the buffer that held them was full (`cut`).
__BLZ_FN void __blitz_chain_frames_put(struct __blitz_chain_out* o, void* const* frames, int n, int start, int exact, int cut) {
    uintptr_t prev = 0;
    uint64_t run = 0;
    for (int i = start; i < n; i++) {
        const uintptr_t a = (uintptr_t)frames[i];
        // An address past the image (libc's, mapped above it) is an offset
        // the binary has no line for; the driver leaves it out like any frame
        // that is not Blitz's. 0 stands for one below the image.
        uintptr_t v = 0;
        if (a > __BLZ_IMAGE_START) {
            v = a - __BLZ_IMAGE_START;
            if (!(exact && i == start)) v -= 1;
        }
        if (run > 0 && v == prev) { run++; continue; }
        if (run > 0) __blitz_chain_run(o, prev, run);
        prev = v;
        run = 1;
    }
    if (run > 0) __blitz_chain_run(o, prev, run);
    __blitz_chain_put(o, "E ");
    __blitz_chain_num(o, (uint64_t)(n - start), 10);
    if (cut) __blitz_chain_put(o, " cut");
    __blitz_chain_put(o, "\n");
}
// The return addresses on the calling thread's stack, innermost first, into
// `frames` (at most `cap`): what backtrace(3) answers, read with the unwinder
// every toolchain has, so no libc is required to provide <execinfo.h>. The
// first frame the unwinder reports is this function's own, left out as
// backtrace(3) leaves out its own; noinline, so that frame is always there.
#ifdef _WIN32
// CaptureStackBackTrace answers at most 65,535 frames a call (its count is a
// USHORT), so a deeper stack is read in runs, each skipping the frames the
// runs before it read.
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wattributes"  // static inline + noinline: see __blitz_bounds_abort
__attribute__((noinline)) __BLZ_FN int __blitz_unwind(void** frames, int cap) {
    int n = 0;
    while (n < cap) {
        const DWORD want = (DWORD)(cap - n) < 65535u ? (DWORD)(cap - n) : 65535u;
        const USHORT got = CaptureStackBackTrace((DWORD)(1 + n), want, frames + n, NULL);
        n += got;
        if (got < want) break;
    }
    return n;
}
#pragma GCC diagnostic pop
#else
struct __blitz_unwind_state { void** frames; int n; int cap; int skip; };
__BLZ_FN _Unwind_Reason_Code __blitz_unwind_step(struct _Unwind_Context* ctx, void* arg) {
    struct __blitz_unwind_state* st = (struct __blitz_unwind_state*)arg;
    const uintptr_t ip = (uintptr_t)_Unwind_GetIP(ctx);
    if (st->skip) { st->skip = 0; return _URC_NO_REASON; }
    if (ip == 0 || st->n >= st->cap) return _URC_END_OF_STACK;
    st->frames[st->n++] = (void*)ip;
    return _URC_NO_REASON;
}
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wattributes"  // static inline + noinline: see __blitz_bounds_abort
__attribute__((noinline)) __BLZ_FN int __blitz_unwind(void** frames, int cap) {
    struct __blitz_unwind_state st = { frames, 0, cap, 1 };
    if (cap > 0) _Unwind_Backtrace(__blitz_unwind_step, &st);
    return st.n;
}
#pragma GCC diagnostic pop
#endif

// The frames of the calling thread, from `pc` outward when it is among them (a
// signal: the frames above it are the handler's), else all of them. A `pc` the
// unwinder did not report — macOS's libunwind steps from the signal trampoline
// straight to the interrupted function's caller — is the record's first frame,
// the faulting instruction itself, and the handler's frames after it name no
// .blz line, so the driver leaves them out.
// DEBT(stop-chain-macos-trampoline): the frame macOS's libunwind reports past
// the trampoline is the interrupted function's return address, and when the
// fault was in that function's prologue (a stack overflow) the step after it
// reports the same address again, so the caller is counted twice: a recursion's
// count is one high and a mutual recursion's headline reads `(×2)`.
__BLZ_FN void __blitz_chain_frames_write(struct __blitz_chain_out* o, uintptr_t pc) {
    if (__blitz_chain_frames == NULL) { __blitz_chain_put(o, "E 0 cut\n"); return; }
    const int n = __blitz_unwind(__blitz_chain_frames, (int)__blitz_chain_cap);
    int start = 0;
    int exact = 0;
    if (pc != 0) {
        for (int i = 0; i < n; i++) {
            if ((uintptr_t)__blitz_chain_frames[i] == pc) { start = i; exact = 1; break; }
        }
        if (!exact) __blitz_chain_run(o, pc > __BLZ_IMAGE_START ? pc - __BLZ_IMAGE_START : 0, 1);
    }
    __blitz_chain_frames_put(o, __blitz_chain_frames, n, start, exact, (size_t)n == __blitz_chain_cap);
}
// The calls on this thread's stack NOW, kept for a stop that comes LATER: an
// arena's growth cap is crossed at one allocation and found unobserved only
// when the arena is reset or destroyed (R70 R3), and the chain the
// author needs is the crossing's, not the reset's. A malloc'd copy of exactly
// the frames there are (the thread's buffer is sized from its stack, so
// nothing is cut that a stop at this point would have kept); NULL when no
// driver asked for chains, or the copy could not be made. The caller frees it.
__BLZ_FN void** __blitz_chain_capture(int* n_out, int* cut_out) {
    *n_out = 0;
    *cut_out = 0;
    if (__blitz_chain_path == NULL || __blitz_chain_frames == NULL) return NULL;
    const int n = __blitz_unwind(__blitz_chain_frames, (int)__blitz_chain_cap);
    if (n <= 0) return NULL;
    void** copy = (void**)malloc(sizeof(void*) * (size_t)n);
    if (copy == NULL) return NULL;
    memcpy(copy, __blitz_chain_frames, sizeof(void*) * (size_t)n);
    *n_out = n;
    *cut_out = (size_t)n == __blitz_chain_cap;
    return copy;
}
// What the NEXT stop on this thread records in place of its own stack: a chain
// captured earlier (`frames`, or NULL for the stack at the stop), and the words
// its first Blitz frame is introduced by instead of "called from" (`label`, the
// record's `L` line). Set by a budget stop just before it stops.
__BLZ_STATE __thread void* const* __blitz_chain_given __BLZ_INIT(NULL);
__BLZ_STATE __thread int __blitz_chain_given_n __BLZ_INIT(0);
__BLZ_STATE __thread int __blitz_chain_given_cut __BLZ_INIT(0);
__BLZ_STATE __thread const char* __blitz_chain_given_label __BLZ_INIT(NULL);
__BLZ_FN void __blitz_chain_give(void* const* frames, int n, int cut, const char* label) {
    __blitz_chain_given = frames;
    __blitz_chain_given_n = n;
    __blitz_chain_given_cut = cut;
    __blitz_chain_given_label = label;
}
// The side file, held open from the moment a contained program closes its
// filesystem (__blitz_contain_install): a stop after that could not open it.
// -1 until then, and in a program that is not contained, which opens the file
// only when a stop writes to it.
__BLZ_STATE int __blitz_chain_fd __BLZ_INIT(-1);
__BLZ_FN void __blitz_chain_hold(void) {
    if (__blitz_chain_path == NULL || __blitz_chain_fd >= 0) return;
    __blitz_chain_fd = open(__blitz_chain_path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | __BLZ_O_BINARY, 0600);
}
// 1: the side file is open for this thread's record. 0: there is no record to
// write. -1: another thread is already writing the record of an earlier stop.
__BLZ_FN int __blitz_chain_open(struct __blitz_chain_out* o) {
    if (__blitz_chain_path == NULL) return 0;
    if (__sync_lock_test_and_set(&__blitz_chain_busy, 1)) return -1;
    o->fd = __blitz_chain_fd >= 0 ? __blitz_chain_fd : open(__blitz_chain_path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | __BLZ_O_BINARY, 0600);
    o->n = 0;
    return o->fd >= 0;
}
__BLZ_FN void __blitz_chain_close(struct __blitz_chain_out* o) {
    if (o->fd != __blitz_chain_fd) close(o->fd);
}
// Every stop the runtime itself reports (__blitz_overflow_abort, __blitz_stopf,
// an Error out of main) records its chain here before it ends the process.
__BLZ_FN void __blitz_chain_stop(void) {
    struct __blitz_chain_out o;
    if (__blitz_chain_open(&o) != 1) return;
    __blitz_chain_put(&o, "R\n");
    if (__blitz_chain_given_label != NULL) {
        __blitz_chain_put(&o, "L ");
        __blitz_chain_put(&o, __blitz_chain_given_label);
        __blitz_chain_put(&o, "\n");
    }
    if (__blitz_chain_given != NULL) {
        __blitz_chain_frames_put(&o, __blitz_chain_given, __blitz_chain_given_n, 0, 0, __blitz_chain_given_cut);
    } else {
        __blitz_chain_frames_write(&o, 0);
    }
    __blitz_chain_flush(&o);
    __blitz_chain_close(&o);
}
// A signal stop names the budgets it found crossed and unobserved, too
// (R70 R3): defined beside them ("Budgets").
__BLZ_FN void __blitz_budget_signal_lines(void);
#ifdef _WIN32
// A fault on Windows is a structured exception, and the filter the process
// installs with SetUnhandledExceptionFilter is what runs when no handler on
// the thread took it — where a POSIX process would take the signal's default
// action. It runs on the faulting thread: after a stack overflow, on the stack
// the thread's guarantee (SetThreadStackGuarantee) kept back for it. The
// record is the signal handler's, headed by the exception: its code says a
// stack overflow, and its record the faulting instruction and the address an
// access was refused at. The process then ends with the exception's code as
// its exit status — the status Windows' own end of it gives — but here, and
// not by handing the exception on: what Windows does next is the error
// reporter, or a debugger (wine's), which waits, and a driver that asked for
// the chain is there to report the stop.
__BLZ_FN LONG WINAPI __blitz_chain_exception(EXCEPTION_POINTERS* ep) {
    struct __blitz_chain_out o;
    const EXCEPTION_RECORD* er = ep->ExceptionRecord;
    const DWORD code = er->ExceptionCode;
    const int opened = __blitz_chain_open(&o);
    if (opened == 1) {
        __blitz_chain_put(&o, "R\nH ");
        if (code == EXCEPTION_STACK_OVERFLOW) {
            // Reached on the stack the thread's guarantee keeps back, which
            // wine does not honour (it cannot dispatch a stack overflow at
            // all); run on Windows by .github/workflows/stop-chain-platforms.yml.
            __blitz_chain_put(&o, "stack overflow\nO\n");

        } else if (code == EXCEPTION_ACCESS_VIOLATION || code == EXCEPTION_IN_PAGE_ERROR) {
            const uintptr_t addr = er->NumberParameters >= 2 ? (uintptr_t)er->ExceptionInformation[1] : 0;
            if (code == EXCEPTION_ACCESS_VIOLATION && addr < __blitz_chain_page) {
                __blitz_chain_put(&o, "null dereference\n");
            } else {
                __blitz_chain_put(&o, "invalid memory access (address 0x");
                __blitz_chain_num(&o, addr, 16);
                __blitz_chain_put(&o, ")\n");
            }
        } else {
            // EXCEPTION_FLT_DENORMAL_OPERAND .. EXCEPTION_INT_OVERFLOW: SIGFPE's
            const int arith = code >= EXCEPTION_FLT_DENORMAL_OPERAND && code <= EXCEPTION_INT_OVERFLOW;
            const int ill = code == EXCEPTION_ILLEGAL_INSTRUCTION || code == EXCEPTION_PRIV_INSTRUCTION;
            __blitz_chain_put(&o, arith ? "arithmetic fault (exception 0x" : ill ? "illegal instruction (exception 0x" : "exception 0x");
            __blitz_chain_num(&o, code, 16);
            __blitz_chain_put(&o, (arith || ill) ? ")\n" : "\n");
        }
        __blitz_chain_frames_write(&o, (uintptr_t)er->ExceptionAddress);
        __blitz_chain_flush(&o);
        __blitz_chain_close(&o);
        __blitz_budget_signal_lines();
    } else if (opened < 0) {
        for (;;) Sleep(INFINITE);   // another thread is writing the record of the stop that came first
    }
    TerminateProcess(GetCurrentProcess(), code);   // ends-process: the exception's own status
    return EXCEPTION_CONTINUE_SEARCH;
}

// abort() is no exception on Windows: the C runtime raises SIGABRT, and ends
// the process with status 3 when nothing handles it.
__BLZ_FN void __blitz_chain_abort(int sig) {
    struct __blitz_chain_out o;
    if (__blitz_chain_open(&o) == 1) {
        __blitz_chain_put(&o, "R\nH abort\n");
        __blitz_chain_frames_write(&o, 0);
        __blitz_chain_flush(&o);
        __blitz_chain_close(&o);
        __blitz_budget_signal_lines();
    }
    // Status 3 is the one abort() ends the process with when nothing handles it.
    if (signal(sig, SIG_DFL) == SIG_ERR) _exit(3);  // ends-process: the default action could not be restored to end by it
    raise(sig);
}
// The calling thread's frame buffer, sized from its stack as on Linux, and the
// stack its stack overflow is handled on. A thread that could not get one
// still stops: its record says the chain was cut at zero frames.
__BLZ_FN void __blitz_chain_thread_enter(void) {
    if (__blitz_chain_path == NULL) return;
    ULONG_PTR low = 0, high = 0;
    GetCurrentThreadStackLimits(&low, &high);
    __blitz_chain_stack_end = (uintptr_t)low;
    ULONG guarantee = (ULONG)__blitz_chain_alt;
    SetThreadStackGuarantee(&guarantee);
    const size_t cap = (size_t)(high - low) / 16;
    void* m = VirtualAlloc(NULL, cap * sizeof(void*), MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
    if (m == NULL) return;
    __blitz_chain_region = m;
    __blitz_chain_region_size = cap * sizeof(void*);
    __blitz_chain_frames = (void**)m;
    __blitz_chain_cap = cap;
}
__BLZ_FN void __blitz_chain_thread_leave(void) {
    if (__blitz_chain_region == NULL) return;
    __blitz_chain_frames = NULL;
    __blitz_chain_cap = 0;
    VirtualFree(__blitz_chain_region, 0, MEM_RELEASE);
    __blitz_chain_region = NULL;
}
__BLZ_CTOR
__BLZ_FN void __blitz_chain_init(void) {
    __asm__ volatile("" : : "r"(__blitz_frames));   // keeps the frame names (--gc-sections)
    const char* path = getenv("BLITZ_CRASH_FILE");
    if (path == NULL || path[0] == '\0') return;
    __blitz_chain_path = strdup(path);
    // The request is this process's: a program it starts is another binary,
    // whose addresses this one's driver could not name.
    _putenv("BLITZ_CRASH_FILE=");
    if (__blitz_chain_path == NULL) return;
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    __blitz_chain_page = (uintptr_t)si.dwPageSize;
    // What the filter, the dispatch that calls it and the unwinder it calls
    // use, kept back from a thread's stack for its stack overflow.
    __blitz_chain_alt = 64u * 1024u;
    void* prime[2];
    (void)__blitz_unwind(prime, 2);
    __blitz_chain_thread_enter();
    SetUnhandledExceptionFilter(__blitz_chain_exception);
    if (signal(SIGABRT, __blitz_chain_abort) == SIG_ERR)
        __blitz_stopf("runtime: cannot install the SIGABRT handler (%s), so an abort would end the program unnamed, with no chain under it",
                      strerror(errno));
}
#else
#ifdef __BLZ_RETIRES
__BLZ_FN const char* __blitz_retired_at(uintptr_t addr);
__attribute__((noreturn)) __BLZ_FN void __blitz_fault_stop(const char* freed, int headed);   // "The stop point", below
#endif
__BLZ_FN void __blitz_chain_signal(int sig, siginfo_t* si, void* ucv) {
    struct __blitz_chain_out o;
    uintptr_t pc = 0;
    uintptr_t sp = 0;
#if defined(__APPLE__) && defined(__aarch64__)
    // uc_mcontext is a pointer here; the accessors read the fields whether or
    // not the build signs pointers (arm64e makes them opaque).
    pc = (uintptr_t)__darwin_arm_thread_state64_get_pc(((ucontext_t*)ucv)->uc_mcontext->__ss);
    sp = (uintptr_t)__darwin_arm_thread_state64_get_sp(((ucontext_t*)ucv)->uc_mcontext->__ss);
#elif defined(__APPLE__) && defined(__x86_64__)
    pc = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext->__ss.__rip;
    sp = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext->__ss.__rsp;
#elif defined(__x86_64__)
    pc = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.gregs[REG_RIP];
    sp = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.gregs[REG_RSP];
#elif defined(__aarch64__)
    pc = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.pc;
    sp = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.sp;
#elif defined(__riscv) && __riscv_xlen == 64
    pc = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.__gregs[REG_PC];
    sp = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.__gregs[REG_SP];
#elif defined(__powerpc64__)
    // The kernel's PT_NIP and PT_R1 (<asm/ptrace.h>, whose names a program
    // could no longer declare): the next instruction and r1, the stack pointer.
    pc = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.gp_regs[32];
    sp = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.gp_regs[1];
#elif defined(__s390x__)
    pc = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.psw.addr;
    sp = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.gregs[15];   // r15
#elif defined(__mips64) && _MIPS_SIM == _ABI64
    pc = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.pc;
    sp = (uintptr_t)((ucontext_t*)ucv)->uc_mcontext.gregs[29];   // $sp
#else
    // DEBT(stop-chain-arch-unrun): the faulting instruction and the stack
    // pointer are read from the signal context on the architectures the
    // stack-overflow test has run on — each glibc names the fields its own way
    // (its <sys/ucontext.h>), so an architecture is covered only by its own two
    // lines, run (tools/cross_test.sh). Not run: a 32-bit target, where no
    // Blitz program compiles yet (the runtime's __int128), and loong64, whose
    // signal frame qemu-user's unwinder cannot step through. There the chain
    // starts at the handler's frames and a stack overflow is reported as the
    // invalid memory access it faulted on.
    (void)ucv;
#endif
    const uintptr_t addr = (uintptr_t)si->si_addr;
#ifdef __BLZ_RETIRES
    // Memory an `unkept` free retired: the claim written on that free was
    // false, and its use is a stop, not a crash ("The stop point").
    const char* const freed = (sig == SIGSEGV || sig == SIGBUS) ? __blitz_retired_at(addr) : NULL;
#endif
    const int opened = __blitz_chain_open(&o);
    if (opened == 1) {
        __blitz_chain_put(&o, "R\nH ");
        // A stack overflow is a fault on an address past the end of this
        // thread's stack that the stack pointer has reached — SIGSEGV, or
        // SIGBUS where the platform reports a refused access to a page that is
        // mapped, as macOS reports its guard page; a null dereference is a
        // fault in the page at address zero, which nothing can map.
        if ((sig == SIGSEGV || sig == SIGBUS) && sp != 0 && __blitz_chain_stack_end != 0
            && addr < __blitz_chain_stack_end + __blitz_chain_page && addr + __blitz_chain_page >= sp) {
            __blitz_chain_put(&o, "stack overflow\nO\n");
        } else if (sig == SIGSEGV && addr < __blitz_chain_page) {
            __blitz_chain_put(&o, "null dereference\n");
#ifdef __BLZ_RETIRES
        } else if (freed != NULL) {
            // The stop's report, as the record's headline: the driver names
            // the line of the use from the frames beneath it.
            __blitz_chain_put(&o, "stale: memory freed by ");
            __blitz_chain_put(&o, freed);
            __blitz_chain_put(&o, " was used after it\n");
#endif
        } else if (sig == SIGSEGV || sig == SIGBUS) {
            __blitz_chain_put(&o, sig == SIGSEGV ? "invalid memory access (address 0x" : "bus error (address 0x");
            __blitz_chain_num(&o, addr, 16);
            __blitz_chain_put(&o, ")\n");
        } else if (sig == SIGFPE) {
            __blitz_chain_put(&o, "arithmetic fault (SIGFPE)\n");
        } else if (sig == SIGILL) {
            __blitz_chain_put(&o, "illegal instruction\n");
        } else {
            __blitz_chain_put(&o, "abort\n");
        }
        __blitz_chain_frames_write(&o, pc);
        __blitz_chain_flush(&o);
        __blitz_chain_close(&o);
#ifdef __BLZ_RETIRES
        if (freed != NULL) __blitz_fault_stop(freed, 1);   // the stop, which names the budgets itself
#endif
        __blitz_budget_signal_lines();
    } else if (opened < 0) {
        for (;;) pause();   // another thread is writing the record of the stop that came first
    }
#ifdef __BLZ_RETIRES
    if (freed != NULL) __blitz_fault_stop(freed, 0);   // no record holds the report: the stop writes it
#endif
    // Any other signal is no stop: it ends the process as the signal ends one,
    // so the status the parent reads is the signal's own.
    __blitz_signal_end(sig);
}
// Give the calling thread its alternate signal stack and its frame buffer, in
// one mapping. A thread that could not get one still stops as it did before:
// its record says the chain was cut at zero frames.
__BLZ_FN void __blitz_chain_thread_enter(void) {
    if (__blitz_chain_path == NULL) return;
#ifdef __APPLE__
    // The thread's stack by its highest address and its size.
    const size_t stack_size = pthread_get_stacksize_np(pthread_self());
    void* stack = (char*)pthread_get_stackaddr_np(pthread_self()) - stack_size;
#else
    pthread_attr_t at;
    if (pthread_getattr_np(pthread_self(), &at) != 0) return;
    void* stack = NULL;
    size_t stack_size = 0;
    pthread_attr_getstack(&at, &stack, &stack_size);
    pthread_attr_destroy(&at);
#endif
    __blitz_chain_stack_end = (uintptr_t)stack;
    const size_t cap = stack_size / 16 + __blitz_chain_alt / 16;
    const size_t size = __blitz_chain_alt + cap * sizeof(void*);
    void* m = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (m == MAP_FAILED) return;
    stack_t ss;
    memset(&ss, 0, sizeof ss);
    ss.ss_sp = m;
    ss.ss_size = __blitz_chain_alt;
    if (sigaltstack(&ss, NULL) != 0) { munmap(m, size); return; }
    __blitz_chain_region = m;
    __blitz_chain_region_size = size;
    __blitz_chain_frames = (void**)((char*)m + __blitz_chain_alt);
    __blitz_chain_cap = cap;
}
__BLZ_FN void __blitz_chain_thread_leave(void) {
    if (__blitz_chain_region == NULL) return;
    stack_t ss;
    memset(&ss, 0, sizeof ss);
    ss.ss_flags = SS_DISABLE;
    sigaltstack(&ss, NULL);
    __blitz_chain_frames = NULL;
    __blitz_chain_cap = 0;
    munmap(__blitz_chain_region, __blitz_chain_region_size);
    __blitz_chain_region = NULL;
}
__BLZ_CTOR
__BLZ_FN void __blitz_chain_init(void) {
    __asm__ volatile("" : : "r"(__blitz_frames));   // keeps the frame names (--gc-sections)
    const char* path = getenv("BLITZ_CRASH_FILE");
    if (path == NULL || path[0] == '\0') return;
    __blitz_chain_path = strdup(path);
    // The request is this process's: a program it starts is another binary,
    // whose addresses this one's driver could not name.
    unsetenv("BLITZ_CRASH_FILE");
    if (__blitz_chain_path == NULL) return;
    __blitz_chain_page = (uintptr_t)sysconf(_SC_PAGESIZE);
    // What the kernel needs to deliver a signal on this CPU, plus what the
    // handler and the unwinder it calls use.
#ifdef _SC_MINSIGSTKSZ
    __blitz_chain_alt = (size_t)sysconf(_SC_MINSIGSTKSZ) + 64u * 1024u;
#else
    __blitz_chain_alt = (size_t)MINSIGSTKSZ + 64u * 1024u;   // a libc that cannot ask the running CPU
#endif
    void* prime[2];
    (void)__blitz_unwind(prime, 2);
    __blitz_chain_thread_enter();
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = __blitz_chain_signal;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&sa.sa_mask);
    const char* const unnamed = "a fault of that kind would end the program unnamed, with no chain under it";
    __BLZ_HANDLER("runtime", SIGSEGV, &sa, unnamed);
    __BLZ_HANDLER("runtime", SIGBUS, &sa, unnamed);
    __BLZ_HANDLER("runtime", SIGFPE, &sa, unnamed);
    __BLZ_HANDLER("runtime", SIGILL, &sa, unnamed);
    __BLZ_HANDLER("runtime", SIGABRT, &sa, unnamed);
}
#endif

// The test harness's half. A child's stop appended a record; the parent, which
// knows how the test ended, keeps it for a test that FAILED (adding the test's
// name and the report it printed) and removes it for one that passed — a
// `stops` test is a stop the author asked for.
__BLZ_STATE const char* __blitz_chain_test_name __BLZ_INIT(NULL);
__BLZ_STATE int __blitz_chain_test_row __BLZ_INIT(-1);
__BLZ_STATE off_t __blitz_chain_test_mark __BLZ_INIT(0);
__BLZ_FN void __blitz_chain_test_begin(void) {
    if (__blitz_chain_path == NULL) return;
    struct stat sb;
    __blitz_chain_test_mark = stat(__blitz_chain_path, &sb) == 0 ? sb.st_size : 0;
}
__BLZ_FN void __blitz_chain_test_done(int passed, const char* note) {
    if (__blitz_chain_path == NULL) return;
    struct stat sb;
    if (stat(__blitz_chain_path, &sb) != 0 || sb.st_size <= __blitz_chain_test_mark) return;
    if (passed) {
        if (truncate(__blitz_chain_path, __blitz_chain_test_mark) != 0) return;
        return;
    }
    FILE* f = fopen(__blitz_chain_path, "a");
    if (f == NULL) return;
    if (__blitz_chain_test_name != NULL) {
        fprintf(f, "N %s\n", __blitz_chain_test_name);
        if (__blitz_chain_test_row >= 0) fprintf(f, "C %d\n", __blitz_chain_test_row);
    }
    if (note != NULL && note[0] != '\0') {
        fputs("T ", f);
        for (const char* p = note; *p != '\0'; p++) fputc(*p == '\n' ? ' ' : *p, f);
        fputc('\n', f);
    }
    fclose(f);
}
#else
__BLZ_FN void __blitz_chain_hold(void) {}
__BLZ_FN void __blitz_chain_stop(void) {}
__BLZ_FN void** __blitz_chain_capture(int* n_out, int* cut_out) { *n_out = 0; *cut_out = 0; return NULL; }
__BLZ_FN void __blitz_chain_give(void* const* frames, int n, int cut, const char* label) { (void)frames; (void)n; (void)cut; (void)label; }
__BLZ_FN void __blitz_chain_thread_enter(void) {}
__BLZ_FN void __blitz_chain_thread_leave(void) {}
__BLZ_STATE const char* __blitz_chain_test_name __BLZ_INIT(NULL);
__BLZ_STATE int __blitz_chain_test_row __BLZ_INIT(-1);
__BLZ_FN void __blitz_chain_test_begin(void) {}
__BLZ_FN void __blitz_chain_test_done(int passed, const char* note) { (void)passed; (void)note; }
#endif
// Which test the harness is about to run, for the record of a stop inside it.
// Codegen-internal: emitted by the test harness (CodeGen_emit_test_harness).
__BLZ_FN void __blitz_test_at(const char* name, int row) {
    __blitz_chain_test_name = name;
    __blitz_chain_test_row = row;
}

// The task this thread is: 0 for the main thread, else the id blitz_spawn gave
// it (a process-wide sequence number — see the concurrency runtime). Declared
// here because the arena an event is about names the task that made it.
__BLZ_STATE __thread int64_t __blitz_task_self __BLZ_INIT(0);

// How many bytes the UTF-8 character at p has, or 0 where no whole one begins:
// what std/json.blz's JSON_utf8_length says. The NUL that ends a text continues
// nothing, so nothing past it is read.
__BLZ_FN int __blitz_json_char_len(const unsigned char* p) {
    const unsigned char c = p[0];
    if (c < 0x80) return 1;
    const int n = c >= 0xC2 && c <= 0xDF ? 2 : c >= 0xE0 && c <= 0xEF ? 3 : c >= 0xF0 && c <= 0xF4 ? 4 : 0;
    if (n == 0 || p[1] < (c == 0xE0 ? 0xA0 : c == 0xF0 ? 0x90 : 0x80) || p[1] > (c == 0xED ? 0x9F : c == 0xF4 ? 0x8F : 0xBF)) return 0;
    for (int i = 2; i < n; i++) {
        if (p[i] < 0x80 || p[i] > 0xBF) return 0;
    }
    return n;
}

// ── The trace writer ────────────────────────────────────────────────────────
// Every trace record a traced program writes goes through __blitz_trace_record,
// and it obeys one rule (R76 P7): NO TRACE WRITE WHILE THE THREAD HOLDS
// A RUNTIME LOCK. stderr can be a pipe whose reader has stopped reading; a
// write made under the channel mutex or an arena's meta_mutex would then stop
// every other task that needs that lock — the observation acting on the
// program. So the runtime takes and releases its locks through
// __blitz_rt_lock / __blitz_rt_unlock (below; `blz check` fails on a raw
// pthread_mutex_lock in lib/ — test/api_test_trace_no_lock.sh), which count the
// locks the thread holds. A record made while the count is not zero is
// formatted into the thread's pending buffer, and written — whole, in the order
// it was made — when the thread releases its last lock. A wait on a condition
// variable with records pending gives the lock up to write them first, and
// returns as a spurious wake-up does, which every wait here already loops on.
//
// The buffer is malloc'd: runtime-owned memory no arena, budget or counter of
// the program sees, grown to whatever the records need — nothing is dropped.
// If it cannot grow, the record is written at once: late is worse than never.
// A stop writes what is pending before its own report.
//
// WHERE THE RECORDS GO (R76 V1). To the trace file when the driver
// named one — BLITZ_TRACE_FILE, the transport BLITZ_CRASH_FILE uses, read once
// at startup (__blitz_trace_init) — and to stderr otherwise. The file is opened
// in append mode and flushed after every record, under the stream's lock: a
// record is written whole however long it is, a test child's _exit loses
// nothing, and a regular file never waits for a reader, so a slow consumer
// cannot stop the program (`tail -F` is the live view). Nothing is dropped and
// nothing is numbered. A write to the file that fails (a full disk) is
// reported once on stderr — `trace: write to <path> failed: <reason>; later
// records are lost` — and tracing stops; the program goes on.
//
// WHAT EVERY RECORD CARRIES. A record's format OPENS its object and the writer
// CLOSES it, appending the fields every record of a `test` carries — `"test"`,
// the test's name, and `"case"`, the row — read off what __blitz_test_at set,
// then `}\n`. So the shape is one rule in one place, whichever site made the
// record. Every string a record prints is a finished JSON token codegen encoded
// (CodeGen_trace_json), printed as it is, except the two that exist only at run
// time and are encoded here (__blitz_trace_put_json): the test's name, which
// reaches the harness as C text in every build, and a stop's report.
//
// Line order therefore is not the order of events ACROSS threads. What a
// reader may rely on is stated in docs/ai/CLI.md: one thread's records are in
// its program order, and a channel's send and recv records carry `seq`, the
// operation's number on that channel, assigned under the channel's lock.
//
// Compiled only into a traced program (BLITZ_TRACE, which codegen defines when
// any mode or target is in force): untraced, the lock calls are pthread's own
// and none of this exists.
#if defined(_WIN32)
#define __blitz_lock_stream(f)   _lock_file(f)
#define __blitz_unlock_stream(f) _unlock_file(f)
#elif defined(__wasi__)
#define __blitz_lock_stream(f)   ((void)(f))
#define __blitz_unlock_stream(f) ((void)(f))
#else
#define __blitz_lock_stream(f)   flockfile(f)
#define __blitz_unlock_stream(f) funlockfile(f)
#endif
#ifdef BLITZ_TRACE
__BLZ_STATE FILE*       __blitz_trace_file __BLZ_INIT(NULL);         // the trace file; NULL = stderr
__BLZ_STATE const char* __blitz_trace_path __BLZ_INIT(NULL);         // its path, for the one failure report
__BLZ_STATE int         __blitz_trace_dead __BLZ_INIT(0);            // a write to the file failed: reported once, nothing more is written
__BLZ_STATE int         __blitz_trace_stopped __BLZ_INIT(0);         // the stop record was written: it is the last, whatever runs on the way out
__BLZ_STATE __thread int    __blitz_trace_locks __BLZ_INIT(0);       // runtime locks this thread holds
__BLZ_STATE __thread char*  __blitz_trace_pend __BLZ_INIT(NULL);     // records made under one, not yet written
__BLZ_STATE __thread size_t __blitz_trace_pend_len __BLZ_INIT(0);
__BLZ_STATE __thread size_t __blitz_trace_pend_cap __BLZ_INIT(0);
__BLZ_STATE __thread int    __blitz_trace_pend_full __BLZ_INIT(0);   // the buffer could not grow for the record being made
__BLZ_FN FILE* __blitz_trace_out(void) { return __blitz_trace_file != NULL ? __blitz_trace_file : stderr; }
// Take the destination's lock for one record (or one buffer of them): NULL
// when nothing may be written any more. __blitz_trace_end flushes, judges the
// write, and gives the lock back.
__BLZ_FN FILE* __blitz_trace_begin(void) {
    FILE* f = __blitz_trace_out();
    __blitz_lock_stream(f);
    if (__blitz_trace_dead) { __blitz_unlock_stream(f); return NULL; }
    return f;
}
__BLZ_FN void __blitz_trace_end(FILE* f) {
    fflush(f);
    if (f == __blitz_trace_file && ferror(f)) {
        // stderr is where the program's own failures are reported, so the
        // trace's one failure goes there too — it is not a record.
        fprintf(stderr, "trace: write to %s failed: %s; later records are lost\n", __blitz_trace_path, strerror(errno));
        __blitz_trace_dead = 1;
        clearerr(f);
    }
    __blitz_unlock_stream(f);
}
__BLZ_FN void __blitz_trace_flush(void) {
    if (__blitz_trace_pend_len == 0) return;
    FILE* f = __blitz_trace_begin();
    if (f != NULL) {
        fwrite(__blitz_trace_pend, 1, __blitz_trace_pend_len, f);
        __blitz_trace_end(f);
    }
    __blitz_trace_pend_len = 0;
}
// A task's thread is ending: its buffer goes with it (nothing is pending — a
// thread returns holding no lock).
__BLZ_FN void __blitz_trace_thread_leave(void) {
    __blitz_trace_flush();
    free(__blitz_trace_pend);
    __blitz_trace_pend = NULL;
    __blitz_trace_pend_cap = 0;
}
// Room for n more bytes in the pending buffer; 0 when it could not grow.
__BLZ_FN int __blitz_trace_reserve(size_t n) {
    const size_t need = __blitz_trace_pend_len + n + 1;
    if (need <= __blitz_trace_pend_cap) return 1;
    size_t cap = __blitz_trace_pend_cap == 0 ? 512 : __blitz_trace_pend_cap * 2;
    while (cap < need) cap *= 2;
    char* grown = (char*)realloc(__blitz_trace_pend, cap);
    if (grown == NULL) { __blitz_trace_pend_full = 1; return 0; }
    __blitz_trace_pend = grown;
    __blitz_trace_pend_cap = cap;
    return 1;
}
// The pieces of a record go to one sink: the thread's buffer (direct == NULL),
// or, when the buffer could not grow, the destination itself under its lock.
__BLZ_FN void __blitz_trace_put(FILE* direct, const char* s, size_t n) {
    if (direct != NULL) { fwrite(s, 1, n, direct); return; }
    if (__blitz_trace_pend_full || !__blitz_trace_reserve(n)) return;
    memcpy(__blitz_trace_pend + __blitz_trace_pend_len, s, n);
    __blitz_trace_pend_len += n;
}
// (`ap` is copied for each use, so the caller may pass it again.)
__BLZ_FN void __blitz_trace_putf(FILE* direct, const char* fmt, va_list ap) {
    va_list ap2;
    va_copy(ap2, ap);
    if (direct != NULL) { vfprintf(direct, fmt, ap2); va_end(ap2); return; }
    const int n = __blitz_trace_pend_full ? 0 : vsnprintf(NULL, 0, fmt, ap2);
    va_end(ap2);
    if (n <= 0 || !__blitz_trace_reserve((size_t)n)) return;
    va_copy(ap2, ap);
    vsnprintf(__blitz_trace_pend + __blitz_trace_pend_len, (size_t)n + 1, fmt, ap2);
    va_end(ap2);
    __blitz_trace_pend_len += (size_t)n;
}
// A JSON string token for text that exists only at run time (RFC 8259 §7:
// the quote, the backslash and every control character are escaped; a byte
// that is no part of a UTF-8 character goes out as U+FFFD).
__BLZ_FN void __blitz_trace_put_json(FILE* direct, const char* s) {
    char esc[8];
    __blitz_trace_put(direct, "\"", 1);
    for (const unsigned char* p = (const unsigned char*)s; *p != '\0'; p++) {
        const char* e;
        size_t n;
        switch (*p) {
            case '"':  e = "\\\""; n = 2; break;
            case '\\': e = "\\\\"; n = 2; break;
            case '\n': e = "\\n";  n = 2; break;
            case '\r': e = "\\r";  n = 2; break;
            case '\t': e = "\\t";  n = 2; break;
            default:
                if (*p < 0x20) { n = (size_t)snprintf(esc, sizeof esc, "\\u%04x", (unsigned)*p); e = esc; }
                else if ((n = (size_t)__blitz_json_char_len(p)) == 0) { e = "\\ufffd"; n = 6; }
                else { e = (const char*)p; p += n - 1; }
        }
        __blitz_trace_put(direct, e, n);
    }
    __blitz_trace_put(direct, "\"", 1);
}
// Close the record: the fields every record of a test carries, then `}`.
__BLZ_FN void __blitz_trace_put_close(FILE* direct) {
    if (__blitz_chain_test_name != NULL) {
        __blitz_trace_put(direct, ",\"test\":", 8);
        __blitz_trace_put_json(direct, __blitz_chain_test_name);
        if (__blitz_chain_test_row >= 0) {
            char row[32];
            const int n = snprintf(row, sizeof row, ",\"case\":%d", __blitz_chain_test_row);
            __blitz_trace_put(direct, row, (size_t)n);
        }
    }
    __blitz_trace_put(direct, "}\n", 2);
}
// One record: the opening the format writes, then `text` as a JSON string and
// `after` as it is (both optional — the stop record's report and its tail),
// then the close. Into the thread's buffer first, so a record reaches its
// destination in ONE write; when the buffer cannot hold it, in pieces under the
// destination's lock, which is still one record as any other writer sees it.
__BLZ_FN void __blitz_trace_emitv(const char* text, const char* after, const char* fmt, va_list ap) {
    if (__blitz_trace_dead || __blitz_trace_stopped) return;
    const size_t mark = __blitz_trace_pend_len;
    __blitz_trace_pend_full = 0;
    __blitz_trace_putf(NULL, fmt, ap);
    if (text != NULL) __blitz_trace_put_json(NULL, text);
    if (after != NULL) __blitz_trace_put(NULL, after, strlen(after));
    __blitz_trace_put_close(NULL);
    if (__blitz_trace_pend_full) {
        __blitz_trace_pend_len = mark;
        __blitz_trace_pend_full = 0;
        __blitz_trace_flush();
        FILE* f = __blitz_trace_begin();
        if (f == NULL) return;
        __blitz_trace_putf(f, fmt, ap);
        if (text != NULL) __blitz_trace_put_json(f, text);
        if (after != NULL) __blitz_trace_put(f, after, strlen(after));
        __blitz_trace_put_close(f);
        __blitz_trace_end(f);
        return;
    }
    if (__blitz_trace_locks == 0) __blitz_trace_flush();
}
__attribute__((format(printf, 1, 2))) __BLZ_FN void __blitz_trace_record(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    __blitz_trace_emitv(NULL, NULL, fmt, ap);
    va_end(ap);
}
// The same, its last field a string known only at run time — a site, `at` — written as a JSON string after what the
// format opens.
__attribute__((format(printf, 2, 3))) __BLZ_FN void __blitz_trace_record_at(const char* at, const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    __blitz_trace_emitv(at, NULL, fmt, ap);
    va_end(ap);
}
// The stop record, the last one a stop writes (R76 V1): the report the
// stop prints, as the headline, and `open_calls`, the calls `trace calls` (V3)
// will list — `[]` until it exists, so the shape is already the final one.
// A signal stop cannot write it (its handler may call nothing that formats):
// a file that ends without a stop record ended in a signal, whose chain is in
// the crash file. It is the LAST record: what still runs on the way out — the
// arena that held an Error's text for main's report is destroyed after the
// report — is the stop's own housekeeping, not the program's behaviour.
__attribute__((format(printf, 2, 3))) __BLZ_FN void __blitz_trace_stop_tail(const char* text, const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    __blitz_trace_emitv(text, ",\"open_calls\":[]", fmt, ap);
    va_end(ap);
    __blitz_trace_stopped = 1;
}
__BLZ_FN void __blitz_trace_stop(const char* report) {
    __blitz_trace_stop_tail(report, "{\"trace\":\"stop\",\"report\":");
}
// A stop whose report is formatted at the stop (__blitz_stopf): the text is
// materialized for the record alone. That stop may be the malloc that failed,
// so when the whole text cannot be held, what fits is written, and the record
// says so: `"cut":true`.
__BLZ_FN void __blitz_trace_stop_formatted(const char* fmt, va_list ap) {
    va_list ap2;
    char small[256];
    va_copy(ap2, ap);
    const int n = vsnprintf(NULL, 0, fmt, ap2);
    va_end(ap2);
    if (n < 0) return;
    char* text = (size_t)n < sizeof small ? small : (char*)malloc((size_t)n + 1);
    int cut = 0;
    if (text == NULL) { text = small; cut = 1; }
    va_copy(ap2, ap);
    vsnprintf(text, text == small ? sizeof small : (size_t)n + 1, fmt, ap2);
    va_end(ap2);
    if (cut) __blitz_trace_stop_tail(text, "{\"trace\":\"stop\",\"cut\":true,\"report\":");
    else     __blitz_trace_stop_tail(text, "{\"trace\":\"stop\",\"report\":");
    if (text != small) free(text);
}
__attribute__((format(printf, 1, 2))) __BLZ_FN void __blitz_trace_stopf(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    __blitz_trace_stop_formatted(fmt, ap);
    va_end(ap);
}
// Where the records go, decided once at startup (__blitz_start): the file
// BLITZ_TRACE_FILE names, or stderr. The variable addresses THIS process (and
// the test children it forks, which inherit the open file): a program it
// starts is another program, whose records are not this trace's, so the
// variable is taken out of the environment once read — as BLITZ_CRASH_FILE is.
__BLZ_FN void __blitz_trace_init(void) {
    const char* path = getenv("BLITZ_TRACE_FILE");
    if (path == NULL || path[0] == '\0') return;
    __blitz_trace_path = strdup(path);
#ifndef _WIN32
    unsetenv("BLITZ_TRACE_FILE");
#endif
    if (__blitz_trace_path == NULL) return;
    FILE* f = fopen(__blitz_trace_path, "a");
    if (f == NULL) {
        fprintf(stderr, "trace: cannot open %s: %s; records go to stderr\n", __blitz_trace_path, strerror(errno));
        return;
    }
    __blitz_trace_file = f;
}
__BLZ_FN int __blitz_rt_lock(pthread_mutex_t* m) {
    const int rc = pthread_mutex_lock(m);   // rt-lock: the wrapper itself
    __blitz_trace_locks++;
    return rc;
}
__BLZ_FN int __blitz_rt_unlock(pthread_mutex_t* m) {
    const int rc = pthread_mutex_unlock(m);   // rt-lock: the wrapper itself
    if (--__blitz_trace_locks == 0) __blitz_trace_flush();
    return rc;
}
// Give the one held lock up to write what is pending, and come back as a
// spurious wake-up: the caller's loop reads its condition again.
__BLZ_FN int __blitz_rt_wait_writes(pthread_mutex_t* m) {
    if (__blitz_trace_pend_len == 0 || __blitz_trace_locks != 1) return 0;
    pthread_mutex_unlock(m);   // rt-lock: the wrapper itself
    __blitz_trace_flush();
    pthread_mutex_lock(m);     // rt-lock: the wrapper itself
    return 1;
}
__BLZ_FN int __blitz_rt_wait(pthread_cond_t* cv, pthread_mutex_t* m) {
    if (__blitz_rt_wait_writes(m)) return 0;
    return pthread_cond_wait(cv, m);   // rt-lock: the wrapper itself
}
__BLZ_FN int __blitz_rt_timedwait(pthread_cond_t* cv, pthread_mutex_t* m, const struct timespec* until) {
    if (__blitz_rt_wait_writes(m)) return 0;
    return pthread_cond_timedwait(cv, m, until);   // rt-lock: the wrapper itself
}
#define __BLITZ_TRACE_INIT() __blitz_trace_init()
#define __BLITZ_TRACE_FLUSH() __blitz_trace_flush()
#define __BLITZ_TRACE_THREAD_LEAVE() __blitz_trace_thread_leave()
#define __BLITZ_TRACE_STOP(report) __blitz_trace_stop(report)
#define __BLITZ_TRACE_STOP_FORMATTED(fmt, ap) __blitz_trace_stop_formatted(fmt, ap)
#define __BLITZ_TRACE_STOPF(...) __blitz_trace_stopf(__VA_ARGS__)
#else
// Untraced, no site is reached (codegen emits none, and the runtime's are
// behind their mode's #ifdef); the shape keeps the helpers compiling.
#define __blitz_trace_record(...) do { fprintf(stderr, __VA_ARGS__); fputs("}\n", stderr); } while (0)
#define __blitz_rt_lock(m) pthread_mutex_lock(m)               // rt-lock: the wrapper itself
#define __blitz_rt_unlock(m) pthread_mutex_unlock(m)           // rt-lock: the wrapper itself
#define __blitz_rt_wait(cv, m) pthread_cond_wait(cv, m)        // rt-lock: the wrapper itself
#define __blitz_rt_timedwait(cv, m, until) pthread_cond_timedwait(cv, m, until)   // rt-lock: the wrapper itself
#define __BLITZ_TRACE_INIT() ((void)0)
#define __BLITZ_TRACE_FLUSH() ((void)0)
#define __BLITZ_TRACE_THREAD_LEAVE() ((void)0)
#define __BLITZ_TRACE_STOP(report) ((void)(report))
#define __BLITZ_TRACE_STOP_FORMATTED(fmt, ap) ((void)(fmt))
#define __BLITZ_TRACE_STOPF(...) ((void)0)
#endif

// ── The stop — the one way the runtime ends a program it cannot continue ────
// A failure the program causes is a defect, not a value (R63 D1/D2):
// an integer operation without its exact result, an element access outside its
// container, a false `require`/`ensure`, a channel handle nothing made — and the
// runtime's own limits: an arena past its hard cap, a growth cap under
// OomPolicy.Abort, a malloc the system refused, a task that outlived the grace period
// (R001). Each of them stops HERE, so each reaches the same two readers: stderr
// when the program runs on its own, and — inside a `test` block's isolated child
// process (__blitz_test_begin), where __blitz_defect_fd is open — the
// harness, which prints the text as that test's FAILED line (and matches it
// against `stops "<text>"`) while the suite continues. A stop that printed its
// own line and called exit() left the harness only an exit status to report.
// `blz lint-preamble` rejects a process-ending call anywhere else in lib/ that
// does not say, on its own line, why it is not a stop.
//
// Codegen-internal: emitted by the overflow, bounds and contract lowerings, and
// called by the runtime; named by no Blitz source. The stop is ONE function,
// __blitz_stopf, wherever the defect was found: an inline check
// (__blitz_overflow_abort hands it its site), a runtime function, and a fault
// handler — which may run nothing of it, and so reaches it through the stop
// point of its thread, outside signal context ("The stop point", below).
// It formats with vdprintf/vfprintf and no buffer, so it needs no allocation
// (it is reached when malloc has just failed).
// The report is never buffered at a size chosen in advance: inside a test it is
// written to a pipe the harness reads to its end (so its length is the report's
// own), and outside one it goes straight to stderr. -1 = not in a test child.
//
// Each of the two report writers (the stop, and the Error-out-of-main report,
// __blitz_main_error_report) flushes stdout BEFORE anything else it does:
// stdout is fully buffered when it is not a terminal
// (__blitz_stdout_buffering), so without that flush a report could reach a
// shared pipe ahead of output the program had printed long before, and an
// unflushed buffer in a test child reaches the harness's pipe only when the
// child exits. The stop is the ONE place the program's own output meets a
// report of its end, so every stop leaves the program the same way: what it
// printed written out, the report, status 1. A SIGNAL the runtime does not
// recognize as a stop (a null dereference, a runaway recursion) is no stop: it
// ends the program by that signal, and what the buffer held then is lost
// (R70 R6.3, D8).
__BLZ_STATE int __blitz_defect_fd __BLZ_INIT(-1);
// A stop also names every arena that crossed its growth cap and was never
// observed (R70 R3): the program is ending, so no reset or destroy is
// left to find them. Defined beside the budgets ("Budgets"), one line each,
// ahead of the stop's own report so the chain beneath stays under its stop.
__BLZ_FN void __blitz_budget_also(void);
// A stop is under way: what exit() runs on the way out reports nothing of its
// own (__blitz_budget_at_exit). And a stop REACHED from exit()'s handlers ends
// with _exit, since exit() may not be called twice.
__BLZ_STATE int __blitz_stopping __BLZ_INIT(0);
__BLZ_STATE int __blitz_stop_in_exit __BLZ_INIT(0);
// A fault handler wrote this stop's report into the chain record, as the
// record's headline (H): the driver prints it with the line the fault was met
// at, so the stop writes it to stderr no second time.
__BLZ_STATE volatile int __blitz_stop_headed __BLZ_INIT(0);   // written in a handler: a plain int store, as __blitz_stopping
// ── The stop mark — did this process END, or die? ───────────────────
// The ablation plan (blitz.sh, BLITZ_ABLATE_PLAN) must tell a test that fails
// because a disabled check no longer fires from one that fails because the
// compiler, sent somewhere it never expected, died: a stop (an arena out of
// memory under RLIMIT_AS), a signal (RLIMIT_CPU, a fault), a kill. Only the
// first shows the check working. BLITZ_STOP_MARK=<file> and
// BLITZ_STOP_MARK_NAME=<basename>: a process whose argv[0] has that basename
// appends `start <pid>` as it starts, `stop <pid>` at a stop, and `end <pid>`
// as it exits without one — so a `start` with no `end` is a process that
// died, however it died, with no handler of its own (a signal or a kill runs
// nothing). The name selects the compiler among the programs a test runs, which
// inherit the environment; the file is opened at startup, before a grant
// closes the filesystem and before a stop's malloc has failed.
__BLZ_STATE int __blitz_mark_fd __BLZ_INIT(-1);
__BLZ_STATE long __blitz_mark_pid __BLZ_INIT(0);
__BLZ_FN void __blitz_mark_line(const char* what) {
    if (__blitz_mark_fd < 0) return;
    char line[48];
    const int n = snprintf(line, sizeof line, "%s %ld\n", what, __blitz_mark_pid);
    if (n > 0) (void)!write(__blitz_mark_fd, line, (size_t)n);
}
__BLZ_FN void __blitz_mark_at_exit(void) {
    if (__blitz_stopping == 0) __blitz_mark_line("end");
}
__BLZ_FN void __blitz_mark_init(const char* argv0) {
#ifndef __wasi__
    const char* path = getenv("BLITZ_STOP_MARK");
    const char* name = getenv("BLITZ_STOP_MARK_NAME");
    if (path == NULL || path[0] == '\0' || name == NULL || name[0] == '\0' || argv0 == NULL) return;
    const char* base = argv0;
    for (const char* c = argv0; *c; c++) if (*c == '/' || *c == '\\') base = c + 1;
    if (strcmp(base, name) != 0) return;
    __blitz_mark_fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (__blitz_mark_fd < 0) return;
#ifdef _WIN32
    __blitz_mark_pid = (long)GetCurrentProcessId();
#else
    __blitz_mark_pid = (long)getpid();
#endif
    __blitz_mark_line("start");
    atexit(__blitz_mark_at_exit);
#else
    (void)argv0;   // a WASI program is never the compiler a plan runs
#endif
}
__attribute__((noreturn, cold)) __BLZ_FN void __blitz_stop_end(void) {
    __blitz_mark_line("stop");
    __blitz_chain_stop();
    if (__blitz_stop_in_exit) _exit(1);  // ends-process: the stop, reached from an exit() handler, where exit() may not run again
    exit(1);  // ends-process: this is the stop every other one reaches
}
// The stop of an inline check, whose report is its site's text: the one stop.
__attribute__((noreturn, cold)) __BLZ_FN void __blitz_overflow_abort(const char* site) {
    __blitz_stopf("%s", site);
}
// An integer operation whose exact result is checked (R63 D2), as a
// call: the operation and its test inline in the helper, the stop out of line
// in __blitz_overflow_abort, and the site's message passed in. Emitted by
// codegen (src/codegen_overflow.blz) for every governed operation in the
// default mode, in place of a statement expression per operation — a
// temporary, a branch and a call for the C compiler to allocate at every site
// of every function, where a call is one (#391 rule 3). One helper per
// operator and integer type, so an operand converts to the operation's type —
// as Blitz only lets one do when every value survives (E_INT_CONVERT) — and the
// test runs at the operation's exact width. `d` is the tests the range pass
// decided can never fire (OVF_DECIDED_*, src/parser.blz): 1 the divisor is
// never 0, 2 never -1, 4 the count is in [0, width). `static inline`: a
// program compiles only the helpers it calls.
// The helpers, one block per integer type, alike but for the type (and a
// signed type's MIN): `/` fails on a zero divisor and on MIN / -1; `%` on a
// zero divisor, and MIN % -1 is 0, its exact value, which C's idiv would trap
// on instead; `<<` on a negative count, one of at least the width, or a
// shifted-out bit; `>>` on a negative count, a count of at least the width
// being the exact floor (0, or -1 for a negative value). A shift's count is
// passed as a u64 (and for `>>` whether its type is signed), so a negative
// signed count is caught (`c >= width` for `<<`, `s && (i64)c < 0` for `>>`)
// while a u64 count past 2^63 is the huge count it is, never a negative one.
// Spelled out rather than generated by a macro, so every name is in the text
// that defines it — what the symbol probe (src/codegen_symprobe.blz) and a
// search read.
// i8
__BLZ_FN i8 __blitz_ovf_add_i8(i8 a, i8 b, const char* site) { i8 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i8 __blitz_ovf_sub_i8(i8 a, i8 b, const char* site) { i8 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i8 __blitz_ovf_mul_i8(i8 a, i8 b, const char* site) { i8 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i8 __blitz_ovf_neg_i8(i8 a, const char* site) { i8 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i8 __blitz_ovf_shl_i8(i8 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(i8))) __blitz_overflow_abort(site); i8 r = (i8)((uint64_t)a << c); if ((i8)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN i8 __blitz_ovf_div_i8(i8 a, i8 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1 && a == (-127-1)) __blitz_overflow_abort(site); return (i8)(a / b); }
__BLZ_FN i8 __blitz_ovf_mod_i8(i8 a, i8 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1) return (i8)0; return (i8)(a % b); }
__BLZ_FN i8 __blitz_ovf_shr_i8(i8 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(i8))) return a < 0 ? (i8)-1 : (i8)0; } return (i8)(a >> c); }
// i16
__BLZ_FN i16 __blitz_ovf_add_i16(i16 a, i16 b, const char* site) { i16 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i16 __blitz_ovf_sub_i16(i16 a, i16 b, const char* site) { i16 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i16 __blitz_ovf_mul_i16(i16 a, i16 b, const char* site) { i16 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i16 __blitz_ovf_neg_i16(i16 a, const char* site) { i16 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i16 __blitz_ovf_shl_i16(i16 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(i16))) __blitz_overflow_abort(site); i16 r = (i16)((uint64_t)a << c); if ((i16)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN i16 __blitz_ovf_div_i16(i16 a, i16 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1 && a == (-32767-1)) __blitz_overflow_abort(site); return (i16)(a / b); }
__BLZ_FN i16 __blitz_ovf_mod_i16(i16 a, i16 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1) return (i16)0; return (i16)(a % b); }
__BLZ_FN i16 __blitz_ovf_shr_i16(i16 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(i16))) return a < 0 ? (i16)-1 : (i16)0; } return (i16)(a >> c); }
// i32
__BLZ_FN i32 __blitz_ovf_add_i32(i32 a, i32 b, const char* site) { i32 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i32 __blitz_ovf_sub_i32(i32 a, i32 b, const char* site) { i32 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i32 __blitz_ovf_mul_i32(i32 a, i32 b, const char* site) { i32 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i32 __blitz_ovf_neg_i32(i32 a, const char* site) { i32 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i32 __blitz_ovf_shl_i32(i32 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(i32))) __blitz_overflow_abort(site); i32 r = (i32)((uint64_t)a << c); if ((i32)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN i32 __blitz_ovf_div_i32(i32 a, i32 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1 && a == (-2147483647-1)) __blitz_overflow_abort(site); return (i32)(a / b); }
__BLZ_FN i32 __blitz_ovf_mod_i32(i32 a, i32 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1) return (i32)0; return (i32)(a % b); }
__BLZ_FN i32 __blitz_ovf_shr_i32(i32 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(i32))) return a < 0 ? (i32)-1 : (i32)0; } return (i32)(a >> c); }
// i64
__BLZ_FN i64 __blitz_ovf_add_i64(i64 a, i64 b, const char* site) { i64 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i64 __blitz_ovf_sub_i64(i64 a, i64 b, const char* site) { i64 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i64 __blitz_ovf_mul_i64(i64 a, i64 b, const char* site) { i64 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i64 __blitz_ovf_neg_i64(i64 a, const char* site) { i64 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN i64 __blitz_ovf_shl_i64(i64 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(i64))) __blitz_overflow_abort(site); i64 r = (i64)((uint64_t)a << c); if ((i64)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN i64 __blitz_ovf_div_i64(i64 a, i64 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1 && a == (-9223372036854775807LL-1)) __blitz_overflow_abort(site); return (i64)(a / b); }
__BLZ_FN i64 __blitz_ovf_mod_i64(i64 a, i64 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1) return (i64)0; return (i64)(a % b); }
__BLZ_FN i64 __blitz_ovf_shr_i64(i64 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(i64))) return a < 0 ? (i64)-1 : (i64)0; } return (i64)(a >> c); }
// char
__BLZ_FN char __blitz_ovf_add_char(char a, char b, const char* site) { char r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN char __blitz_ovf_sub_char(char a, char b, const char* site) { char r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN char __blitz_ovf_mul_char(char a, char b, const char* site) { char r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN char __blitz_ovf_neg_char(char a, const char* site) { char r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN char __blitz_ovf_shl_char(char a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(char))) __blitz_overflow_abort(site); char r = (char)((uint64_t)a << c); if ((char)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN char __blitz_ovf_div_char(char a, char b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1 && a == (-127-1)) __blitz_overflow_abort(site); return (char)(a / b); }
__BLZ_FN char __blitz_ovf_mod_char(char a, char b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); if (!(d & 2) && b == -1) return (char)0; return (char)(a % b); }
__BLZ_FN char __blitz_ovf_shr_char(char a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(char))) return a < 0 ? (char)-1 : (char)0; } return (char)(a >> c); }
// u8
__BLZ_FN u8 __blitz_ovf_add_u8(u8 a, u8 b, const char* site) { u8 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u8 __blitz_ovf_sub_u8(u8 a, u8 b, const char* site) { u8 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u8 __blitz_ovf_mul_u8(u8 a, u8 b, const char* site) { u8 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u8 __blitz_ovf_neg_u8(u8 a, const char* site) { u8 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u8 __blitz_ovf_shl_u8(u8 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(u8))) __blitz_overflow_abort(site); u8 r = (u8)((uint64_t)a << c); if ((u8)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN u8 __blitz_ovf_div_u8(u8 a, u8 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u8)(a / b); }
__BLZ_FN u8 __blitz_ovf_mod_u8(u8 a, u8 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u8)(a % b); }
__BLZ_FN u8 __blitz_ovf_shr_u8(u8 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(u8))) return (u8)0; } return (u8)(a >> c); }
// u16
__BLZ_FN u16 __blitz_ovf_add_u16(u16 a, u16 b, const char* site) { u16 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u16 __blitz_ovf_sub_u16(u16 a, u16 b, const char* site) { u16 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u16 __blitz_ovf_mul_u16(u16 a, u16 b, const char* site) { u16 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u16 __blitz_ovf_neg_u16(u16 a, const char* site) { u16 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u16 __blitz_ovf_shl_u16(u16 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(u16))) __blitz_overflow_abort(site); u16 r = (u16)((uint64_t)a << c); if ((u16)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN u16 __blitz_ovf_div_u16(u16 a, u16 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u16)(a / b); }
__BLZ_FN u16 __blitz_ovf_mod_u16(u16 a, u16 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u16)(a % b); }
__BLZ_FN u16 __blitz_ovf_shr_u16(u16 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(u16))) return (u16)0; } return (u16)(a >> c); }
// u32
__BLZ_FN u32 __blitz_ovf_add_u32(u32 a, u32 b, const char* site) { u32 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u32 __blitz_ovf_sub_u32(u32 a, u32 b, const char* site) { u32 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u32 __blitz_ovf_mul_u32(u32 a, u32 b, const char* site) { u32 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u32 __blitz_ovf_neg_u32(u32 a, const char* site) { u32 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u32 __blitz_ovf_shl_u32(u32 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(u32))) __blitz_overflow_abort(site); u32 r = (u32)((uint64_t)a << c); if ((u32)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN u32 __blitz_ovf_div_u32(u32 a, u32 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u32)(a / b); }
__BLZ_FN u32 __blitz_ovf_mod_u32(u32 a, u32 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u32)(a % b); }
__BLZ_FN u32 __blitz_ovf_shr_u32(u32 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(u32))) return (u32)0; } return (u32)(a >> c); }
// u64
__BLZ_FN u64 __blitz_ovf_add_u64(u64 a, u64 b, const char* site) { u64 r; if (__builtin_add_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u64 __blitz_ovf_sub_u64(u64 a, u64 b, const char* site) { u64 r; if (__builtin_sub_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u64 __blitz_ovf_mul_u64(u64 a, u64 b, const char* site) { u64 r; if (__builtin_mul_overflow(a, b, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u64 __blitz_ovf_neg_u64(u64 a, const char* site) { u64 r; if (__builtin_sub_overflow(0, a, &r)) __blitz_overflow_abort(site); return r; }
__BLZ_FN u64 __blitz_ovf_shl_u64(u64 a, u64 c, int d, const char* site) { if (!(d & 4) && c >= (u64)(8 * sizeof(u64))) __blitz_overflow_abort(site); u64 r = (u64)((uint64_t)a << c); if ((u64)(r >> c) != a) __blitz_overflow_abort(site); return r; }
__BLZ_FN u64 __blitz_ovf_div_u64(u64 a, u64 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u64)(a / b); }
__BLZ_FN u64 __blitz_ovf_mod_u64(u64 a, u64 b, int d, const char* site) { if (!(d & 1) && b == 0) __blitz_overflow_abort(site); return (u64)(a % b); }
__BLZ_FN u64 __blitz_ovf_shr_u64(u64 a, u64 c, int s, int d, const char* site) { if (!(d & 4)) { if (s && (i64)c < 0) __blitz_overflow_abort(site); if (c >= (u64)(8 * sizeof(u64))) return (u64)0; } return (u64)(a >> c); }
// The stop ("The stop", above): every stop the program causes ends here,
// wherever it was found.
__attribute__((noreturn, cold, format(printf, 1, 2))) __BLZ_FN void __blitz_stopf(const char* fmt, ...) {
    va_list ap;
    __blitz_stopping = 1;
    fflush(stdout);   // what the program printed comes out before any report of its stop (D8)
    __BLITZ_TRACE_FLUSH();   // what the trace holds is written before the report that ends it
    __blitz_budget_also();
    va_start(ap, fmt);
    __BLITZ_TRACE_STOP_FORMATTED(fmt, ap);   // and the stop record is the trace's last (R76 V1)
    va_end(ap);
    va_start(ap, fmt);
    if (__blitz_defect_fd >= 0) {
        vdprintf(__blitz_defect_fd, fmt, ap);   // formatted straight to the pipe: no buffer, no cap, no allocation
    } else if (!__blitz_stop_headed) {
        __blitz_lock_stream(stderr);     // the report and its newline are one line beside another thread's
        vfprintf(stderr, fmt, ap);
        fputc('\n', stderr);
        __blitz_unlock_stream(stderr);
    }
    va_end(ap);
    __blitz_stop_end();
}

// ── The stop point — a stop a fault handler found ───────────────────
// A use of memory an `unkept` free retired is found by the fault it raises
// (__blitz_chain_signal, __blitz_retired_fault): a stop the program caused,
// met in a signal handler, which may run almost nothing of the stop — fflush,
// the budgets' report and exit()'s handlers are not async-signal-safe. So the
// handler runs only what is (write(2) of the chain record, whose headline names
// the free and whose frames the line of the use; atomic flags) and then leaves
// signal context by siglongjmp, which POSIX lets a handler of a synchronous
// signal do, to the STOP POINT of its thread: a frame __BLZ_STOP_POINT armed in
// `main` (the test harness's too, which each test's child inherits by fork) or
// in a task's trampoline. There the stop runs as an inline check's does, in
// ordinary context: stdout flushed by fflush, the report, status 1. The frames
// between the fault and the stop point are abandoned, as exit() abandons them.
//
// The fault is synchronous, so the code it interrupted is the access to the
// retired memory itself. Blitz code reaches arena memory by its own loads and
// stores, and the runtime's stdio writers read a string's bytes only after its
// generation check, which stops a retired string before stdio sees it (its
// shadow cells read 0 from the free on) — so the stop's flush never re-enters
// a stdio call the fault cut short. C a program binds with `@extern` is the
// exception it cannot rule out: such C that meets retired memory inside a
// stdio call of its own leaves that call unfinished.
//
// A fault no stop point can take is reported from the handler, which ends the
// process with the stop's status: one met on a thread the runtime did not
// start (a foreign library's), after `main` returned (in exit()'s handlers),
// in C an earlier compiler emitted (whose `main` arms none), or while a stop is
// already under way. The handler writes what stdout holds unflushed itself
// (__blitz_stdout_pending), then the report — the state every stop leaves.
// Only a build that retires (__BLZ_RETIRES) has any of this: no other stop is
// found in a handler.
#ifdef __BLZ_RETIRES
#include <setjmp.h>
typedef struct { sigjmp_buf env; } __blitz_stop_point;
__BLZ_STATE __thread __blitz_stop_point* __blitz_stop_here __BLZ_INIT(NULL);
__BLZ_STATE const char* volatile __blitz_fault_freed __BLZ_INIT(NULL);
__BLZ_STATE int __blitz_fault_taken __BLZ_INIT(0);
__BLZ_FN void __blitz_stop_point_leave(__blitz_stop_point** p) {
    (void)p;
    __blitz_stop_here = NULL;   // the frame is leaving: a later fault on this thread is reported in place
}
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_fault_landed(void) {
    __blitz_stopf("stale: memory freed by %s was used after it", __blitz_fault_freed);
}
// Armed by the emitted `main` and by a task's trampoline, as their first
// statement after the runtime's start: a frame that stays live while the
// thread runs Blitz code. sigsetjmp saves the signal mask, which the jump
// restores, so the fault's signal is unblocked again when the stop runs.
#define __BLZ_STOP_POINT() \
    __blitz_stop_point __blitz_sp; \
    __attribute__((cleanup(__blitz_stop_point_leave))) __blitz_stop_point* __blitz_sp_armed = &__blitz_sp; \
    if (sigsetjmp(__blitz_sp.env, 1) != 0) __blitz_fault_landed(); \
    __blitz_stop_here = __blitz_sp_armed
// What stdout holds and has not written, from a signal handler, which may not
// call stdio: the count of pending bytes the libc's FILE keeps, read without a
// lock. Those bytes start at the buffer's base — the runtime's own buffer,
// __blitz_stdout_buf, which __blitz_stdout_buffering gave stdout — since every
// write the libc makes empties the buffer to its start. Every platform this
// handler is built for (fork-capable POSIX, __BLZ_RETIRES) has a reader: one it
// lacks fails here, at the build, rather than lose the bytes at the stop.
#if defined(__linux__)
#include <stdio_ext.h>   // __fpending: glibc, musl and bionic
__BLZ_FN size_t __blitz_stdout_pending(void) { return __fpending(stdout); }
#elif defined(__APPLE__) || defined(__FreeBSD__) || defined(__NetBSD__) || defined(__OpenBSD__) || defined(__DragonFly__)
__BLZ_FN size_t __blitz_stdout_pending(void) { return (size_t)(stdout->_p - stdout->_bf._base); }   // the BSD stdio FILE
#else
#error "lib/preamble.h: no reader of stdout's pending bytes for this platform (__blitz_stdout_pending)"
#endif
// The stop of a fault at memory the free `freed` retired, from its handler:
// `headed` says the chain record already carries the report as its headline.
// Async-signal-safe: atomic flags, siglongjmp, write(2), _exit.
__attribute__((noreturn)) __BLZ_FN void __blitz_fault_stop(const char* freed, int headed) {
    __blitz_stop_headed = headed;
    if (!__blitz_stopping && __blitz_stop_here != NULL) {
        // A fault on another thread already left for its stop point: that stop
        // ends the process, and this thread waits for it.
        if (__sync_lock_test_and_set(&__blitz_fault_taken, 1)) for (;;) pause();
        __blitz_fault_freed = freed;
        siglongjmp(__blitz_stop_here->env, 1);  // ends-process: to the stop point, whose stop exits; no task is left to wait for
    }
    // No stop point takes this fault — C's own thread, an `atexit` handler C
    // registered, C an earlier compiler emitted. The handler cannot flush
    // stdio, so it writes what stdout holds itself, first, as every stop does.
    if (!__blitz_stopping) {
        const size_t pending = __blitz_stdout_pending();
        if (pending > 0 && pending <= sizeof __blitz_stdout_buf) (void)!write(1, __blitz_stdout_buf, pending);
    }
    const char head[] = "stale: memory freed by ";
    const char tail[] = " was used after it";
    const int fd = __blitz_defect_fd >= 0 ? __blitz_defect_fd : 2;
    if (fd != 2 || !headed) {
        (void)!write(fd, head, sizeof head - 1);
        (void)!write(fd, freed, strlen(freed));
        (void)!write(fd, tail, sizeof tail - 1);
        if (fd == 2) (void)!write(fd, "\n", 1);
    }
#ifdef BLZ_HAS_STOP_CHAIN
    __blitz_budget_signal_lines();
#endif
    _exit(1);  // ends-process: the stop, met in a fault handler where no stop point could take it; the stop's own status
}
#else
#define __BLZ_STOP_POINT() ((void)0)
#endif
#ifdef BLZ_HAS_FORK
__BLZ_FN void __blitz_handler_install(const char* where, int sig, const char* name, const struct sigaction* sa, const char* gives) {
    if (__builtin_expect(sigaction(sig, sa, NULL) != 0, 0))
        __blitz_stopf("%s: cannot install the %s handler (%s), so %s", where, name, strerror(errno), gives);
}
#endif

// A capability grant's pattern match, with exactly the semantics of the
// compile-time matcher (TypeChecker_glob_match in src/tc_effects.blz): `*`
// matches any run of characters except `/`, `**` any run including `/`, every
// other character itself. A wildcard tries every run it may cover and asks the
// rest of the pattern of what follows, so the recursion is one level per
// wildcard the pattern holds. test/api_test_grant_matchers.sh pins the two
// matchers agreeing on a table of cases.
__BLZ_FN int __blitz_glob_from(const char* pat, int64_t plen, int64_t pi, const unsigned char* text, int64_t tlen, int64_t ti) {
    for (;;) {
        if (pi == plen) return ti == tlen;
        if (pat[pi] == '*') {
            int dbl = pi + 1 < plen && pat[pi + 1] == '*';
            int64_t rest = pi + (dbl ? 2 : 1);
            if (dbl && rest == plen) return 1;   // any run is what is left, whatever it is
            for (int64_t k = ti; ; k++) {
                if (__blitz_glob_from(pat, plen, rest, text, tlen, k)) return 1;
                if (k == tlen) return 0;
                if (!dbl && text[k] == '/') return 0;
            }
        }
        if (ti < tlen && (unsigned char)pat[pi] == text[ti]) { pi++; ti++; }
        else return 0;
    }
}
__BLZ_FN int __blitz_glob_match(const char* pat, int64_t plen, const unsigned char* text, int64_t tlen) {
    return __blitz_glob_from(pat, plen, 0, text, tlen, 0);
}

// The grants active on the call path. A function declared in a file with an
// `allow ... path(...)` / `host(...)` grant links that file's table onto the
// thread's chain when it is entered and unlinks it when it is left (a C
// `cleanup` local, so every exit — a return, a `?`, a fall-through — unlinks);
// a run-time check at a marked parameter judges its value against every table
// on the chain. The chain is the CALL PATH itself, so whatever runs on this
// thread while those frames are live — a closure a higher-order function
// calls, a destructor an arena runs, a derived helper, a machine event — is
// held to the grants of the code that caused it to run. A node lives in the
// frame that linked it and the table is static, so nothing outlives its frame;
// a spawned task starts with a copy of its creator's chain in the spawn arena
// (blitz_spawn), which outlives the task. A program that declares no grant
// emits none of this. Codegen-internal: emitted by CodeGen_emit_grants_enter
// and the static tables CodeGen_emit_grant_tables writes.
typedef struct {
    const char* file;
    int n;
    const char* const* kinds;
    const char* const* patterns;
} __blitz_grant_table;
typedef struct __blitz_grant_node {
    const __blitz_grant_table* table;
    const struct __blitz_grant_node* next;
} __blitz_grant_node;
__BLZ_KEEPS(const __blitz_grant_node** __blitz_grants_top(void), {
    static __thread const __blitz_grant_node* top = NULL;
    return &top;
})
// Link `node` (whose table is set) and return the chain to restore on exit. A
// file already on top is not linked twice: a call within one file adds nothing.
__BLZ_FN const __blitz_grant_node* __blitz_grants_enter(__blitz_grant_node* node) {
    const __blitz_grant_node** top = __blitz_grants_top();
    const __blitz_grant_node* prev = *top;
    if (prev != NULL && prev->table == node->table) return prev;
    node->next = prev;
    *top = node;
    return prev;
}
__BLZ_FN void __blitz_grants_leave(const __blitz_grant_node** saved) {
    *__blitz_grants_top() = *saved;
}

// Native Compiler Helpers
#define null NULL  // blitz:public
#define Arena_allocNode(a) (ASTNode*)__blitz_alloc_zeroed(a, sizeof(ASTNode), _Alignof(ASTNode))
// Checked element-count -> byte-count for the typed allocators. `count` is a
// signed i64 and `sizeof` is unsigned, so a bare `count * sizeof(type)` is
// evaluated in unsigned 64-bit and WRAPS with no trap — a huge count could wrap
// to a small positive size, under-allocate, and let the caller's element writes
// run off the end of the arena (heap OOB). Abort on a negative count or a
// multiply overflow instead, mirroring arena_alloc's negative-size abort.
__BLZ_FN int64_t _blitz_checked_bytes(int64_t count, size_t elem) {
    size_t bytes;
    if (count < 0 || __builtin_mul_overflow((size_t)count, elem, &bytes) || bytes > (size_t)INT64_MAX) {
        __blitz_stopf("Arena: allocation size overflow (%lld * %zu)", (long long)count, elem);
    }
    return (int64_t)bytes;
}

// Every element access `v[i]` on a Vec and `s[i]` on a string reads index i of
// the container or stops the program at that site (R64 D1), in every
// build: the same D2 stance as an integer operation without its exact result,
// through the same stop, so a `test` that indexes out of range fails that test
// and the suite continues. The site text (`v[i]`, `f.blz:12`) is built at
// compile time; the two values that make the report actionable are formatted
// here, on the cold path only. Codegen-internal: emitted by the element-access
// lowering (codegen_bounds.blz), named by no Blitz source.
// `static inline` so a program that never indexes or states a contract does not
// compile this stop; `noinline` so one that does keeps the cold path out of its
// hot loop. GCC warns that the two disagree (-Wattributes) — they do not: the
// first governs whether a body is emitted, the second where calls go.
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wattributes"
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_bounds_abort(const char* expr, const char* site, int64_t index, int64_t length) {
    __blitz_stopf("bounds: %s (index %lld, length %lld) at %s", expr, (long long)index, (long long)length, site);
}
// A length the program hands a runtime function that reads or writes that many
// bytes: below 0 it is the caller's defect, like an index out of range, and it
// stops at the call's line before any C is given it as a `size_t`. (`what`
// names the call and its operand: "Net.recv takes a size".) A capacity HINT is
// not one of these: `Vec.new`, `StringBuilder.new`, `Stdin.readLine` and
// `Channel.new` raise a hint below their floor to the floor.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_size_abort(const char* what, int64_t n, const char* site) {
    __blitz_stopf("bounds: %s of 0 or more (size %lld) at %s", what, (long long)n, site);
}
// A value that is no member of its enum, given to `Error(kind, text)`.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_kind_abort(int64_t v, const char* of, const char* site) {
    __blitz_stopf("enum: %lld is no member of %s, so it is no kind of Error, at %s", (long long)v, of, site);
}
// An Error that a match has no arm for, though its arms cover every kind that its
// set has: one made in C, which didn't keep the set that its declaration writes.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_unmatched_abort(uint16_t kind, const char* site) {
    __blitz_stopf("match: an Error of no kind that this match takes (its number is %u; 0 is none) at %s", (unsigned)kind, site);
}
#pragma GCC diagnostic pop

// The number of the kind @v of an enum whose @count members are numbered from
// @first, or the stop of a value that is none of them: it would be the number of
// another enum's kind. Emitted where the program computes a kind
// (CodeGen_emit_kind); a member written by name needs no test.
__BLZ_FN uint16_t __blitz_kind_number(int64_t v, int64_t first, int64_t count, const char* of, const char* site) {
    if (__builtin_expect((uint64_t)v >= (uint64_t)count, 0)) __blitz_kind_abort(v, of, site);
    return (uint16_t)(first + v);
}

// The index of a checked element access, or the access's stop: one unsigned
// compare tests `0 <= index < length` (a negative index is a huge unsigned
// one). Every element access calls it with its own expression and site text
// instead of carrying the test and the stop inline (CodeGen_emit_index), so the
// report is the inline form's byte for byte. The caller has already evaluated
// the index and read the length, in the order Blitz states.
__BLZ_FN int64_t __blitz_bounds_index(int64_t index, int64_t length, const char* expr, const char* site) {
    if (__builtin_expect((uint64_t)index >= (uint64_t)length, 0)) __blitz_bounds_abort(expr, site, index, length);
    return index;
}

// Loop versioning's precheck (loop_version.blz, codegen_loopver.blz) bounds the
// product of two intervals: the smallest and largest of the four corner
// products. Returns 0 — the precheck fails, and the loop runs its checked copy —
// when a corner product does not fit 64 bits. Codegen-internal: emitted by the
// precheck, named by no Blitz source.
__BLZ_FN int __blz_lv_mul(i64 al, i64 ah, i64 bl, i64 bh, i64* lo, i64* hi) {
    i64 p[4];
    if (__builtin_mul_overflow(al, bl, &p[0]) || __builtin_mul_overflow(al, bh, &p[1])
        || __builtin_mul_overflow(ah, bl, &p[2]) || __builtin_mul_overflow(ah, bh, &p[3])) return 0;
    i64 l = p[0], h = p[0];
    for (int i = 1; i < 4; i++) {
        if (p[i] < l) l = p[i];
        if (p[i] > h) h = p[i];
    }
    *lo = l;
    *hi = h;
    return 1;
}

// Every false `require` or `ensure` stops the program (R69 D1), in every
// build, through the same stop as overflow and bounds — a violated contract is a
// defect of the program, not a value. `head` is built at compile time
// (`precondition: n <= v.length`); `site` names where the defect is: for a
// `require` the CALLER's call as written and its line, threaded in through the
// callee's hidden `__blitz_site` parameter, and for an `ensure` the function and
// the clause's own line. When the predicate compares two integer operands their
// values are evaluated in two-word signed 128-bit arithmetic (`__blitz_i128`)
// and formatted here, on the failing path only (D3) — the same reason `bounds:`
// prints the index and the length. Codegen-internal: emitted by the contract
// lowering (CodeGen_emit_contract_check), named by no Blitz source.
typedef struct { uint64_t lo; int64_t hi; } __blitz_i128;
__BLZ_FN __blitz_i128 __blitz_i128_s(int64_t v) {
    __blitz_i128 r = { (uint64_t)v, v >> 63 };
    return r;
}
__BLZ_FN __blitz_i128 __blitz_i128_u(uint64_t v) {
    __blitz_i128 r = { v, 0 };
    return r;
}
__BLZ_FN int __blitz_i128_cmp(__blitz_i128 a, __blitz_i128 b) {
    if (a.hi == ((int64_t)a.lo >> 63) && b.hi == ((int64_t)b.lo >> 63)) {
        int64_t sa = (int64_t)a.lo, sb = (int64_t)b.lo;
        return (sa > sb) - (sa < sb);
    }
    int hi = (a.hi > b.hi) - (a.hi < b.hi);
    int lo = (a.lo > b.lo) - (a.lo < b.lo);
    return hi * 2 + lo;
}
// Is a contract's comparison shown true at 64 bits, where @bad says that a step
// overflowed or that the comparison of the two values is false? Then its exact
// evaluation is left out. Compiled with -D__BLZ_CONTRACT_BOTH, every comparison
// is evaluated exactly too, and one that 64 bits showed true and that is false
// stops the program (test/api_test_contract_both.sh).
#ifdef __BLZ_CONTRACT_BOTH
__BLZ_STATE __thread bool __blitz_contract_sure __BLZ_INIT(false);
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_contract_differs(void) {
    __blitz_stopf("contract: shown true at 64 bits, and false exactly");
}
#define __BLZ_CONTRACT_SURE(bad) (__blitz_contract_sure = !(bad), false)
#define __BLZ_CONTRACT_EXACT(holds) ((holds) ? true : (__blitz_contract_sure ? (__blitz_contract_differs(), false) : false))
#else
#define __BLZ_CONTRACT_SURE(bad) __builtin_expect(!(bad), 1)
#define __BLZ_CONTRACT_EXACT(holds) (holds)
#endif
__BLZ_FN int __blitz_i128_add(__blitz_i128 a, __blitz_i128 b, __blitz_i128* out) {
    int64_t s64;
    if (a.hi == ((int64_t)a.lo >> 63) && b.hi == ((int64_t)b.lo >> 63) &&
        !__builtin_add_overflow((int64_t)a.lo, (int64_t)b.lo, &s64)) {
        *out = __blitz_i128_s(s64);
        return 0;
    }
    uint64_t lo = a.lo + b.lo;
    int64_t c = (int64_t)(lo < a.lo);
    int64_t hi;
    int ov;
    if (b.hi < INT64_MAX) {
        ov = __builtin_add_overflow(a.hi, b.hi + c, &hi);
    } else {
        int64_t t;
        ov = __builtin_add_overflow(a.hi, c, &t) | __builtin_add_overflow(t, b.hi, &hi);
    }
    out->lo = lo;
    out->hi = hi;
    return ov;
}
__BLZ_FN int __blitz_i128_sub(__blitz_i128 a, __blitz_i128 b, __blitz_i128* out) {
    int64_t d64;
    if (a.hi == ((int64_t)a.lo >> 63) && b.hi == ((int64_t)b.lo >> 63) &&
        !__builtin_sub_overflow((int64_t)a.lo, (int64_t)b.lo, &d64)) {
        *out = __blitz_i128_s(d64);
        return 0;
    }
    uint64_t lo = a.lo - b.lo;
    int64_t br = (int64_t)(a.lo < b.lo);
    int64_t hi;
    int ov;
    if (b.hi < INT64_MAX) {
        ov = __builtin_sub_overflow(a.hi, b.hi + br, &hi);
    } else {
        int64_t t;
        ov = __builtin_sub_overflow(a.hi, br, &t) | __builtin_sub_overflow(t, b.hi, &hi);
    }
    out->lo = lo;
    out->hi = hi;
    return ov;
}
__BLZ_FN int __blitz_i128_neg(__blitz_i128 a, __blitz_i128* out) {
    return __blitz_i128_sub(__blitz_i128_u(0), a, out);
}
__BLZ_FN int __blitz_i128_mul(__blitz_i128 a, __blitz_i128 b, __blitz_i128* out) {
    int aneg = a.hi < 0, bneg = b.hi < 0, neg = aneg ^ bneg;
    uint64_t alo = aneg ? 0ULL - a.lo : a.lo;
    uint64_t ahi = aneg ? 0ULL - (uint64_t)a.hi - (a.lo != 0) : (uint64_t)a.hi;
    uint64_t blo = bneg ? 0ULL - b.lo : b.lo;
    uint64_t bhi = bneg ? 0ULL - (uint64_t)b.hi - (b.lo != 0) : (uint64_t)b.hi;
    if (ahi != 0 && bhi != 0) return 1;
    uint64_t a0 = (uint32_t)alo, a1 = alo >> 32, b0 = (uint32_t)blo, b1 = blo >> 32;
    uint64_t p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    uint64_t lo = (p00 & 0xffffffffULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    uint64_t c;
    if (ahi != 0 && blo != 0) {
        if (__builtin_mul_overflow(ahi, blo, &c) || __builtin_add_overflow(hi, c, &hi)) return 1;
    }
    if (bhi != 0 && alo != 0) {
        if (__builtin_mul_overflow(bhi, alo, &c) || __builtin_add_overflow(hi, c, &hi)) return 1;
    }
    if (!neg) {
        if (hi >= 0x8000000000000000ULL) return 1;
        out->lo = lo;
        out->hi = (int64_t)hi;
        return 0;
    }
    if (hi > 0x8000000000000000ULL || (hi == 0x8000000000000000ULL && lo != 0)) return 1;
    out->lo = 0ULL - lo;
    out->hi = (int64_t)(0ULL - hi - (lo != 0));
    return 0;
}
__BLZ_FN int __blitz_i128_divmod(__blitz_i128 a, __blitz_i128 b, __blitz_i128* qout, __blitz_i128* rout) {
    if (b.lo == 0 && b.hi == 0) return 1;
    if (b.hi == -1 && b.lo == UINT64_MAX && a.hi == (-9223372036854775807LL - 1) && a.lo == 0) {
        if (qout != NULL) return 1;
        rout->lo = 0;
        rout->hi = 0;
        return 0;
    }
    int aneg = a.hi < 0, bneg = b.hi < 0, qneg = aneg ^ bneg;
    uint64_t alo = aneg ? 0ULL - a.lo : a.lo;
    uint64_t ahi = aneg ? 0ULL - (uint64_t)a.hi - (a.lo != 0) : (uint64_t)a.hi;
    uint64_t blo = bneg ? 0ULL - b.lo : b.lo;
    uint64_t bhi = bneg ? 0ULL - (uint64_t)b.hi - (b.lo != 0) : (uint64_t)b.hi;
    uint64_t qlo = 0, qhi = 0, rlo = 0, rhi = 0;
    for (int i = 127; i >= 0; i--) {
        rhi = (rhi << 1) | (rlo >> 63);
        rlo = (rlo << 1) | ((i >= 64 ? (ahi >> (i - 64)) : (alo >> i)) & 1ULL);
        if (rhi > bhi || (rhi == bhi && rlo >= blo)) {
            uint64_t nlo = rlo - blo;
            rhi = rhi - bhi - (rlo < blo);
            rlo = nlo;
            if (i >= 64) qhi |= 1ULL << (i - 64);
            else qlo |= 1ULL << i;
        }
    }
    if (qout != NULL) {
        qout->lo = qneg ? 0ULL - qlo : qlo;
        qout->hi = (int64_t)(qneg ? 0ULL - qhi - (qlo != 0) : qhi);
    }
    if (rout != NULL) {
        rout->lo = aneg ? 0ULL - rlo : rlo;
        rout->hi = (int64_t)(aneg ? 0ULL - rhi - (rlo != 0) : rhi);
    }
    return 0;
}
__BLZ_FN int __blitz_i128_div(__blitz_i128 a, __blitz_i128 b, __blitz_i128* out) {
    return __blitz_i128_divmod(a, b, out, NULL);
}
__BLZ_FN int __blitz_i128_mod(__blitz_i128 a, __blitz_i128 b, __blitz_i128* out) {
    return __blitz_i128_divmod(a, b, NULL, out);
}
__BLZ_FN __blitz_i128 __blitz_i128_ashr(__blitz_i128 a, int s) {
    if (s == 0) return a;
    if (s < 64) {
        __blitz_i128 r = { (a.lo >> s) | ((uint64_t)a.hi << (64 - s)), a.hi >> s };
        return r;
    }
    __blitz_i128 r = { (uint64_t)(a.hi >> (s - 64)), a.hi < 0 ? -1 : 0 };
    return r;
}
__BLZ_FN int __blitz_i128_shl(__blitz_i128 a, __blitz_i128 b, __blitz_i128* out) {
    if (b.hi < 0) return 1;
    if (b.hi > 0 || b.lo > 126) {
        if (a.lo != 0 || a.hi != 0) return 1;
        out->lo = 0;
        out->hi = 0;
        return 0;
    }
    int s = (int)b.lo;
    __blitz_i128 r;
    if (s == 0) r = a;
    else if (s < 64) { r.lo = a.lo << s; r.hi = (int64_t)(((uint64_t)a.hi << s) | (a.lo >> (64 - s))); }
    else { r.lo = 0; r.hi = (int64_t)(a.lo << (s - 64)); }
    __blitz_i128 back = __blitz_i128_ashr(r, s);
    if (back.lo != a.lo || back.hi != a.hi) return 1;
    *out = r;
    return 0;
}
__BLZ_FN int __blitz_i128_shr(__blitz_i128 a, __blitz_i128 b, __blitz_i128* out) {
    if (b.hi < 0) return 1;
    if (b.hi > 0 || b.lo > 126) {
        *out = __blitz_i128_s(a.hi < 0 ? -1 : 0);
        return 0;
    }
    *out = __blitz_i128_ashr(a, (int)b.lo);
    return 0;
}
__BLZ_FN void __blitz_i128_str(char* out, size_t cap, __blitz_i128 v) {
    char buf[48];
    int n = 0;
    const int neg = v.hi < 0;
    uint64_t lo = neg ? 0ULL - v.lo : v.lo;
    uint64_t hi = neg ? 0ULL - (uint64_t)v.hi - (v.lo != 0) : (uint64_t)v.hi;
    while (hi != 0) {
        uint64_t r = hi % 10;
        hi /= 10;
        uint64_t mid = (r << 32) | (lo >> 32);
        r = mid % 10;
        uint64_t q1 = mid / 10;
        uint64_t bot = (r << 32) | (uint32_t)lo;
        buf[n++] = (char)('0' + (int)(bot % 10));
        lo = (q1 << 32) | (bot / 10);
    }
    do { buf[n++] = (char)('0' + (int)(lo % 10)); lo /= 10; } while (lo != 0);
    size_t k = 0;
    if (neg && k + 1 < cap) out[k++] = '-';
    while (n > 0 && k + 1 < cap) out[k++] = buf[--n];
    out[k] = '\0';
}
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wattributes"  // static inline + noinline: see __blitz_bounds_abort
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_contract_stop(const char* head, const char* site) {
    __blitz_stopf("%s \xE2\x80\x94 %s", head, site);
}
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_contract_stop_vals(const char* head, __blitz_i128 lhs, const char* op, __blitz_i128 rhs, const char* site) {
    char l[48];
    char r[48];
    __blitz_i128_str(l, sizeof l, lhs);
    __blitz_i128_str(r, sizeof r, rhs);
    __blitz_stopf("%s (%s %s %s) \xE2\x80\x94 %s", head, l, op, r, site);
}
#pragma GCC diagnostic pop

// ── Test isolation — one process per `test` block (and per table row) ──────
// A failure the PROGRAM causes stops the process (R63 D2): an integer
// operation without its exact result, an arena hard cap, a signal. Run in the
// harness's own process, the first such test ended the suite and reported
// nothing for the tests after it. The harness runs each test in a forked child
// instead; the child reports its own ok/FAILED line exactly as the in-process
// harness did, records the outcome in a shared page, and exits. A child that
// stops before recording one FAILS that test — with the overflow site when it
// was one (the pipe __blitz_defect_fd writes), else with how it ended, or that
// it ran past the author's limit (BLITZ_TEST_TIMEOUT, below) — and the suite
// continues. Where fork is unavailable (Windows, or fork failing) the test runs
// in-process as before: no isolation, no limit, same reporting.
//
// Codegen-internal: emitted only by the test harness, named by no Blitz source.
#ifdef BLZ_HAS_FORK
#include <sys/mman.h>
#endif
typedef struct {
    volatile int state;                      // 0 = no report, 1 = passed, 2 = failed
} __blitz_test_shared;
// The child's stop report, read whole from its pipe by the parent (NULL = none).
__BLZ_STATE char* __blitz_test_note __BLZ_INIT(NULL);
__BLZ_STATE __blitz_test_shared* __blitz_test_sh __BLZ_INIT(NULL);
__BLZ_STATE int __blitz_test_in_child __BLZ_INIT(0);
__BLZ_STATE int __blitz_test_forked __BLZ_INIT(0);          // did the current test run in a child?
__BLZ_STATE int __blitz_test_result __BLZ_INIT(0);          // in-process: 1 passed / 2 failed; forked: wait status

// ── A test run's scratch files are private to that run ──────────────────────
// Two checkouts running the suite at once ran the same test binaries at the
// same moment, and a test that wrote `/tmp/<fixed name>` read the other run's
// file (or had it removed under it). So before its first test a test binary
// makes a directory of its own under the inherited TMPDIR (or /tmp) and points
// TMPDIR at it: every test, and every row and child process, reads its scratch
// location from TMPDIR, and no two runs share one. The directory and what the
// tests left in it are removed when the binary exits — by the process that made
// it, never by a test child that stops (a stop exits, and runs atexit too).
// tools/lint_test_scratch.sh rejects a fixed /tmp path in a test.
//
// Codegen-internal: reached through __blitz_test_begin, named by no Blitz source.
#ifdef BLZ_HAS_FORK
#include <ftw.h>
__BLZ_STATE char __blitz_test_tmp[4096];
__BLZ_STATE pid_t __blitz_test_tmp_owner __BLZ_INIT(0);
__BLZ_FN int __blitz_test_tmp_rm(const char* p, const struct stat* sb, int flag, struct FTW* f) {
    (void)sb; (void)flag; (void)f;
    remove(p);
    return 0;
}
__BLZ_FN void __blitz_test_tmp_cleanup(void) {
    if (__blitz_test_tmp_owner != getpid()) return;
    nftw(__blitz_test_tmp, __blitz_test_tmp_rm, 16, FTW_DEPTH | FTW_PHYS);
}
__BLZ_FN void __blitz_test_tmp_init(void) {
    if (__blitz_test_tmp_owner != 0) return;
    const char* base = getenv("TMPDIR");
    if (base == NULL || base[0] == '\0') base = "/tmp";
    snprintf(__blitz_test_tmp, sizeof __blitz_test_tmp, "%s/blitz-test.XXXXXX", base);
    if (mkdtemp(__blitz_test_tmp) == NULL) {
        __blitz_stopf("test: cannot make a private scratch directory under %s: %s", base, strerror(errno));
    }
    setenv("TMPDIR", __blitz_test_tmp, 1);
    __blitz_test_tmp_owner = getpid();
    atexit(__blitz_test_tmp_cleanup);
}
#endif

// ── A per-test wall-clock limit, declared by the author (R70 D10) ───
// `blz test --timeout=<seconds>` hands the limit to the binary in
// BLITZ_TEST_TIMEOUT; off when unset or empty. The parent arms alarm(2) when
// it forks a test's child and disarms it when the child's pipe reaches EOF.
// The handler kills the child itself — kill(2) is async-signal-safe — so the
// pipe closes, the read below ends as it does for any child, and nothing races
// a flag between the check and the blocking read (a flag checked before read()
// is a hang when the signal lands in between). A killed test reports
// `FAILED: timed out after Ns`, the limit by name, and the suite goes on. The
// limit lives in the harness, so it applies only where a test has a child of
// its own: in-process (no fork) a test cannot be ended from outside.
//
// Codegen-internal: reached through __blitz_test_begin, named by no Blitz source.
#ifdef BLZ_HAS_FORK
__BLZ_STATE long __blitz_test_timeout_s __BLZ_INIT(-1);                 // -1 = not read yet; 0 = none
__BLZ_STATE volatile sig_atomic_t __blitz_test_timed_out __BLZ_INIT(0); // this test's child was killed at the limit
__BLZ_STATE volatile pid_t __blitz_test_child __BLZ_INIT(0);            // the child the alarm would kill
__BLZ_FN void __blitz_test_alarm(int sig) {
    (void)sig;
    __blitz_test_timed_out = 1;
    if (__blitz_test_child > 0) kill(__blitz_test_child, SIGKILL);
}
__BLZ_FN long __blitz_test_timeout(void) {
    if (__blitz_test_timeout_s >= 0) return __blitz_test_timeout_s;
    const char* s = getenv("BLITZ_TEST_TIMEOUT");
    if (s == NULL || s[0] == '\0') { __blitz_test_timeout_s = 0; return 0; }
    char* end = NULL;
    errno = 0;
    const long v = strtol(s, &end, 10);
    // alarm(2) takes an unsigned int of seconds; the launcher judged the value
    // first, so this is for a binary run by hand with a value it cannot hold.
    if (end == s || *end != '\0' || errno != 0 || v <= 0 || (unsigned long)v > 0x7fffffffUL) {
        __blitz_stopf("test: BLITZ_TEST_TIMEOUT is '%s', not a number of seconds from 1 to 2147483647", s);
    }
    __blitz_test_timeout_s = v;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = __blitz_test_alarm;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;   // the read resumes; the kill is what ends it
    __BLZ_HANDLER("test", SIGALRM, &sa, "blz test --timeout could not end a test that runs past its limit");
    return v;
}
#endif

// Returns 1 where the test body must run (the child, or in-process), 0 in the
// parent once the child has finished.
__BLZ_FN int __blitz_test_begin(void) {
    __blitz_test_forked = 0;
#ifdef BLZ_HAS_FORK
    __blitz_test_tmp_init();
    __blitz_test_timed_out = 0;
    const long limit = __blitz_test_timeout();
    if (__blitz_test_sh == NULL) {
        void* m = mmap(NULL, sizeof(__blitz_test_shared), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
        if (m != MAP_FAILED) __blitz_test_sh = (__blitz_test_shared*)m;
    }
    if (__blitz_test_sh != NULL) {
        __blitz_test_sh->state = 0;
        free(__blitz_test_note);
        __blitz_test_note = NULL;
        int pf[2];
        if (pipe(pf) != 0) return 1;  // no pipe, no isolation: run in-process as before
        fcntl(pf[0], F_SETFD, FD_CLOEXEC);
        fcntl(pf[1], F_SETFD, FD_CLOEXEC);
        // Unflushed output would be written twice: once by the child, once by us.
        fflush(stdout);
        fflush(stderr);
        __blitz_chain_test_begin();
        pid_t pid = fork();
        if (pid == 0) {
            __blitz_test_in_child = 1;
            __blitz_stdout_test_child();
            close(pf[0]);
            __blitz_defect_fd = pf[1];
            return 1;
        }
        close(pf[1]);
        if (pid > 0) {
            if (limit > 0) {
                __blitz_test_child = pid;
                alarm((unsigned)limit);
            }
            // Read to EOF BEFORE waiting: a report larger than the pipe's buffer
            // blocks the child's write until we drain it. Sized by what arrives.
            size_t len = 0, cap = 256;
            char* buf = (char*)malloc(cap);
            while (buf != NULL) {
                if (len + 1 >= cap) {
                    cap *= 2;
                    char* nb = (char*)realloc(buf, cap);
                    if (nb == NULL) break;
                    buf = nb;
                }
                const ssize_t r = read(pf[0], buf + len, cap - len - 1);
                if (r < 0 && errno == EINTR) continue;
                if (r <= 0) break;
                len += (size_t)r;
            }
            if (limit > 0) {
                alarm(0);
                __blitz_test_child = 0;
            }
            close(pf[0]);
            if (buf != NULL) buf[len] = '\0';
            __blitz_test_note = buf;
            int st = 0;
            while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
            __blitz_test_forked = 1;
            __blitz_test_result = st;
            return 0;
        }
        close(pf[0]);   // fork failed: no child reads it, and the test runs in-process
    }
#endif
    return 1;
}

// The test body has reported its own line; record the outcome. In the child
// this ends the process.
#if defined(BLITZ_PTR_TAGS) && defined(BLITZ_PT_COUNT)
__BLZ_FNS void __blitz_pt_report(void);
#endif
__BLZ_FN void __blitz_test_end(bool ok) {
    if (__blitz_test_in_child) {
        __blitz_test_sh->state = ok ? 1 : 2;
        fflush(stdout);
        fflush(stderr);
#if defined(BLITZ_PTR_TAGS) && defined(BLITZ_PT_COUNT)
        __blitz_pt_report();   // a test's child ends without its destructors
#endif
        _exit(0);  // ends-process: not a stop — the test child has reported its outcome and ends
    }
    __blitz_test_result = ok ? 1 : 2;
}

// 1 when the test passed. A child that ended without recording an outcome
// stopped inside the test: report why, as that test's failure.
__BLZ_FN int __blitz_test_outcome(void) {
    if (!__blitz_test_forked) return __blitz_test_result == 1;
#ifdef BLZ_HAS_FORK
    const int state = __blitz_test_sh->state;
    if (state == 1) return 1;
    if (state == 2) return 0;
    const int st = __blitz_test_result;
    __blitz_chain_test_done(0, __blitz_test_note);
    if (__blitz_test_timed_out) {
        printf("FAILED: timed out after %lds\n", __blitz_test_timeout_s);
    } else if (__blitz_test_note != NULL && __blitz_test_note[0] != '\0') {
        printf("FAILED: %s\n", __blitz_test_note);
    } else if (WIFSIGNALED(st)) {
        printf("FAILED: stopped by signal %d (%s)\n", WTERMSIG(st), strsignal(WTERMSIG(st)));
    } else {
        printf("FAILED: exited with status %d before the test finished\n", WIFEXITED(st) ? WEXITSTATUS(st) : -1);
    }
#endif
    return 0;
}

// `test "…" stops "<text>"` (R69 D7): the test passes when its body
// STOPS — a violated contract, an overflow, an index out of bounds — with a
// report that contains <text>, and fails when the body completes, returns an
// Error, or stops with any other report. The text is mandatory, so a stop the
// test did not ask for (an overflow before the call under test) cannot pass it.
// A stop ends its process, so the body only ever runs in a forked child: where
// no child can be made the test fails rather than taking the suite down with it.
__BLZ_FN int __blitz_test_begin_stops(void) {
    const int run = __blitz_test_begin();
    if (run && !__blitz_test_in_child) return 0;
    return run;
}

__BLZ_FN int __blitz_test_outcome_stops(const char* want) {
    if (!__blitz_test_forked) {
        printf("FAILED: a `stops` test runs its body in a process of its own, and none could be made here\n");
        return 0;
    }
#ifdef BLZ_HAS_FORK
    const int state = __blitz_test_sh->state;
    if (state == 1 || state == 2) return 0;  // the body finished; the child said how
    const int st = __blitz_test_result;
    const char* note = __blitz_test_note;
    if (note == NULL || note[0] == '\0' || strstr(note, want) == NULL) __blitz_chain_test_done(0, note);
    if (__blitz_test_timed_out) {
        printf("FAILED: timed out after %lds, with no report to contain \"%s\"\n", __blitz_test_timeout_s, want);
    } else if (note != NULL && note[0] != '\0') {
        if (strstr(note, want) != NULL) {
            __blitz_chain_test_done(1, note);
            printf("ok\n");
            return 1;
        }
        printf("FAILED: stopped with \"%s\", which does not contain \"%s\"\n", note, want);
    } else if (WIFSIGNALED(st)) {
        printf("FAILED: stopped by signal %d (%s), with no report to contain \"%s\"\n", WTERMSIG(st), strsignal(WTERMSIG(st)), want);
    } else {
        printf("FAILED: exited with status %d and no report, expected one containing \"%s\"\n", WIFEXITED(st) ? WEXITSTATUS(st) : -1, want);
    }
#endif
    return 0;
}
// These name their element type, so the alignment is read off it — an array of
// T needs T's alignment, never more.
//
// Memory a program names by a type is CLEARED when it is handed out, as `T.alloc`
// is: arena memory holds what was there before a reset, or before another arena
// gave the chunk back, and a pointer read out of it before its first store would
// be the address of a dead object. An extension clears the elements it adds.
// EVIDENCE(memint-cleared): the typed form clears
#define arenaAllocTyped(a, count, type) ((type*)__blitz_alloc_zeroed(a, _blitz_checked_bytes((count), sizeof(type)), (int64_t)_Alignof(type)))  // blitz:public
#define arenaTryAllocTyped(a, count, type) ((type*)__blitz_try_alloc_zeroed(a, _blitz_checked_bytes((count), sizeof(type)), (int64_t)_Alignof(type)))  // blitz:public
#define arenaTryExtendTyped(a, data, oldn, newn, type) __blitz_try_extend_zeroed((a), (void*)__BLZ_PA(data), _blitz_checked_bytes((oldn), sizeof(type)), _blitz_checked_bytes((newn), sizeof(type)))
// The same three, handing the memory out as it was left: for the buffer of a
// container of std/, whose own count says which elements exist and which writes
// an element before it counts it. No program can name one: `__` is outside the
// author's namespace (E_RESERVED_NAME). A caller owes the proof that it reads no
// element before writing it.
// EVIDENCE(memint-uncleared): the three names leave memory as it was
#define __arena_alloc_uncleared(a, count, type) ((type*)arena_alloc_aligned(a, _blitz_checked_bytes((count), sizeof(type)), (int64_t)_Alignof(type)))
#define __arena_try_alloc_uncleared(a, count, type) ((type*)arena_try_alloc_aligned(a, _blitz_checked_bytes((count), sizeof(type)), (int64_t)_Alignof(type)))
// This one also takes fewer elements than there are, and gives the rest back.
#define __arena_try_extend_uncleared(a, data, oldn, newn, type) __blitz_try_resize((a), (void*)__BLZ_PA(data), _blitz_checked_bytes((oldn), sizeof(type)), _blitz_checked_bytes((newn), sizeof(type)))

#define print(...) __blitz_print_auto(__VA_ARGS__)
#define println(...) __blitz_println_auto(__VA_ARGS__)
#define eprint(...) __blitz_eprint_auto(__VA_ARGS__)  // blitz:public
#define eprintln(...) __blitz_eprintln_auto(__VA_ARGS__)  // blitz:public

#define Arena_allocScope(a) (Scope*)__blitz_alloc_zeroed(a, sizeof(Scope), _Alignof(Scope))
#define Arena_allocSymbol(a) (Symbol*)__blitz_alloc_zeroed(a, sizeof(Symbol), _Alignof(Symbol))

// TypeChecker sub-registries (src/tc_registries.blz)
#define Arena_allocGenericTemplateRegistry(a) (GenericTemplateRegistry*)__blitz_alloc_zeroed(a, sizeof(GenericTemplateRegistry), _Alignof(GenericTemplateRegistry))
#define Arena_allocStringSet(a) (StringSet*)__blitz_alloc_zeroed(a, sizeof(StringSet), _Alignof(StringSet))
#define Arena_allocUnionVariantRegistry(a) (UnionVariantRegistry*)__blitz_alloc_zeroed(a, sizeof(UnionVariantRegistry), _Alignof(UnionVariantRegistry))
#define Arena_allocEffectRegistry(a) (EffectRegistry*)__blitz_alloc_zeroed(a, sizeof(EffectRegistry), _Alignof(EffectRegistry))
#define Arena_allocCapabilityRegistry(a) (CapabilityRegistry*)__blitz_alloc_zeroed(a, sizeof(CapabilityRegistry), _Alignof(CapabilityRegistry))
#define Arena_allocModuleRegistry(a) (ModuleRegistry*)__blitz_alloc_zeroed(a, sizeof(ModuleRegistry), _Alignof(ModuleRegistry))

// CodeGen sub-registries (src/cg_registries.blz)
#define Arena_allocVarRegistry(a) (VarRegistry*)__blitz_alloc_zeroed(a, sizeof(VarRegistry), _Alignof(VarRegistry))
#define Arena_allocStructRegistry(a) (StructRegistry*)__blitz_alloc_zeroed(a, sizeof(StructRegistry), _Alignof(StructRegistry))
#define Arena_allocInvariantRegistry(a) (InvariantRegistry*)__blitz_alloc_zeroed(a, sizeof(InvariantRegistry), _Alignof(InvariantRegistry))
#define Arena_allocGenericTemplateStore(a) (GenericTemplateStore*)__blitz_alloc_zeroed(a, sizeof(GenericTemplateStore), _Alignof(GenericTemplateStore))
#define Arena_allocInstantiationSet(a) (InstantiationSet*)__blitz_alloc_zeroed(a, sizeof(InstantiationSet), _Alignof(InstantiationSet))
#define Arena_allocSubstitutionContext(a) (SubstitutionContext*)__blitz_alloc_zeroed(a, sizeof(SubstitutionContext), _Alignof(SubstitutionContext))

// Shared error registry (src/error_collector.blz)
#define Arena_allocErrorList(a) (ErrorList*)__blitz_alloc_zeroed(a, sizeof(ErrorList), _Alignof(ErrorList))

// Global const registry (src/tc_registries.blz)
#define Arena_allocGlobalConstRegistry(a) (GlobalConstRegistry*)__blitz_alloc_zeroed(a, sizeof(GlobalConstRegistry), _Alignof(GlobalConstRegistry))
#define Arena_allocFnSigRegistry(a) (FnSigRegistry*)__blitz_alloc_zeroed(a, sizeof(FnSigRegistry), _Alignof(FnSigRegistry))

// Verifier report — per-machine + per-compose results (src/verifier.blz)
#define Arena_allocVerifyReport(a) (VerifyReport*)__blitz_alloc_zeroed(a, sizeof(VerifyReport), _Alignof(VerifyReport))

// Safe Strings Structure
typedef struct {
    // UNSIGNED, because that is what Blitz declares this field to be (`*u8`) and
    // what every byte read through it already yields. While C said `char*` the
    // two layers disagreed on the type of the language's most common field, and
    // the resulting 8,825 -Wpointer-sign warnings were the noise that made a
    // warning gate impossible — which is how three real defect classes stayed
    // invisible behind `-w`. libc wants `char*`, so the casts live HERE, at the
    // one boundary that actually crosses, instead of at 164 sites in std/.
    unsigned char* data;
    // The byte count and the arena generation the bytes were allocated under, in
    // ONE word: the count in the low 40
    // bits, the generation in the high 24 (0 = memory no arena owns: a literal,
    // static, libc — never checked). The count is read only through __BLZ_SLEN, a
    // string is built only through __BLZ_TLEN; the field is named `tlen`, not
    // `length`, so a C reader that forgot the mask does not compile. Blitz code
    // still writes `s.length` (codegen emits __BLZ_SLEN).
    // EVIDENCE(cwrap-tlen): the length field is tlen and carries a generation
    int64_t tlen;  // blitz-name: length
} string;  // blitz:public

#define __BLZ_LEN_BITS 40
#define __BLZ_LEN_MASK ((UINT64_C(1) << __BLZ_LEN_BITS) - 1)
#define __BLZ_GEN_W (64 - __BLZ_LEN_BITS)
#define __BLZ_GEN_WMASK ((uint32_t)((UINT64_C(1) << __BLZ_GEN_W) - 1))
// The byte count of a string.
// EVIDENCE(cwrap-tlen): the count is the low bits of tlen
#define __BLZ_SLEN(s) ((int64_t)((uint64_t)(s).tlen & __BLZ_LEN_MASK))
// The tag a string carries, in place (bits 40..63): a view of it keeps this.
// EVIDENCE(cwrap-tlen): the bits above the count are a generation tag
#define __BLZ_STAG(s) ((uint64_t)(s).tlen & ~__BLZ_LEN_MASK)
// The name the author wrote of the C function `fn` (a `__func__`): a function of
// the program's is `__blitz_own_<name>` in C (src/codegen_reach.blz).
__BLZ_FN const char* __blitz_said_fn(const char* fn) {
    return strncmp(fn, "__blitz_own_", 12) == 0 ? fn + 12 : fn;
}
// A byte count no length word holds: 2^__BLZ_LEN_BITS or more, or negative.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_len_stop(uint64_t n, const char* fn, const char* file, int line) {
    __blitz_stopf("string: a length of %lld bytes, built in %s (%s:%d), does not fit the %d bits a string's length holds",
                  (long long)n, __blitz_said_fn(fn), file, line, (int)__BLZ_LEN_BITS);
}
// A call of a function that the compiler took for one that never returns has
// returned (CodeGen_after_call).
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_returned_stop(const char* name, const char* site) {
    __blitz_stopf("%s returned (%s), and the compiler took it for a function that never does: a compiler defect", name, site);
}
// The word for a string of `n` bytes carrying `tag` (an in-place tag, or 0):
// the one constructor of a length word. A count the word cannot hold stops,
// naming the site; it is never masked into a shorter length.
__BLZ_FN int64_t __blitz_tlen(uint64_t n, uint64_t tag, const char* fn, const char* file, int line) {
    if (__builtin_expect(n > __BLZ_LEN_MASK, 0)) __blitz_len_stop(n, fn, file, line);
    return (int64_t)(n | tag);
}
#define __BLZ_TLEN(n, tag) __blitz_tlen((uint64_t)(n), (uint64_t)(tag), __func__, __FILE__, __LINE__)
// The same for a literal's bytes, where C needs a constant (a static
// initializer): tag 0 — a literal is memory no arena owns — and a count that is
// a compile-time constant, checked at compile time (a negative array size).
#define __BLZ_TLEN_LIT(n) ((int64_t)(n) + 0 * (int64_t)sizeof(char[((uint64_t)(n) <= __BLZ_LEN_MASK) ? 1 : -1]))
// No arena allocation is __BLZ_ALLOC_LIMIT bytes or more, and no chunk's
// capacity reaches it: a chunk of that capacity stops where it is claimed
// (__blitz_chunk_claim_at). So an allocation of the limit or more never fits a
// chunk, the fast paths' `end_off <= capacity` rejects it with no test of its
// own, and it reaches _arena_grow_slow, which stops it before any memory is
// asked for (and arena_try_extend never grows an allocation that far). A
// string's bytes are an allocation, so its length is always below the limit,
// and the constructor above never meets a count it cannot hold from a placed
// string.
#define __BLZ_ALLOC_LIMIT (INT64_C(1) << __BLZ_LEN_BITS)
// An allocation of __BLZ_ALLOC_LIMIT bytes or more.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_alloc_limit_stop(int64_t size) {
    __blitz_stopf("Arena: an allocation of %lld bytes is past the %lld bytes one allocation may hold (a string's length holds %d bits)",
                  (long long)size, (long long)__BLZ_ALLOC_LIMIT, (int)__BLZ_LEN_BITS);
}
// A chunk of __BLZ_ALLOC_LIMIT bytes or more: the invariant the fast paths rest on.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_chunk_limit_stop(int64_t size) {
    __blitz_stopf("Arena: a chunk of %lld bytes is past the %lld bytes a chunk may hold (no allocation in it may reach that, since a string's length holds %d bits)",
                  (long long)size, (long long)__BLZ_ALLOC_LIMIT, (int)__BLZ_LEN_BITS);
}

// Where the generation is checked against: a SHADOW, one uint32_t per 4 KB
// page, in two levels, covering exactly the pages chunk buffers have held.
//   - The TOP table: one entry per GB of the address space the shadow covers,
//     __BLZ_ADDR_BITS (2^48 on a 64-bit target, the whole space on a 32-bit
//     one): 2^18 pointers, 2 MB of .bss, resident only where touched.
//   - A LEAF: the cells of one GB, one per page (2^18 uint32_t, 1 MB). It is
//     calloc'ed the first time a chunk claims a page in its GB
//     (__blitz_shadow_reserve), installed with a compare-and-swap (the loser
//     frees its copy), and never freed.
// So the shadow needs no reservation the host can refuse: it works under any
// address-space limit, overcommit policy or target (Windows, wasm) that has
// calloc. A leaf that cannot be allocated is the chunk take's out of memory
// (__blitz_chunk_claim): no chunk is ever claimed without its generation, so
// no string is ever silently untagged because the shadow could not be made.
//
// A page's cell holds that page's GENERATION, a counter that never decreases,
// across arenas, resets, the pool and free/malloc reuse of the page alike,
// until the page is retired (below). A chunk's buffer starts on a page
// boundary (__blitz_chunk_buffer), so no page holds bytes of two buffers.
// While an arena owns a chunk, every READY page of its buffer holds the
// chunk's generation, `c->gen` (the ready pages, and why only they move:
// __BLZ_READY_MIN):
//   - take (Arena_new, growth, a slab's kept chunk): gen = 1 + the max over the
//     pages' current cells — pages that malloc re-handed carry different
//     histories, and the new value is above all of them;
//   - reset bumps the kept first chunk's ready pages; give (to the pool), and
//     free (the pool's trim, or no room to keep it) bump them first.
// A string's tag is the generation of the page its bytes were PLACED in
// (__blitz_tag_at), so a stale string's tag is below its page's cell forever.
//
// Exhaustion: the top value, __BLZ_GEN_RETIRED, is never a tag. A chunk whose
// next generation would reach it is RETIRED: the pages that SPENT their
// generations (its ready pages) keep their addresses for good, so no claim
// reads their cells again, and those cells go to 0, which no tag equals; their
// memory goes back to the kernel (MADV_DONTNEED). A stale tag into them never
// matches. What else of the chunk serves on: __blitz_chunk_retire.
//
// Memory order. A leaf is installed by a RELEASE compare-and-swap, so a thread
// that loads its top entry with ACQUIRE also sees the leaf's zeroed cells: the
// runtime's own walks (claim, bump, retire, __blitz_tag_at) load it so. The
// check (__blitz_shadow_gen) loads the top entry and the cell RELAXED: a
// tagged string reaches the thread that reads it through a hand-off that
// follows its placement, which follows its page's claim, so the install is
// already visible there. Cells are stored and loaded relaxed.
#define __BLZ_GRAN_BITS 12
#define __BLZ_LEAF_BITS 18
#if UINTPTR_MAX > 0xffffffffu
#define __BLZ_ADDR_BITS 48
#else
// DEBT(gen-retire-32bit): on a 32-bit target the address space a retired chunk
// keeps (DEBT(gen-retire-leak)) is the binding limit — a 64 KB first chunk
// reset 10,000 times a second keeps 3.5 MB a day, 3 GB in under 3 years.
// There, a `string` has 4 bytes of padding after its 4-byte pointer: 32 more
// generation bits (56 in all, with 64-bit shadow cells) would never run out.
#define __BLZ_ADDR_BITS 32
#endif
#define __BLZ_TOP_BITS (__BLZ_ADDR_BITS - __BLZ_GRAN_BITS - __BLZ_LEAF_BITS)
#define __BLZ_LEAF_MASK (((uintptr_t)1 << __BLZ_LEAF_BITS) - 1)
#ifdef BLITZ_G_GENBITS
// A generation range of BLITZ_G_GENBITS bits instead of 24, so that a test can
// exhaust a chunk's generations and reach its retirement in a few resets: the
// retirement tests of the stale-read suite (test/api_test_stale_read.sh) build
// with it. Never set by a build of a program.
#define __BLZ_GEN_RETIRED ((uint32_t)((UINT64_C(1) << (BLITZ_G_GENBITS)) - 1))
#elif defined(BLITZ_PTR_TAGS) && UINTPTR_MAX > 0xffffffffu
// A pointer's tag holds 16 bits (bits 48..63, "Pointer tags" below), so a
// page's generation never passes 16 bits: a tag equal to a cell's low half is
// then equal to the cell, and no stale pointer ever matches.
#define __BLZ_GEN_RETIRED ((uint32_t)0xffff)
#else
// EVIDENCE(memory-retired): 2^24 - 2 resets in a release build
#define __BLZ_GEN_RETIRED __BLZ_GEN_WMASK
#endif
// EVIDENCE(memory-ptr-where): pointer tags are for 64-bit targets
#if defined(BLITZ_PTR_TAGS) && UINTPTR_MAX > 0xffffffffu && !defined(BLITZ_G_GENBITS)
#define __BLZ_PTAGS 1
#endif
// Two marks a cell carries beside its generation, in the build with pointer
// tags only (0 elsewhere, so every mask below is the identity there):
//   - PUBLISHED: a pointer into the page reached code Blitz does not emit (an
//     `@extern` function, a spawned task). Kept across the page's generations
//     while its chunk belongs to one arena, cleared when a chunk is claimed. An
//     `unkept` free of an arena with a published page retires it (PROT_NONE),
//     because that code reads it without a check.
//   - FREED: the page went back to the C allocator, which may hand it out for
//     anything: an address in it is not arena memory, so `&` does not tag it.
// Without tags a cell holds its generation and the unready bit, nothing else:
// the three forms below are then the value itself, so that build's runtime is
// the code it was (tools/emission_record.sh measures its text).
#ifdef __BLZ_PTAGS
#define __BLZ_CELL_PUB ((uint32_t)1 << 29)
#define __BLZ_CELL_FREED ((uint32_t)1 << 30)
#define __BLZ_CELL_NOPUB(v) ((v) & ~__BLZ_CELL_PUB)
#define __BLZ_CELL_GENONLY(v) ((v) & ~(__BLZ_CELL_UNREADY | __BLZ_CELL_PUB | __BLZ_CELL_FREED))
#define __BLZ_CELL_UNREADIED(v) (((v) & ~(__BLZ_CELL_PUB | __BLZ_CELL_FREED)) | __BLZ_CELL_UNREADY)
#else
#define __BLZ_CELL_NOPUB(v) (v)
#define __BLZ_CELL_GENONLY(v) ((v) & ~__BLZ_CELL_UNREADY)
#define __BLZ_CELL_UNREADIED(v) ((v) | __BLZ_CELL_UNREADY)
#endif
#ifdef __BLZ_PTAGS
__attribute__((used))   // read by name from the check's assembly ("Pointer tags")
#endif
__BLZ_STATE uint32_t* __blitz_shadow_top[(size_t)1 << __BLZ_TOP_BITS];
// A page with no generation: no chunk has held it (or it lies past what the
// shadow covers), so nothing placed there is an arena string's bytes. Reaching
// one is a defect of the runtime: it stops, never answering 0 (untagged).
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_shadow_missing(const char* who, const void* p) {
    __blitz_stopf("shadow: %s asked for the generation of %p, a page no arena chunk has held (a runtime defect: "
                  "only bytes placed in a chunk are tagged)", who, p);
}
// A chunk buffer past what the shadow covers: [p, p + n] must lie below 2^__BLZ_ADDR_BITS.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_shadow_beyond(const void* p, int64_t n) {
    __blitz_stopf("shadow: a chunk buffer at %p..%p reaches past the %d-bit address space the string-generation shadow "
                  "covers", p, (const void*)((const char*)p + n), (int)__BLZ_ADDR_BITS);
}
// The leaf of page number `pg` (an address >> __BLZ_GRAN_BITS, below
// 2^(__BLZ_ADDR_BITS - __BLZ_GRAN_BITS)), NULL when no chunk has claimed a
// page of its GB. Acquire: the runtime's walks read the cells of a leaf another
// thread may have installed.
__BLZ_FN uint32_t* __blitz_shadow_leaf(uintptr_t pg) {
    return __atomic_load_n(&__blitz_shadow_top[pg >> __BLZ_LEAF_BITS], __ATOMIC_ACQUIRE);
}
// The cell of page `pg` of a claimed chunk: its leaf exists by construction.
__BLZ_FN uint32_t* __blitz_shadow_cell(uintptr_t pg) {
    uint32_t* leaf = __blitz_shadow_leaf(pg);
    if (__builtin_expect(leaf == NULL, 0)) __blitz_shadow_missing("a chunk's own page", (const void*)(pg << __BLZ_GRAN_BITS));
    return &leaf[pg & __BLZ_LEAF_MASK];
}
// The generation of the page of `p`, as the check reads it: `p` is a tagged
// string's bytes, placed in a claimed chunk, so its leaf exists and lies in
// the table (the claim stops past it: __blitz_chunk_claim_at) — no NULL test.
__attribute__((always_inline)) static inline uint32_t __blitz_shadow_gen(const void* p) {
    const uintptr_t pg = (uintptr_t)p >> __BLZ_GRAN_BITS;
    const uint32_t* leaf = __atomic_load_n(&__blitz_shadow_top[pg >> __BLZ_LEAF_BITS], __ATOMIC_RELAXED);
    return __BLZ_CELL_NOPUB(__atomic_load_n(&leaf[pg & __BLZ_LEAF_MASK], __ATOMIC_RELAXED));
}
// The pages a chunk buffer [p, p + n) owns: every page an address in [p, p + n]
// falls in — one past the end included, so an empty view at the buffer's end
// (`s.slice(len, len)` of bytes that end on a page boundary) reads its own
// chunk's cell. That page holds no other buffer: the malloc block of the chunk
// extends past p + n (one page of slack), and the next buffer starts on a page
// boundary past the next block's header. The range may cross a GB boundary,
// and then spans two leaves (or more): every walk below looks each page's leaf up.
__BLZ_FN uintptr_t __blitz_shadow_lo(const void* p) { return (uintptr_t)p >> __BLZ_GRAN_BITS; }
__BLZ_FN uintptr_t __blitz_shadow_hi(const void* p, size_t n) { return ((uintptr_t)p + n) >> __BLZ_GRAN_BITS; }
// Every page of [p, p + n] has a leaf: 1, or 0 when one could not be allocated
// (the leaves already installed stay; a leaf is never freed).
__BLZ_FN int __blitz_shadow_reserve(const void* p, size_t n) {
    for (uintptr_t t = __blitz_shadow_lo(p) >> __BLZ_LEAF_BITS, last = __blitz_shadow_hi(p, n) >> __BLZ_LEAF_BITS; t <= last; t++) {
        if (__atomic_load_n(&__blitz_shadow_top[t], __ATOMIC_ACQUIRE) != NULL) continue;
        uint32_t* leaf = (uint32_t*)calloc((size_t)1 << __BLZ_LEAF_BITS, sizeof(uint32_t));
        if (leaf == NULL) return 0;
        uint32_t* none = NULL;
        if (!__atomic_compare_exchange_n(&__blitz_shadow_top[t], &none, leaf, false, __ATOMIC_RELEASE, __ATOMIC_ACQUIRE))
            free(leaf);   // another thread installed this GB's leaf first
    }
    return 1;
}
// The highest generation any page of [p, p + n] has held.
// A cell's top bit marks a page of a claimed chunk past its READY bytes
// (__BLZ_READY_MIN): its generation is the cell without that bit, no tag has
// the bit, so no check ever matches the cell, and __blitz_tag_at stops on it —
// nothing is ever placed in memory no allocation reached.
#define __BLZ_CELL_UNREADY ((uint32_t)1 << 31)
__BLZ_FN uint32_t __blitz_shadow_max(const void* p, size_t n) {
    uint32_t m = 0;
    for (uintptr_t g = __blitz_shadow_lo(p), hi = __blitz_shadow_hi(p, n); g <= hi; g++) {
        const uint32_t v = __BLZ_CELL_GENONLY(__atomic_load_n(__blitz_shadow_cell(g), __ATOMIC_RELAXED));
        if (v > m) m = v;
    }
    return m;
}
// Every page of [p, p + n] now holds generation `gen` (never lower than the
// generation it held: the callers write 1 + the max, the chunk's own value
// over its marked pages, or 1 + the chunk's own equal value).
__BLZ_FN void __blitz_shadow_set(const void* p, size_t n, uint32_t gen) {
    for (uintptr_t g = __blitz_shadow_lo(p), hi = __blitz_shadow_hi(p, n); g <= hi; g++)
        __atomic_store_n(__blitz_shadow_cell(g), gen, __ATOMIC_RELAXED);
}
// The same for the pages of a chunk an arena keeps (a reset's bump): a
// page's PUBLISHED mark stays, since what holds the pointer still does.
#ifdef __BLZ_PTAGS
__BLZ_FN void __blitz_shadow_set_keep(const void* p, size_t n, uint32_t gen) {
    for (uintptr_t g = __blitz_shadow_lo(p), hi = __blitz_shadow_hi(p, n); g <= hi; g++) {
        uint32_t* cell = __blitz_shadow_cell(g);
        __atomic_store_n(cell, gen | (__atomic_load_n(cell, __ATOMIC_RELAXED) & __BLZ_CELL_PUB), __ATOMIC_RELAXED);
    }
}
#else
#define __blitz_shadow_set_keep __blitz_shadow_set
#endif

// ── Pointer tags (the checked build: -DBLITZ_PTR_TAGS) ──────────────────────
// In the build `blz run` (without `--release`) and `blz test` make, a `*T`
// into arena memory carries, in bits 48..63, the generation of the page it
// points into when the pointer was made (an allocation, or `&` of a place in
// arena memory). User addresses on x86-64 and AArch64 Linux are below 2^48,
// so those bits are free; every dereference codegen emits compares the tag
// with the page's cell and yields the address. A reset bumps the cells (it
// already does, for strings), so a stale pointer stops at its first use,
// through any pointer, after any reset — and an `unkept` free needs no system
// call: it reuses what it frees.
//
// The compiler emits the forms only when asked for this build (`blitzc
// --checked`); the C of any other build has none of them, and is the C it
// was. A pointer with tag 0 (the stack, a global, malloc, C) is not arena
// memory Blitz made and is not checked.
//
// The tag is no part of the pointer's value: comparisons, a derived Equal,
// Hash and Show, and a clone's memo read the address (__BLZ_PA, __BLZ_INT).
//
// Code Blitz does not emit reads with no check, so what it can come by is an
// address, and the page it points into is PUBLISHED: an `unkept` free of an
// arena with a published page retires its pages, as every `unkept` free did
// before the tags. Three things publish: a pointer argument of an `@extern`
// function (__BLZ_PUB); a pointer stored in a place such a function reaches by
// type (__BLZ_SLOT; src/tc_ffi.blz, TC_extern_reach); an arena handed to one
// (__blitz_pub_arena). And while a spawned task runs, every `unkept` free
// retires (__blitz_tasks_live): a check followed by a load is one step
// against a free only on the thread that frees.
#ifdef __BLZ_PTAGS
#define __BLZ_PT_SHIFT 48
#define __BLZ_PT_ADDR ((UINT64_C(1) << __BLZ_PT_SHIFT) - 1)
// Whether the unit this runtime is compiled into was emitted `--checked`: its
// C says so with a constructor that sets this. Only then
// is every pointer into an arena tagged and every dereference checked, which
// is what lets an `unkept` free reuse what it frees. C emitted without the
// forms and compiled with this runtime (a gate building a program its own
// way) leaves it 0, and an `unkept` free there retires by the page.
__BLZ_STATE int __blitz_unit_checked __BLZ_INIT(0);
// How many spawned tasks have not finished. A check followed by a load is one
// step against a free only on the thread that frees: while any task runs, an
// `unkept` free retires by the page, whatever arena it frees and however the
// task came by a pointer into it. blitz_spawn counts a task before it starts,
// and the task's trampoline uncounts it before it tells its joiner it is done,
// so a free after the join reads 0.
__BLZ_STATE int64_t __blitz_tasks_live __BLZ_INIT(0);
#ifdef BLITZ_PT_COUNT
// A counting build: how many dereferences checked a tagged pointer, how many
// were untagged, how many tags were made, how many pointers were published,
// and how each `unkept` free went. Written at exit to BLITZ_PT_STATS.
__BLZ_STATE uint64_t __blitz_pt_n_tagged __BLZ_INIT(0), __blitz_pt_n_untagged __BLZ_INIT(0), __blitz_pt_n_tag __BLZ_INIT(0), __blitz_pt_n_tag0 __BLZ_INIT(0);
__BLZ_STATE uint64_t __blitz_pt_n_pub __BLZ_INIT(0), __blitz_pt_n_fast __BLZ_INIT(0), __blitz_pt_n_seal __BLZ_INIT(0);
// The oracle for eliding checks (as BLITZ_G_COUNT is for a string's): a check
// is REDUNDANT when the same pointer was checked since the last reset or
// destroy of any arena — nothing was freed in between, so it would pass again.
__BLZ_STATE uint64_t __blitz_pt_epoch __BLZ_INIT(1), __blitz_pt_n_red __BLZ_INIT(0);
typedef struct { uintptr_t p; uint64_t epoch; } __blitz_pt_seen_ent;
__BLZ_STATE __blitz_pt_seen_ent __blitz_pt_seen[1u << 16];
// Checks by site (the C line, which the `#line` map makes the Blitz one):
// BLITZ_PT_SITES=<n> appends the n busiest to the report.
typedef struct { const char* file; int line; uint64_t n, tagged; } __blitz_pt_site_ent;
__BLZ_STATE __blitz_pt_site_ent __blitz_pt_sites[1u << 14];
__BLZ_FN void __blitz_pt_site(const char* file, int line, int tagged) {
    unsigned i = (unsigned)((((uint64_t)(uintptr_t)file ^ ((uint64_t)line << 20)) * 0x9E3779B97F4A7C15ULL) >> 50);
    while (__blitz_pt_sites[i].file != NULL && (__blitz_pt_sites[i].file != file || __blitz_pt_sites[i].line != line)) i = (i + 1) & ((1u << 14) - 1);
    __blitz_pt_sites[i].file = file; __blitz_pt_sites[i].line = line; __blitz_pt_sites[i].n++; __blitz_pt_sites[i].tagged += (uint64_t)tagged;
}
__BLZ_FNS int __blitz_pt_site_cmp(const void* a, const void* b) {
    const __blitz_pt_site_ent* x = (const __blitz_pt_site_ent*)a; const __blitz_pt_site_ent* y = (const __blitz_pt_site_ent*)b;
    return x->n < y->n ? 1 : x->n > y->n ? -1 : 0;
}
__BLZ_FN void __blitz_pt_note(uintptr_t u) {
    __blitz_pt_seen_ent* e = &__blitz_pt_seen[((uint64_t)u * 0x9E3779B97F4A7C15ULL) >> 48];
    if (e->p == u && e->epoch == __blitz_pt_epoch) __blitz_pt_n_red++;
    else { e->p = u; e->epoch = __blitz_pt_epoch; }
}
// The report's file is opened before `main` (a constructor): a program's grants
// may not let it open one later. BLITZ_PT_STATS names it; a line is appended.
__BLZ_STATE int __blitz_pt_fd __BLZ_INIT(-1);
__BLZ_CTOR __BLZ_FNS void __blitz_pt_open(void) {
    const char* path = getenv("BLITZ_PT_STATS");
#ifdef BLZ_HAS_FORK
    __blitz_std_open();
#endif
    if (path != NULL && path[0] == '/') __blitz_pt_fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
    else if (path != NULL) __blitz_pt_fd = 2;
}
__BLZ_DTOR __BLZ_FNS void __blitz_pt_report(void) {
    if (__blitz_pt_fd < 0) return;
    char line[320];
    const int n = snprintf(line, sizeof line, "BLITZ_PT redundant %llu epochs %llu tagged %llu untagged %llu tag %llu tag0 %llu pub %llu fast %llu seal %llu\n",
            (unsigned long long)__blitz_pt_n_red, (unsigned long long)__blitz_pt_epoch,
            (unsigned long long)__blitz_pt_n_tagged, (unsigned long long)__blitz_pt_n_untagged,
            (unsigned long long)__blitz_pt_n_tag, (unsigned long long)__blitz_pt_n_tag0,
            (unsigned long long)__blitz_pt_n_pub, (unsigned long long)__blitz_pt_n_fast, (unsigned long long)__blitz_pt_n_seal);
    if (n > 0) (void)!write(__blitz_pt_fd, line, (size_t)n);
    const char* top = getenv("BLITZ_PT_SITES");
    if (top != NULL) {
        qsort(__blitz_pt_sites, 1u << 14, sizeof(__blitz_pt_site_ent), __blitz_pt_site_cmp);
        for (int k = 0; k < atoi(top) && __blitz_pt_sites[k].n > 0; k++) {
            const int m = snprintf(line, sizeof line, "BLITZ_PT_SITE %llu checks (%llu tagged) %s:%d\n", (unsigned long long)__blitz_pt_sites[k].n,
                                   (unsigned long long)__blitz_pt_sites[k].tagged, __blitz_pt_sites[k].file, __blitz_pt_sites[k].line);
            if (m > 0) (void)!write(__blitz_pt_fd, line, (size_t)m);
        }
    }
    __blitz_pt_fd = -1;   // once: a test's child reports, and its parent reports its own
}
#define __BLZ_PT_N(x) (__atomic_add_fetch(&(x), 1, __ATOMIC_RELAXED))
#define __BLZ_PT_NOTE(u) __blitz_pt_note((uintptr_t)(u))
#define __BLZ_PT_EPOCH() (__blitz_pt_epoch++)
#else
#define __BLZ_PT_N(x) ((void)0)
#define __BLZ_PT_NOTE(u) ((void)0)
#define __BLZ_PT_EPOCH() ((void)0)
#endif
__attribute__((noreturn, cold, noinline)) __BLZ_FNS void __blitz_ptr_stale_stop(uintptr_t a, uint32_t tag, const char* where, int line);
// The dereference: the address, once the tag matches its page.
__attribute__((always_inline)) static inline void* __blitz_pd(void* p, const char* where, int line) {
    const uint64_t u = (uint64_t)(uintptr_t)p;
    const uint32_t tag = (uint32_t)(u >> __BLZ_PT_SHIFT);
    const uintptr_t a = (uintptr_t)(u & __BLZ_PT_ADDR);
    __BLZ_PT_NOTE(u);
#ifdef BLITZ_PT_COUNT
    if (line > 0) __blitz_pt_site(where, line, tag != 0);
#endif
    if (tag != 0) {
        __BLZ_PT_N(__blitz_pt_n_tagged);
        const uintptr_t pg = a >> __BLZ_GRAN_BITS;
        const uint32_t* leaf = __atomic_load_n(&__blitz_shadow_top[pg >> __BLZ_LEAF_BITS], __ATOMIC_RELAXED);
        if (__builtin_expect((uint16_t)__atomic_load_n(&leaf[pg & __BLZ_LEAF_MASK], __ATOMIC_RELAXED) != tag, 0))
            __blitz_ptr_stale_stop(a, tag, where, line);
    } else {
        __BLZ_PT_N(__blitz_pt_n_untagged);
    }
    return (void*)a;
}
// The tag of the page `p` points into, on `p`: 0 (no tag) for an address no
// live chunk's ready page holds.
__attribute__((always_inline)) static inline void* __blitz_ptag(void* p) {
    const uintptr_t u = (uintptr_t)p;
    if (u == 0 || ((uint64_t)u >> 47) != 0) return p;
    const uintptr_t pg = u >> __BLZ_GRAN_BITS;
    const uint32_t* leaf = __atomic_load_n(&__blitz_shadow_top[pg >> __BLZ_LEAF_BITS], __ATOMIC_RELAXED);
    if (leaf == NULL) { __BLZ_PT_N(__blitz_pt_n_tag0); return p; }
    const uint32_t c = __atomic_load_n(&leaf[pg & __BLZ_LEAF_MASK], __ATOMIC_RELAXED);
    if (c == 0 || (c & (__BLZ_CELL_UNREADY | __BLZ_CELL_FREED)) != 0) { __BLZ_PT_N(__blitz_pt_n_tag0); return p; }
    __BLZ_PT_N(__blitz_pt_n_tag);
    return (void*)(u | ((uint64_t)(c & 0xffffu) << __BLZ_PT_SHIFT));
}
__attribute__((noinline)) __BLZ_FN void* __blitz_pd_named(void* p, const char* where) { return __blitz_pd(p, where, 0); }
// A pointer handed to code Blitz does not emit: checked, then its page is
// published (above), and the code gets the address.
__BLZ_FN void* __blitz_pub(void* p, const char* where) {
    const uint32_t tag = (uint32_t)((uint64_t)(uintptr_t)p >> __BLZ_PT_SHIFT);
    void* a = __blitz_pd(p, where, 0);
    if (tag != 0) {
        uint32_t* cell = __blitz_shadow_cell((uintptr_t)a >> __BLZ_GRAN_BITS);
        if ((__atomic_load_n(cell, __ATOMIC_RELAXED) & __BLZ_CELL_PUB) == 0) {
            __BLZ_PT_N(__blitz_pt_n_pub);
            __atomic_fetch_or(cell, __BLZ_CELL_PUB, __ATOMIC_RELAXED);
        }
    }
    return a;
}
// A scalar as an i64, for printing: an integer's value, a pointer's address.
#define __BLZ_INT(x) (__builtin_classify_type(x) == 5 ? (i64)((uint64_t)(uintptr_t)(x) & __BLZ_PT_ADDR) : (i64)(x))
// The dereference as codegen emits it: `__BLZ_PD(p)`, with no site. The site
// is the C line's, which the emitted `#line` map makes the Blitz file and line
// (__FILE__, __LINE__): a site written at each of a program's dereferences is
// a string the compiler builds and the C carries for every one of them — the
// compiler's own source has 55,000 — to be read by a stop that almost never
// happens (R116 §2: 21% more page faults in the self-compile, with it).
// One statement expression with one temporary: the build that carries the
// check is -O0, where every local of an inlined function is a store and a
// load — measured (R116, shapes.c), this form adds 0.2 ns to a dereference of
// an untagged pointer and 1.2 ns to a tagged one under clang, the function 1.0
// and 1.6. The function is the counting build's, and -DBLITZ_PT_SHAPE_FN's
// (the measurement of the two). __BLZ_PDW is the runtime's own, named.
#define __BLZ_PDW(p, w) ((__typeof__(p))__blitz_pd((void*)(p), (w), 0))
// An `Arena*` that a function of the runtime is handed: checked, and its address from there on. `&d.mem`, an arena that an object
// holds, is an address in arena memory and carries its page's tag, and the runtime reads an arena's fields as they are. Every function
// that emitted C can name begins with it (tools/lint_arena_param.py), and the stop names the line of the call where it has it.
// (The build that carries the check is -O0, so the tag is tested in place, and only a tagged address makes the call.)
#define __BLZ_ARENA_IN(a, where) do { if ((uintptr_t)(a) > __BLZ_PT_ADDR) (a) = (__typeof__(a))__blitz_pd_named((void*)(a), (where)); } while (0)
// The same as an expression, where the call is written: what codegen hands a generated allocator (CodeGen_emit_allocator_end).
#define __BLZ_ARENA_AT(...) ({ __auto_type __blz_ar = (__VA_ARGS__); if ((uintptr_t)__blz_ar > __BLZ_PT_ADDR) __blz_ar = __BLZ_PD(__blz_ar); __blz_ar; })
// What codegen emits (`blitzc --checked`; src/live_elide.blz plans which):
//   __BLZ_PD(e)       the address `e` holds, checked: one call, for a pointer
//                     that is not a tracked binding (a field just loaded, a
//                     call's result).
//   __BLZ_CK(p)       the check of the tracked binding `p`, whose address the
//                     dereference then reads from its alias: the tag is tested
//                     in place, and only a tagged pointer makes the call.
//   __BLZ_CKF(f, p)   the same under a loop's flag `f`, made before its first
//                     pass (__BLZ_PT_PRE): no check where the test held.
//   __BLZ_PT_OK(p)    that test as a value, for a versioned loop's precheck, which
//                     reads a count through `p` before the loop and may not
//                     stop: where it fails the loop takes its checked copy.
//   __BLZ_PM(p)       the address alone: what an alias is declared with.
// A site is the C line's, which the `#line` map makes the Blitz file and line.
// A check is a call, not an expansion, because the build that carries it is
// compiled on every edit: measured (R117), a check expanded in place at each
// of a program's dereferences cost the C compiler 17 to 37% of its time, and a
// covered dereference written as the alias's name costs it nothing.
//
// The call itself. The build that carries it is -O0, where a C function keeps
// every parameter and local in memory: measured (R117, shapes/s2.c, clang
// -O0), the check written as a function over __blitz_pd costs 3.2 ns a
// dereference, written as one expression with no local 1.1 ns, and written in
// assembly 0.1 ns. So on x86-64 ELF the two calls a program makes most — the
// check and an allocation's tag — are a few instructions of assembly with the
// C ABI (arguments in rdi, rsi, edx; the result in rax), and everywhere else
// the one-expression C. Both read the shadow as __blitz_pd and __blitz_ptag
// do, and both leave the stop to the same C function, reached with the
// check's own arguments. The counting build keeps the C over __blitz_pd,
// which counts.
__attribute__((noreturn, cold, noinline, used)) __BLZ_FNS void __blitz_pd_slow(void* p, const char* file, int line) {
    __blitz_ptr_stale_stop((uintptr_t)((uint64_t)(uintptr_t)p & __BLZ_PT_ADDR), (uint32_t)((uint64_t)(uintptr_t)p >> __BLZ_PT_SHIFT), file, line);
}
#if defined(BLITZ_PT_COUNT)
__attribute__((noinline)) __BLZ_FN void* __blitz_pd_out(void* p, const char* file, int line) {
    return __blitz_pd(p, file, line);
}
__attribute__((noinline)) __BLZ_FN void* __blitz_ptag_out(void* p) { return __blitz_ptag(p); }
#elif defined(__x86_64__) && defined(__ELF__) && !defined(BLITZ_PT_NO_ASM)
#define __BLZ_PT_S_(x) #x
#define __BLZ_PT_S(x) __BLZ_PT_S_(x)
__attribute__((visibility("hidden"))) void* __blitz_pd_out(void* p, const char* file, int line);
__attribute__((visibility("hidden"))) void* __blitz_ptag_out(void* p);
#ifndef BLITZ_UNIT_PROGRAM
__asm__(
    "    .text\n"
#ifdef BLITZ_UNIT_RUNTIME
    "    .globl __blitz_pd_out\n"
    "    .globl __blitz_ptag_out\n"
#endif
    "    .p2align 4\n"
    "    .type __blitz_pd_out,@function\n"
    "__blitz_pd_out:\n"
    "    movq %rdi, %rax\n"
    "    movq %rdi, %rcx\n"
    "    shrq $" __BLZ_PT_S(__BLZ_PT_SHIFT) ", %rcx\n"                     // the tag; none: the pointer is the address
    "    je 1f\n"
    "    shlq $(64-" __BLZ_PT_S(__BLZ_PT_SHIFT) "), %rax\n"
    "    shrq $(64-" __BLZ_PT_S(__BLZ_PT_SHIFT) "), %rax\n"                // the address
    "    movq %rax, %r8\n"
    "    shrq $(" __BLZ_PT_S(__BLZ_GRAN_BITS) "+" __BLZ_PT_S(__BLZ_LEAF_BITS) "), %r8\n"
    "    leaq __blitz_shadow_top(%rip), %r9\n"
    "    movq (%r9,%r8,8), %r9\n"                                         // the page's leaf
    "    movq %rax, %r8\n"
    "    shrq $" __BLZ_PT_S(__BLZ_GRAN_BITS) ", %r8\n"
    "    andl $((1<<" __BLZ_PT_S(__BLZ_LEAF_BITS) ")-1), %r8d\n"
    "    cmpw %cx, (%r9,%r8,4)\n"                                         // the cell's generation against the tag
    "    jne __blitz_pd_slow\n"                                           // rdi, rsi, edx are the check's own
    "1:  ret\n"
    "    .size __blitz_pd_out,.-__blitz_pd_out\n"
    "    .p2align 4\n"
    "    .type __blitz_ptag_out,@function\n"
    "__blitz_ptag_out:\n"
    "    movq %rdi, %rax\n"
    "    movq %rdi, %rcx\n"
    "    shrq $47, %rcx\n"                                                // tagged already, or no user address
    "    jne 2f\n"
    "    movq %rdi, %r8\n"
    "    shrq $(" __BLZ_PT_S(__BLZ_GRAN_BITS) "+" __BLZ_PT_S(__BLZ_LEAF_BITS) "), %r8\n"
    "    leaq __blitz_shadow_top(%rip), %r9\n"
    "    movq (%r9,%r8,8), %r9\n"
    "    testq %r9, %r9\n"                                                // no leaf: not arena memory
    "    je 2f\n"
    "    movq %rdi, %r8\n"
    "    shrq $" __BLZ_PT_S(__BLZ_GRAN_BITS) ", %r8\n"
    "    andl $((1<<" __BLZ_PT_S(__BLZ_LEAF_BITS) ")-1), %r8d\n"
    "    movl (%r9,%r8,4), %ecx\n"
    "    testl %ecx, %ecx\n"                                              // no cell: not a ready page
    "    je 2f\n"
    "    testl $0xc0000000, %ecx\n"                                       // __BLZ_CELL_UNREADY | __BLZ_CELL_FREED
    "    jne 2f\n"
    "    movzwl %cx, %ecx\n"
    "    shlq $" __BLZ_PT_S(__BLZ_PT_SHIFT) ", %rcx\n"
    "    orq %rcx, %rax\n"
    "2:  ret\n"
    "    .size __blitz_ptag_out,.-__blitz_ptag_out\n"
);
#endif
_Static_assert((__BLZ_CELL_UNREADY | __BLZ_CELL_FREED) == 0xc0000000u, "__blitz_ptag_out tests these two bits by their value");
#else
__attribute__((noinline)) __BLZ_FN void* __blitz_pd_out(void* p, const char* file, int line) {
    if (((uint64_t)(uintptr_t)p >> __BLZ_PT_SHIFT) != 0
        && (uint16_t)__atomic_load_n(&__atomic_load_n(&__blitz_shadow_top[((uint64_t)(uintptr_t)p & __BLZ_PT_ADDR) >> (__BLZ_GRAN_BITS + __BLZ_LEAF_BITS)], __ATOMIC_RELAXED)[(((uint64_t)(uintptr_t)p & __BLZ_PT_ADDR) >> __BLZ_GRAN_BITS) & __BLZ_LEAF_MASK], __ATOMIC_RELAXED) != (uint16_t)((uint64_t)(uintptr_t)p >> __BLZ_PT_SHIFT))
        __blitz_pd_slow(p, file, line);
    return (void*)(uintptr_t)((uint64_t)(uintptr_t)p & __BLZ_PT_ADDR);
}
__attribute__((noinline)) __BLZ_FN void* __blitz_ptag_out(void* p) { return __blitz_ptag(p); }
#endif
#define __BLZ_PT_ADDROF(x) ((uintptr_t)(x) & __BLZ_PT_ADDR)
#define __BLZ_PD(...) ((__typeof__(__VA_ARGS__))__blitz_pd_out((void*)(__VA_ARGS__), __FILE__, __LINE__))
#ifdef BLITZ_PT_COUNT
#define __BLZ_CK(p) ((void)__blitz_pd_out((void*)(p), __FILE__, __LINE__))
#else
#define __BLZ_CK(p) (((uintptr_t)(p) >> __BLZ_PT_SHIFT) != 0 ? (void)__blitz_pd_out((void*)(p), __FILE__, __LINE__) : (void)0)
#endif
#define __BLZ_CKF(flag, p) ((flag) ? (void)0 : __BLZ_CK(p))
#define __BLZ_PM(...) ((__typeof__(__VA_ARGS__))__BLZ_PT_ADDROF(__VA_ARGS__))
// A loop's test of a pointer binding it dereferences, made once before its
// first pass. It never stops: a loop that never dereferences stops nowhere new.
__attribute__((noinline)) __BLZ_FN bool __blitz_ptr_ok_pre(const void* p) {
    const uint64_t u = (uint64_t)(uintptr_t)p;
    const uint32_t tag = (uint32_t)(u >> __BLZ_PT_SHIFT);
    if (tag == 0) return true;
    const uintptr_t a = (uintptr_t)(u & __BLZ_PT_ADDR);
    return (uint16_t)__atomic_load_n(&__blitz_shadow_top[a >> (__BLZ_GRAN_BITS + __BLZ_LEAF_BITS)][(a >> __BLZ_GRAN_BITS) & __BLZ_LEAF_MASK], __ATOMIC_RELAXED) == tag;
}
#define __BLZ_PT_PRE(flag, p) const bool flag = __blitz_ptr_ok_pre((const void*)(p))
#define __BLZ_PT_OK(p) __blitz_ptr_ok_pre((const void*)(p))
// The tag of the page a pointer points into, on the pointer: for the address
// of a place (`&p.f`), and for the pointer an allocator just returned.
#define __BLZ_PTAG(...) ((__typeof__(__VA_ARGS__))__blitz_ptag_out((void*)(__VA_ARGS__)))
#define __BLZ_PTAG_NEW(...) __BLZ_PTAG(__VA_ARGS__)
#define __BLZ_PA(...) ((__typeof__(__VA_ARGS__))(void*)((uintptr_t)(void*)(__VA_ARGS__) & __BLZ_PT_ADDR))
// A scalar as an i64, for printing: an integer's value, a pointer's address.
#define __BLZ_INT(x) (__builtin_classify_type(x) == 5 ? (i64)((uint64_t)(uintptr_t)(x) & __BLZ_PT_ADDR) : (i64)(x))
#define __BLZ_PUB(p, w) ((__typeof__(p))__blitz_pub((void*)(p), (w)))
// A pointer stored where foreign C reads it — a place the program's `@extern`
// bindings reach by type (src/tc_ffi.blz, TC_extern_reach): stored as its
// address, its page published, since the C reads it with no check and may keep
// it. A stale pointer is stored as its address and nothing more: a store reads
// no memory, so it stops nothing, and there is no live page to publish.
__BLZ_FN void* __blitz_slot(void* p) {
    const uint64_t u = (uint64_t)(uintptr_t)p;
    const uint32_t tag = (uint32_t)(u >> __BLZ_PT_SHIFT);
    if (tag == 0) return p;
    const uintptr_t a = (uintptr_t)(u & __BLZ_PT_ADDR);
    uint32_t* cell = __blitz_shadow_cell(a >> __BLZ_GRAN_BITS);
    const uint32_t c = __atomic_load_n(cell, __ATOMIC_RELAXED);
    if ((uint16_t)c == tag && (c & __BLZ_CELL_PUB) == 0) {
        __BLZ_PT_N(__blitz_pt_n_pub);
        __atomic_fetch_or(cell, __BLZ_CELL_PUB, __ATOMIC_RELAXED);
    }
    return (void*)a;
}
#define __BLZ_SLOT(...) ((__typeof__(__VA_ARGS__))__blitz_slot((void*)(__VA_ARGS__)))
// The same for a place a generated body just stored an allocation's address in.
#define __BLZ_RESLOT(lv) ((lv) = __BLZ_SLOT(__BLZ_PTAG(lv)))
// `&place`, where the place holds a pointer foreign C reads through the
// address: what the place holds becomes its address first.
#define __BLZ_ADDR_SLOT(...) ({ __typeof__(__VA_ARGS__)* __blz_as = &(__VA_ARGS__); *__blz_as = __BLZ_SLOT(*__blz_as); __blz_as; })
// A place a generated body just stored an allocation's address in: it holds
// the tagged pointer from here on. Nothing in a build without tags.
#define __BLZ_RETAG(lv) ((lv) = __BLZ_PTAG(lv))
#else
#define __BLZ_INT(x) ((i64)(x))
#define __BLZ_SLOT(...) (__VA_ARGS__)
#define __BLZ_RESLOT(lv) ((void)0)
#define __BLZ_ADDR_SLOT(...) (&(__VA_ARGS__))
#define __BLZ_PD(...) (__VA_ARGS__)
#define __BLZ_PDW(p, w) (p)
#define __BLZ_ARENA_IN(a, where) ((void)0)
#define __BLZ_ARENA_AT(...) (__VA_ARGS__)
#define __BLZ_CK(p) ((void)0)
#define __BLZ_CKF(flag, p) ((void)0)
#define __BLZ_PM(...) (__VA_ARGS__)
#define __BLZ_PT_PRE(flag, p) ((void)0)
#define __BLZ_PT_OK(p) 1
#define __BLZ_PTAG(...) (__VA_ARGS__)
#define __BLZ_PTAG_NEW(...) (__VA_ARGS__)
#define __BLZ_PA(...) (__VA_ARGS__)
#define __BLZ_PUB(p, w) (p)
#define __BLZ_RETAG(lv) ((void)0)
#endif
#ifdef __BLZ_RETIRES
// Memory an `unkept` free retired is caught by whichever check meets it first:
// the page (a fault, named by the fault handler), or, before any page is
// touched, a check of the shadow — a string's generation, a placement's cell —
// whose cells for that memory read 0. Every one of those stops names the free,
// so each shadow stop asks the retired ranges first, on its cold path alone.
__BLZ_FN const char* __blitz_retired_at(uintptr_t addr);
#endif
#ifdef __BLZ_PTAGS
// The `unkept` free that moved the page of `a` past generation `tag` without
// retiring it ("Pointer tags": the free's log), or NULL.
__BLZ_FNS const char* __blitz_pt_freed_at(uintptr_t a, uint32_t tag);
#endif
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_stale_stop(string s, const char* where) {   // string-core: the check's own stop; reads the address, to name the free
#ifdef __BLZ_RETIRES
    const char* freed = __blitz_retired_at((uintptr_t)s.data);
#ifdef __BLZ_PTAGS
    // The same free, when it did not have to retire: the string's tag is the
    // generation it left.
    if (freed == NULL) freed = __blitz_pt_freed_at((uintptr_t)s.data, (uint32_t)((uint64_t)s.tlen >> __BLZ_LEN_BITS));
#endif
    if (freed != NULL)
        __blitz_stopf("stale: memory freed by %s was used after it, by a string read at %s", freed, where);
#else
    (void)s;
#endif
    __blitz_stopf("stale: a string read at %s lives in arena memory that was reset or destroyed after the string was made",
                  where);
}
// The check every read of a string's bytes makes: one load of the page's
// generation, one compare.
// Always inline, with what it is made of, up to the three that the program and
// the runtime call (__blitz_live_s, __blitz_live_data, __blitz_live_index): a
// program asks this for each byte it reads, and at -O0 (`blz run`, `blz test`)
// every function between would be a call.
__attribute__((always_inline)) static inline bool __blitz_gen_ok(string s) {   // string-core: the check itself; reads the address, to find its page
    const uint32_t tag = (uint32_t)((uint64_t)s.tlen >> __BLZ_LEN_BITS);
    return tag == 0 || __blitz_shadow_gen(s.data) == tag;
}
__attribute__((always_inline)) static inline void __blitz_live(string s, const char* where) {
    if (__builtin_expect(!__blitz_gen_ok(s), 0)) __blitz_stale_stop(s, where);
}
#ifdef BLITZ_G_COUNT
// A counting build (-DBLITZ_G_COUNT; the report goes to the file BLITZ_G_STATS
// names, at exit): every check counted by site, and an oracle asked whether
// the check was redundant — the same string (data, tag), or the same tag,
// already checked since the last reset or destroy of ANY arena. It is the
// instrument any later elision of checks (src/live_elide.blz) is weighed
// with: the checks it removes, site by site. Never set by a build of a program.
__BLZ_STATE uint64_t __blitz_g_epoch __BLZ_INIT(1);
__BLZ_STATE uint64_t __blitz_g_calls __BLZ_INIT(0), __blitz_g_nonzero __BLZ_INIT(0), __blitz_g_red_str __BLZ_INIT(0), __blitz_g_red_gen __BLZ_INIT(0), __blitz_g_red_str_small __BLZ_INIT(0);
#define __BLZ_GC_STR_BITS 20
#define __BLZ_GC_SMALL_BITS 8
#define __BLZ_GC_GEN_BITS 16
#define __BLZ_GC_SITE_BITS 16
typedef struct { const void* data; uint64_t gen; uint64_t epoch; } __blitz_gc_str_ent;
typedef struct { uint64_t gen; uint64_t epoch; } __blitz_gc_gen_ent;
typedef struct { const char* where; uint64_t n; uint64_t nz; uint64_t red; } __blitz_gc_site_ent;
__BLZ_STATE __blitz_gc_str_ent __blitz_gc_str[1u << __BLZ_GC_STR_BITS];
__BLZ_STATE __blitz_gc_str_ent __blitz_gc_small[1u << __BLZ_GC_SMALL_BITS];
__BLZ_STATE __blitz_gc_gen_ent __blitz_gc_gen[1u << __BLZ_GC_GEN_BITS];
__BLZ_STATE __blitz_gc_site_ent __blitz_gc_site[1u << __BLZ_GC_SITE_BITS];
__BLZ_FNS int __blitz_gc_site_cmp(const void* a, const void* b) {
    const __blitz_gc_site_ent* x = (const __blitz_gc_site_ent*)a; const __blitz_gc_site_ent* y = (const __blitz_gc_site_ent*)b;
    return x->n < y->n ? 1 : x->n > y->n ? -1 : 0;
}
__BLZ_DTOR __BLZ_FNS void __blitz_gc_report(void) {
    const char* path = getenv("BLITZ_G_STATS");
    if (path == NULL) return;
    FILE* f = fopen(path, "w");
    if (f == NULL) return;
    fprintf(f, "calls %llu\nnonzero %llu\nredundant_str %llu\nredundant_str_small %llu\nredundant_gen %llu\nepochs %llu\n",
            (unsigned long long)__blitz_g_calls, (unsigned long long)__blitz_g_nonzero, (unsigned long long)__blitz_g_red_str,
            (unsigned long long)__blitz_g_red_str_small, (unsigned long long)__blitz_g_red_gen, (unsigned long long)__blitz_g_epoch);
    qsort(__blitz_gc_site, 1u << __BLZ_GC_SITE_BITS, sizeof(__blitz_gc_site_ent), __blitz_gc_site_cmp);
    for (unsigned i = 0; i < (1u << __BLZ_GC_SITE_BITS) && __blitz_gc_site[i].n > 0; i++)
        fprintf(f, "site %llu %llu %llu %s\n", (unsigned long long)__blitz_gc_site[i].n, (unsigned long long)__blitz_gc_site[i].nz,
                (unsigned long long)__blitz_gc_site[i].red, __blitz_gc_site[i].where);
    fclose(f);
}
__BLZ_FN void __blitz_gc_note(string s, const char* where) {   // string-core: the check's counter; reads the address as a key
    __blitz_g_calls++;
    uint64_t h = (uint64_t)(uintptr_t)where * 0x9E3779B97F4A7C15ULL;
    unsigned si = (unsigned)(h >> (64 - __BLZ_GC_SITE_BITS));
    while (__blitz_gc_site[si].where != NULL && __blitz_gc_site[si].where != where) si = (si + 1) & ((1u << __BLZ_GC_SITE_BITS) - 1);
    __blitz_gc_site[si].where = where;
    __blitz_gc_site[si].n++;
    const uint64_t sg = __BLZ_STAG(s);
    if (sg == 0) return;
    __blitz_g_nonzero++;
    __blitz_gc_site[si].nz++;
    const uint64_t k = ((uint64_t)(uintptr_t)s.data ^ (sg * 0xBF58476D1CE4E5B9ULL)) * 0x94D049BB133111EBULL;
    __blitz_gc_str_ent* e = &__blitz_gc_str[k >> (64 - __BLZ_GC_STR_BITS)];
    if (e->data == s.data && e->gen == sg && e->epoch == __blitz_g_epoch) { __blitz_g_red_str++; __blitz_gc_site[si].red++; }
    else { e->data = s.data; e->gen = sg; e->epoch = __blitz_g_epoch; }
    __blitz_gc_str_ent* m = &__blitz_gc_small[k >> (64 - __BLZ_GC_SMALL_BITS)];
    if (m->data == s.data && m->gen == sg && m->epoch == __blitz_g_epoch) __blitz_g_red_str_small++;
    else { m->data = s.data; m->gen = sg; m->epoch = __blitz_g_epoch; }
    __blitz_gc_gen_ent* g = &__blitz_gc_gen[(sg * 0x9E3779B97F4A7C15ULL) >> (64 - __BLZ_GC_GEN_BITS)];
    if (g->gen == sg && g->epoch == __blitz_g_epoch) __blitz_g_red_gen++;
    else { g->gen = sg; g->epoch = __blitz_g_epoch; }
}
#define __BLZ_GC_NOTE(s, where) __blitz_gc_note((s), (where))
#define __BLZ_GC_EPOCH() (__blitz_g_epoch++)
#else
#define __BLZ_GC_NOTE(s, where) ((void)0)
#define __BLZ_GC_EPOCH() ((void)0)
#endif
// The site a runtime function's string check names is its CALLER's, never the
// function's own C name (Golden Rule 3: a defect stops naming the read). The
// emitted C carries the author's file and line in `#line` (CodeGen_map_here),
// so at a call the program makes, __FILE__ and __LINE__ ARE the author's site —
// as the pointer-tag check reads them (__BLZ_PD). Each runtime function that
// checks a string takes it as its last parameter, `where`, and right after its
// definition a macro of the same name supplies __BLZ_HERE at every call that
// follows: the program's, and C an earlier compiler emitted alike. Runtime code
// never expands one (tools/lint_string_site.py): a runtime function it calls is
// handed the `where` its own caller gave it. A std/ Blitz body is runtime too:
// it takes its caller's site as `__blitz_site`, and codegen points __BLZ_HERE
// at it for the body (CodeGen_body_site_open), so the runtime calls it makes
// name the author's call; __BLZ_HERE_SRC is the line of the call itself, what
// __BLZ_HERE means everywhere else.
#define __BLZ_HERE_S_(x) #x
#define __BLZ_HERE_S(x) __BLZ_HERE_S_(x)
#define __BLZ_HERE_SRC (__FILE__ ":" __BLZ_HERE_S(__LINE__))
#define __BLZ_HERE __BLZ_HERE_SRC
// The site of an operation the runtime makes on an arena it made and owns —
// a channel's slab — that no program holds a handle to: there is no line of
// the program to name. Never a stand-in for a program arena's site.
#define __BLZ_RUNTIME_SITE "the runtime, on an arena it owns"
// A string parameter whose bytes a runtime function reads, checked on entry.
__attribute__((always_inline)) static inline void __blitz_live_noted(string s, const char* where) {
    __BLZ_GC_NOTE(s, where);
    __blitz_live(s, where);
}
__BLZ_FN void __blitz_live_s(string s, const char* where) {
    __blitz_live_noted(s, where);
}
// A string, checked: the expression codegen emits for `s.data` of a string.
__BLZ_FN unsigned char* __blitz_live_data(string s, const char* where) {
    __blitz_live_noted(s, where);
    return s.data;
}
// A string's index, checked: the index codegen emits for `s[i]`.
__BLZ_FN int64_t __blitz_live_index(string s, int64_t i, const char* where) {
    __blitz_live_noted(s, where);
    return i;
}
// The same two, inside a loop that tested the binding before its first pass
// (`ok`): the check runs only when that test failed (live_elide.blz).
__BLZ_FN unsigned char* __blitz_live_data_if(bool ok, string s, const char* where) {
    if (!ok) __blitz_live_s(s, where);
    return s.data;
}
__BLZ_FN int64_t __blitz_live_index_if(bool ok, string s, int64_t i, const char* where) {
    if (!ok) __blitz_live_s(s, where);
    return i;
}
// The test a loop takes once before its first pass: never stops.
__BLZ_FN bool __blitz_gen_ok_pre(string s, const char* where) {
    __BLZ_GC_NOTE(s, where);
    (void)where;
    return __blitz_gen_ok(s);
}

// The ONE boundary where Blitz's unsigned bytes meet libc's `char*`. Every
// conversion between the two goes through these two names, so the places that
// cross are greppable instead of being 8,825 implicit conversions spread over
// generated code.
#define BLZ_CSTR(x)  ((char*)(x))  // blitz:public
#define BLZ_BYTES(x) ((unsigned char*)(x))  // blitz:public
// A string's byte count, for C the program writes (the header of an `@extern`
// binding): the one public reader of its length word, whose high bits carry
// the generation a read of its bytes is checked against. The field is `tlen`,
// not `length`, so C that reads it without this does not compile.
// EVIDENCE(cwrap-tlen): BLZ_LEN reads the byte count
#define BLZ_LEN(s) __BLZ_SLEN(s)  // blitz:public

#define String_from(s) (string){ .data = (unsigned char*)(s), .tlen = __BLZ_TLEN(strlen((const char*)(s)), 0) }  // blitz:public

// A Blitz string LITERAL. Codegen writes the literal's exact bytes
// (CodeGen_c_bytes), so its length is the array's size less the terminator — an
// embedded \0 counts, where strlen would stop at it. The `"" s` concatenation
// compiles only for a string literal, so sizeof can never measure a pointer.
#define String_lit(s) ((string){ .data = (unsigned char*)("" s), .tlen = __BLZ_TLEN_LIT(sizeof("" s) - 1) })  // blitz:public

// ── The kinds of Error that C makes ─────────────────────────────────
// `__BLZ_KIND_<enum>_<member>`: the number of a kind of std/ in every program.
// The compiler has the same first numbers (TC_error_fixed_first), and
// tools/lint_error_kinds.sh holds both to std/'s enums.
enum {
    __BLZ_KIND_StreamEnd_Reached = 32,

    __BLZ_KIND_NumberError_NotANumber = 64,
    __BLZ_KIND_NumberError_OutOfRange = 65,
    __BLZ_KIND_NumberError_DivisionByZero = 66,

    __BLZ_KIND_MachineError_Refused = 96,

    __BLZ_KIND_SystemError_Refused = 128,

    __BLZ_KIND_FsError_NotFound = 160,
    __BLZ_KIND_FsError_AlreadyExists = 161,
    __BLZ_KIND_FsError_Denied = 162,
    __BLZ_KIND_FsError_OutsideGrant = 163,
    __BLZ_KIND_FsError_WrongType = 164,
    __BLZ_KIND_FsError_InvalidPath = 165,
    __BLZ_KIND_FsError_NoSpace = 166,
    __BLZ_KIND_FsError_CrossDevice = 167,
    __BLZ_KIND_FsError_BrokenPipe = 168,
    __BLZ_KIND_FsError_Other = 169,

    __BLZ_KIND_TimeError_Malformed = 192,
    __BLZ_KIND_TimeError_NoSuchDate = 193,
    __BLZ_KIND_TimeError_OutOfRange = 194,

    __BLZ_KIND_TaskError_Cancelled = 224,
    __BLZ_KIND_TaskError_ChannelRetired = 225,

    __BLZ_KIND_NetError_HostNotFound = 256,
    __BLZ_KIND_NetError_Refused = 257,
    __BLZ_KIND_NetError_Unreachable = 258,
    __BLZ_KIND_NetError_AddressInUse = 259,
    __BLZ_KIND_NetError_InvalidAddress = 260,
    __BLZ_KIND_NetError_Denied = 261,
    __BLZ_KIND_NetError_OutsideGrant = 262,
    __BLZ_KIND_NetError_WouldBlock = 263,
    __BLZ_KIND_NetError_Closed = 264,
    __BLZ_KIND_NetError_TooLong = 265,
    __BLZ_KIND_NetError_Other = 266,

    __BLZ_KIND_ProcessError_NotFound = 288,
    __BLZ_KIND_ProcessError_Denied = 289,
    __BLZ_KIND_ProcessError_OutsideGrant = 290,
    __BLZ_KIND_ProcessError_InvalidArgument = 291,
    __BLZ_KIND_ProcessError_InputClosed = 292,
    __BLZ_KIND_ProcessError_Lost = 293,
    __BLZ_KIND_ProcessError_Other = 294,

    __BLZ_KIND_CryptoError_Malformed = 320,

    __BLZ_KIND_AssertError_Failed = 352
};

// A failure: its kind and its text, in one value, so that no Error of the
// runtime is built with one and not the other. The text is a literal
// (__blitz_fail_as takes nothing else) or one held for the life of the process,
// which a function whose line says so returns (`error-text:`): it can point into
// no arena, which is what L015 is told of every builtin's Error.
typedef struct { uint16_t kind; string text; } __blitz_failure;
#define __blitz_failure_lit(K, s) ((__blitz_failure){ .kind = __BLZ_KIND_##K, .text = String_lit(s) })
#define __blitz_fail(R, f) ({ const __blitz_failure __blz_f = (f); (R){ .ok = false, .kind = __blz_f.kind, .error = __blz_f.text }; })
// EVIDENCE(errors-c-fail): a kind and a literal
#define __blitz_fail_as(R, K, s) __blitz_fail(R, __blitz_failure_lit(K, s))
// The same with a text made at run time in an arena: an assertion's, which shows
// its two values, and never a runtime function's.
#define __blitz_fail_text(R, K, t) ((R){ .ok = false, .kind = __BLZ_KIND_##K, .error = (t) })

#if defined(BLZ_HAS_PROCESSES) && !defined(_WIN32)
// ── Starting a program ──────────────────────────────────────────────
// std/process.blz's `Command` starts a program from its path, its arguments, its
// environment, its folder and its streams; no shell reads any of them. Each
// one has a REAPER, a small process between this one and it, that
//   - starts it, and says on `ctl` whether it could (0, or the errno);
//   - feeds it the text it reads as its input, when it has one;
//   - kills it when its time is over, when it was given a limit, whether or not
//     anybody waits; with a group of its own, whatever is left of the group,
//     the program itself ended or not;
//   - passes on the signals this program sends it (`p.stop()`, `p.kill()`), one
//     byte of `ctl` each;
//   - says on `ctl` how it ended, and holds its process number until this
//     program closes `ctl`, so a signal never reaches another process that was
//     given the number.
// So how it ended is something to poll for beside anything else, on every
// POSIX system, and no SIGCHLD handler is installed in the program. A contained
// program asks its spawner (below) for the same reaper. A program that ends
// before the one it started leaves it running: the reaper reads end of file on
// `ctl` and goes too.
typedef struct {
    unsigned int nargs;         // the strings of `words`: the arguments, the program's path first ...
    unsigned int nenv;          // ... then the environment, NAME=value each, whole
    unsigned int flags;         // __BLZ_START_*
    unsigned int given;         // bit k: fds[k] is a descriptor (0 input, 1 output, 2 errors, 3 folder)
    unsigned long long words;   // bytes of the strings, each with its NUL
    unsigned long long text;    // bytes it reads as its input (__BLZ_START_TEXT)
    int64_t limit;              // the milliseconds it has; 0 for no limit
} __blitz_start_req;
#define __BLZ_START_GROUP    1u   // it leads a process group, which every signal sent to it reaches
#define __BLZ_START_TEXT     2u   // its input is the text
#define __BLZ_START_IN_NULL  4u   // its input is empty
#define __BLZ_START_OUT_NULL 8u   // its output is dropped
#define __BLZ_START_ERR_NULL 16u  // its errors are dropped
#define __BLZ_START_ERR_OUT  32u  // its errors go where its output goes
#define __BLZ_START_ARG0     16384u  // the first of its arguments is the name it is called by (argv[0])
#define __BLZ_START_ALL      (63u | __BLZ_START_ARG0)
typedef struct { int by; int value; } __blitz_ended;   // by: 0 its status, 1 a signal, 2 the kill at its limit
__BLZ_FN int64_t __blitz_now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

// Move exactly n bytes: op 0 reads, 1 writes, 2 sends (no SIGPIPE when the
// other end has gone). 0 done; -1 on an error or an end of file first.
#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0          // macOS: the socket says it (SO_NOSIGPIPE, __blitz_ctl_pair)
#endif
__BLZ_FN int __blitz_full_io(int fd, void* buf, size_t n, int op) {
    char* p = (char*)buf;
    while (n > 0) {
        const ssize_t r = op == 0 ? read(fd, p, n) : op == 1 ? write(fd, p, n) : send(fd, p, n, MSG_NOSIGNAL);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return -1;
        p += r;
        n -= (size_t)r;
    }
    return 0;
}
__BLZ_FN int __blitz_cloexec(int fd) { return fcntl(fd, F_SETFD, FD_CLOEXEC); }
// A pipe, both ends closed on exec: 0, or -1 with errno.
__BLZ_FN int __blitz_pipe(int p[2]) {
#ifdef __linux__
    return pipe2(p, O_CLOEXEC);
#else
    if (pipe(p) != 0) return -1;
    if (__blitz_cloexec(p[0]) == 0 && __blitz_cloexec(p[1]) == 0) return 0;
    const int e = errno;
    close(p[0]);
    close(p[1]);
    errno = e;
    return -1;
#endif
}
// The two ends a program and a reaper talk over.
__BLZ_FN int __blitz_ctl_pair(int sv[2]) {
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) != 0) return -1;
    int bad = __blitz_cloexec(sv[0]) != 0 || __blitz_cloexec(sv[1]) != 0;
#ifdef SO_NOSIGPIPE
    const int on = 1;
    bad = bad || setsockopt(sv[0], SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) != 0 || setsockopt(sv[1], SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) != 0;
#endif
    if (!bad) return 0;
    const int e = errno;
    close(sv[0]);
    close(sv[1]);
    errno = e;
    return -1;
}
// Close every descriptor from `from` up.
__BLZ_FN void __blitz_close_from(int from) {
#ifdef __linux__
    if (syscall(__NR_close_range, (unsigned)from, ~0U, 0U) == 0) return;   // Linux 5.9
#endif
    const int top = getdtablesize();
    for (int fd = from; fd < top; fd++) close(fd);
}
// `fd` put above the numbers that the streams and a reaper take; -1 stays -1.
__BLZ_FN int __blitz_fd_above(int fd) { return fd < 0 ? -1 : fcntl(fd, F_DUPFD_CLOEXEC, 10); }

// Whether what is started here has a group that its limit ends after the program
// itself has ended: its reaper then stays for as long as any of it runs.
__BLZ_FN int __blitz_group_limited(const __blitz_start_req* rq) { return (rq->flags & __BLZ_START_GROUP) != 0 && rq->limit > 0; }
// Whether a process that the program started may still run, the program having
// ended. On Linux the reaper adopts each one whose parent ends
// (PR_SET_CHILD_SUBREAPER), so one that runs has a child of the reaper's that
// does, itself or an ancestor; and a wait for a child that stopped says ECHILD
// where all that is left has ended, the program too, which keeps its number.
// Elsewhere nobody can say, and the reaper stays until the limit.
__BLZ_FN int __blitz_group_left(void) {
#ifdef __linux__
    siginfo_t si;
    return waitid(P_ALL, 0, &si, WSTOPPED | WNOHANG | WNOWAIT) == 0 || errno != ECHILD;
#else
    return 1;
#endif
}

__BLZ_STATE int __blitz_sigpipe_own __BLZ_INIT(0);   // whether SIGPIPE is ignored since OS.ignoreSigpipe, and not since the start
__BLZ_FN void __blitz_reaper_child(int sig) { (void)sig; }   // SIGCHLD only cuts the reaper's pselect short

// In the new process: its streams, its folder and its signals, then the
// program. What stops it is written to `said` as an errno.
__attribute__((noreturn)) __BLZ_FN void __blitz_start_exec(const __blitz_start_req* rq, char** argv, char** envp, const int fds[4], int said) {
    int fd[4], ok = (said = __blitz_fd_above(said)) >= 0;
    for (int i = 0; i < 4; i++) { fd[i] = __blitz_fd_above(fds[i]); ok = ok && (fds[i] < 0 || fd[i] >= 0); }
    const unsigned int null_of[3] = { __BLZ_START_IN_NULL, __BLZ_START_OUT_NULL, __BLZ_START_ERR_NULL };
    for (int i = 0; i < 3 && ok; i++) {
        if ((rq->flags & null_of[i]) != 0) ok = (fd[i] = __blitz_fd_above(open("/dev/null", i == 0 ? O_RDONLY : O_WRONLY))) >= 0;
        if (ok && fd[i] >= 0) ok = dup2(fd[i], i) == i;
    }
    if (ok && (rq->flags & __BLZ_START_ERR_OUT) != 0) ok = dup2(1, 2) == 2;
    if (ok && fd[3] >= 0) ok = fchdir(fd[3]) == 0;
    // A group of its own is a background one to the terminal, which under `stty
    // tostop` stops whoever writes from there, and nobody would continue it: what
    // it prints is let through, where SIGTTOU is ignored.
    if (ok && (rq->flags & __BLZ_START_GROUP) != 0) ok = setpgid(0, 0) == 0 && signal(SIGTTOU, SIG_IGN) != SIG_ERR;
    // A signal this program catches is the new one's to take by default, and
    // SIGPIPE too where this one asked to ignore it (OS.ignoreSigpipe); one that
    // it was itself started ignoring (nohup's SIGHUP, a service's SIGPIPE) stays
    // ignored.
    const int sigs[6] = { SIGCHLD, SIGPIPE, SIGINT, SIGTERM, SIGHUP, SIGQUIT };
    for (int i = 0; i < 6 && ok; i++) {
        struct sigaction sa;
        ok = sigaction(sigs[i], NULL, &sa) == 0;
        if (ok && (i == 0 || (i == 1 && __blitz_sigpipe_own) || sa.sa_handler != SIG_IGN)) {
            memset(&sa, 0, sizeof sa);
            sa.sa_handler = SIG_DFL;
            sigemptyset(&sa.sa_mask);
            ok = sigaction(sigs[i], &sa, NULL) == 0;
        }
    }
    if (ok) ok = dup2(said, 3) == 3 && __blitz_cloexec(3) == 0;
    int e = errno;
    if (ok) {
        __blitz_close_from(4);
        said = 3;
        sigset_t none;
        sigemptyset(&none);
        if (sigprocmask(SIG_SETMASK, &none, NULL) == 0) execve(argv[0], (rq->flags & __BLZ_START_ARG0) != 0 ? argv + 1 : argv, envp);
        e = errno;
    }
    (void)__blitz_full_io(said, &e, sizeof e, 1);
    _exit(127);  // ends-process: the new process, which could not become the program; its errno is what the caller gets
}

// The reaper: see the head of this section. `ctl` is its end of the pair.
__attribute__((noreturn)) __BLZ_FN void __blitz_reaper(const __blitz_start_req* rq, char** argv, char** envp, const char* text, const int fds[4], int ctl) {
    // Every signal waits while it starts the program; SIGCHLD is let in by
    // pselect alone. Those a terminal sends to the whole group are the program's.
    sigset_t all, wait_mask;
    sigfillset(&all);
    int said[2] = { -1, -1 }, in[2] = { -1, -1 };
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = __blitz_reaper_child;
    sigemptyset(&sa.sa_mask);
    int e = 0;
    pid_t c = -1;
#ifdef __linux__
    // Refused, the reaper would miss some of the group and go too early.
    if (__blitz_group_limited(rq) && syscall(__NR_prctl, 36 /* PR_SET_CHILD_SUBREAPER */, 1, 0, 0, 0) != 0) e = errno;
#endif
    if (e != 0) {}
    else if (sigprocmask(SIG_SETMASK, &all, NULL) != 0 || sigaction(SIGCHLD, &sa, NULL) != 0 || __blitz_pipe(said) != 0
        || ((rq->flags & __BLZ_START_TEXT) != 0 && __blitz_pipe(in) != 0)) e = errno;
    else if ((c = fork()) < 0) e = errno;
    if (c == 0) {
        const int its[4] = { in[0] >= 0 ? in[0] : fds[0], fds[1], fds[2], fds[3] };
        __blitz_start_exec(rq, argv, envp, its, said[1]);
    }
    if (c > 0) {
        close(said[1]);
        int why = 0;
        if (__blitz_full_io(said[0], &why, sizeof why, 0) == 0) e = why;   // end of file: the program has started
        close(said[0]);
    }
    if (__blitz_full_io(ctl, &e, sizeof e, 2) != 0 || e != 0) _exit(0);  // ends-process: the reaper, whose program did not start; the caller has the errno
    // Nothing of the caller's stays open here: not a pipe's other end, whose
    // reader waits for every writer, and not its standard three.
    ctl = __blitz_fd_above(ctl);
    int feed = __blitz_fd_above(in[1]);
    if (ctl < 0 || dup2(ctl, 0) != 0 || (feed >= 0 && dup2(feed, 1) != 1)) _exit(0);  // ends-process: the reaper, with no way to answer: the caller reads end of file
    __blitz_close_from(feed >= 0 ? 2 : 1);
    ctl = 0;
    feed = feed >= 0 ? 1 : -1;
    if (feed >= 0 && fcntl(feed, F_SETFL, O_NONBLOCK) != 0) { close(feed); feed = -1; }
    wait_mask = all;
    sigdelset(&wait_mask, SIGCHLD);
    unsigned long long fed = 0;
    const int64_t begun = __blitz_now_ms();
    int ended = 0, alone = 0, late = 0;
    for (;;) {
        if (!ended) {
            siginfo_t si;
            memset(&si, 0, sizeof si);
            // WNOWAIT: it is seen to have ended and keeps its number.
            if (waitid(P_PID, (id_t)c, &si, WEXITED | WNOHANG | WNOWAIT) != 0) _exit(0);  // ends-process: the reaper with no status to give; the caller reads end of file
            if (si.si_pid == c) {
                ended = 1;
                __blitz_ended how = { si.si_code == CLD_EXITED ? 0 : late && si.si_status == SIGKILL ? 2 : 1, si.si_status };
                (void)__blitz_full_io(ctl, &how, sizeof how, 2);
                if (feed >= 0) { close(feed); feed = -1; }
            }
        }
        if (feed >= 0 && fed >= rq->text) { close(feed); feed = -1; }
        const int timed = rq->limit > 0 && !late && (!ended || (__blitz_group_limited(rq) && __blitz_group_left()));
        if (alone && !timed && (ended || feed < 0)) _exit(0);  // ends-process: the reaper, whose caller has read the end, or has itself ended
        fd_set r, w;
        FD_ZERO(&r);
        FD_ZERO(&w);
        if (!alone) FD_SET(ctl, &r);
        if (feed >= 0) FD_SET(feed, &w);
        int64_t left_ms = timed ? rq->limit - (__blitz_now_ms() - begun) : 0;
        if (timed && left_ms <= 0) {
            late = 1;
            (void)kill((rq->flags & __BLZ_START_GROUP) != 0 ? -c : c, SIGKILL);
            continue;
        }
        if (left_ms > 86400000) left_ms = 86400000;   // a day at a time: macOS refuses a wait of years
        const struct timespec nap = { (time_t)(left_ms / 1000), (long)(left_ms % 1000) * 1000000 };
        const int ready = pselect(2, &r, &w, NULL, timed ? &nap : NULL, &wait_mask);
        if (ready <= 0) continue;
        if (feed >= 0 && FD_ISSET(feed, &w)) {
            const size_t left = (size_t)(rq->text - fed);
            const ssize_t n = write(feed, text + fed, left < 65536 ? left : 65536);
            if (n > 0) fed += (unsigned long long)n;
            else if (n < 0 && errno != EAGAIN && errno != EINTR) { close(feed); feed = -1; }   // it reads no more
        }
        if (!alone && FD_ISSET(ctl, &r)) {
            unsigned char sig = 0;
            const ssize_t n = read(ctl, &sig, 1);
            if (n == 1) (void)kill((rq->flags & __BLZ_START_GROUP) != 0 ? -c : c, sig);
            else if (n == 0 || errno != EINTR) alone = 1;
        }
    }
}

// Start the program `rq` describes: its strings in `words`, its descriptors in
// `fds` (-1 for one not given). 0, with this process's end of the pair in *ctl
// and the reaper in *reaper; else the errno that stopped it.
__BLZ_FN int __blitz_launch(const __blitz_start_req* rq, char* words, const char* text, const int fds[4], int* ctl, pid_t* reaper) {
    const size_t n = (size_t)rq->nargs + rq->nenv + 2;
    char** v = (char**)mmap(NULL, n * sizeof(char*), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (v == MAP_FAILED) return ENOMEM;
    char** envp = v + rq->nargs + 1;
    char* p = words;
    for (unsigned int i = 0; i < rq->nargs; i++) { v[i] = p; p += strlen(p) + 1; }
    for (unsigned int i = 0; i < rq->nenv; i++) { envp[i] = p; p += strlen(p) + 1; }
    int sv[2], e = 0;
    if (__blitz_ctl_pair(sv) != 0) { e = errno; munmap(v, n * sizeof(char*)); return e; }
    // The caller waits for its reaper once it has read the end; one that may
    // stay after that is nobody's to wait for, so a child of a child.
    const int stays = __blitz_group_limited(rq);
    const pid_t r = fork();
    if (r == 0) {
        close(sv[0]);
        if (stays) {
            const pid_t again = fork();
            if (again < 0) { e = errno; (void)__blitz_full_io(sv[1], &e, sizeof e, 2); }
            if (again != 0) _exit(0);  // ends-process: the process between the caller and a reaper that stays after its wait
        }
        __blitz_reaper(rq, v, envp, text, fds, sv[1]);
    }
    if (r < 0) e = errno;
    close(sv[1]);
    munmap(v, n * sizeof(char*));
    if (r > 0 && __blitz_full_io(sv[0], &e, sizeof e, 0) != 0) e = ECHILD;
    if (e != 0) {
        close(sv[0]);
        if (r > 0) while (waitpid(r, NULL, 0) < 0 && errno == EINTR) {}
        return e;
    }
    if (stays) while (waitpid(r, NULL, 0) < 0 && errno == EINTR) {}
    *ctl = sv[0];
    *reaper = stays ? -1 : r;
    return 0;
}
#endif // BLZ_HAS_PROCESSES, not Windows

// ── Containment — the grant, held by the kernel (R73 §3.2–§3.4, C.2) ─
// The compiler computes what each entry point may touch from its certificate
// (src/grant.blz): the effects it performs, the subtrees its `path(...)` grants
// cover with the access their leaves need, whether it reaches the network or
// other programs. Codegen writes that grant as a static table
// (CodeGen_emit_contain_table) and the program installs it before the author's
// first line runs: `main` right after __blitz_start, a `test` block in the child
// the harness forks for it (__blitz_test_begin_in). From then on the KERNEL
// holds the program to it:
//
//   Landlock (filesystem, TCP bind/connect, abstract UNIX sockets and signals
//   leaving the program): every access right the running kernel's ABI knows
//   is handled, and only the grant's subtrees admit the rights their leaves
//   declare (__BLZ_FS_<leaf>). Grants resolve against the working directory at
//   startup; a write grant's directory is created first, and only that.
//   seccomp (system calls): an ALLOWLIST — the families the leaves the entry
//   reaches declare (__BLZ_SYS_<leaf>, beside each body), plus what every
//   process needs. io_uring and x32 numbers are never in it; `socket` only
//   under `net`; a new process never — a program that starts the programs its
//   `exec(...)` grants name asks a spawner forked before the allowlist, whose
//   processes run under a denylist instead (__blitz_spawner_start below). A
//   call outside it fails with ENOSYS rather than a signal, installed on every
//   thread (TSYNC).
//
// The layer that holds is a field, not a flag (R73 D2): it names what
// was installed — `landlock+seccomp`, `landlock`, `seccomp`, `none` — and the
// stop report and BLITZ_CONTAIN_REPORT print it. A kernel without Landlock
// (or without seccomp) is detected here, at startup, and recorded so.
//
// Two outcomes, R73 §3.4. A path outside the grant reached by a
// granted effect is a VALUE: the leaf's Error says the grant refused it and
// names the grant (__blitz_contain_judge). A leaf whose effect the grant does
// not hold at all is a DEFECT — the compiler proved it unreachable — and stops
// before the system call (__blitz_contain_need, which codegen emits at every
// call of an FFI leaf that performs an effect); the kernel's EACCES would have
// laundered it into a value.
//
// Built without the kernel half when -DBLITZ_UNCONTAINED is given (the
// non-vacuity row of test/api_test_contain.sh compiles the same C both ways),
// and on any platform that is not Linux — there the layer is `none` and the
// D3 stop still holds. Codegen-internal: emitted by the table and call
// lowerings, named by no Blitz source.
#if defined(__linux__) && !defined(__wasi__) && !defined(BLITZ_UNCONTAINED)
#define BLZ_HAS_CONTAINMENT 1
#endif

// Landlock's filesystem access rights (include/uapi/linux/landlock.h), spelled
// here so the runtime builds against any kernel's headers: the running kernel's
// ABI decides which of them it handles (__blitz_ll_known).
#define __BLZ_LL_EXECUTE      (1ULL << 0)
#define __BLZ_LL_WRITE_FILE   (1ULL << 1)
#define __BLZ_LL_READ_FILE    (1ULL << 2)
#define __BLZ_LL_READ_DIR     (1ULL << 3)
#define __BLZ_LL_REMOVE_DIR   (1ULL << 4)
#define __BLZ_LL_REMOVE_FILE  (1ULL << 5)
#define __BLZ_LL_MAKE_CHAR    (1ULL << 6)
#define __BLZ_LL_MAKE_DIR     (1ULL << 7)
#define __BLZ_LL_MAKE_REG     (1ULL << 8)
#define __BLZ_LL_MAKE_SOCK    (1ULL << 9)
#define __BLZ_LL_MAKE_FIFO    (1ULL << 10)
#define __BLZ_LL_MAKE_BLOCK   (1ULL << 11)
#define __BLZ_LL_MAKE_SYM     (1ULL << 12)
#define __BLZ_LL_REFER        (1ULL << 13)   // ABI 2
#define __BLZ_LL_TRUNCATE     (1ULL << 14)   // ABI 3
#define __BLZ_LL_IOCTL_DEV    (1ULL << 15)   // ABI 5
#define __BLZ_LL_RESOLVE_UNIX (1ULL << 16)   // ABI 9
// The rights a rule on a FILE (not a directory) may carry.
#define __BLZ_LL_FILE_RIGHTS  (__BLZ_LL_EXECUTE | __BLZ_LL_WRITE_FILE | __BLZ_LL_READ_FILE | __BLZ_LL_TRUNCATE | __BLZ_LL_IOCTL_DEV)
// The rights that create, remove or move an entry of a directory: a write
// grant's directory must exist to carry them, so the enforcer makes it.
#define __BLZ_LL_DIR_CHANGES  (__BLZ_LL_REMOVE_DIR | __BLZ_LL_REMOVE_FILE | __BLZ_LL_MAKE_DIR | __BLZ_LL_MAKE_REG | __BLZ_LL_REFER)
// What writing a file needs (R73 §3.2): open for writing and truncate.
#define __BLZ_LL_WRITE        (__BLZ_LL_WRITE_FILE | __BLZ_LL_TRUNCATE)
// What executing a file needs (R73 D5): execve opens the program — and
// the loader its file names — for reading and executing both.
#define __BLZ_LL_EXEC_RIGHTS  (__BLZ_LL_EXECUTE | __BLZ_LL_READ_FILE)
// What a program the entry starts may do beneath a `path(...)` grant of the file
// that starts it (R73 D5): every right a file grant can carry but
// executing and device ioctl. It is not Blitz, so no leaf of it declares what
// it needs; the printed grant says so (Grant_processes_line).
#define __BLZ_LL_CHILD_RIGHTS (__BLZ_LL_READ_FILE | __BLZ_LL_READ_DIR | __BLZ_LL_WRITE | __BLZ_LL_DIR_CHANGES | __BLZ_LL_MAKE_SYM)
// What a program's own C binding (`@extern`) that takes a `@path` may do beneath
// the grant covering its call. Its C is the program's, so no __BLZ_FS_<leaf> is
// declared beside it: its declaration says read or — marked `@writes(<param>)` —
// write (CodeGen_contain_fs_rights). Reading opens a file or lists a directory;
// writing is what a started program may do, which is not Blitz either.
#define __BLZ_LL_EXTERN_READ  (__BLZ_LL_READ_FILE | __BLZ_LL_READ_DIR)
#define __BLZ_LL_EXTERN_WRITE (__BLZ_LL_CHILD_RIGHTS)

// The system-call families a leaf declares beside its C body (__BLZ_SYS_<leaf>):
// named by what the leaf asks of the kernel, each mapped to its calls ONCE, in
// __blitz_sc_family. The allowlist of an entry point is the union over the
// leaves it reaches, plus what every process needs (__blitz_sc_family(0)).
#define __BLZ_SC_FILE_READ    (1ULL << 0)    // open a file by path and read it
#define __BLZ_SC_FILE_WRITE   (1ULL << 1)    // open a file by path and write it
#define __BLZ_SC_FILE_STAT    (1ULL << 2)    // a path's metadata
#define __BLZ_SC_FILE_CHANGE  (1ULL << 3)    // make, remove or rename a directory entry
#define __BLZ_SC_DIR_READ     (1ULL << 4)    // open a directory and list it
#define __BLZ_SC_PATH_RESOLVE (1ULL << 5)    // resolve a path to its canonical form
#define __BLZ_SC_STDIN        (1ULL << 6)    // read the standard input
#define __BLZ_SC_TTY          (1ULL << 7)    // ask whether a descriptor is a terminal (TCGETS)
#define __BLZ_SC_SLEEP        (1ULL << 8)    // sleep
#define __BLZ_SC_THREAD       (1ULL << 9)    // start, cancel and join a thread
#define __BLZ_SC_NET          (1ULL << 10)   // a TCP socket: make, bind, listen, accept, connect, send, receive
#define __BLZ_SC_NET_RESOLVE  (1ULL << 11)   // resolve a host name (the resolver's files and its DNS socket)
#define __BLZ_SC_PROC         (1ULL << 12)   // start another program, talk to it and wait for it
#define __BLZ_SC_CPUS         (1ULL << 13)   // ask which processors this process may run on
#define __BLZ_SC_NONE         0ULL           // a leaf that asks nothing beyond what every process does
// What a program's own C binding (`@extern`) asks of the kernel: its C is the
// program's, so no __BLZ_SYS_<binding> is declared beside it, and what it asks
// is read off its declaration — for each effect it performs, the families
// every runtime leaf performing that effect declares (__BLZ_SC_EFFECT_<effect>,
// one per Effect_kind; CodeGen_contain_families). `fs` alone is split by what
// the declaration says it does with a path, as its Landlock rights are
// (__BLZ_LL_EXTERN_*): `__BLZ_SC_EFFECT_fs` for a binding marked
// `@writes(<param>)`, the families of the fs leaves that write nothing
// (`__BLZ_SC_EFFECT_fs_READ`) otherwise. Each value is the union of its leaves'
// __BLZ_SYS_ — tools/lint_contain_leaves.sh derives it from std/'s
// declarations and fails when a value here differs, so a leaf whose families
// grow grows its effect's.
#define __BLZ_SC_EFFECT_net     (__BLZ_SC_NET | __BLZ_SC_NET_RESOLVE)
#define __BLZ_SC_EFFECT_sync    (__BLZ_SC_THREAD)
#define __BLZ_SC_EFFECT_time    (__BLZ_SC_SLEEP)
#define __BLZ_SC_EFFECT_rng     (__BLZ_SC_NONE)
#define __BLZ_SC_EFFECT_unsafe  (__BLZ_SC_NONE)
#define __BLZ_SC_EFFECT_proc    (__BLZ_SC_PROC)
#define __BLZ_SC_EFFECT_fs      (__BLZ_SC_FILE_READ | __BLZ_SC_FILE_WRITE | __BLZ_SC_FILE_STAT | __BLZ_SC_FILE_CHANGE | __BLZ_SC_DIR_READ | __BLZ_SC_PATH_RESOLVE)
#define __BLZ_SC_EFFECT_fs_READ (__BLZ_SC_FILE_READ | __BLZ_SC_FILE_STAT | __BLZ_SC_DIR_READ | __BLZ_SC_PATH_RESOLVE)
#define __BLZ_SC_EFFECT_env     (__BLZ_SC_CPUS)
#define __BLZ_SC_EFFECT_stdio   (__BLZ_SC_STDIN | __BLZ_SC_TTY)
// The two leaves whose C body is libc's own (std/io.blz's `exit` and `sleep`).
#define __BLZ_SYS_exit (__BLZ_SC_NONE)
#define __BLZ_SYS_sleep (__BLZ_SC_SLEEP)

typedef struct {
    const char* pattern;        // the `path(...)` pattern, as written
    const char* file;           // the file that declares it
    const char* dir;            // where the kernel's rule goes: the pattern up to its first `*`'s directory, or the path itself
    int exact;                  // 1: the pattern names one path, not a subtree
    unsigned long long rights;  // what the leaves it covers need (__BLZ_FS_<leaf> or an @extern's __BLZ_LL_EXTERN_*, OR-ed)
} __blitz_contain_path;

typedef struct __blitz_contain_grant_s {
    const char* entry;                  // `main`, or `test "<name>"`
    const char* file;                   // the file that declares it
    unsigned long long effects;         // bit i: Effect_kind(i) (src/effect_kinds.blz)
    int neffects;
    const char* const* effect_names;    // Effect_kind(i), by bit
    int fs, net, proc;                  // the effects the kernel layers read
    unsigned long long open_rights;     // on the whole filesystem: calls no `path(...)` covers (0 = none)
    int npaths;
    const __blitz_contain_path* paths;
    unsigned long long families;        // __BLZ_SC_* the leaves it reaches declare
    // Last, so a table written before R73 D5 (the bootstrap seed's)
    // reads as naming no program.
    int nexec;                          // the `exec(...)` grants covering the programs it starts
    const __blitz_contain_path* execs;  // each: pattern, file, where its rule goes, one program or a subtree
    // What starts those programs (__BLZ_SPAWNER, below), named only in the
    // table of a grant that starts any — so a program that starts none links
    // no spawner. NULL in a table an older compiler wrote: the program then
    // starts no program at all, held to its allowlist (it fails closed).
    int (*spawner)(const struct __blitz_contain_grant_s* g);
} __blitz_contain_grant;

// Every effect until a grant is installed: a program built before codegen
// emitted one (or a test harness's own process) is not narrowed by this check.
__BLZ_STATE unsigned long long __blitz_contain_effects __BLZ_INIT(~0ULL);
__BLZ_STATE const __blitz_contain_grant* __blitz_contain_g __BLZ_INIT(NULL);
__BLZ_STATE const char* __blitz_contain_layer __BLZ_INIT("none");
__BLZ_STATE const char* __blitz_contain_children __BLZ_INIT(NULL);  // the layer of the programs it starts, when it starts any
__BLZ_STATE int __blitz_contain_report_fd __BLZ_INIT(-1);           // BLITZ_CONTAIN_REPORT, opened by __blitz_start

// What the kernel holds for one `exec(...)` grant, read at install off the
// descriptor its rule attaches to (__blitz_ll_rule_at): a Landlock rule on a
// file is a rule on that file's inode — the file the name resolves to, under
// every name it has — and only the machine the program runs on knows which
// file that is. The containment report states it.
typedef struct {
    int held;                   // a rule attached: the path named something when the program started
    int dir;                    // the rule is on a directory (a subtree grant): names are path-walked, not counted
    unsigned long long names;   // a file's link count (st_nlink)
    int file_known;             // `file` was read (0: neither the descriptor nor realpath answered)
    char* file;                 // the path the descriptor resolves to; NULL when it is the name written
} __blitz_ll_fact;
__BLZ_STATE __blitz_ll_fact* __blitz_contain_exec_facts __BLZ_INIT(NULL);  // one per g->execs[i], once Landlock holds

// The effects of the bitmask `need` the installed grant lacks, spelled as
// `performs` lists them, into `out`.
__BLZ_FN void __blitz_contain_missing(unsigned long long need, char* out, size_t cap) {
    size_t k = 0;
    out[0] = '\0';
    const __blitz_contain_grant* g = __blitz_contain_g;
    for (int i = 0; i < 64; i++) {
        const unsigned long long bit = 1ULL << i;
        if ((need & bit) == 0 || (__blitz_contain_effects & bit) != 0) continue;
        const char* name = (g != NULL && i < g->neffects) ? g->effect_names[i] : "?";
        const int n = snprintf(out + k, cap - k, "%s%s", k > 0 ? ", " : "", name);
        if (n < 0 || (size_t)n >= cap - k) break;
        k += (size_t)n;
    }
}

// R73 §3.4, D3: a leaf whose effect the grant does not hold was proved
// unreachable by the compiler; reaching it is a defect of the compiler or of
// the code it trusted, so it stops — before the system call, through the one
// stop, naming the leaf, the effect and where the grant is printed.
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wattributes"  // static inline + noinline: see __blitz_bounds_abort
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_contain_stop_effect(unsigned long long need, const char* leaf) {
    char missing[256];
    __blitz_contain_missing(need, missing, sizeof missing);
    const __blitz_contain_grant* g = __blitz_contain_g;
    __blitz_stopf("containment: %s \xE2\x80\x94 the grant of %s has no '%s' (see blz doc %s; kernel containment: %s)",
                  leaf, g != NULL ? g->entry : "main", missing, g != NULL ? g->file : "", __blitz_contain_layer);
}
#pragma GCC diagnostic pop
__BLZ_FN void __blitz_contain_need(unsigned long long need, const char* leaf) {
    if (__builtin_expect((__blitz_contain_effects & need) != need, 0)) __blitz_contain_stop_effect(need, leaf);
}

// ── The value half: a path the kernel refused, named as the grant's refusal ──
// Landlock answers EACCES, and so does a file's own mode. The two are told
// apart by the grant: a path that lies inside a subtree whose rule carries the
// rights the call needs was refused by its mode (strerror says so); one that
// does not was refused by the grant, and the Error names the grant. Lexical,
// against the working directory at startup — the directory every grant
// resolves against. A symlink inside a subtree that leads out of it reads as
// the mode's refusal; C.3's openat2(RESOLVE_BENEATH) is what closes that.
typedef struct { char* abs; size_t len; unsigned long long rights; } __blitz_contain_rule;
__BLZ_STATE __blitz_contain_rule* __blitz_contain_rules __BLZ_INIT(NULL);
__BLZ_STATE int __blitz_contain_nrules __BLZ_INIT(0);
__BLZ_STATE int __blitz_contain_fs __BLZ_INIT(0);                   // the Landlock layer holds files
__BLZ_STATE char* __blitz_contain_cwd __BLZ_INIT(NULL);             // the working directory at startup
__BLZ_STATE char* __blitz_contain_why __BLZ_INIT(NULL);             // "outside this program's grant (allow fs path(...) in f.blz)"

// The absolute, lexically normal form of `p` (`.`, `..` and `//` resolved), in
// a buffer of the caller's of `cap` bytes; 0 when it does not fit.
__BLZ_FN int __blitz_contain_normal(const char* p, size_t plen, char* out, size_t cap) {
    size_t k = 0;
    if (plen == 0 || p[0] != '/') {
        const char* cwd = __blitz_contain_cwd != NULL ? __blitz_contain_cwd : "/";
        const size_t cl = strlen(cwd);
        if (cl + 1 >= cap) return 0;
        memcpy(out, cwd, cl);
        k = cl;
    }
    size_t i = 0;
    while (i < plen) {
        while (i < plen && p[i] == '/') i++;
        size_t j = i;
        while (j < plen && p[j] != '/') j++;
        const size_t n = j - i;
        if (n == 0) break;
        if (n == 1 && p[i] == '.') { i = j; continue; }
        if (n == 2 && p[i] == '.' && p[i + 1] == '.') {
            while (k > 0 && out[k - 1] != '/') k--;
            if (k > 0) k--;
            i = j;
            continue;
        }
        if (k + 1 + n + 1 >= cap) return 0;
        if (k == 0 || out[k - 1] != '/') out[k++] = '/';
        memcpy(out + k, p + i, n);
        k += n;
        i = j;
    }
    if (k == 0) out[k++] = '/';
    out[k] = '\0';
    return 1;
}

// ── The reason a leaf refused, and the Error that says it ───────────────────
// A refusal — the leaf check's (below) or the kernel's (__blitz_contain_judge)
// — records its reason and the errno it left on this thread. A leaf that
// returns its own Error names it at once (__blitz_leaf_failure); a leaf whose
// caller builds the Error from File_openFailure leaves it there, and
// File_openFailure takes it while errno is still the one the refusal left.
// The cause is said where the refusal is made: neither errno nor the text tells
// a grant's refusal from a file's mode.
enum {
    __BLZ_CAUSE_GRANT = 1,   // outside what an `allow` line grants
    __BLZ_CAUSE_VALUE = 2,   // the value names nothing: a NUL byte, a program that is no absolute path
    __BLZ_CAUSE_OTHER = 3
};
__BLZ_STATE __thread const char* __blitz_leaf_why __BLZ_INIT(NULL);
__BLZ_STATE __thread int __blitz_leaf_errno __BLZ_INIT(0);
__BLZ_STATE __thread int __blitz_leaf_cause __BLZ_INIT(0);
__BLZ_FN int __blitz_leaf_refuse(const char* why, int cause, int err) {
    __blitz_leaf_why = why;
    __blitz_leaf_cause = cause;
    __blitz_leaf_errno = err;
    errno = err;
    return -1;
}
// The reason the failure just reported was refused for, or NULL when it was an
// ordinary failure; taken, so a later failure on this thread cannot read it.
// __blitz_leaf_cause still says why, until the next refusal.
__BLZ_FN const char* __blitz_leaf_reason_taken(void) {
    const char* why = __blitz_leaf_why;
    if (why == NULL || errno != __blitz_leaf_errno) return NULL;
    __blitz_leaf_why = NULL;
    return why;
}

// Did the grant refuse a call that needed `rights` on `path` and failed with
// the errno it left? Records the answer for File_openFailure, which reads the
// reason of the failure straight after its leaf returns; errno is kept.
__BLZ_FN const char* __blitz_contain_reason(void);
__BLZ_FN int __blitz_contain_judge(string path, unsigned long long rights, const char* where) {
    __blitz_live_s(path, where);
    const int err = errno;
    if (!__blitz_contain_fs || (err != EACCES && err != EXDEV)) { errno = err; return 0; }
    char buf[4096];
    if (!__blitz_contain_normal(BLZ_CSTR(path.data), (size_t)__BLZ_SLEN(path), buf, sizeof buf)) { errno = err; return 0; }
    const size_t bl = strlen(buf);
    for (int i = 0; i < __blitz_contain_nrules; i++) {
        const __blitz_contain_rule* r = &__blitz_contain_rules[i];
        if ((r->rights & rights) != rights) continue;
        const int root = r->len == 1 && r->abs[0] == '/';
        if (root || (bl >= r->len && memcmp(buf, r->abs, r->len) == 0 && (bl == r->len || buf[r->len] == '/'))) {
            errno = err;
            return 0;   // inside a subtree that admits it: the file's own mode refused it
        }
    }
    (void)__blitz_leaf_refuse(__blitz_contain_reason(), __BLZ_CAUSE_GRANT, err);
    return 1;
}

// What kind of failure the errno @e is, of a call on an open file or a stream.
// A call that is given a path to look up asks __blitz_path_kind: EINVAL says
// that an argument is invalid, and only there is the path one.
__BLZ_FN int __blitz_fs_kind(int e) {
    switch (e) {
    case ENOENT: return __BLZ_KIND_FsError_NotFound;
    case EEXIST: return __BLZ_KIND_FsError_AlreadyExists;
    case EACCES: case EPERM: case EROFS: return __BLZ_KIND_FsError_Denied;
    case EISDIR: case ENOTDIR: return __BLZ_KIND_FsError_WrongType;
    case ENAMETOOLONG:
#ifdef ELOOP
    case ELOOP:
#endif
        return __BLZ_KIND_FsError_InvalidPath;
    case ENOSPC: case EFBIG:
#ifdef EDQUOT
    case EDQUOT:
#endif
        return __BLZ_KIND_FsError_NoSpace;
    case EXDEV: return __BLZ_KIND_FsError_CrossDevice;
    case EPIPE: return __BLZ_KIND_FsError_BrokenPipe;
    default: return __BLZ_KIND_FsError_Other;
    }
}
__BLZ_FN int __blitz_path_kind(int e) {
    return e == EINVAL ? __BLZ_KIND_FsError_InvalidPath : __blitz_fs_kind(e);
}
// The failure of a call that names no path: the errno @e says its kind, and the
// text is a literal.
// EVIDENCE(errors-c-fail): errno chooses the kind
#define __blitz_fs_failure(e, s) ((__blitz_failure){ .kind = (uint16_t)__blitz_fs_kind(e), .text = String_lit(s) })
// The kind of a refusal whose reason was just taken (__blitz_leaf_reason_taken).
__BLZ_FN int __blitz_fs_refused_kind(void) {
    return __blitz_leaf_cause == __BLZ_CAUSE_GRANT ? __BLZ_KIND_FsError_OutsideGrant
         : __blitz_leaf_cause == __BLZ_CAUSE_VALUE ? __BLZ_KIND_FsError_InvalidPath : __BLZ_KIND_FsError_Other;
}

// The reason a refused call gives: static text built once at install, so a
// leaf whose Error must be static (L015) can return it.
__BLZ_FN const char* __blitz_contain_reason(void) {
    return __blitz_contain_why != NULL ? __blitz_contain_why : "outside this program's grant";
}

// The Error of a leaf the grant refused: `<verb> '<path>': outside this
// program's grant (allow fs path("data/*") in main.blz)`. A leaf's Error is
// static (L015) — nothing frees it — so the text is allocated once per refusal
// and kept for the life of the process; a refusal is rare and its Error may
// outlive any arena. Where even that allocation fails, the reason alone.
// The value is shown byte for byte, a NUL as `\0`: the bytes that were judged.
__BLZ_FN string __blitz_leaf_denial(const char* verb, string value, const char* why, const char* where) {   // error-text: held for the life of the process
    __blitz_live_s(value, where);
    const int64_t vl = __BLZ_SLEN(value) > 0 && value.data != NULL ? __BLZ_SLEN(value) : 0;
    size_t n = strlen(verb) + strlen(why) + 6;
    for (int64_t i = 0; i < vl; i++) n += value.data[i] == 0 ? 2 : 1;
    char* s = (char*)malloc(n + 1);
    if (s == NULL) return String_from(why);
    size_t k = (size_t)snprintf(s, n + 1, "%s '", verb);
    for (int64_t i = 0; i < vl; i++) {
        if (value.data[i] == 0) { s[k++] = '\\'; s[k++] = '0'; }
        else s[k++] = (char)value.data[i];
    }
    k += (size_t)snprintf(s + k, n + 1 - k, "': %s", why);
    return (string){ .data = BLZ_BYTES(s), .tlen = __BLZ_TLEN(k, 0) };
}
__BLZ_FN __blitz_failure __blitz_contain_denial(const char* verb, string path, const char* where) {   // error-text: held for the life of the process
    return (__blitz_failure){ __BLZ_KIND_FsError_OutsideGrant, __blitz_leaf_denial(verb, path, __blitz_contain_reason(), where) };
}

// The Error of an operation the OS refused on a path it had already admitted:
// `cannot <verb> '<path>': <why>` — the shape std/'s File_opened and Dir_open
// build, so every I/O Error names the operation, the path and the reason.
// Held for the life of the process, as every leaf's Error is (L015); where
// even that allocation fails, the reason alone. The path is shown byte for
// byte, a NUL as `\0`.
__BLZ_FN __blitz_failure __blitz_io_refused(const char* verb, string path, int kind, const char* why, const char* where) {   // error-text: held for the life of the process
    __blitz_live_s(path, where);
    const int64_t vl = __BLZ_SLEN(path) > 0 && path.data != NULL ? __BLZ_SLEN(path) : 0;
    size_t n = strlen(verb) + strlen(why) + 12;
    for (int64_t i = 0; i < vl; i++) n += path.data[i] == 0 ? 2 : 1;
    char* s = (char*)malloc(n + 1);
    if (s == NULL) return (__blitz_failure){ (uint16_t)kind, String_from(why) };
    size_t k = (size_t)snprintf(s, n + 1, "cannot %s '", verb);
    for (int64_t i = 0; i < vl; i++) {
        if (path.data[i] == 0) { s[k++] = '\\'; s[k++] = '0'; }
        else s[k++] = (char)path.data[i];
    }
    k += (size_t)snprintf(s + k, n + 1 - k, "': %s", why);
    return (__blitz_failure){ (uint16_t)kind, (string){ .data = BLZ_BYTES(s), .tlen = __BLZ_TLEN(k, 0) } };
}
// The same with the reason the OS gave: @e is the errno the failing call
// left, read by the caller before anything else can change it; EIO when it
// left none (a short fwrite need not set errno, and "Success" is no reason).
// __blitz_lookup_failed is for a call that was given the path, and
// __blitz_io_failed for one on the file that such a call opened.
__BLZ_FN __blitz_failure __blitz_lookup_failed(const char* verb, string path, int e, const char* where) {   // error-text: held for the life of the process
    return __blitz_io_refused(verb, path, __blitz_path_kind(e != 0 ? e : EIO), strerror(e != 0 ? e : EIO), where);
}
__BLZ_FN __blitz_failure __blitz_io_failed(const char* verb, string path, int e, const char* where) {   // error-text: held for the life of the process
    return __blitz_io_refused(verb, path, __blitz_fs_kind(e != 0 ? e : EIO), strerror(e != 0 ? e : EIO), where);
}

// ── The leaf check — a path judged in the leaf, before its system call ──────
// (R73 §3.5, C.3.) Every std leaf whose declaration marks a parameter
// `@path` hands it to __blitz_leaf_path before anything reaches the kernel, on
// every platform and under whatever kernel layer is installed — or none
// (tools/lint_contain_leaves.sh holds every such leaf to it). The kernel layer
// underneath stays the boundary; this is what makes the printed grant exact,
// and what makes a denial the same on a platform that has no kernel layer.
//
// A path is exactly the bytes of its Blitz string. A string is length-
// delimited and a system call stops at the first NUL, so a path holding one
// would be judged as one string and opened as another: it
// is refused, as a value, in every program. The bytes are copied, terminated,
// into the leaf's own buffer, and that buffer is what the call is handed — what
// was judged is what is opened, a slice that ends before its storage's
// terminator included.
//
// The grant. A path must satisfy every `path(...)` grant on the call path (the
// chain the frames on the stack linked, __blitz_grants_top: each granted file
// whose code led here constrains what is done on its behalf), and is matched on
// its components AS RESOLVED, not as spelled — its lexical normal form
// (__blitz_path_normal), which is what the kernel resolves when no link is
// followed. A pattern that does not admit every path (`**`, `/**`) NARROWS the
// path to its directory — its components before the first one holding a `*`,
// or all but the last of a pattern with none — and the path must reach that
// directory as written, without a `..`, and never climb above it after, not
// even to come back (__blitz_path_admits). A path outside the grant is an
// Error that names the grant (R73 §3.4); a leaf whose effect the grant
// lacks altogether is the D3 stop, before this (__blitz_contain_need).
//
// Between the check and the use. A narrowed path is opened through its grant's
// directory, beneath it, through no link: the directory is opened, and the rest
// of the path is resolved from it with openat2(RESOLVE_BENEATH |
// RESOLVE_NO_SYMLINKS) on Linux 5.6 and later — detected at the first call —
// and elsewhere (an older kernel, macOS, WASI, a -DBLITZ_NO_OPENAT2 build) by
// a walk that opens one component at a time with O_NOFOLLOW from the
// directory's descriptor (__blitz_beneath_walk). The last component is opened,
// examined or changed relative to its directory's descriptor without following
// a link either. So neither a `..` nor a link — one swapped in after the check
// included — can take the leaf out of what was checked; a link beneath a
// narrowing grant is refused, even one that points back inside it, because its
// target's components were never matched. On Windows, where none of the *at
// calls exist, the check refuses the same paths and the call opens the path as
// written.
#if !defined(_WIN32)
#define BLZ_HAS_AT 1
#endif
// openat2's number is 437 on the architectures whose tables share it (x86-64,
// arm64, i386, arm); spelled here rather than through <sys/syscall.h>, whose
// thousands of SYS_ names every Blitz program would lose (T046, src/c_env.blz).
// Another architecture walks.
#if defined(__linux__) && !defined(__wasi__) && !defined(BLITZ_NO_OPENAT2) \
    && (defined(__x86_64__) || defined(__aarch64__) || defined(__i386__) || defined(__arm__))
#define __BLZ_NR_openat2 437
#define BLZ_HAS_OPENAT2 1
#endif
#ifdef O_PATH
#define __BLZ_DIR_OPEN (O_PATH | O_DIRECTORY)
#else
#define __BLZ_DIR_OPEN (O_RDONLY | O_DIRECTORY)
#endif

typedef struct {
    char buf[4096];        // the path's bytes, NUL-terminated
    const char* name;      // what the system call is handed: buf, or (narrowed) its last component beneath `fd`
    int narrowed;          // a grant narrows the path: resolved beneath its directory, through no link
    int slash;             // (narrowed) the path ends in `/`: it names a directory
    int dfd;               // (narrowed) the grant's directory
    int fd;                // (narrowed) the directory `name` is in: dfd itself, or one beneath it
    const __blitz_grant_table* table;   // (narrowed) the grant that narrows it: a refusal names it
} __blitz_at;
// What a leaf asks __blitz_leaf_path to resolve beneath a narrowing grant's
// directory: every component but the last (the call names the last), or
// nothing — the leaf walks the rest itself, making the grant's directory first
// when it is missing (Dir_create's `mkdir -p`).
#define __BLZ_AT_LAST  0
#define __BLZ_AT_WHOLE 1

#define __BLZ_WHY_NUL "the path holds a NUL byte, where a system call would stop reading it"

// The lexical normal form of s[0, n) into `out` (room for n + 2 bytes): its
// components with every empty one and `.` dropped and each `..` taking back
// the component before it — kept at the front of a relative path, dropped at
// the root of an absolute one. Its length. TC_path_normal (src/tc_effects.blz)
// is the same rule at compile time.
__BLZ_FN size_t __blitz_path_normal(const char* s, size_t n, char* out) {
    size_t k = 0;
    const int anchored = n > 0 && s[0] == '/';
    if (anchored) out[k++] = '/';
    const size_t base = k;
    size_t i = 0;
    while (i < n) {
        while (i < n && s[i] == '/') i++;
        size_t j = i;
        while (j < n && s[j] != '/') j++;
        const size_t len = j - i;
        if (len == 0) break;
        if (len == 1 && s[i] == '.') { i = j; continue; }
        if (len == 2 && s[i] == '.' && s[i + 1] == '.') {
            size_t st = k;
            while (st > base && out[st - 1] != '/') st--;
            const int last_up = k - st == 2 && out[st] == '.' && out[st + 1] == '.';
            if (k > base && !last_up) { k = st > base ? st - 1 : base; i = j; continue; }
            if (anchored) { i = j; continue; }
        }
        if (k > base) out[k++] = '/';
        memcpy(out + k, s + i, len);
        k += len;
        i = j;
    }
    out[k] = '\0';
    return k;
}

// Does the pattern `pn` (in normal form) admit the path `v` (its bytes as
// written) whose normal form is `vn`? 1 when it does, with *dcount the number of
// components of the directory it narrows the path to, or -1 when it admits
// every path (`**`, `/**`) and narrows nothing. TC_path_admits is the same rule
// at compile time; test/api_test_grant_matchers.sh pins the two agreeing.
__BLZ_FN int __blitz_path_admits(const char* pn, size_t pl, const char* v, size_t vl, const char* vn, size_t vnl, int* dcount) {
    if (!__blitz_glob_match(pn, (int64_t)pl, (const unsigned char*)vn, (int64_t)vnl)) return 0;
    if ((pl == 2 && memcmp(pn, "**", 2) == 0) || (pl == 3 && memcmp(pn, "/**", 3) == 0)) { *dcount = -1; return 1; }
    int npc = 0;
    int nd = -1;
    for (size_t i = 0; i < pl; ) {
        while (i < pl && pn[i] == '/') i++;
        if (i >= pl) break;
        size_t j = i;
        int star = 0;
        while (j < pl && pn[j] != '/') { if (pn[j] == '*') star = 1; j++; }
        if (star && nd < 0) nd = npc;
        npc++;
        i = j;
    }
    if (nd < 0) nd = npc > 0 ? npc - 1 : 0;
    size_t pi = 0;
    int k = 0;
    long depth = 0;
    for (size_t i = 0; i < vl; ) {
        while (i < vl && v[i] == '/') i++;
        if (i >= vl) break;
        size_t j = i;
        while (j < vl && v[j] != '/') j++;
        const size_t n = j - i;
        if (n == 1 && v[i] == '.') { i = j; continue; }
        if (k < nd) {
            while (pi < pl && pn[pi] == '/') pi++;
            size_t pj = pi;
            while (pj < pl && pn[pj] != '/') pj++;
            if (pj - pi != n || memcmp(pn + pi, v + i, n) != 0) return 0;   // the directory, reached as written
            pi = pj;
            k++;
        } else {
            depth += (n == 2 && v[i] == '.' && v[i + 1] == '.') ? -1 : 1;
            if (depth < 0) return 0;                                         // above it, even to come back
        }
        i = j;
    }
    if (k < nd) return 0;
    *dcount = nd;
    return 1;
}

// The reason a grant's refusal gives, built once per grant table and kept for
// the life of the process: `outside this program's grant (allow fs
// path("data/*") in main.blz)`, every pattern of the kind named.
#define __BLZ_WHY_OUTSIDE 0
#define __BLZ_WHY_LINK    1
#define __BLZ_WHY_HOST    2
#define __BLZ_WHY_EXEC    3   // a program: `allow proc exec(...)` (R73 D5)
typedef struct __blitz_why_node {
    const __blitz_grant_table* table;
    int what;
    const char* text;
    struct __blitz_why_node* next;
} __blitz_why_node;
__BLZ_STATE __blitz_why_node* __blitz_why_cache __BLZ_INIT(NULL);
__BLZ_FN const char* __blitz_leaf_reason(const __blitz_grant_table* t, int what) {
    for (const __blitz_why_node* n = __atomic_load_n(&__blitz_why_cache, __ATOMIC_ACQUIRE); n != NULL; n = n->next)
        if (n->table == t && n->what == what) return n->text;
    const int exec = what == __BLZ_WHY_EXEC;
    const char* kind = what == __BLZ_WHY_HOST ? "host" : exec ? "exec" : "path";
    const char* effect = what == __BLZ_WHY_HOST ? "net" : exec ? "proc" : "fs";
    const char* head = what == __BLZ_WHY_LINK    ? "a symbolic link, which this program's grant does not follow"
                                                 : "outside this program's grant";
    size_t need = strlen(head) + strlen(t->file) + 32;
    for (int i = 0; i < t->n; i++)
        if (strcmp(t->kinds[i], kind) == 0) need += strlen(t->patterns[i]) + 12;
    char* s = (char*)malloc(need);
    __blitz_why_node* node = (__blitz_why_node*)malloc(sizeof *node);
    if (s == NULL || node == NULL) { free(s); free(node); return head; }
    size_t k = (size_t)snprintf(s, need, "%s (allow %s ", head, effect);
    int first = 1;
    for (int i = 0; i < t->n; i++) {
        if (strcmp(t->kinds[i], kind) != 0) continue;
        k += (size_t)snprintf(s + k, need - k, "%s%s(\"%s\")", first ? "" : ", ", kind, t->patterns[i]);
        first = 0;
    }
    snprintf(s + k, need - k, " in %s)", t->file);
    node->table = t;
    node->what = what;
    node->text = s;
    node->next = __atomic_load_n(&__blitz_why_cache, __ATOMIC_ACQUIRE);
    while (!__atomic_compare_exchange_n(&__blitz_why_cache, &node->next, node, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {}
    return s;
}

#ifdef BLZ_HAS_AT
// The directory `rel` names beneath the directory `dfd`, resolved through no
// link and never above `dfd`, by a walk of one component at a time: each
// opened with O_NOFOLLOW relative to the one before, a `..` going back to the
// one before it (a `..` at `dfd` itself is EXDEV, as openat2 answers). A
// component that is a link is ELOOP. The result is `dfd` itself when `rel`
// names it; otherwise a descriptor the caller closes.
__BLZ_FN int __blitz_beneath_walk(int dfd, const char* rel) {
    size_t n = 1;
    for (const char* p = rel; *p != '\0'; p++) if (*p == '/') n++;
    int stack[n + 1];
    int top = 0;
    stack[0] = dfd;
    char comp[strlen(rel) + 1];
    const char* p = rel;
    int err = 0;
    while (*p != '\0') {
        while (*p == '/') p++;
        const char* e = p;
        while (*e != '\0' && *e != '/') e++;
        const size_t len = (size_t)(e - p);
        if (len == 0) break;
        if (len == 1 && p[0] == '.') { p = e; continue; }
        if (len == 2 && p[0] == '.' && p[1] == '.') {
            if (top == 0) { err = EXDEV; break; }
            close(stack[top--]);
            p = e;
            continue;
        }
        memcpy(comp, p, len);
        comp[len] = '\0';
        const int fd = openat(stack[top], comp, __BLZ_DIR_OPEN | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) {
            err = errno;
            struct stat st;
            if ((err == ENOTDIR || err == ELOOP) && fstatat(stack[top], comp, &st, AT_SYMLINK_NOFOLLOW) == 0 && S_ISLNK(st.st_mode)) err = ELOOP;
            break;
        }
        stack[++top] = fd;
        p = e;
    }
    if (err != 0) {
        while (top > 0) close(stack[top--]);
        errno = err;
        return -1;
    }
    return stack[top];
}

// The same, through openat2 where the kernel has it: one call, the kernel's
// own guarantee (RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS | RESOLVE_NO_MAGICLINKS).
// A kernel without it (ENOSYS — or EPERM from a filter that does not know the
// call) is remembered, and the walk answers from then on.
#ifdef BLZ_HAS_OPENAT2
__BLZ_STATE int __blitz_openat2_absent __BLZ_INIT(0);
#endif
__BLZ_FN int __blitz_beneath(int dfd, const char* rel) {
    const char* p = rel;
    while (*p == '/' || (p[0] == '.' && (p[1] == '/' || p[1] == '\0'))) p++;
    if (*p == '\0') return dfd;   // the directory itself
#ifdef BLZ_HAS_OPENAT2
    if (!__atomic_load_n(&__blitz_openat2_absent, __ATOMIC_RELAXED)) {
        struct { unsigned long long flags, mode, resolve; } how = {
            (unsigned long long)(O_PATH | O_DIRECTORY | O_CLOEXEC), 0,
            0x08 /* RESOLVE_BENEATH */ | 0x04 /* RESOLVE_NO_SYMLINKS */ | 0x02 /* RESOLVE_NO_MAGICLINKS */ };
        const long fd = syscall(__BLZ_NR_openat2, dfd, rel, &how, sizeof how);
        if (fd >= 0) return (int)fd;
        if (errno != ENOSYS && errno != EPERM) return -1;
        __atomic_store_n(&__blitz_openat2_absent, 1, __ATOMIC_RELAXED);
    }
#endif
    return __blitz_beneath_walk(dfd, rel);
}

// mkdir -p of `dir` as written: the grant's own directory, made by a leaf that
// creates directories (Dir_create) when it is missing — the kernel layer makes
// a write grant's directory at startup, and a build without it must not differ.
__BLZ_FN int __blitz_at_mkdirs(const char* dir) {
    char b[strlen(dir) + 1];
    memcpy(b, dir, sizeof b);
    for (size_t i = 1; i <= sizeof b - 1; i++) {
        if (b[i] != '/' && b[i] != '\0') continue;
        const char c = b[i];
        b[i] = '\0';
        if (mkdir(b, 0777) != 0 && errno != EEXIST) return -1;
        b[i] = c;
    }
    return 0;
}
#endif

// Record what a narrowed call's failure was: a link (ELOOP — the walk and
// openat2 refuse every one) or a `..` the kernel caught leaving the directory
// (EXDEV) is the grant's refusal and names it; anything else is the call's own.
// A call on the last component that answers ENOTDIR for a link (O_DIRECTORY
// with O_NOFOLLOW may) is asked again whether it was one (`last`).
__BLZ_FN int __blitz_at_failed(__blitz_at* at, int last) {
    int err = errno;
#ifdef BLZ_HAS_AT
    struct stat st;
    if (at->narrowed && last && err == ENOTDIR && fstatat(at->fd, at->name, &st, AT_SYMLINK_NOFOLLOW) == 0 && S_ISLNK(st.st_mode)) err = ELOOP;
#else
    (void)last;
#endif
    if (at->narrowed && err == ELOOP) return __blitz_leaf_refuse(__blitz_leaf_reason(at->table, __BLZ_WHY_LINK), __BLZ_CAUSE_GRANT, ELOOP);
    if (at->narrowed && err == EXDEV) return __blitz_leaf_refuse(__blitz_leaf_reason(at->table, __BLZ_WHY_OUTSIDE), __BLZ_CAUSE_GRANT, EACCES);
    errno = err;
    return -1;
}

// Open the directory of the narrowing pattern `pat` (its first `nd`
// components, in normal form) and resolve `at`'s path beneath it: `mode` says
// how far (__BLZ_AT_LAST / __BLZ_AT_WHOLE).
__BLZ_FN int __blitz_at_beneath(__blitz_at* at, const __blitz_grant_table* t, const char* pat, int nd, size_t len, int mode) {
#ifndef BLZ_HAS_AT
    (void)at; (void)t; (void)pat; (void)nd; (void)len; (void)mode;
    return 0;
#else
    const size_t pl = strlen(pat);
    char pn[pl + 2];
    const size_t pnl = __blitz_path_normal(pat, pl, pn);
    // The directory, as the pattern spells it: its first nd components, or the
    // root the path itself starts from.
    char dir[pnl + 2];
    size_t dl = 0;
    if (nd == 0) {
        dir[dl++] = at->buf[0] == '/' ? '/' : '.';
    } else {
        int seen = 0;
        size_t i = 0;
        if (pn[0] == '/') i = 1;
        while (i < pnl && seen < nd) {
            while (i < pnl && pn[i] != '/') i++;
            seen++;
            if (seen < nd) i++;
        }
        dl = i;
        memcpy(dir, pn, dl);
    }
    dir[dl] = '\0';
    // The rest of the path as written, after the components that reached it.
    char* rest = at->buf;
    {
        int seen = 0;
        size_t i = 0;
        while (i < len && seen < nd) {
            while (i < len && at->buf[i] == '/') i++;
            size_t j = i;
            while (j < len && at->buf[j] != '/') j++;
            if (!(j - i == 1 && at->buf[i] == '.')) seen++;
            i = j;
        }
        while (i < len && at->buf[i] == '/') i++;
        rest = at->buf + i;
    }
    int dfd = open(dir, __BLZ_DIR_OPEN | O_CLOEXEC);
    if (dfd < 0 && errno == ENOENT && mode == __BLZ_AT_WHOLE && __blitz_at_mkdirs(dir) == 0) dfd = open(dir, __BLZ_DIR_OPEN | O_CLOEXEC);
    if (dfd < 0) return -1;
    at->narrowed = 1;
    at->table = t;
    at->dfd = dfd;
    at->fd = dfd;
    at->slash = len > 0 && at->buf[len - 1] == '/';
    if (mode == __BLZ_AT_WHOLE) { at->name = rest; return 0; }
    // Split off the last component; a path that ends at `.` or `..`, or at the
    // directory itself, names a directory, and its last component is `.`.
    size_t rl = strlen(rest);
    while (rl > 0 && rest[rl - 1] == '/') rest[--rl] = '\0';
    char* slash = strrchr(rest, '/');
    char* last = slash != NULL ? slash + 1 : rest;
    const int dotted = last[0] == '\0' || strcmp(last, ".") == 0 || strcmp(last, "..") == 0;
    if (dotted) {
        at->name = ".";
    } else if (slash != NULL) {
        *slash = '\0';
        at->name = last;
    } else {
        at->name = last;
        rest = (char*)"";
    }
    if (rest[0] != '\0') {
        const int fd = __blitz_beneath(dfd, rest);
        if (fd < 0) {
            const int r = __blitz_at_failed(at, 0);
            const int e = errno;
            close(dfd);
            at->dfd = at->fd = -1;
            at->narrowed = 0;
            errno = e;
            return r;
        }
        at->fd = fd;
    }
    return 0;
#endif
}

// 0: the leaf may go on with `at`. -1: it may not — errno says why, and when
// the path was refused (not merely unusable) the reason is recorded
// (__blitz_leaf_failure, File_openFailure). The leaf releases `at` with
// __blitz_at_done once its call is made.
__BLZ_FN int __blitz_leaf_path(string path, __blitz_at* at, int mode, const char* where) {
    __blitz_live_s(path, where);
    __blitz_leaf_why = NULL;
    at->buf[0] = '\0';
    at->name = at->buf;
    at->narrowed = 0;
    at->slash = 0;
    at->dfd = at->fd = -1;
    at->table = NULL;
    const int64_t len = __BLZ_SLEN(path) > 0 && path.data != NULL ? __BLZ_SLEN(path) : 0;
    if (len > 0 && memchr(path.data, 0, (size_t)len) != NULL) return __blitz_leaf_refuse(__BLZ_WHY_NUL, __BLZ_CAUSE_VALUE, EINVAL);
    if (len >= (int64_t)sizeof at->buf) { errno = ENAMETOOLONG; return -1; }
    if (len > 0) memcpy(at->buf, path.data, (size_t)len);
    at->buf[len] = '\0';
    const __blitz_grant_node* top = *__blitz_grants_top();
    if (top == NULL) return 0;
    char vn[len + 2];
    const size_t vnl = __blitz_path_normal(at->buf, (size_t)len, vn);
    // Every table on the chain must admit the path. One whose admitting
    // pattern narrows nothing asks nothing more; of the others, the path is
    // opened beneath the SHALLOWEST directory any of them narrows it to, so
    // nothing beneath it is reached through a link any of them refuses.
    const __blitz_grant_table* nt = NULL;
    const char* npat = NULL;
    int ndepth = 0;
    for (const __blitz_grant_node* n = top; n != NULL; n = n->next) {
        const __blitz_grant_table* t = n->table;
        int has = 0, ok = 0, free_ = 0, td = -1;
        const char* tp = NULL;
        for (int i = 0; i < t->n; i++) {
            if (strcmp(t->kinds[i], "path") != 0) continue;
            has = 1;
            const char* pat = t->patterns[i];
            const size_t pl = strlen(pat);
            char pn[pl + 2];
            const size_t pnl = __blitz_path_normal(pat, pl, pn);
            int d = 0;
            if (!__blitz_path_admits(pn, pnl, at->buf, (size_t)len, vn, vnl, &d)) continue;
            ok = 1;
            if (d < 0) free_ = 1;
            else if (tp == NULL || d < td) { td = d; tp = pat; }
        }
        if (has && !ok) return __blitz_leaf_refuse(__blitz_leaf_reason(t, __BLZ_WHY_OUTSIDE), __BLZ_CAUSE_GRANT, EACCES);
        if (has && !free_ && tp != NULL && (npat == NULL || td < ndepth)) { npat = tp; nt = t; ndepth = td; }
    }
    if (npat == NULL) return 0;
    return __blitz_at_beneath(at, nt, npat, ndepth, (size_t)len, mode);
}
__BLZ_FN void __blitz_at_done(__blitz_at* at) {
#ifdef BLZ_HAS_AT
    if (!at->narrowed) return;
    const int e = errno;
    if (at->fd >= 0 && at->fd != at->dfd) close(at->fd);
    if (at->dfd >= 0) close(at->dfd);
    at->fd = at->dfd = -1;
    errno = e;
#else
    (void)at;
#endif
}

// The failure of a leaf whose host did not get through: the refusal, naming the
// host and its reason, or the leaf's own `plain` text (a literal) for one that
// was merely unusable, which has no errno to tell (a path's is
// __blitz_path_failure).
__BLZ_FN __blitz_failure __blitz_leaf_failure(const char* verb, string host, const char* plain, const char* where) {   // error-text: held for the life of the process
    const char* why = __blitz_leaf_reason_taken();
    if (why == NULL) return (__blitz_failure){ __BLZ_KIND_NetError_InvalidAddress, String_from(plain) };
    return (__blitz_failure){ __blitz_leaf_cause == __BLZ_CAUSE_GRANT ? __BLZ_KIND_NetError_OutsideGrant : __BLZ_KIND_NetError_InvalidAddress, __blitz_leaf_denial(verb, host, why, where) };
}
// The Error of a PATH leaf whose path did not get through: the grant's
// refusal when there was one, else what the OS said of the path —
// `cannot <verb> '<path>': <strerror>`, never a text that names neither.
__BLZ_FN __blitz_failure __blitz_path_failure(const char* verb, string path, const char* where) {   // error-text: held for the life of the process
    const int e = errno;
    const char* why = __blitz_leaf_reason_taken();
    if (why == NULL) return __blitz_lookup_failed(verb, path, e, where);
    return (__blitz_failure){ (uint16_t)__blitz_fs_refused_kind(), __blitz_leaf_denial(verb, path, why, where) };
}
// The same for a path leaf whose system call failed after the check admitted
// the path: the kernel layer's refusal is asked about first
// (__blitz_contain_judge, with the rights the call needed), so a refusal from
// either names the grant; the call's own errno is kept across the asking.
__BLZ_FN __blitz_failure __blitz_leaf_failed(const char* verb, string path, unsigned long long rights, const char* where) {   // error-text: held for the life of the process
    const int e = errno;
    if (__blitz_leaf_why == NULL) (void)__blitz_contain_judge(path, rights, where);
    errno = e;
    return __blitz_path_failure(verb, path, where);
}

// The calls a leaf makes on a judged path. Where nothing narrows it they are
// the calls the path was always handed, on its own bytes; where a grant
// narrows it they act on its last component relative to the directory it was
// resolved to, following no link — a link there is refused as the grant's,
// and only remove and rename, which act on the entry itself and never go
// through it, take one as they find it.
__BLZ_FN FILE* __blitz_at_fopen(__blitz_at* at, int flags, const char* how) {
#ifdef BLZ_HAS_AT
    if (at->narrowed) {
        const int fd = openat(at->fd, at->name, flags | O_NOFOLLOW | O_CLOEXEC | (at->slash ? O_DIRECTORY : 0), 0666);
        if (fd < 0) { (void)__blitz_at_failed(at, 1); return NULL; }
        FILE* f = fdopen(fd, how);
        if (f == NULL) { const int e = errno; close(fd); errno = e; }
        return f;
    }
#endif
    (void)flags;
    return fopen(at->name, how);
}
__BLZ_FN int __blitz_at_open(__blitz_at* at, int flags, int mode) {
#ifdef BLZ_HAS_AT
    if (at->narrowed) {
        const int fd = openat(at->fd, at->name, flags | O_NOFOLLOW | O_CLOEXEC | (at->slash ? O_DIRECTORY : 0), mode);
        return fd < 0 ? __blitz_at_failed(at, 1) : fd;
    }
#endif
    return open(at->name, flags, mode);
}
__BLZ_FN int __blitz_at_stat(__blitz_at* at, struct stat* st) {
#ifdef BLZ_HAS_AT
    if (at->narrowed) {
        if (fstatat(at->fd, at->name, st, AT_SYMLINK_NOFOLLOW) != 0) return __blitz_at_failed(at, 1);
        if (S_ISLNK(st->st_mode)) { errno = ELOOP; return __blitz_at_failed(at, 1); }
        if (at->slash && !S_ISDIR(st->st_mode)) { errno = ENOTDIR; return -1; }
        return 0;
    }
#endif
    return stat(at->name, st);
}
__BLZ_FN int __blitz_at_remove(__blitz_at* at) {
#ifdef BLZ_HAS_AT
    if (at->narrowed) {
        // remove(3): a file, else an empty directory.
        if (!at->slash && unlinkat(at->fd, at->name, 0) == 0) return 0;
        const int e = at->slash ? EISDIR : errno;
        if (e != EISDIR && e != EPERM) { errno = e; return __blitz_at_failed(at, 0); }
        if (unlinkat(at->fd, at->name, AT_REMOVEDIR) == 0) return 0;
        if (errno == ENOTDIR && !at->slash) errno = e;
        return __blitz_at_failed(at, 0);
    }
#endif
    return remove(at->name);
}
__BLZ_FN int __blitz_at_rename(__blitz_at* from, __blitz_at* to) {
#ifdef BLZ_HAS_AT
    if (from->narrowed || to->narrowed)
        return renameat(from->narrowed ? from->fd : AT_FDCWD, from->name, to->narrowed ? to->fd : AT_FDCWD, to->name);
#endif
    return rename(from->name, to->name);
}
#ifndef _WIN32   // File_link has CreateHardLink there, whose reason is not in errno
__BLZ_FN int __blitz_at_link(__blitz_at* from, __blitz_at* to) {
#ifdef BLZ_HAS_AT
    // linkat by name, 0 for its flags: a symlink is linked itself, never
    // followed, so the file linked is the one the path that was judged names.
    return linkat(from->narrowed ? from->fd : AT_FDCWD, from->name, to->narrowed ? to->fd : AT_FDCWD, to->name, 0);
#else
    return link(from->name, to->name);
#endif
}
#endif
__BLZ_FN DIR* __blitz_at_opendir(__blitz_at* at) {
#ifdef BLZ_HAS_AT
    if (at->narrowed) {
        const int fd = openat(at->fd, at->name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) { (void)__blitz_at_failed(at, 1); return NULL; }
        DIR* d = fdopendir(fd);
        if (d == NULL) { const int e = errno; close(fd); errno = e; }
        return d;
    }
#endif
    return opendir(at->name);
}

#ifdef BLZ_HAS_CONTAINMENT
// ── Landlock ────────────────────────────────────────────────────────────────
struct __blitz_ll_ruleset_attr { unsigned long long fs, net, scoped; };
struct __blitz_ll_path_beneath { unsigned long long allowed; int parent_fd; } __attribute__((packed));
#define __BLZ_LL_NET_BIND_TCP     (1ULL << 0)   // ABI 4
#define __BLZ_LL_NET_CONNECT_TCP  (1ULL << 1)
#define __BLZ_LL_SCOPE_ABSTRACT_UNIX (1ULL << 0) // ABI 6
#define __BLZ_LL_SCOPE_SIGNAL     (1ULL << 1)
#define __BLZ_LL_RESTRICT_TSYNC   (1U << 3)      // ABI 8

// Every filesystem right the running kernel's ABI knows: what it handles —
// denies unless a rule admits it (R73 §3.2: handling only
// ABI 1's thirteen let a truncate() outside the grant through on ABI 10).
__BLZ_FN unsigned long long __blitz_ll_known(long abi) {
    unsigned long long r = (1ULL << 13) - 1;
    if (abi >= 2) r |= __BLZ_LL_REFER;
    if (abi >= 3) r |= __BLZ_LL_TRUNCATE;
    if (abi >= 5) r |= __BLZ_LL_IOCTL_DEV;
    if (abi >= 9) r |= __BLZ_LL_RESOLVE_UNIX;
    return r;
}

// mkdir -p of `dir`: a write grant's directory, made before the ruleset is
// enforced (R73 §3.2) — the program has declared the right to create
// under it, and a rule needs something to be attached to. Only the prefix.
__BLZ_FN void __blitz_contain_mkdirs(const char* dir) {
    char buf[4096];
    const size_t n = strlen(dir);
    if (n == 0 || n >= sizeof buf) return;
    memcpy(buf, dir, n + 1);
    for (size_t i = 1; i <= n; i++) {
        if (buf[i] != '/' && buf[i] != '\0') continue;
        const char c = buf[i];
        buf[i] = '\0';
        if (mkdir(buf, 0777) != 0 && errno != EEXIST) return;
        buf[i] = c;
    }
}

// Keep the rule `abs` (rights `rights`) for __blitz_contain_judge.
__BLZ_FN void __blitz_contain_keep(const char* path, unsigned long long rights) {
    char buf[4096];
    if (!__blitz_contain_normal(path, strlen(path), buf, sizeof buf)) return;
    __blitz_contain_rule* grown = (__blitz_contain_rule*)realloc(__blitz_contain_rules, sizeof(__blitz_contain_rule) * (size_t)(__blitz_contain_nrules + 1));
    if (grown == NULL) return;
    __blitz_contain_rules = grown;
    char* abs = strdup(buf);
    if (abs == NULL) return;
    grown[__blitz_contain_nrules].abs = abs;
    grown[__blitz_contain_nrules].len = strlen(abs);
    grown[__blitz_contain_nrules].rights = rights;
    __blitz_contain_nrules++;
}

// Admit `rights` beneath `path`. A path that does not exist admits nothing, and
// is not an error: there is nothing there to read, and a write grant's
// directory was made before this. A rule on a file carries a file's rights.
// -1 (errno set) when the kernel refused the rule. With `fact`, what the rule
// was attached to, read off the same descriptor: the stated file is the
// admitted one by construction.
__BLZ_FN int __blitz_ll_rule_at(int rs, const char* path, unsigned long long rights, __blitz_ll_fact* fact) {
    if (rights == 0) return 0;
    const int fd = open(path, O_PATH | O_CLOEXEC);
    if (fd < 0) return 0;
    struct stat st;
    const int stated = fstat(fd, &st) == 0;
    if (stated && !S_ISDIR(st.st_mode)) rights &= __BLZ_LL_FILE_RIGHTS;
    if (rights == 0) { close(fd); return 0; }
    struct __blitz_ll_path_beneath pb = { rights, fd };
    const long r = syscall(__NR_landlock_add_rule, rs, 1 /* LANDLOCK_RULE_PATH_BENEATH */, &pb, 0);
    const int e = errno;
    if (r == 0 && fact != NULL) {
        fact->held = 1;
        fact->dir = stated && S_ISDIR(st.st_mode);
        fact->names = stated ? (unsigned long long)st.st_nlink : 0;
        // The descriptor's own path names the file the rule is on; realpath
        // answers where /proc is not mounted.
        char at[64], buf[4096];
        snprintf(at, sizeof at, "/proc/self/fd/%d", fd);
        const ssize_t n = readlink(at, buf, sizeof buf - 1);
        if (n > 0) buf[n] = '\0';
        fact->file_known = n > 0 || realpath(path, buf) != NULL;
        if (fact->file_known && strcmp(buf, path) != 0) {
            fact->file = strdup(buf);
            if (fact->file == NULL) fact->file_known = 0;
        }
    }
    close(fd);
    if (r < 0) { errno = e; return -1; }
    __blitz_contain_keep(path, rights);
    return 0;
}
__BLZ_FN int __blitz_ll_rule(int rs, const char* path, unsigned long long rights) {
    return __blitz_ll_rule_at(rs, path, rights, NULL);
}

// The directory a one-file grant's file is created in: its text up to the last
// `/`, or `.`.
__BLZ_FN void __blitz_contain_parent(const char* path, char* out, size_t cap) {
    const char* slash = strrchr(path, '/');
    if (slash == NULL) { snprintf(out, cap, "."); return; }
    if (slash == path) { snprintf(out, cap, "/"); return; }
    snprintf(out, cap, "%.*s", (int)(slash - path), path);
}

// The loader the ELF file at `path` names (its PT_INTERP), into out: 1, or 0
// for a file that names none (a static program, a script, not ELF64). Read off
// the file rather than assumed, so a program built against another loader is
// admitted the one it asks for.
__BLZ_FN int __blitz_elf_interp(const char* path, char* out, size_t cap) {
    const int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    unsigned char eh[64];
    int found = 0;
    if (pread(fd, eh, sizeof eh, 0) == (ssize_t)sizeof eh && memcmp(eh, "\x7f" "ELF", 4) == 0 && eh[4] == 2 /* ELFCLASS64 */) {
        uint64_t phoff;
        uint16_t phentsize, phnum;
        memcpy(&phoff, eh + 32, 8);
        memcpy(&phentsize, eh + 54, 2);
        memcpy(&phnum, eh + 56, 2);
        for (uint16_t i = 0; i < phnum && phentsize >= 56; i++) {
            unsigned char ph[56];
            if (pread(fd, ph, sizeof ph, (off_t)(phoff + (uint64_t)i * phentsize)) != (ssize_t)sizeof ph) break;
            uint32_t type;
            memcpy(&type, ph, 4);
            if (type != 3 /* PT_INTERP */) continue;
            uint64_t off, size;
            memcpy(&off, ph + 8, 8);
            memcpy(&size, ph + 32, 8);
            if (size > 0 && size < cap && pread(fd, out, (size_t)size, (off_t)off) == (ssize_t)size) {
                out[size] = '\0';
                found = out[0] == '/';
            }
            break;
        }
    }
    close(fd);
    return found;
}

// Admit executing `path` and the loader it names (R73 §3.7: a program
// is exec'd with its loader, both opened to read and to execute). `fact`, when
// given, is what the program's own rule holds (__blitz_ll_rule_at).
__BLZ_FN int __blitz_ll_program(int rs, const char* path, unsigned long long handled, __blitz_ll_fact* fact) {
    if (__blitz_ll_rule_at(rs, path, __BLZ_LL_EXEC_RIGHTS & handled, fact) != 0) return -1;
    char interp[4096];
    if (__blitz_elf_interp(path, interp, sizeof interp) && __blitz_ll_rule(rs, interp, __BLZ_LL_EXEC_RIGHTS & handled) != 0) return -1;
    return 0;
}

// Install the grant's filesystem layer. 1 installed; a refusal the kernel
// gives mid-way stops the program — containment by default fails closed.
__BLZ_FN int __blitz_ll_install(const __blitz_contain_grant* g, long abi) {
    const unsigned long long handled = __blitz_ll_known(abi);
    struct __blitz_ll_ruleset_attr attr;
    memset(&attr, 0, sizeof attr);
    attr.fs = handled;
    // No `net`: the kernel refuses a TCP bind or connect (ABI 4), beside the
    // seccomp layer's refusal of the socket itself.
    if (abi >= 4 && !g->net) attr.net = __BLZ_LL_NET_BIND_TCP | __BLZ_LL_NET_CONNECT_TCP;
    if (abi >= 6) attr.scoped = __BLZ_LL_SCOPE_ABSTRACT_UNIX | __BLZ_LL_SCOPE_SIGNAL;
    const int rs = (int)syscall(__NR_landlock_create_ruleset, &attr, sizeof attr, 0);
    if (rs < 0) __blitz_stopf("containment: cannot install the grant of %s: landlock_create_ruleset: %s", g->entry, strerror(errno));
    if (g->open_rights != 0 && __blitz_ll_rule(rs, "/", g->open_rights & handled) != 0)
        __blitz_stopf("containment: cannot install the grant of %s: the whole filesystem: %s", g->entry, strerror(errno));
    // A leaf's runtime needs (R73 §3.1): resolving a host name reads
    // the resolver's own files, whatever the program's grant says of files.
    if (g->families & __BLZ_SC_NET_RESOLVE) {
        static const char* const resolver[] = { "/etc/hosts", "/etc/resolv.conf", "/etc/nsswitch.conf", "/etc/host.conf", "/etc/gai.conf", "/etc/services" };
        for (size_t i = 0; i < sizeof resolver / sizeof resolver[0]; i++) {
            if (__blitz_ll_rule(rs, resolver[i], __BLZ_LL_READ_FILE & handled) != 0)
                __blitz_stopf("containment: cannot install the grant of %s: %s: %s", g->entry, resolver[i], strerror(errno));
        }
    }
    // R73 D5: the programs the entry's `exec(...)` grants name, each
    // with the loader it names — a subtree pattern held at its directory, and
    // narrowed to the glob by the leaf (__blitz_leaf_exec). No shell is among
    // them unless a grant names it. This program's own loader is the
    // system's, the one a program in a subtree asks for too. The loader maps
    // libraries from the directories it searches and its cache: those are
    // read — never executed — by every program the entry starts, which may
    // also open the null device.
    if (g->nexec > 0) {
        // What each rule holds, for the containment report: the file a name
        // resolves to and every other name it has are admitted with it.
        __blitz_ll_fact* facts = (__blitz_ll_fact*)calloc((size_t)g->nexec, sizeof(__blitz_ll_fact));
        if (facts == NULL) __blitz_stopf("containment: cannot install the grant of %s: %s", g->entry, strerror(ENOMEM));
        for (int i = 0; i < g->nexec; i++) {
            const __blitz_contain_path* x = &g->execs[i];
            if ((x->exact ? __blitz_ll_program(rs, x->dir, handled, &facts[i]) : __blitz_ll_rule_at(rs, x->dir, __BLZ_LL_EXEC_RIGHTS & handled, &facts[i])) != 0)
                __blitz_stopf("containment: cannot install the grant of %s: exec(\"%s\"): %s", g->entry, x->pattern, strerror(errno));
        }
        __blitz_contain_exec_facts = facts;
        char interp[4096];
        if (__blitz_elf_interp("/proc/self/exe", interp, sizeof interp) && __blitz_ll_rule(rs, interp, __BLZ_LL_EXEC_RIGHTS & handled) != 0)
            __blitz_stopf("containment: cannot install the grant of %s: %s: %s", g->entry, interp, strerror(errno));
        static const char* const libs[] = { "/lib", "/lib64", "/usr/lib", "/usr/lib64", "/etc/ld.so.cache" };
        for (size_t i = 0; i < sizeof libs / sizeof libs[0]; i++) {
            if (__blitz_ll_rule(rs, libs[i], (__BLZ_LL_READ_FILE | __BLZ_LL_READ_DIR) & handled) != 0)
                __blitz_stopf("containment: cannot install the grant of %s: %s: %s", g->entry, libs[i], strerror(errno));
        }
        // The null device, which c.stdoutNull() opens to write:
        // reading it yields nothing and writing it keeps nothing.
        if (__blitz_ll_rule(rs, "/dev/null", (__BLZ_LL_READ_FILE | __BLZ_LL_WRITE) & handled) != 0)
            __blitz_stopf("containment: cannot install the grant of %s: /dev/null: %s", g->entry, strerror(errno));
    }
    for (int i = 0; i < g->npaths; i++) {
        const __blitz_contain_path* p = &g->paths[i];
        const unsigned long long rights = p->rights & handled;
        if (rights == 0) continue;
        int bad = 0;
        if (p->exact && (rights & __BLZ_LL_DIR_CHANGES) == 0) {
            // One path its leaves only read or write in place: its own rule.
            bad = __blitz_ll_rule(rs, p->dir, rights);
        } else if (p->exact) {
            // One path its leaves create, remove or move. A file made after
            // startup has no rule of its own — the kernel names what exists —
            // so the directory it lives in carries the path's rights, made if
            // missing like any write grant's directory (R73 §6; the
            // printed boundary says so, Grant_boundary). The leaf check is
            // what narrows that subtree to the one path.
            char parent[4096];
            __blitz_contain_parent(p->dir, parent, sizeof parent);
            __blitz_contain_mkdirs(parent);
            bad = __blitz_ll_rule(rs, parent, rights);
        } else {
            if ((rights & (__BLZ_LL_WRITE_FILE | __BLZ_LL_DIR_CHANGES)) != 0) __blitz_contain_mkdirs(p->dir);
            bad = __blitz_ll_rule(rs, p->dir, rights);
        }
        if (bad) __blitz_stopf("containment: cannot install the grant of %s: path(\"%s\"): %s", g->entry, p->pattern, strerror(errno));
    }
    // TSYNC (ABI 8) covers a thread started before the entry point, as seccomp's does.
    long r = abi >= 8 ? syscall(__NR_landlock_restrict_self, rs, __BLZ_LL_RESTRICT_TSYNC) : -1;
    if (r != 0) r = syscall(__NR_landlock_restrict_self, rs, 0);
    const int e = errno;
    close(rs);
    if (r != 0) __blitz_stopf("containment: cannot install the grant of %s: landlock_restrict_self: %s", g->entry, strerror(e));
    __blitz_contain_fs = 1;
    return 1;
}

// ── seccomp ─────────────────────────────────────────────────────────────────
struct __blitz_bpf { unsigned short code; unsigned char jt, jf; unsigned int k; };
struct __blitz_bpf_prog { unsigned short len; struct __blitz_bpf* filter; };
#define __BLZ_BPF_LD_W_ABS   0x20
#define __BLZ_BPF_JEQ_K      0x15
#define __BLZ_BPF_JGE_K      0x35
#define __BLZ_BPF_JSET_K     0x45
#define __BLZ_BPF_RET_K      0x06
#define __BLZ_SC_RET_ALLOW   0x7fff0000U
#define __BLZ_SC_RET_ERRNO   0x00050000U
#define __BLZ_SC_RET_TRAP    0x00030000U
#define __BLZ_SC_OFF_NR      0
#define __BLZ_SC_OFF_ARCH    4
#define __BLZ_SC_OFF_ARG(i)  (16 + 8 * (i))   // the low word, on a little-endian machine
#if defined(__x86_64__)
#define __BLZ_SC_ARCH        0xc000003eU      // AUDIT_ARCH_X86_64
#elif defined(__aarch64__)
#define __BLZ_SC_ARCH        0xc00000b7U      // AUDIT_ARCH_AARCH64
#endif
#define __BLZ_SC_NR_MAX      1024             // past every number either architecture assigns
#define __BLZ_SC_LIST_MAX    256              // more calls than every family together names
#define __BLZ_CLONE_THREAD   0x00010000U
#define __BLZ_TCGETS         0x5401U
#define __BLZ_TCGETS2        0x802c542aU      // what glibc's isatty asks since 2.42
#define __BLZ_FIONREAD       0x541bU          // the resolver: how large the answer waiting is

#define __BLZ_SC_ALLOW(set, nr) ((set)[(nr) / 8] |= (unsigned char)(1u << ((nr) % 8)))
#define __BLZ_BPF_JA         0x05

// Emit a search over the sorted numbers nrs[lo, hi) into f at *n. A number
// whose `what` is 0 returns ALLOW; any other number in the tree jumps to the
// block of its kind (a call judged on an argument, or refused with a chosen
// errno — its site and kind recorded in sites/kinds), and a number not in it
// jumps past the tree (its site recorded in outs); the caller patches both.
// A tree, not a chain, for what it costs at install: the kernel runs the
// filter once for every system-call number to cache the ones it always
// allows, and a chain of sixty comparisons run four hundred times was most of
// the enforcer's startup (C.2, measured). Long jumps are JA, whose offset has
// 32 bits; a conditional jump only ever skips the next instruction.
__BLZ_FN void __blitz_sc_tree(struct __blitz_bpf* f, int* n, const unsigned int* nrs, const unsigned char* what, int lo, int hi,
                                   int* outs, int* nouts, int* sites, unsigned char* kinds, int* nsites) {
    if (hi - lo <= 8) {
        // A leaf: each allowed number jumps to the leaf's one ALLOW, at its end.
        int jeqs[8];
        int nj = 0;
        for (int i = lo; i < hi; i++) {
            if (what[i] == 0) {
                jeqs[nj++] = *n;
                f[*n] = (struct __blitz_bpf){ __BLZ_BPF_JEQ_K, 0, 0, nrs[i] }; (*n)++;
            } else {
                f[*n] = (struct __blitz_bpf){ __BLZ_BPF_JEQ_K, 0, 1, nrs[i] }; (*n)++;
                sites[*nsites] = *n;
                kinds[(*nsites)++] = what[i];
                f[*n] = (struct __blitz_bpf){ __BLZ_BPF_JA, 0, 0, 0 }; (*n)++;
            }
        }
        outs[(*nouts)++] = *n;
        f[*n] = (struct __blitz_bpf){ __BLZ_BPF_JA, 0, 0, 0 }; (*n)++;
        for (int j = 0; j < nj; j++) f[jeqs[j]].jt = (unsigned char)(*n - jeqs[j] - 1);
        f[*n] = (struct __blitz_bpf){ __BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ALLOW }; (*n)++;
        return;
    }
    const int mid = lo + (hi - lo) / 2;
    f[*n] = (struct __blitz_bpf){ __BLZ_BPF_JGE_K, 0, 1, nrs[mid] }; (*n)++;
    const int right = *n;
    f[*n] = (struct __blitz_bpf){ __BLZ_BPF_JA, 0, 0, 0 }; (*n)++;
    __blitz_sc_tree(f, n, nrs, what, lo, mid, outs, nouts, sites, kinds, nsites);
    f[right].k = (unsigned int)(*n - right - 1);
    __blitz_sc_tree(f, n, nrs, what, mid, hi, outs, nouts, sites, kinds, nsites);
}

// The system calls of the families in `fam`, plus — always — what every
// process needs: memory, futexes, signals and their return, the clock (glibc
// reads it through the vDSO and falls back to the call), the descriptors the
// process already holds, exit. This is the one place a family is spelled as
// calls; a leaf declares families (__BLZ_SYS_<leaf>), never numbers. `clone`,
// `ioctl` and `socket` are judged on an argument and so are not here
// (__blitz_sc_install).
__BLZ_FN void __blitz_sc_family(unsigned long long fam, unsigned char* set) {
    // every process
    __BLZ_SC_ALLOW(set, __NR_read);
    __BLZ_SC_ALLOW(set, __NR_write);
    __BLZ_SC_ALLOW(set, __NR_readv);
    __BLZ_SC_ALLOW(set, __NR_writev);
    __BLZ_SC_ALLOW(set, __NR_close);
    __BLZ_SC_ALLOW(set, __NR_lseek);
    __BLZ_SC_ALLOW(set, __NR_fstat);
#ifdef __NR_newfstatat
    __BLZ_SC_ALLOW(set, __NR_newfstatat);    // glibc's fstat
#endif
#ifdef __NR_fstatat64
    __BLZ_SC_ALLOW(set, __NR_fstatat64);     // i386 counterpart of newfstatat
#endif
    __BLZ_SC_ALLOW(set, __NR_fcntl);
    __BLZ_SC_ALLOW(set, __NR_brk);
    __BLZ_SC_ALLOW(set, __NR_mmap);
    __BLZ_SC_ALLOW(set, __NR_munmap);
    __BLZ_SC_ALLOW(set, __NR_mremap);
    __BLZ_SC_ALLOW(set, __NR_mprotect);
    __BLZ_SC_ALLOW(set, __NR_madvise);
    __BLZ_SC_ALLOW(set, __NR_futex);
    __BLZ_SC_ALLOW(set, __NR_getrandom);     // malloc's tcache key; Crypto_os_random
    __BLZ_SC_ALLOW(set, __NR_rt_sigaction);
    __BLZ_SC_ALLOW(set, __NR_rt_sigprocmask);
    __BLZ_SC_ALLOW(set, __NR_rt_sigreturn);
    __BLZ_SC_ALLOW(set, __NR_sigaltstack);
    __BLZ_SC_ALLOW(set, __NR_restart_syscall);
    __BLZ_SC_ALLOW(set, __NR_getpid);
    __BLZ_SC_ALLOW(set, __NR_gettid);
    __BLZ_SC_ALLOW(set, __NR_tgkill);        // raise(): a stop's abort, a signal re-raised
    __BLZ_SC_ALLOW(set, __NR_clock_gettime);
    __BLZ_SC_ALLOW(set, __NR_gettimeofday);
    __BLZ_SC_ALLOW(set, __NR_sched_yield);
    __BLZ_SC_ALLOW(set, __NR_exit);
    __BLZ_SC_ALLOW(set, __NR_exit_group);
#ifdef __NR_time
    __BLZ_SC_ALLOW(set, __NR_time);
#endif
    if (fam & (__BLZ_SC_FILE_READ | __BLZ_SC_FILE_WRITE | __BLZ_SC_DIR_READ)) {
        __BLZ_SC_ALLOW(set, __NR_openat);
#ifdef __NR_open
        __BLZ_SC_ALLOW(set, __NR_open);
#endif
        __BLZ_SC_ALLOW(set, __NR_pread64);
    }
    if (fam & (__BLZ_SC_FILE_READ | __BLZ_SC_FILE_WRITE | __BLZ_SC_FILE_STAT | __BLZ_SC_FILE_CHANGE | __BLZ_SC_DIR_READ | __BLZ_SC_PATH_RESOLVE)) {
        // Every leaf that takes a path: a path a grant narrows is resolved
        // beneath the grant's directory (the leaf check, R73 §3.5) —
        // the directory opened O_PATH, the rest through openat2, or a walk of
        // openat calls where the kernel lacks it.
        __BLZ_SC_ALLOW(set, __NR_openat);
#ifdef __NR_openat2
        __BLZ_SC_ALLOW(set, __NR_openat2);
#endif
    }
    if (fam & __BLZ_SC_FILE_WRITE) {
        __BLZ_SC_ALLOW(set, __NR_pwrite64);
        __BLZ_SC_ALLOW(set, __NR_ftruncate);
    }
    if (fam & (__BLZ_SC_FILE_STAT | __BLZ_SC_FILE_READ | __BLZ_SC_PATH_RESOLVE)) {
#ifdef __NR_stat
        __BLZ_SC_ALLOW(set, __NR_stat);
        __BLZ_SC_ALLOW(set, __NR_lstat);
#endif
        __BLZ_SC_ALLOW(set, __NR_statx);
    }
    if (fam & __BLZ_SC_PROC) {
        // The file that a program's path leads to (__blitz_leaf_exec): realpath.
        __BLZ_SC_ALLOW(set, __NR_readlinkat);
#ifdef __NR_readlink
        __BLZ_SC_ALLOW(set, __NR_readlink);
#endif
    }
    if (fam & (__BLZ_SC_FILE_STAT | __BLZ_SC_PROC)) {
        // Whether this process may execute a file: File_rawKind, and a script
        // whose interpreter could not be.
        __BLZ_SC_ALLOW(set, __NR_faccessat);
        __BLZ_SC_ALLOW(set, __NR_faccessat2);
    }
    if (fam & __BLZ_SC_FILE_CHANGE) {
        __BLZ_SC_ALLOW(set, __NR_unlinkat);
        __BLZ_SC_ALLOW(set, __NR_mkdirat);
#ifdef __NR_renameat
        __BLZ_SC_ALLOW(set, __NR_renameat);   // riscv64's table has renameat2 only
#endif
        __BLZ_SC_ALLOW(set, __NR_renameat2);
        __BLZ_SC_ALLOW(set, __NR_linkat);
#ifdef __NR_unlink
        __BLZ_SC_ALLOW(set, __NR_unlink);
        __BLZ_SC_ALLOW(set, __NR_rmdir);
        __BLZ_SC_ALLOW(set, __NR_mkdir);
        __BLZ_SC_ALLOW(set, __NR_rename);
#endif
    }
    if (fam & __BLZ_SC_DIR_READ) __BLZ_SC_ALLOW(set, __NR_getdents64);
    if (fam & __BLZ_SC_PATH_RESOLVE) {
        // realpath: the working directory, each component's link, and whether
        // a `..` climbs out of something that exists (faccessat2, F_OK).
        __BLZ_SC_ALLOW(set, __NR_getcwd);
        __BLZ_SC_ALLOW(set, __NR_readlinkat);
        __BLZ_SC_ALLOW(set, __NR_faccessat);
        __BLZ_SC_ALLOW(set, __NR_faccessat2);
#ifdef __NR_readlink
        __BLZ_SC_ALLOW(set, __NR_readlink);
        __BLZ_SC_ALLOW(set, __NR_access);
#endif
    }
    if (fam & __BLZ_SC_PROC) {
        // Start a program through the spawner (__blitz_spawner_launch): the
        // request with the streams it gets, the reply with the end of its
        // reaper's pair. The program never forks or executes one itself. Then
        // its pipes, the wait for whichever is ready, and the SIGPIPE of a pipe
        // that nobody reads any more.
        __BLZ_SC_ALLOW(set, __NR_sendto);
        __BLZ_SC_ALLOW(set, __NR_sendmsg);
        __BLZ_SC_ALLOW(set, __NR_recvmsg);
        __BLZ_SC_ALLOW(set, __NR_pipe2);
        __BLZ_SC_ALLOW(set, __NR_ppoll);
#ifdef __NR_poll
        __BLZ_SC_ALLOW(set, __NR_poll);
#endif
        __BLZ_SC_ALLOW(set, __NR_rt_sigpending);
        __BLZ_SC_ALLOW(set, __NR_rt_sigtimedwait);
        // Its folder and its input file, opened here and handed over.
        __BLZ_SC_ALLOW(set, __NR_openat);
        __BLZ_SC_ALLOW(set, __NR_openat2);
    }
    if (fam & __BLZ_SC_SLEEP) {
        __BLZ_SC_ALLOW(set, __NR_nanosleep);
        __BLZ_SC_ALLOW(set, __NR_clock_nanosleep);
    }
    if (fam & __BLZ_SC_CPUS) __BLZ_SC_ALLOW(set, __NR_sched_getaffinity);
    if (fam & __BLZ_SC_THREAD) {
        __BLZ_SC_ALLOW(set, __NR_set_robust_list);
        __BLZ_SC_ALLOW(set, __NR_rseq);
        __BLZ_SC_ALLOW(set, __NR_membarrier);
        __BLZ_SC_ALLOW(set, __NR_sched_getaffinity);
        __BLZ_SC_ALLOW(set, __NR_prlimit64);
    }
    if (fam & (__BLZ_SC_NET | __BLZ_SC_NET_RESOLVE)) {
        __BLZ_SC_ALLOW(set, __NR_bind);
        __BLZ_SC_ALLOW(set, __NR_listen);
#ifdef __NR_accept
        __BLZ_SC_ALLOW(set, __NR_accept);
#endif
        __BLZ_SC_ALLOW(set, __NR_accept4);
        __BLZ_SC_ALLOW(set, __NR_connect);
        __BLZ_SC_ALLOW(set, __NR_setsockopt);
        __BLZ_SC_ALLOW(set, __NR_getsockopt);
        __BLZ_SC_ALLOW(set, __NR_getsockname);
        __BLZ_SC_ALLOW(set, __NR_getpeername);
        __BLZ_SC_ALLOW(set, __NR_sendto);
        __BLZ_SC_ALLOW(set, __NR_recvfrom);
        __BLZ_SC_ALLOW(set, __NR_sendmsg);
        __BLZ_SC_ALLOW(set, __NR_recvmsg);
        __BLZ_SC_ALLOW(set, __NR_shutdown);
        __BLZ_SC_ALLOW(set, __NR_ppoll);
#ifdef __NR_poll
        __BLZ_SC_ALLOW(set, __NR_poll);
#endif
    }
    if (fam & __BLZ_SC_NET_RESOLVE) {
        // getaddrinfo: /etc/hosts, /etc/resolv.conf and nsswitch.conf through
        // the file family, and a UDP exchange with the name server.
        __BLZ_SC_ALLOW(set, __NR_openat);
#ifdef __NR_open
        __BLZ_SC_ALLOW(set, __NR_open);
#endif
        __BLZ_SC_ALLOW(set, __NR_sendmmsg);
        __BLZ_SC_ALLOW(set, __NR_recvmmsg);
        __BLZ_SC_ALLOW(set, __NR_uname);
        __BLZ_SC_ALLOW(set, __NR_statx);
    }
}

#ifdef BLITZ_CONTAIN_AUDIT
// The audit build (tools/contain_syscalls.sh): a call outside the allowlist
// traps instead of failing, and the handler records its number and answers
// ENOSYS exactly as the filter would — so the program runs as it does
// contained, and the run lists every call its leaves did not declare.
__BLZ_STATE int __blitz_contain_audit_fd __BLZ_INIT(-1);
__BLZ_FN void __blitz_contain_audit_put(unsigned long v) {
    char d[24];
    int n = 0;
    do { d[n++] = (char)('0' + (int)(v % 10)); v /= 10; } while (v != 0);
    char s[26];
    int k = 0;
    while (n > 0) s[k++] = d[--n];
    s[k++] = ' ';
    if (write(__blitz_contain_audit_fd, s, (size_t)k) < 0) return;
}
// The file BLITZ_CONTAIN_AUDIT names, opened before the filesystem closes.
__BLZ_FN void __blitz_contain_audit_init(void) {
    const char* audit = getenv("BLITZ_CONTAIN_AUDIT");
    if (audit == NULL || audit[0] == '\0' || __blitz_contain_audit_fd >= 0) return;
    __blitz_contain_audit_fd = open(audit, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
}
__BLZ_FN void __blitz_contain_audit_sigsys(int sig, siginfo_t* si, void* ucv);
__BLZ_FN void __blitz_contain_audit_arm(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = __blitz_contain_audit_sigsys;
    sa.sa_flags = SA_SIGINFO;
    sigemptyset(&sa.sa_mask);
    __BLZ_HANDLER("containment", SIGSYS, &sa, "a system call the grant does not declare would kill the audit run instead of being listed");
}
__BLZ_FN void __blitz_contain_audit_sigsys(int sig, siginfo_t* si, void* ucv) {
    (void)sig;
    if (__blitz_contain_audit_fd >= 0) {
        __blitz_contain_audit_put((unsigned long)getpid());
        __blitz_contain_audit_put((unsigned long)si->si_syscall);
        if (write(__blitz_contain_audit_fd, "\n", 1) < 0) {}
    }
#if defined(__x86_64__)
    ((ucontext_t*)ucv)->uc_mcontext.gregs[REG_RAX] = -ENOSYS;
#elif defined(__aarch64__)
    ((ucontext_t*)ucv)->uc_mcontext.regs[0] = (unsigned long)-ENOSYS;
#endif
}
#endif

// Install the allowlist. 1 installed; 0 when the kernel has no seccomp filter
// (the layer is then not there, and the field says so). A filter the kernel
// refuses for any other reason stops the program — it is this runtime's bug.
__BLZ_FN int __blitz_sc_install(const __blitz_contain_grant* g) {
#ifndef __BLZ_SC_ARCH
    (void)g;
    return 0;   // an architecture this filter does not know: no syscall layer
#else
    unsigned char set[__BLZ_SC_NR_MAX / 8];
    memset(set, 0, sizeof set);
    __blitz_sc_family(g->families, set);
    // Sized for the longest list the families can name: each listed number
    // costs at most three instructions (JEQ, JA to its block, and the leaf's
    // share of a JGE and its JA), plus the prefix and the blocks.
    struct __blitz_bpf f[3 * __BLZ_SC_LIST_MAX + 32];
    int n = 0;
#define __BLZ_BPF(c, t, fl, kk) do { f[n].code = (c); f[n].jt = (t); f[n].jf = (fl); f[n].k = (kk); n++; } while (0)
    unsigned int deny = __BLZ_SC_RET_ERRNO | ENOSYS;
#ifdef BLITZ_CONTAIN_AUDIT
    deny = __BLZ_SC_RET_TRAP;
#endif
    // Another architecture's numbers (a 32-bit call on a 64-bit kernel) and,
    // on x86-64, every number with the x32 bit set: refused before any number
    // is compared.
    __BLZ_BPF(__BLZ_BPF_LD_W_ABS, 0, 0, __BLZ_SC_OFF_ARCH);
    __BLZ_BPF(__BLZ_BPF_JEQ_K, 1, 0, __BLZ_SC_ARCH);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ERRNO | ENOSYS);
    __BLZ_BPF(__BLZ_BPF_LD_W_ABS, 0, 0, __BLZ_SC_OFF_NR);
#if defined(__x86_64__)
    __BLZ_BPF(__BLZ_BPF_JGE_K, 0, 1, 0x40000000U);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ERRNO | ENOSYS);
#endif
    // The calls judged on an argument, or refused with an errno chosen for
    // them, are numbers of the tree whose kind names their block below.
    enum { SC_CLONE = 1, SC_IOCTL, SC_ENOSYS, SC_EACCES, SC_KINDS };
    unsigned char what[__BLZ_SC_NR_MAX];
    memset(what, 0, sizeof what);
    // A socket only under `net` — no domain without it, AF_UNIX included,
    // which closes the D-Bus route on kernels below Landlock ABI 9.
    if (g->net && (g->families & (__BLZ_SC_NET | __BLZ_SC_NET_RESOLVE))) __BLZ_SC_ALLOW(set, __NR_socket);
    // A thread, never a process: clone with CLONE_THREAD, tested as a
    // bit. clone3 passes its flags in memory a filter cannot read, so it is
    // refused with ENOSYS and glibc falls back to clone (R73 §1.3).
    if (g->families & __BLZ_SC_THREAD) what[__NR_clone] = SC_CLONE;
    what[__NR_clone3] = SC_ENOSYS;
    // ioctl, judged on its request: isatty's (TCGETS, or TCGETS2) — the
    // terminal leaves ask it, and so does glibc's stdio of a stream it is about
    // to buffer (a file that turns out to be a character device, stdin) — and
    // the resolver's FIONREAD on its own DNS socket. Nothing else ioctl can ask.
    unsigned int asks[3];
    int nasks = 0;
    if (g->families & (__BLZ_SC_TTY | __BLZ_SC_FILE_READ | __BLZ_SC_FILE_WRITE | __BLZ_SC_STDIN)) {
        asks[nasks++] = __BLZ_TCGETS;
        asks[nasks++] = __BLZ_TCGETS2;
    }
    if (g->families & __BLZ_SC_NET_RESOLVE) asks[nasks++] = __BLZ_FIONREAD;
    if (nasks > 0) what[__NR_ioctl] = SC_IOCTL;
    // An open in a program whose leaves open no file — glibc's own: the time
    // zone file a gmtime reads once, the CPU count malloc reads when a thread
    // first needs an arena of its own. Each falls back when the open fails, so
    // it is answered EACCES, exactly as Landlock answers it where the call is
    // allowed, and the audit build does not report it. io_uring is refused by
    // the default, like every call no family names.
    if ((set[__NR_openat / 8] & (1u << (__NR_openat % 8))) == 0) {
        what[__NR_openat] = SC_EACCES;
#ifdef __NR_open
        what[__NR_open] = SC_EACCES;
#endif
    }
    unsigned int nrs[__BLZ_SC_LIST_MAX];
    unsigned char kind_of[__BLZ_SC_LIST_MAX];
    int count = 0;
    int listed = 0;
    for (unsigned int nr = 0; nr < __BLZ_SC_NR_MAX; nr++) {
        const int allowed = (set[nr / 8] & (1u << (nr % 8))) != 0;
        if (!allowed && what[nr] == 0) continue;
        if (listed == __BLZ_SC_LIST_MAX) __blitz_stopf("containment: the system-call allowlist of %s names more than %d calls", g->entry, __BLZ_SC_LIST_MAX);
        nrs[listed] = nr;
        kind_of[listed++] = allowed ? 0 : what[nr];
        if (allowed || what[nr] == SC_CLONE || what[nr] == SC_IOCTL) count++;
    }
    int outs[__BLZ_SC_LIST_MAX];
    int nouts = 0;
    int sites[__BLZ_SC_LIST_MAX];
    unsigned char kinds[__BLZ_SC_LIST_MAX];
    int nsites = 0;
    __blitz_sc_tree(f, &n, nrs, kind_of, 0, listed, outs, &nouts, sites, kinds, &nsites);
    // Not in the tree: refused.
    for (int o = 0; o < nouts; o++) f[outs[o]].k = (unsigned int)(n - outs[o] - 1);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, deny);
    // The blocks, each entered with its own number in A.
    int block[SC_KINDS];
    block[SC_CLONE] = n;
    __BLZ_BPF(__BLZ_BPF_LD_W_ABS, 0, 0, __BLZ_SC_OFF_ARG(0));
    __BLZ_BPF(__BLZ_BPF_JSET_K, 0, 1, __BLZ_CLONE_THREAD);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ALLOW);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, deny);
    block[SC_IOCTL] = n;
    __BLZ_BPF(__BLZ_BPF_LD_W_ABS, 0, 0, __BLZ_SC_OFF_ARG(1));
    for (int a = 0; a < nasks; a++) __BLZ_BPF(__BLZ_BPF_JEQ_K, (unsigned char)(nasks - a), 0, asks[a]);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, deny);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ALLOW);
    block[SC_ENOSYS] = n;
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ERRNO | ENOSYS);
    block[SC_EACCES] = n;
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ERRNO | EACCES);
    for (int i = 0; i < nsites; i++) f[sites[i]].k = (unsigned int)(block[kinds[i]] - sites[i] - 1);
#undef __BLZ_BPF
    struct __blitz_bpf_prog prog = { (unsigned short)n, f };
    if (syscall(__NR_seccomp, 1 /* SECCOMP_SET_MODE_FILTER */, 1 /* SECCOMP_FILTER_FLAG_TSYNC */, &prog) != 0) {
        if (errno == ENOSYS || errno == EINVAL) return 0;
        __blitz_stopf("containment: cannot install the system-call allowlist of %s: %s", g->entry, strerror(errno));
    }
    return count;
#endif
}

// The system-call layer of the programs a program starts — those its
// `exec(...)` grants name (R73 D5, second open point). A seccomp
// filter is inherited across fork and execve and can only be narrowed after,
// never widened or replaced: whatever the process that starts them installs,
// they run under. An allowlist would have to name what they call, which no
// grant states — gcc and its children call far more than any leaf of this
// runtime. So their filter is the DENYLIST of what the grant rules out for
// every process of the tree: another architecture's numbers and x32's,
// io_uring, and a socket of any domain without `net` (R73 §3.3's
// absences), named so (`landlock+seccomp-denylist`). It is installed in the
// spawner (below), never in the program itself, which keeps its allowlist.
// The number of calls it refuses; 0 when the kernel has no seccomp filter;
// -1 (errno set) when the kernel refused the filter.
__BLZ_FN int __blitz_sc_install_deny(const __blitz_contain_grant* g) {
#ifndef __BLZ_SC_ARCH
    (void)g;
    return 0;
#else
    struct __blitz_bpf f[24];
    int n = 0;
#define __BLZ_BPF(c, t, fl, kk) do { f[n].code = (c); f[n].jt = (t); f[n].jf = (fl); f[n].k = (kk); n++; } while (0)
    unsigned int deny = __BLZ_SC_RET_ERRNO | ENOSYS;
#ifdef BLITZ_CONTAIN_AUDIT
    deny = __BLZ_SC_RET_TRAP;
#endif
    __BLZ_BPF(__BLZ_BPF_LD_W_ABS, 0, 0, __BLZ_SC_OFF_ARCH);
    __BLZ_BPF(__BLZ_BPF_JEQ_K, 1, 0, __BLZ_SC_ARCH);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ERRNO | ENOSYS);
    __BLZ_BPF(__BLZ_BPF_LD_W_ABS, 0, 0, __BLZ_SC_OFF_NR);
#if defined(__x86_64__)
    __BLZ_BPF(__BLZ_BPF_JGE_K, 0, 1, 0x40000000U);
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ERRNO | ENOSYS);
#endif
    unsigned int refused[4];
    int nr = 0;
#ifdef __NR_io_uring_setup
    refused[nr++] = __NR_io_uring_setup;
    refused[nr++] = __NR_io_uring_enter;
    refused[nr++] = __NR_io_uring_register;
#endif
    if (!g->net) refused[nr++] = __NR_socket;
    for (int i = 0; i < nr; i++) {
        __BLZ_BPF(__BLZ_BPF_JEQ_K, 0, 1, refused[i]);
        __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, deny);
    }
    __BLZ_BPF(__BLZ_BPF_RET_K, 0, 0, __BLZ_SC_RET_ALLOW);
#undef __BLZ_BPF
    struct __blitz_bpf_prog prog = { (unsigned short)n, f };
    if (syscall(__NR_seccomp, 1 /* SECCOMP_SET_MODE_FILTER */, 1 /* SECCOMP_FILTER_FLAG_TSYNC */, &prog) != 0) {
        if (errno == ENOSYS || errno == EINVAL) return 0;
        return -1;
    }
    return nr;
#endif
}

// ── The spawner (R73 §3.7) ──────────────────────────────────────────
// A program that starts others keeps its own system calls on the allowlist its
// leaves declare — no fork, no execve — and still starts the programs its
// `exec(...)` grants name: at install, after Landlock and before the
// allowlist, it forks a SPAWNER, which installs the denylist and then starts
// each program on request, through the one launcher above. Process_rawStart sends
// the request over a socket pair with the descriptors the program gets; the
// spawner hands back this program's end of the reaper's pair, on which the
// reaper answers — so a wait never waits on the spawner, and threads that
// start programs at once wait on it only for the start.
// The spawner and every process below it run in this program's Landlock
// domain, under the denylist; they hold no descriptor of the program's but
// the standard three and what a request carries. It ends when the program
// does: its end of the socket reads end of file. Codegen-internal: started by
// __blitz_contain_install, named by no Blitz source.
__BLZ_STATE int __blitz_spawner_fd __BLZ_INIT(-1);                  // the program's end of the socket pair
__BLZ_STATE pthread_mutex_t __blitz_spawner_mu __BLZ_INIT(PTHREAD_MUTEX_INITIALIZER);

// One message of `n` bytes carrying the descriptors of `fds` that are not -1:
// 0, or -1 when the other end has gone.
__BLZ_FN int __blitz_send_fds(int sock, void* buf, size_t n, const int* fds, int nfds) {
    int give[4], k = 0;
    for (int i = 0; i < nfds; i++) if (fds[i] >= 0) give[k++] = fds[i];
    struct iovec iov = { buf, n };
    char ctl[CMSG_SPACE(sizeof give)];
    memset(ctl, 0, sizeof ctl);
    struct msghdr mh;
    memset(&mh, 0, sizeof mh);
    mh.msg_iov = &iov;
    mh.msg_iovlen = 1;
    if (k > 0) {
        mh.msg_control = ctl;
        mh.msg_controllen = CMSG_SPACE(sizeof(int) * (size_t)k);
        struct cmsghdr* cm = CMSG_FIRSTHDR(&mh);
        cm->cmsg_level = SOL_SOCKET;
        cm->cmsg_type = SCM_RIGHTS;
        cm->cmsg_len = CMSG_LEN(sizeof(int) * (size_t)k);
        memcpy(CMSG_DATA(cm), give, sizeof(int) * (size_t)k);
    }
    ssize_t r;
    do { r = sendmsg(sock, &mh, MSG_NOSIGNAL); } while (r < 0 && errno == EINTR);
    if (r <= 0) return -1;
    return __blitz_full_io(sock, (char*)buf + r, n - (size_t)r, 2);
}
// The other end's half: the bytes into `buf`, the descriptors into `got`, in
// the order they were given; *k is how many. -1 when the other end has gone.
__BLZ_FN int __blitz_recv_fds(int sock, void* buf, size_t n, int got[4], int* k) {
    struct iovec iov = { buf, n };
    char ctl[CMSG_SPACE(sizeof(int) * 4)];
    struct msghdr mh;
    memset(&mh, 0, sizeof mh);
    mh.msg_iov = &iov;
    mh.msg_iovlen = 1;
    mh.msg_control = ctl;
    mh.msg_controllen = sizeof ctl;
    *k = 0;
    ssize_t r;
    do { r = recvmsg(sock, &mh, MSG_CMSG_CLOEXEC); } while (r < 0 && errno == EINTR);
    if (r <= 0) return -1;
    for (struct cmsghdr* cm = CMSG_FIRSTHDR(&mh); cm != NULL; cm = CMSG_NXTHDR(&mh, cm)) {
        if (cm->cmsg_level != SOL_SOCKET || cm->cmsg_type != SCM_RIGHTS) continue;
        *k = (int)((cm->cmsg_len - CMSG_LEN(0)) / sizeof(int));
        memcpy(got, CMSG_DATA(cm), sizeof(int) * (size_t)*k);
    }
    return __blitz_full_io(sock, (char*)buf + r, n - (size_t)r, 0);
}

// The spawner's loop on its end of the socket pair, `sock`: one request with
// its descriptors, its strings and its text; one reply — an int, 0 or the errno
// that stopped the start, and on 0 the program's end of the reaper's pair.
__attribute__((noreturn)) __BLZ_FN void __blitz_spawner_serve(int sock) {
    for (;;) {
        __blitz_start_req rq;
        int got[4], k = 0;
        if (__blitz_recv_fds(sock, &rq, sizeof rq, got, &k) != 0) _exit(0);  // ends-process: the spawner, whose program has ended (its socket reads end of file)
        int fds[4] = { -1, -1, -1, -1 };
        for (int i = 0, j = 0; i < 4; i++) if ((rq.given & (1u << i)) != 0 && j < k) fds[i] = got[j++];
        const size_t n = (size_t)(rq.words + rq.text) + 1;
        char* blob = (char*)mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        int e = 0, ctl = -1;
        pid_t reaper = -1;
        if (blob == MAP_FAILED) {
            // No room for the request: read past it, and say so.
            char sink[512];
            for (unsigned long long left = rq.words + rq.text; left > 0; ) {
                const size_t step = left < sizeof sink ? (size_t)left : sizeof sink;
                if (__blitz_full_io(sock, sink, step, 0) != 0) _exit(0);  // ends-process: the spawner, whose program has ended
                left -= step;
            }
            e = ENOMEM;
        } else {
            if (__blitz_full_io(sock, blob, n - 1, 0) != 0) _exit(0);  // ends-process: the spawner, whose program has ended
            e = __blitz_launch(&rq, blob, blob + rq.words, fds, &ctl, &reaper);
            munmap(blob, n);
        }
        for (int i = 0; i < k; i++) close(got[i]);
        const int sent = __blitz_send_fds(sock, &e, sizeof e, &ctl, 1);
        if (ctl >= 0) close(ctl);
        if (sent != 0) _exit(0);  // ends-process: the spawner, whose program has ended
    }
}

// Start the spawner for the grant `g`: the number of calls its denylist
// refuses (0 when the kernel has no seccomp filter). A spawner that cannot be
// started stops the program — containment by default fails closed.
__BLZ_FN int __blitz_spawner_start(const __blitz_contain_grant* g) {
    int sv[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sv) != 0)
        __blitz_stopf("containment: cannot install the grant of %s: the spawner's socket pair: %s", g->entry, strerror(errno));
    const pid_t sp = fork();
    if (sp < 0) __blitz_stopf("containment: cannot install the grant of %s: the spawner: %s", g->entry, strerror(errno));
    if (sp == 0) {
        close(sv[0]);
        // Only the standard three and the socket: a descriptor of the
        // program's held here would outlive its close there (a test harness
        // reads its child's report pipe to end of file).
#ifdef __NR_close_range
        if (sv[1] > 3) (void)syscall(__NR_close_range, 3U, (unsigned)sv[1] - 1U, 0U);
        (void)syscall(__NR_close_range, (unsigned)sv[1] + 1U, ~0U, 0U);
#endif
        // It is in the program's group and dies of nothing sent there: a Ctrl-C
        // that the program catches (OS.catchInterrupt) leaves it able to start
        // others, and the end of its socket is what ends it. Blocked, not
        // ignored, so what it starts gets each signal as the program was given it.
        sigset_t all;
        sigfillset(&all);
        (void)sigprocmask(SIG_SETMASK, &all, NULL);
        // What the spawner answers: {0, errno} when its children could not be
        // left to the kernel to reap, else {1, the denylist's count or -errno}.
        int said[2] = { 1, 0 };
        // A reaper is reaped by the kernel; its status is the shell's, on its pipe.
        if (signal(SIGCHLD, SIG_IGN) == SIG_ERR) { said[0] = 0; said[1] = errno; }
        else {
            const int n = __blitz_sc_install_deny(g);
            said[1] = n < 0 ? -errno : n;
        }
        if (__blitz_full_io(sv[1], (void*)said, sizeof said, 2) != 0 || said[0] == 0 || said[1] < 0) _exit(1);  // ends-process: the spawner, which could not start — the program stops naming why
        __blitz_spawner_serve(sv[1]);
    }
    close(sv[1]);
    int said[2] = { 1, 0 };
    if (__blitz_full_io(sv[0], said, sizeof said, 0) != 0)
        __blitz_stopf("containment: cannot install the grant of %s: the spawner ended before it started", g->entry);
    if (said[0] == 0)
        __blitz_stopf("containment: cannot install the grant of %s: the spawner cannot leave its children to the kernel to reap "
                      "(SIGCHLD: %s), so every command it started would stay behind as a zombie", g->entry, strerror(said[1]));
    if (said[1] < 0)
        __blitz_stopf("containment: cannot install the system-call denylist of %s: %s", g->entry, strerror(-said[1]));
    __blitz_spawner_fd = sv[0];
    return said[1];
}

// __blitz_launch through the spawner: the same answers.
__BLZ_FN int __blitz_spawner_launch(__blitz_start_req* rq, char* words, const char* text, const int fds[4], int* ctl) {
    int e = 0, got[4], k = 0;
    __blitz_rt_lock(&__blitz_spawner_mu);
    const int ok = __blitz_send_fds(__blitz_spawner_fd, rq, sizeof *rq, fds, 4) == 0
        && __blitz_full_io(__blitz_spawner_fd, words, (size_t)rq->words, 2) == 0
        && __blitz_full_io(__blitz_spawner_fd, (void*)text, (size_t)rq->text, 2) == 0
        && __blitz_recv_fds(__blitz_spawner_fd, &e, sizeof e, got, &k) == 0;
    __blitz_rt_unlock(&__blitz_spawner_mu);
    if (!ok) return EPIPE;      // the spawner is gone
    if (e == 0 && k != 1) e = EPROTO;
    if (e == 0) *ctl = got[0];
    else for (int i = 0; i < k; i++) close(got[i]);
    return e;
}
#endif // BLZ_HAS_CONTAINMENT
// The spawner a grant table names (CodeGen_emit_contain_table): the one above
// where the kernel layer is built, none where it is not.
#ifdef BLZ_HAS_CONTAINMENT
#define __BLZ_SPAWNER __blitz_spawner_start
#else
#define __BLZ_SPAWNER NULL
#endif

// The grant's own words, built once at install: what a refused call's Error
// names (`allow fs path("data/*") in main.blz`).
__BLZ_FN void __blitz_contain_describe(const __blitz_contain_grant* g) {
    size_t need = 64;
    for (int i = 0; i < g->npaths; i++) need += strlen(g->paths[i].pattern) + strlen(g->paths[i].file) + 32;
    char* s = (char*)malloc(need);
    if (s == NULL) return;
    size_t k = (size_t)snprintf(s, need, "outside this program's grant (");
    if (g->npaths == 0 && g->open_rights == 0) {
        k += (size_t)snprintf(s + k, need - k, "it admits no file");
    }
    for (int i = 0; i < g->npaths; i++) {
        k += (size_t)snprintf(s + k, need - k, "%sallow fs path(\"%s\") in %s", i > 0 ? "; " : "", g->paths[i].pattern, g->paths[i].file);
    }
    if (g->open_rights != 0) {
        k += (size_t)snprintf(s + k, need - k, "%sthe whole filesystem, %s", g->npaths > 0 ? "; " : "",
                              (g->open_rights & __BLZ_LL_WRITE_FILE) ? "read+write" : "read");
    }
    snprintf(s + k, need - k, ")");
    __blitz_contain_why = s;
}

// `s` as the inside of a JSON string, into out (room for 6 bytes a byte): the
// number of bytes written.
__BLZ_FN size_t __blitz_contain_json_str(char* out, const char* s) {
    size_t k = 0;
    for (const unsigned char* p = (const unsigned char*)s; *p != '\0'; p++) {
        if (*p == '"' || *p == '\\') { out[k++] = '\\'; out[k++] = (char)*p; }
        else if (*p < 0x20) k += (size_t)sprintf(out + k, "\\u%04x", *p);
        else {
            const int n = __blitz_json_char_len(p);
            if (n == 0) k += (size_t)sprintf(out + k, "\\ufffd");
            for (int i = 0; i < n; i++) out[k++] = (char)p[i];
            if (n > 1) p += n - 1;
        }
    }
    return k;
}

// Write the report line `head` (its first k bytes, the object still open) and,
// where Landlock holds a program's rule, what each `exec(...)` grant admits on
// this machine: `"programs":[{"exec":<pattern>, …}]`, in the grant's order.
// `file` is the file the rule is on when the name written is not it (a
// symlink; null when it could not be read), `other_names` the count of the
// file's other names, admitted with it, when it has any, and `missing` a
// name that named nothing, which admits nothing. One write, so a test file's
// children append whole lines.
__BLZ_FN void __blitz_contain_report_write(const __blitz_contain_grant* g, int ll, const char* head, size_t k) {
    const __blitz_ll_fact* f = ll ? __blitz_contain_exec_facts : NULL;
    size_t need = k + 32;
    if (f != NULL) {
        for (int i = 0; i < g->nexec; i++)
            need += 6 * strlen(g->execs[i].pattern) + (f[i].file != NULL ? 6 * strlen(f[i].file) : 0) + 96;
    }
    char* out = (char*)malloc(need);
    if (out == NULL) __blitz_stopf("containment: cannot write the containment report of %s: %s", g->entry, strerror(ENOMEM));
    memcpy(out, head, k);
    if (f != NULL) {
        k += (size_t)sprintf(out + k, ",\"programs\":[");
        for (int i = 0; i < g->nexec; i++) {
            k += (size_t)sprintf(out + k, "%s{\"exec\":\"", i > 0 ? "," : "");
            k += __blitz_contain_json_str(out + k, g->execs[i].pattern);
            out[k++] = '"';
            if (!f[i].held) {
                k += (size_t)sprintf(out + k, ",\"missing\":true");
            } else {
                if (!f[i].file_known) k += (size_t)sprintf(out + k, ",\"file\":null");
                else if (f[i].file != NULL) {
                    k += (size_t)sprintf(out + k, ",\"file\":\"");
                    k += __blitz_contain_json_str(out + k, f[i].file);
                    out[k++] = '"';
                }
                if (!f[i].dir && f[i].names > 1) k += (size_t)sprintf(out + k, ",\"other_names\":%llu", f[i].names - 1);
            }
            out[k++] = '}';
        }
        out[k++] = ']';
    }
    out[k++] = '}';
    out[k++] = '\n';
    if (write(__blitz_contain_report_fd, out, k) < 0) {}
    free(out);
}

// Install the grant `g` of the entry point about to run: the effects the D3
// check holds every leaf to, then the kernel's two layers, in the order the
// second needs (seccomp forbids the Landlock calls once installed).
__BLZ_FN void __blitz_contain_install(const __blitz_contain_grant* g) {
    __blitz_contain_g = g;
    __blitz_contain_effects = g->effects;
    __blitz_contain_describe(g);
    int ll = 0;
    int sc = 0;
    long abi = 0;
#ifdef BLZ_HAS_CONTAINMENT
    __blitz_chain_hold();
    {
        char cwd[4096];
        if (getcwd(cwd, sizeof cwd) != NULL) __blitz_contain_cwd = strdup(cwd);
    }
    // A program that starts others — its `exec(...)` grants name them — runs
    // them under both layers (R73 §3.7): Landlock, which admits
    // exactly those, and the denylist, installed in the spawner that starts
    // them (__blitz_spawner_start), forked once Landlock holds and before the
    // allowlist does — so the program itself is held to the allowlist like
    // any other. One that performs `proc` and starts nothing reaches no
    // `@exec` leaf (std/ marks every one that does): it has no spawner, and a
    // new process is not in its allowlist. Nor has one whose table names no
    // spawner (an older compiler wrote it): it starts nothing, failing closed.
    const int starts = g->proc && g->nexec > 0;
    int sc_children = 0;
    {
        if (syscall(__NR_prctl, 38 /* PR_SET_NO_NEW_PRIVS */, 1, 0, 0, 0) != 0)
            __blitz_stopf("containment: cannot install the grant of %s: no_new_privs: %s", g->entry, strerror(errno));
#ifdef BLITZ_CONTAIN_AUDIT
        __blitz_contain_audit_init();
        __blitz_contain_audit_arm();
#endif
        abi = syscall(__NR_landlock_create_ruleset, NULL, 0, 1 /* LANDLOCK_CREATE_RULESET_VERSION */);
        if (abi >= 1) ll = __blitz_ll_install(g, abi);
        if (starts && g->spawner != NULL) sc_children = g->spawner(g);
        sc = __blitz_sc_install(g);
    }
    __blitz_contain_layer = ll && sc ? "landlock+seccomp" : ll ? "landlock" : sc ? "seccomp" : "none";
    if (starts && g->spawner != NULL) {
        __blitz_contain_children = ll && sc_children ? "landlock+seccomp-denylist"
                                 : ll                ? "landlock"
                                 : sc_children       ? "seccomp-denylist"
                                                     : "none";
    }
#endif
    if (__blitz_contain_report_fd >= 0) {
        // The entry is author text (a test's name): escaped as JSON, cut to fit.
        char line[1024];
        size_t k = (size_t)snprintf(line, sizeof line, "{\"entry\":\"");
        for (const char* p = g->entry; *p != '\0' && k + 128 < sizeof line; p++) {
            if (*p == '"' || *p == '\\') line[k++] = '\\';
            if ((unsigned char)*p >= 0x20) line[k++] = *p;
        }
        const int n = __blitz_contain_children != NULL
            ? snprintf(line + k, sizeof line - k, "\",\"kernel\":\"%s\",\"children\":\"%s\",\"landlock_abi\":%ld,\"syscalls\":%d",
                       __blitz_contain_layer, __blitz_contain_children, ll ? abi : 0L, sc)
            : snprintf(line + k, sizeof line - k, "\",\"kernel\":\"%s\",\"landlock_abi\":%ld,\"syscalls\":%d",
                       __blitz_contain_layer, ll ? abi : 0L, sc);
        if (n > 0) k += (size_t)n;
        __blitz_contain_report_write(g, ll, line, k);
    }
}

// BLITZ_CONTAIN_REPORT=<file>: each installed grant appends one JSON line —
// the entry, the layer that holds it, the Landlock ABI, the size of the
// allowlist and what each `exec(...)` grant admits on this machine
// (__blitz_contain_report_write). Opened at startup, while the filesystem is open; the test
// children inherit it, so a test file reports each test's own.
__BLZ_FN void __blitz_contain_report_init(void) {
    const char* path = getenv("BLITZ_CONTAIN_REPORT");
    if (path == NULL || path[0] == '\0') return;
    __blitz_contain_report_fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
}

// A `test` block runs contained (R73 §3.6): its own grant, installed in
// the child the harness forks for it — never in the harness's process, which
// runs every test. Where no child could be made and a kernel layer would hold
// the test, the test FAILS: run in-process it would either skip containment or
// leave the harness contained for every test after it.
// Where no layer would hold (no kernel layer on this platform), it runs
// in-process as before, held by the D3 check alone.
// Codegen-internal: emitted by the test harness (CodeGen_emit_test_harness).
__BLZ_FN int __blitz_contain_would_hold(const __blitz_contain_grant* g) {
#ifdef BLZ_HAS_CONTAINMENT
    (void)g;
    return 1;
#else
    (void)g;
    return 0;
#endif
}
__BLZ_FN int __blitz_test_begin_in(const __blitz_contain_grant* g) {
    if (!__blitz_test_begin()) return 0;
    if (!__blitz_test_in_child && __blitz_contain_would_hold(g)) {
        printf("FAILED: containment: %s runs contained, in a process of its own, and none could be made here\n", g->entry);
        __blitz_test_result = 2;
        return 0;
    }
    __blitz_contain_install(g);
    return 1;
}
// A `stops` test runs only in a child anyway (__blitz_test_begin_stops), and
// __blitz_test_outcome_stops reports the one that could not have one.
__BLZ_FN int __blitz_test_begin_stops_in(const __blitz_contain_grant* g) {
    if (!__blitz_test_begin() || !__blitz_test_in_child) return 0;
    __blitz_contain_install(g);
    return 1;
}

// Result<T> types.
// Typedefs + Ok_T / Error_T macros remain here because the FFI implementations
// below (File_read, Net_recv, Stdin_readLine, etc.) reference them directly.
// Codegen also auto-emits these for arbitrary user T — wrapped in
// `#ifndef Ok_<T>` guards so the two sources coexist safely.
//
// `kind` numbers what an Error is: 0 for one that has no kind (a text alone),
// 1024 and up for the members of a program's own enums
// (TC_error_kinds_number, src/tc_error_kind.blz), and the numbers between for
// the enums of std/ whose kinds C makes (__BLZ_KIND_<enum>_<member>, above). It
// lies in bytes that are empty after `ok`.

// EVIDENCE(errors-c-result): the fields of Result_i64
typedef struct {
    bool ok;
    uint16_t kind;  // blitz:hidden
    i64 value;
    string error;
} Result_i64;  // blitz:public

typedef struct {
    bool ok;
    uint16_t kind;  // blitz:hidden
    bool value;
    string error;
} Result_bool;  // blitz:public

typedef struct {
    bool ok;
    uint16_t kind;  // blitz:hidden
    string value;
    string error;
} Result_string;  // blitz:public

// EVIDENCE(errors-c-result): the fields of Result_void
typedef struct {
    bool ok;
    uint16_t kind;  // blitz:hidden
    bool value; // dummy: keeps .value always addressable
    string error;
} Result_void;  // (not public: a C function answers with a number, never a Result)

// Codegen emits this same typedef+macro trio for any `Result<f64>` it sees,
// wrapped in `#ifndef Ok_f64`, so defining it here makes that emission a
// no-op and lets String_toFloat's FFI body below compile unconditionally.
typedef struct {
    bool ok;
    uint16_t kind;  // blitz:hidden
    f64 value;
    string error;
} Result_f64;  // blitz:public

// Error_<T>(msg) is an Error of no kind. Nothing in lib/ makes one
// (tools/lint_error_kinds.sh). It is what a program's `Error("text")` becomes, and
// it stays for the C that @extern declarations call, which was written before an
// Error had a kind.
#define Ok_i64(v) (Result_i64){ .ok = true, .value = v }  // blitz:public
#define Error_i64(msg) (Result_i64){ .ok = false, .error = msg }  // blitz:public
#define Ok_bool(v) (Result_bool){ .ok = true, .value = v }  // blitz:public
#define Error_bool(msg) (Result_bool){ .ok = false, .error = msg }  // blitz:public
#define Ok_string(v) (Result_string){ .ok = true, .value = v }  // blitz:public
#define Error_string(msg) (Result_string){ .ok = false, .error = msg }  // blitz:public
#define Ok_void() (Result_void){ .ok = true }
#define Error_void(msg) (Result_void){ .ok = false, .error = msg }
#define Ok_f64(v) (Result_f64){ .ok = true, .value = v }  // blitz:public
#define Error_f64(msg) (Result_f64){ .ok = false, .error = msg }  // blitz:public

// A `?` in main() that meets an Error ends the program: main has no caller to
// hand the Result to. The report goes to STDERR, like every other stop the
// program did not choose (overflow, bounds, the arena caps), so stdout carries
// only the program's own output and `blz run f.blz | diff expected.txt` stays
// reliable. stdout is flushed first, so what the program printed before the
// stop comes out ahead of the report when both streams reach one terminal or
// pipe. The ONE place this report is written: the `?` lowering in main()
// (src/codegen.blz) calls __blitz_main_error_exit_owned, which also releases
// the arena the report held the message in while the defers ran — main always
// has one, the destroy of its ambient arena. BLITZ_UNWRAP_MAIN below calls
// __blitz_main_error_exit; the current compiler no longer emits it, and it
// stays because the C an earlier compiler emitted (recovery/output.c, a
// checkpoint's build/output.c) is linked against this file.
// Codegen-internal; named by no Blitz source.
__BLZ_FN void __blitz_main_error_report(string msg, const char* where) {
    __blitz_live_s(msg, where);
    fflush(stdout);
    __BLITZ_TRACE_FLUSH();
    __BLITZ_TRACE_STOPF("Fatal error propagating to main: %.*s", (int)__BLZ_SLEN(msg), (const char*)msg.data);
    fprintf(stderr, "Fatal error propagating to main: %.*s\n", (int)__BLZ_SLEN(msg), (const char*)msg.data);
    __blitz_chain_stop();
}
__attribute__((noreturn, cold)) __BLZ_FN void __blitz_main_error_exit(string msg, const char* where) {
    __blitz_main_error_report(msg, where);
    exit(1);  // ends-process: not a stop — main returned an Error the program chose; this is its exit report
}
#define __blitz_main_error_exit(...) __blitz_main_error_exit(__VA_ARGS__, __BLZ_HERE)

// Main-level unwrap: reports the error and exits — the `?` in main() of the C
// an earlier compiler emitted (see above). Every current call site uses the
// inline statement-expression unwrap codegen emits.
//
// Every temporary these macros declare is spelled in the compiler's `__blitz_`
// namespace: the macro's argument is the author's expression, expanded INSIDE
// the temporary's scope, so a temporary named like an author binding captures
// it. `p ?? _c` with the temporary once named `_c` expanded to
// `_c != NULL ? _c : (_c)` and yielded NULL instead of the author's `_c`, with
// no diagnostic anywhere. The author cannot write a `__` name (E_RESERVED_NAME),
// so the two sets cannot meet.
//
// The `__auto_type` temporaries in these macros are the EXACT-TYPED kind that
// tools/lint_auto_type.sh admits in emitted C by its `__exact_` prefix: each
// initializer is a Result_T aggregate or a pointer/field expression, whose C
// type is already the Blitz type (no literal default, no promotion). A Blitz
// BINDING is never declared this way — see CodeGen_binding_c_type.
#define BLITZ_UNWRAP_MAIN(expr) ({ \
    __auto_type __blitz_res = (expr); \
    if (!__blitz_res.ok) __blitz_main_error_exit(__blitz_res.error); \
    __blitz_res.value; \
})

// `??` coalescing — Result form. The codegen resolves BOTH sides and emits the
// macro that matches, so neither one enumerates Result instantiations:
// __auto_type reads the LHS's ACTUAL type. Every monomorphized Result<T> works,
// including generic containers and user structs that no header could list.
//
// This replaced a _Generic over a hand-written list (Result_i64 / Result_bool /
// Result_string) whose `default:` arm routed every other Result to
// coalesce_val_i64_val(int64_t, int64_t). `Result<Vec<i64>> ?? v` therefore
// reached GCC as "expected int64_t but argument is of type Vec_i64", naming a
// helper no Blitz author ever wrote — GR#8's "emit something plausible when
// resolution failed", inside the coalesce.
//
// Result<void> never arrives here: it has no `.value` to substitute and the
// typechecker rejects it first with E_COALESCE_VOID.

// RHS is a plain value — unwrap the payload or substitute it.
// VARIADIC on the right: a struct-literal RHS carries commas (`Point { x: 0,
// y: 0 }`), and a two-parameter macro counts those as extra arguments. That
// rejected every multi-field literal substitute at the PREPROCESSOR, before any
// type was involved.
//
// The value is DECLARED with the payload's type rather than left to the
// conditional operator: `__blitz_c.ok ? __blitz_c.value : (true)` on a Result<bool> is an
// `int` in C (bool meets int, int wins), so `println(r ?? true)` printed 1
// where the Blitz type of the expression is bool. The payload field's type is
// the one the Result<T> instantiation declares, i.e. the T Blitz named.
#define BLITZ_COALESCE_RESULT(lhs, ...) ({ \
    __auto_type __blitz_c = (lhs); \
    __typeof__(__blitz_c.value) __blitz_cv = __blitz_c.ok ? __blitz_c.value : (__VA_ARGS__); \
    __blitz_cv; \
})

// `??` coalescing — POINTER form: the left side is absent exactly when it is
// NULL. Codegen emits this only for a pointer left side; an optional chain
// (`a?.b?.c ?? d`) is lowered separately by CodeGen_emit_optchain_coalesce,
// because the chain's presence is a property of its pointer LINKS, which a
// test of the leaf value cannot see (a present 0 / false / "" leaf is not
// absent).
#define BLITZ_COALESCE_PTR(lhs, ...) \
    ({ __auto_type __blitz_c = (lhs); __blitz_c != NULL ? __blitz_c : (__VA_ARGS__); })



// ── Budgets: a growth cap is never crossed in silence (R70 R3) ─────
// A crossing of an arena's growth cap is a fact the program set itself up to
// hear. It reaches the program as a VALUE when the program observes it, and
// otherwise STOPS the program, like an overflow (D1, #28): a budget the program
// declared and then never looked at contradicts its own declaration (GR#3).
//
// OBSERVED is the two readers the arena already has, and nothing else:
//   - `arena.overflowed()` read while the mark is set, or
//   - a REFUSAL delivered to the program: a fallible allocation
//     (Arena_tryAllocBytes*) that returned NULL — which a container command turns
//     into its Error — unless the program then DROPS that Error by calling
//     the command as a bare statement (__BLITZ_DROP below). The bare call is
//     the one spelling the typechecker permits for a budget-only command
//     precisely because the arena records the refusal (E_UNUSED_RESULT,
//     src/tc_failure.blz), so the arena must be read for the crossing to count
//     as heard. `_ = v.push(x)` is a discard the author wrote, and counts.
// An arena whose crossing is unobserved when it is reset or destroyed stops
// there, naming where it was made, its cap, the footprint it reached, and —
// as the chain beneath — the allocation that crossed it (or the bare call that
// dropped the refusal). Under OomPolicy.Abort, the default, a crossing cannot be
// observed at all, and it stops at the allocation, with the same report.
//
// One record per arena that crossed its cap since its last reset, made at the
// crossing (the slow path: a chunk is being malloc'd anyway) and kept on one
// process-wide list — the registry — so a stop for ANY reason, and the end of
// the process, still name the budgets nobody heard. The list holds records,
// never arenas: an Arena is a value moved by copy, its record is not. Nothing
// here is on the allocation fast path.
typedef struct __blitz_budget {
    int64_t id;                    // a process-wide sequence number, never reused
    const char* site;              // where the arena was made (`app.blz:12`), or NULL when the runtime made it
    int64_t cap;                   // the growth cap it crossed, in bytes in use
    int64_t reached;               // the bytes in use it reached since its last reset (kept on the slow path, which every allocation past the cap takes, and at the reset)
    int unseen;                    // 1 while the crossing is unobserved
    void** frames;                 // where it became unobserved, for the stop's chain (a driver-named build only)
    int nframes;
    int cut;
    const char* label;             // how the chain's first frame is introduced (__BLZ_BUDGET_CROSSED / _DROPPED)
    struct __blitz_budget* prev;
    struct __blitz_budget* next;
} __blitz_budget;
__BLZ_STATE __blitz_budget* __blitz_budgets __BLZ_INIT(NULL);
__BLZ_STATE pthread_mutex_t __blitz_budgets_mu __BLZ_INIT(PTHREAD_MUTEX_INITIALIZER);
__BLZ_STATE int64_t __blitz_budget_seq __BLZ_INIT(0);
// The budget whose refusal this thread delivered last (its id, 0 for none): a
// bare call that drops an Error names the refusal behind it through this.
__BLZ_STATE __thread int64_t __blitz_refusal __BLZ_INIT(0);

typedef struct ArenaChunk {
    char* buffer;
    int64_t capacity;
    int64_t offset;
    struct ArenaChunk* next;
    uint32_t gen;                // the generation every READY page holds while an arena owns it
    int64_t ready;               // the READY bytes: every page of [buffer, buffer + ready] holds `gen`
    int64_t warm;                // the WARM bytes: the prefix of the buffer an owner reached and the pool has not given back since, as of the last reset or give (__blitz_chunk_reached)
    int64_t kept;                // what the pool counts it as while it holds it: its capacity, less what a trim gave back of it
    size_t maplen;               // 0: a malloc block; else the chunk is a mapping of its own, read-write for maplen bytes from its address (__blitz_chunk_alloc)
    size_t runway;               // the address space reserved without access right past those bytes, for a retirement to move the chunk into (__blitz_chunk_retire_mapped)
} ArenaChunk;

// A new chunk's memory: one page more than it needs, so its
// buffer can start on a page boundary (__blitz_chunk_buffer). Every page that
// holds buffer bytes then belongs to ONE chunk's buffer — the page it ends in may
// also hold the next malloc block's header and slack, never another buffer — so
// the shadow can name one owner per page. Plain malloc, as master: the request
// stays under glibc's mmap threshold for a 64 KB chunk (a 64 KB-aligned chunk
// needs 64 KB of slack, which puts it over the threshold, and every chunk the
// pool frees became a munmap and a refault: api_test_arena_chunk_reuse).
#define __BLZ_PAGE ((size_t)1 << __BLZ_GRAN_BITS)
#define __BLZ_CHUNK_SLACK __BLZ_PAGE
// A chunk of __BLZ_READY_MIN bytes or less is all ready from its claim (the
// READY pages, below).
#define __BLZ_READY_MIN ((int64_t)65536)
// Which chunks are MAPPINGS of their own: one page for the header, then whole
// pages for the buffer, nothing of it sharing a page with anything else. A
// mapping's pages go back to the system one by one, so when a chunk's
// generations run out only the pages that ran out are kept from reuse and the
// rest serves on (__blitz_chunk_retire); a malloc block can only be kept or
// freed whole.
//   - In a build that retires (__BLZ_RETIRES), every chunk: an `unkept` free
//     takes all of it away — a 1 KB arena has no part left readable, and a
//     buffer has no tail past its last whole page. Which arena an `unkept` free
//     will reach is not known when its chunks are made (the form is written on
//     the free), so every chunk is made this way.
//   - Elsewhere where there is mmap, a chunk of __BLZ_MAP_MIN or more: one
//     glibc's malloc would map as well (every request of DEFAULT_MMAP_THRESHOLD_MAX
//     or more, 32 MB on a 64-bit target), so the mapping costs no page fault
//     the C allocator's would not. A smaller chunk stays a malloc block: freed
//     (the pool's trim), glibc keeps a block under that size in its heap and
//     hands it to the next malloc already faulted in, where a mapping freed
//     goes back to the kernel and is faulted in again — measured, an arena
//     that grows a vector past its first chunk on every turn of a reset loop
//     (benchmark/std_stress/vec_grow_reset) took 286,000 page faults where it
//     took 1,600, and 4.6 times as long, with every chunk past 64 KB mapped.
//     So a release build keeps such a chunk's whole range at a retirement
//     (DEBT(gen-retire-leak)): at most 32 MB once per 2^24 - 2 resets.
//   - Windows and wasm, and the two measurement builds (ASan's poisoning, which
//     needs every chunk to be free()'d, and the dangling-pointer scan, which
//     never gives one back): malloc blocks.
#if defined(__BLZ_RETIRES)
#define __BLZ_MAPS 1
#define __BLZ_CHUNK_MAPPED(size) 1
#elif defined(BLZ_HAS_FORK) && !defined(BLITZ_ASAN_POISON) && !defined(BLITZ_DANGLE_SCAN)
#define __BLZ_MAPS 1
#define __BLZ_MAP_MIN ((int64_t)4 * 1024 * 1024 * (int64_t)sizeof(long))
#define __BLZ_CHUNK_MAPPED(size) ((size) >= __BLZ_MAP_MIN)
#endif
#ifdef __BLZ_MAPS
// The bytes of the mapping a chunk of `size` bytes of buffer needs.
__BLZ_FN size_t __blitz_chunk_maplen(int64_t size) {
    return __BLZ_PAGE + (((size_t)size + __BLZ_PAGE - 1) & ~(__BLZ_PAGE - 1));
}
#endif
__BLZ_FN ArenaChunk* __blitz_chunk_alloc(int64_t size) {
#ifdef __BLZ_MAPS
    if (__BLZ_CHUNK_MAPPED(size)) {
        const size_t len = __blitz_chunk_maplen(size);
        void* m = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (m == MAP_FAILED) return NULL;
        ((ArenaChunk*)m)->maplen = len;
        ((ArenaChunk*)m)->runway = 0;
        ((ArenaChunk*)m)->warm = 0;
        return (ArenaChunk*)m;
    }
#endif
    ArenaChunk* c = (ArenaChunk*)malloc(sizeof(ArenaChunk) + (size_t)size + __BLZ_CHUNK_SLACK);
    if (c != NULL) { c->maplen = 0; c->runway = 0; c->warm = 0; }
    return c;
}
// A chunk goes back to the system: its mapping, its runway included, or its block.
__BLZ_FN void __blitz_chunk_os_free(ArenaChunk* c) {
#ifdef __BLZ_MAPS
    if (c->maplen != 0) { (void)munmap((void*)c, c->maplen + c->runway); return; }
#endif
    free(c);
}
#define __BLZ_CHUNK_OS_FREE(c) __blitz_chunk_os_free(c)
// Where chunk `c`'s buffer starts: the first page boundary past its header.
__BLZ_FN char* __blitz_chunk_buffer(ArenaChunk* c) {
    const uintptr_t g = (uintptr_t)__BLZ_PAGE;
    return (char*)(((uintptr_t)c + sizeof(ArenaChunk) + g - 1) & ~(g - 1));
}

// The READY pages. A reset makes every string into its arena's kept chunk
// stale by moving the chunk's pages to the next generation, so the work of a
// reset, and the generations a page uses up, should follow the bytes the
// arena USES, not the chunk's capacity: a 1 GB first chunk an arena fills a
// few KB of per reset must not rewrite 262,144 cells per reset, nor retire
// 1 GB of its pages every 2^24 - 2 resets. So only the first `ready` bytes of a
// chunk hold its generation: an allocation that would end past them reaches
// the slow path (the arena's usable end is at most `ready`:
// __blitz_arena_set_end), which prepares more (__blitz_chunk_prepare); a bump
// moves only the ready pages. Why that keeps every stale read stopping, by
// induction over the chunk's life:
//   (I) every page of [buffer, buffer + ready] holds `gen`; every other page of
//       the buffer holds a generation below `gen` that no live string
//       carries, marked __BLZ_CELL_UNREADY.
//   - A claim: `gen` is above every page's generation; the ready pages get it;
//     the rest keep theirs, which no live string carries (each owner before
//     moved them past its strings' tags when it gave or freed the chunk), and
//     are marked.
//   - A placement: an allocation ends at or below `offset`, which never passes
//     the usable end, which never passes `ready`, so its bytes are on ready
//     pages and its strings carry `gen` (__blitz_tag_at). Bytes placed on a
//     marked page — a raw pointer walked off its allocation — stop at the
//     placement, and no check matches a marked cell.
//   - A prepare: the newly ready pages go from a marked generation below
//     `gen` to `gen`; no string carried their old one, and none carries `gen`
//     from them yet.
//   - A bump (reset, give, free): `gen` + 1 on the ready pages — every page a
//     string of this generation can point into — so every such string is now
//     below its page's value; the pages past `ready` stay below the new `gen`.
// `ready` only grows while the chunk is claimed (doubling, so a chunk reaches
// its full capacity in log2(capacity / __BLZ_READY_MIN) slow-path trips), and
// starts again at a claim. A chunk of __BLZ_READY_MIN or less is all ready at
// its claim (__BLZ_READY_MIN, above): the default 64 KB chunk never meets a
// prepare.

// The cells of the pages of [p, p + n] read 0 — no generation, which no tag
// equals (a tag of 0 is never compared). On Linux the whole pages of cells go
// back to the kernel (an anonymous private page reads zero after
// MADV_DONTNEED; elsewhere MADV_DONTNEED may keep the old values, so the
// cells are written). Used only for a retired chunk's pages, which no chunk
// claims again: the shadow's memory for them then costs the page tables
// alone, and the cells at the ends of the range.
__BLZ_FN void __blitz_shadow_clear(const void* p, size_t n) {
    uintptr_t g = __blitz_shadow_lo(p);
    const uintptr_t hi = __blitz_shadow_hi(p, n);
    while (g <= hi) {
        // The pages of [g, last] share one leaf.
        uintptr_t last = (g | __BLZ_LEAF_MASK) < hi ? (g | __BLZ_LEAF_MASK) : hi;
        uint32_t* first = __blitz_shadow_cell(g);
        uint32_t* stop = first + (last - g) + 1;
        uint32_t* cell = first;
#if defined(__linux__) && defined(MADV_DONTNEED)
        const uintptr_t lo_pg = ((uintptr_t)first + __BLZ_PAGE - 1) & ~(uintptr_t)(__BLZ_PAGE - 1);
        const uintptr_t hi_pg = (uintptr_t)stop & ~(uintptr_t)(__BLZ_PAGE - 1);
        if (hi_pg > lo_pg && madvise((void*)lo_pg, hi_pg - lo_pg, MADV_DONTNEED) == 0) {
            for (; cell < (uint32_t*)lo_pg; cell++) __atomic_store_n(cell, 0, __ATOMIC_RELAXED);
            cell = (uint32_t*)hi_pg;
        }
#endif
        for (; cell < stop; cell++) __atomic_store_n(cell, 0, __ATOMIC_RELAXED);
        g = last + 1;
    }
}

// RETIREMENT. A page whose cell holds the last generation a tag can carry
// (__BLZ_GEN_RETIRED - 1) has SPENT its generations: a string tagged with any
// of them may still be live, nothing traces strings, so a page that counted
// again would one day equal a stale tag and let it read the new bytes. A chunk
// whose next generation would be __BLZ_GEN_RETIRED is retired: its spent pages
// are never a chunk's again, for the life of the process — their addresses
// stay taken (a mapping or a block nobody frees, so no allocator hands them
// out again), their memory goes back to the kernel, and their cells read 0,
// which no tag equals. Only the pages a bump moves can spend their
// generations, and those are the ready ones: the pages the arena reached.
//
// What else of the chunk is kept follows from what it is:
//   - A malloc block (__blitz_chunk_alloc) is kept whole: its other pages can
//     neither be freed apart from it nor serve on. That is a chunk under
//     __BLZ_MAP_MIN outside a build that retires (all of it spent at once
//     when it is __BLZ_READY_MIN or less, all ready from its claim), and any
//     chunk on Windows and wasm.
//   - A mapping keeps only its spent pages and, below each run of them, one
//     page whose cell is left as it is: the GUARD (below a buffer's first
//     spent page, the header page). Every other page goes back to the system
//     with its cell as it was (and __BLZ_CELL_FREED), as a freed chunk's do:
//     those cells are generations no live string carries (invariant (I),
//     above; a chunk that failed its claim was bumped when it was given or
//     freed), and whatever claims the addresses next claims above them.
//     The guard is what lets a spent page's cell be 0: a chunk whose buffer
//     ends on a page boundary writes the cell of the page past its end on
//     every bump (and its claim reads it), and no page kept here is ever that
//     page — above a guard is a spent page, above a spent one a kept page or
//     the page past the mapping, which is then only ever another mapping's
//     first page (the page below it is kept), and a mapping's first page is
//     never a buffer's (a buffer starts strictly past its block's first byte).
//   - And when the spent pages are the first of the buffer and nothing else
//     is — the ready pages, which is what a bump or a claim meets — the chunk
//     SLIDES: its header moves to the first page past them and its mapping
//     grows at the top by as much, into a runway reserved past it, so the
//     arena keeps a chunk of the same capacity in the same pages but those it
//     spent, and the pages it gives up adjoin those it gave up before: one
//     mapping however many retirements, where each would otherwise leave one
//     of its own (the kernel bounds a process's mappings, vm.max_map_count).
// So what a retirement takes from the address space is what the chunk's
// arenas reached, not what it reserved.
__BLZ_STATE int64_t __blitz_chunks_retired __BLZ_INIT(0);
// DEBT(gen-retire-leak): a spent page keeps its ADDRESS for the life of the
// process. A hot arena's kept first chunk spends its ready pages once per
// 2^W - 2 resets (W = 24 bits; 16 in the build with pointer tags), and a
// mapping gives up those pages and a page more each time; a malloc block —
// a release build's chunk under 32 MB (__BLZ_MAP_MIN), any chunk on Windows
// and wasm — its whole range. The memory goes back to the kernel but for a few pages a
// retirement: the page of a malloc block's header, which the C allocator reads
// when a neighbour is freed, and the shadow's cells at the ends of the range.
// Measured (test/stale_read/retire_cost.c): per retirement of a kept chunk
// whose arena used a few KB, 68 KB of address space for a 64 KB chunk and
// 72 KB for a 64 MB or a 1 GB one, and at most 4.1 KB of RSS.
//
// The last generation a tag can carry is on page `pg` of a claimed or retiring chunk.
__BLZ_FN int __blitz_page_spent(uintptr_t pg) {
    return (uint64_t)__BLZ_CELL_GENONLY(__atomic_load_n(__blitz_shadow_cell(pg), __ATOMIC_RELAXED)) + 1 >= (uint64_t)__BLZ_GEN_RETIRED;
}
// The spent pages of [lo, hi] read 0.
__BLZ_FN void __blitz_shadow_clear_spent(uintptr_t lo, uintptr_t hi) {
    for (uintptr_t g = lo; g <= hi;) {
        if (!__blitz_page_spent(g)) { g++; continue; }
        uintptr_t e = g;
        while (e + 1 <= hi && __blitz_page_spent(e + 1)) e++;
        __blitz_shadow_clear((const void*)(g << __BLZ_GRAN_BITS), ((size_t)(e - g + 1) << __BLZ_GRAN_BITS) - 1);
        g = e + 1;
    }
}
#ifdef __BLZ_MAPS
// How many retirements a runway is reserved for, at the bytes the first of
// them moves the chunk by: a mapping of spent pages is left on its own each
// time a runway is used up and the chunk moves to a new one.
#define __BLZ_RUNWAY_SLIDES 1024
// The bytes [end, end + extra) become read-write, out of the runway
// [end, *rend) — grown past *rend, where the address space there is free, when
// it is shorter. 0 when they cannot: nothing was made read-write.
__BLZ_FN int __blitz_map_extend(uintptr_t end, uintptr_t* rend, size_t extra) {
    if (*rend - end < extra) {
        const size_t short_by = extra - (*rend - end);
        size_t run, more;
        if (__builtin_mul_overflow(extra, (size_t)__BLZ_RUNWAY_SLIDES, &run) || __builtin_add_overflow(short_by, run, &more)) more = short_by;
        void* g = mmap((void*)*rend, more, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (g == MAP_FAILED) return 0;
        if ((uintptr_t)g != *rend) { (void)munmap(g, more); return 0; }
        *rend += more;
    }
    return mprotect((void*)end, extra, PROT_READ | PROT_WRITE) == 0;
}
// A chunk mapping of `len` bytes with a runway of `step` * `slides` bytes past
// it (none, where the address space for one is refused), or NULL.
__BLZ_FN ArenaChunk* __blitz_map_runway_n(size_t len, size_t step, size_t slides) {
    size_t run, all;
    if (!__builtin_mul_overflow(step, slides, &run) && !__builtin_add_overflow(len, run, &all)) {
        void* m = mmap(NULL, all, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (m != MAP_FAILED) {
            if (mprotect(m, len, PROT_READ | PROT_WRITE) == 0) {
                ((ArenaChunk*)m)->maplen = len;
                ((ArenaChunk*)m)->runway = run;
                ((ArenaChunk*)m)->warm = 0;
                return (ArenaChunk*)m;
            }
            (void)munmap(m, all);
        }
    }
    void* m = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (m == MAP_FAILED) return NULL;
    ((ArenaChunk*)m)->maplen = len;
    ((ArenaChunk*)m)->runway = 0;
    ((ArenaChunk*)m)->warm = 0;
    return (ArenaChunk*)m;
}
// Page `g` of a retiring mapping whose buffer's pages are [lo, hi] (hi the
// mapping's last page or the one past it) is kept: spent, or the guard below
// a spent page.
__BLZ_FN int __blitz_page_kept(uintptr_t g, uintptr_t lo, uintptr_t hi) {
    return (g >= lo && __blitz_page_spent(g)) || (g + 1 <= hi && __blitz_page_spent(g + 1));
}
// The retirement of a chunk that is a mapping (above). With `want`, a chunk
// of its capacity to replace it, or NULL; never claimed.
__BLZ_FN ArenaChunk* __blitz_chunk_retire_mapped(ArenaChunk* c, int want) {
    const uintptr_t m = (uintptr_t)c, end = m + c->maplen, rend = end + c->runway;
    const size_t len = c->maplen;
    const uintptr_t lo = __blitz_shadow_lo(c->buffer), hi = __blitz_shadow_hi(c->buffer, (size_t)c->capacity);
    const uintptr_t last = (end >> __BLZ_GRAN_BITS) - 1;   // the mapping's last page: hi, or the page below it
    // The spent pages the buffer starts with, and whether any other is spent.
    uintptr_t k = lo;
    while (k <= last && __blitz_page_spent(k)) k++;
    int scattered = 0;
    for (uintptr_t g = k; g <= last && !scattered; g++) scattered = __blitz_page_spent(g);
    ArenaChunk* fresh = NULL;
    if (want && k > lo && k <= last && !scattered) {
        // The slide: the header goes to page k, and the mapping grows by what it moves.
        const uintptr_t kend = k << __BLZ_GRAN_BITS;
        uintptr_t r = rend;
        if (__blitz_map_extend(end, &r, kend - m)) {
            __blitz_shadow_clear_spent(lo, k - 1);
            const int64_t warm = c->warm - (int64_t)(kend + __BLZ_PAGE - (uintptr_t)c->buffer);   // of the buffer past the header's new page
#ifdef MADV_DONTNEED
            (void)madvise((void*)m, kend - m, MADV_DONTNEED);   // c's header and its spent pages: not read again
#endif
            ArenaChunk* n = (ArenaChunk*)kend;
            memset(n, 0, sizeof *n);
            n->maplen = len;
            n->runway = r - (kend + len);
            n->warm = warm > 0 ? warm : 0;
            return n;
        }
        // No room past it: a new mapping with a runway, and c retires as below.
        fresh = __blitz_map_runway_n(len, kend - m, (size_t)__BLZ_RUNWAY_SLIDES);
    }
    // The mapping's pages, its header's first, by runs: a kept run's memory
    // goes back to the kernel and its addresses stay taken; any other run is
    // unmapped.
    for (uintptr_t g = m >> __BLZ_GRAN_BITS; g <= last;) {
        const int keep = __blitz_page_kept(g, lo, hi);
        uintptr_t e = g + 1;
        while (e <= last && __blitz_page_kept(e, lo, hi) == keep) e++;
        const uintptr_t a = g << __BLZ_GRAN_BITS, b = e << __BLZ_GRAN_BITS;
        if (keep) {
#ifdef MADV_DONTNEED
            (void)madvise((void*)a, b - a, MADV_DONTNEED);
#endif
        } else {
#ifdef __BLZ_PTAGS
            // Not arena memory any more: `&` of a place in it is not tagged.
            for (uintptr_t p = g < lo ? lo : g; p < e; p++) {
                uint32_t* cell = __blitz_shadow_cell(p);
                __atomic_store_n(cell, __atomic_load_n(cell, __ATOMIC_RELAXED) | __BLZ_CELL_FREED, __ATOMIC_RELAXED);
            }
#endif
            (void)munmap((void*)a, b - a);
        }
        g = e;
    }
    if (rend > end) (void)munmap((void*)end, rend - end);
    // The page past the mapping too, when it is spent: the page below it is kept.
    __blitz_shadow_clear_spent(lo, hi);
    return fresh;
}
#endif
// Chunk `c` is retired (above): the caller neither frees, keeps nor reads it
// again. With `want`, the chunk that replaces it where it is a mapping — of
// its capacity, never claimed — or NULL, when the caller takes another.
__attribute__((noinline)) __BLZ_FN ArenaChunk* __blitz_chunk_retire(ArenaChunk* c, int want) {
    __atomic_add_fetch(&__blitz_chunks_retired, 1, __ATOMIC_RELAXED);
#ifdef __BLZ_MAPS
    if (c->maplen != 0) return __blitz_chunk_retire_mapped(c, want);
#endif
    (void)want;
    __blitz_shadow_clear(c->buffer, (size_t)c->capacity);
#ifdef MADV_DONTNEED
    // Every page wholly inside the buffer, ready or not (a page past `ready`
    // may still be resident from an earlier claim). Not the page its header
    // is in, nor the one it ends in: those hold the malloc headers of this
    // block and the next, which the C allocator reads when a neighbour is
    // freed.
    const uintptr_t lo = (uintptr_t)c->buffer, hi = ((uintptr_t)c->buffer + (uintptr_t)c->capacity) & ~(uintptr_t)(__BLZ_PAGE - 1);
    if (hi > lo) (void)madvise((void*)lo, hi - lo, MADV_DONTNEED);
#endif
    return NULL;
}
// Every string into chunk `c` is now stale: its ready pages move to the next
// generation. 0 when that would be __BLZ_GEN_RETIRED: nothing moved, and the
// caller retires `c`.
__BLZ_FN int __blitz_chunk_bump(ArenaChunk* c) {
    if ((uint64_t)c->gen + 1 >= __BLZ_GEN_RETIRED) return 0;
    c->gen++;
    __blitz_shadow_set_keep(c->buffer, (size_t)c->ready, c->gen);
    return 1;
}
// The ready bytes of `c` once `need` of them are asked for (need <= capacity):
// they double, or reach `need` if that is more.
__BLZ_FN int64_t __blitz_chunk_ready_for(const ArenaChunk* c, int64_t need) {
    int64_t r = c->ready * 2;
    if (r < need) r = need;
    return r > c->capacity ? c->capacity : r;
}
// At least the first `need` bytes of claimed chunk `c` (need <= capacity) are ready.
__BLZ_FN void __blitz_chunk_prepare(ArenaChunk* c, int64_t need) {
    const int64_t r = __blitz_chunk_ready_for(c, need);
    if (r <= c->ready) return;
    // The pages past the old ready end, through the new one: the page of
    // buffer + ready is ready already (its cell holds `gen`), and rewriting it
    // is harmless.
    __blitz_shadow_set(c->buffer + c->ready, (size_t)(r - c->ready), c->gen);
    c->ready = r;
}
// Chunk `c` (a block with room for `size` bytes of buffer at `buffer`) now
// belongs to an arena: buffer and capacity set, a generation above every one
// its pages have held, and its first bytes ready (__BLZ_READY_MIN, or all).
//    1: claimed.
//    0: that generation would be __BLZ_GEN_RETIRED: the caller retires `c`
//       (__blitz_chunk_claim_or_retire).
//   -1: a leaf of the shadow its pages need could not be allocated: the
//       caller's out of memory. Nothing of `c` was claimed, and it is still the
//       caller's to free (its pages keep the cells they had).
// A buffer that reaches past what the shadow covers stops, naming its address;
// so does a capacity of __BLZ_ALLOC_LIMIT or more (the fast paths of the
// allocator rely on every chunk being smaller).
__BLZ_FN int __blitz_chunk_claim_at(ArenaChunk* c, char* buffer, int64_t size) {
    if ((uint64_t)size >= (uint64_t)__BLZ_ALLOC_LIMIT) __blitz_chunk_limit_stop(size);
    if ((uint64_t)(uintptr_t)buffer + (uint64_t)size >= (UINT64_C(1) << __BLZ_ADDR_BITS)) __blitz_shadow_beyond(buffer, size);
    if (!__blitz_shadow_reserve(buffer, (size_t)size)) return -1;
    c->buffer = buffer;
    c->capacity = size;
    // In 64 bits: a page at the top value must not wrap a 32-bit generation to 0.
    const uint64_t g = (uint64_t)__blitz_shadow_max(c->buffer, (size_t)size) + 1;
    if (g >= __BLZ_GEN_RETIRED) return 0;
    c->gen = (uint32_t)g;
    c->ready = size < __BLZ_READY_MIN ? size : __BLZ_READY_MIN;
    __blitz_shadow_set(c->buffer, (size_t)c->ready, c->gen);
    // The pages past the ready ones keep their generation, marked unready.
    for (uintptr_t pg = __blitz_shadow_hi(c->buffer, (size_t)c->ready) + 1, hi = __blitz_shadow_hi(c->buffer, (size_t)size); pg <= hi; pg++) {
        uint32_t* cell = __blitz_shadow_cell(pg);
        __atomic_store_n(cell, __BLZ_CELL_UNREADIED(__atomic_load_n(cell, __ATOMIC_RELAXED)), __ATOMIC_RELAXED);
    }
    return 1;
}
// The same for a chunk's own malloc block: its buffer starts on the first page
// boundary past its header.
__BLZ_FN int __blitz_chunk_claim(ArenaChunk* c, int64_t size) {
    return __blitz_chunk_claim_at(c, __blitz_chunk_buffer(c), size);
}
// Chunk *cp claimed for an arena — or, when its pages have no generation left
// for it, retired, and the chunk its retirement gives back claimed instead:
//    1: *cp claimed;
//    0: no chunk (*cp retired): the caller takes another;
//   -1: no leaf of the shadow (out of memory): *cp is still the caller's to free.
__BLZ_FN int __blitz_chunk_claim_or_retire(ArenaChunk** cp, int64_t size) {
    for (;;) {
        const int k = __blitz_chunk_claim(*cp, size);
        if (k != 0) return k;
        *cp = __blitz_chunk_retire(*cp, 1);
        if (*cp == NULL) return 0;
    }
}
// A chunk goes back to the C allocator: its pages are bumped FIRST, so a stale
// string into memory malloc later hands out for anything still stops. One
// whose pages that bump spends — or that had none left to bump — is retired
// instead: no spent page ever goes back, so a chunk claimed over freed
// addresses never meets one, and the spent pages a claim meets are the ready
// pages of a chunk given to the pool (__blitz_chunk_retire_mapped's slide).
#ifdef BLITZ_DANGLE_SCAN
__BLZ_FN void __blitz_dangle_retire(ArenaChunk* c);
__BLZ_FN int __blitz_dangle_enabled(void);
#endif
// Chunk `c`, whose pages were just bumped, goes back to the system — or is
// retired, when that bump spent them.
__BLZ_FN void __blitz_chunk_let_go(ArenaChunk* c) {
    if ((uint64_t)c->gen + 1 >= __BLZ_GEN_RETIRED) { (void)__blitz_chunk_retire(c, 0); return; }
#ifdef __BLZ_PTAGS
    // Not arena memory any more: `&` of a place in it is not tagged.
    for (uintptr_t g = __blitz_shadow_lo(c->buffer), hi = __blitz_shadow_hi(c->buffer, (size_t)c->capacity); g <= hi; g++) {
        uint32_t* cell = __blitz_shadow_cell(g);
        __atomic_store_n(cell, __atomic_load_n(cell, __ATOMIC_RELAXED) | __BLZ_CELL_FREED, __ATOMIC_RELAXED);
    }
#endif
    __BLZ_CHUNK_OS_FREE(c);
}
__BLZ_FN void __blitz_chunk_free(ArenaChunk* c) {
#ifdef BLITZ_DANGLE_SCAN
    // The scan build gives no chunk back: its address range stays the freed
    // arena's for the rest of the run (__blitz_dangle_retire), and a retired
    // one is never freed, there either.
    const int moved = __blitz_chunk_bump(c);
    if (!moved) (void)__blitz_chunk_retire(c, 0);
    if (moved || __blitz_dangle_enabled()) __blitz_dangle_retire(c);
#else
    (void)__blitz_chunk_bump(c);
    __blitz_chunk_let_go(c);
#endif
}

// ── Chunks an arena gives back are the next arena's ───────────────────────────
// Every chunk an arena holds comes from __blitz_chunk_take and goes back through
// __blitz_chunk_give: a reset hands back all but the first, a destroy the first
// too. Handed straight to free(), a scratch arena made and destroyed per item
// (the IDIOMS "Bulk text" idiom, a checker's walk arena per function) returned
// its chunks to the C allocator, which trims the top of its heap once enough is
// free there, so the next arena faulted the same pages in again from the
// kernel: the self-compile made 8,768 64 KB arenas, grew the heap by 148 MB in
// 437 steps to hold a few MB at a time, and took 34,798 page faults where its
// work needed a fifth of them.
//
// So a chunk given back is kept, by its exact capacity (a small ask never walks
// off with the memory a large one will need), and a take of that capacity
// reuses it. The pool never holds
// more than the arenas hold now (`kept <= live`), nor more than they freed
// since their high-water mark (`kept + live <= peak`), so it never raises the
// arenas' peak footprint and gives memory back as the program's own arenas
// shrink: what exceeds either bound is given back, from the largest chunks
// first (and no more than that of a chunk whose pages can go one by one:
// __blitz_pool_trim). And past half what the arenas hold
// (__BLZ_POOL_MAP_DIV), the pool gives back pages of its mappings, so a
// program idling after a burst does not keep resident as much again as it
// still uses. Under
// BLITZ_ASAN_POISON every chunk goes straight to free(), so a read after a
// reset is still a use-after-free ASan reports.
//
// Within one capacity, chunks are not alike: what a reuse saves is the pages
// its owners already faulted in, its WARM bytes (`warm`,
// __blitz_chunk_reached). So a bin is kept warmest first: a take reuses the
// chunk with the most warm bytes, and a trim gives back the one with the
// fewest. Kept last-in-first-out, a bin freed the chunk
// given back most recently, which is the one the arena that just finished had
// filled: the self-compile's lifetime checker gives back a 100 MB chunk it
// faulted 88 MB of and a scratch chunk it touched 2 MB of, a 64 KB give then
// trims one of them, and whether the compiler's next 100 MB chunk landed on
// 88 MB of warm pages or on cold ones — 19,000 page faults, +17% — turned on
// whether that chunk was taken before or after the trim: on the length of the
// checkout's path, which moved the main arena's chunk boundary (#728). A chunk
// of __BLZ_READY_MIN or less is all ready from its claim, so every chunk of
// its bin counts as warm as the others and the bin stays last-in-first-out.
//
// A chunk RESERVED is not a chunk used. An arena that grows while another holds
// the warm chunk of its size maps a cold one, and had then to fill it to its
// end, page by page from the kernel, though the warm chunk came back a moment
// later: which of the two a program met turned on where its chunk boundary
// fell, and 3% more source took the self-compile 22% more page faults (#1031).
// Pages nothing reached cost nothing to leave, so an arena past its first chunk
// that is about to make cold pages ready asks the pool first, and goes on in
// the kept chunk of the same capacity that is warm for at least as much
// (_arena_grow_slow, __blitz_chunk_take_as). Not a first chunk: an arena
// keeps that one across its resets, so its pages are faulted in once.
// DEBT(pool-cold-reserve): only where the chunk is a mapping of its own. The
// pages of a malloc block may have been another block's, and are then warm
// without the chunk's knowing: moved on from as if they were cold, they cost the
// self-compile 900 page faults more than they saved. So a release build's
// chunk under __BLZ_MAP_MIN is still filled to its end, and is never given back
// for the pool's second bound (__BLZ_POOL_MAP_DIV). And the bounds count a
// kept or held chunk by its capacity, reached or not.
typedef struct {
    int64_t size;
    ArenaChunk* head;
} __BlitzChunkBin;
__BLZ_STATE pthread_mutex_t __blitz_pool_mu __BLZ_INIT(PTHREAD_MUTEX_INITIALIZER);
__BLZ_STATE __BlitzChunkBin* __blitz_pool_bins __BLZ_INIT(NULL);   // sorted by size
__BLZ_STATE int64_t __blitz_pool_nbins __BLZ_INIT(0);
__BLZ_STATE int64_t __blitz_pool_capbins __BLZ_INIT(0);
__BLZ_STATE int64_t __blitz_pool_live __BLZ_INIT(0);   // bytes of the chunks arenas hold
__BLZ_STATE int64_t __blitz_pool_kept __BLZ_INIT(0);   // bytes of the chunks the pool holds
__BLZ_STATE int64_t __blitz_pool_peak __BLZ_INIT(0);   // the most bytes arenas have held at once

#ifdef BLZ_HAS_FORK
// A fork made while another thread holds the pool's lock would leave the child
// a lock nobody releases: the lock is taken around the fork.
__BLZ_STATE pthread_once_t __blitz_pool_once __BLZ_INIT(PTHREAD_ONCE_INIT);
__BLZ_FN void __blitz_pool_fork_prepare(void) { __blitz_rt_lock(&__blitz_pool_mu); }
__BLZ_FN void __blitz_pool_fork_resume(void) { __blitz_rt_unlock(&__blitz_pool_mu); }
__BLZ_FN void __blitz_pool_init(void) {
    pthread_atfork(__blitz_pool_fork_prepare, __blitz_pool_fork_resume, __blitz_pool_fork_resume);
}
#endif

// `c`'s owner is done with what it placed there (a reset, a give): the bytes it
// reached are warm. Kept across owners, so a chunk one arena filled and the next
// barely used is still as warm as the first left it.
__BLZ_FN void __blitz_chunk_reached(ArenaChunk* c) {
    if (c->offset > c->warm) c->warm = c->offset;
}

// The bin of chunks of `size`: its index when there is one (*found), else
// where it goes.
__BLZ_FN int64_t __blitz_pool_bin(int64_t size, int* found) {
    int64_t lo = 0, hi = __blitz_pool_nbins;
    while (lo < hi) {
        const int64_t mid = lo + (hi - lo) / 2;
        if (__blitz_pool_bins[mid].size < size) lo = mid + 1; else hi = mid;
    }
    *found = lo < __blitz_pool_nbins && __blitz_pool_bins[lo].size == size;
    return lo;
}

// The pool keeps no more than 1/__BLZ_POOL_MAP_DIV of what arenas hold,
// counting every chunk it keeps but giving back only pages of its mappings for
// it (__blitz_pool_trim's second pass). What it trades: a program idling after
// a burst keeps resident half the warm pages the first bound alone let it
// keep, and the next burst refaults the half given back — idle 97.5 MiB where
// the first bound kept 129.5, and the next burst 53,511 page faults where it
// took 46,086. At 4, idle went to 81.5 and the self-compile took 3% more page
// faults; at 8, 11% more, and api_test_arena_chunk_cold failed. Measured on
// #1087 (burst_idle and quiet rows; api_test_arena_chunk_idle gates the bound).
#define __BLZ_POOL_MAP_DIV 2

// Give kept chunks back, largest first and, within a capacity, coldest first
// (the bin's last: it is kept warmest first), until the pool keeps no more
// than `div`-th of what arenas hold nor more than they freed since their peak.
// Of a mapping, whose pages go back one by one, only what is over the bound
// goes, from its end: first the bytes no owner reached, which hold no memory,
// then the warm ones. Freed whole, one small take past the bound gave back
// 88 MB the next arena was about to use. A mapping with __BLZ_READY_MIN or less
// left to count, and a malloc block, is freed. With `maps`, only a mapping
// gives anything back: a malloc block's pages cannot go one by one, and freed
// whole to meet this bound, a hot block was refaulted whole — what #728
// measured (api_test_arena_chunk_warm). Under __blitz_pool_mu.
__BLZ_FN void __blitz_pool_trim_to(int64_t div, int maps) {
    for (int64_t b = __blitz_pool_nbins - 1; b >= 0; b--) {
#ifdef __BLZ_MAPS
        // Bins are sorted by size, and a chunk is a mapping by its size: past
        // the first bin of blocks there is no mapping left.
        if (maps && !__BLZ_CHUNK_MAPPED(__blitz_pool_bins[b].size)) return;
#else
        if (maps) return;
#endif
        for (;;) {
            const int64_t room = __blitz_pool_peak - __blitz_pool_live;
            const int64_t keep = __blitz_pool_live / div;
            const int64_t bound = room < keep ? room : keep;
            if (__blitz_pool_kept <= bound) return;
            ArenaChunk** at = &__blitz_pool_bins[b].head;
            if (*at == NULL) break;
            // Equally warm chunks (all ready from their claim) leave from the
            // front, as they always did, without the walk.
            if (__blitz_pool_bins[b].size > __BLZ_READY_MIN) {
                while ((*at)->next != NULL) at = &(*at)->next;
            }
            ArenaChunk* c = *at;
#if defined(__linux__) && defined(MADV_DONTNEED)
            // Linux: the pages go back at once, as RSS counts them. The chunk
            // stays its bin's coldest, and its cells keep their generations
            // (its give bumped them), so a string into it stops all the same.
            const int64_t left = (c->kept - (__blitz_pool_kept - bound)) & ~(int64_t)(__BLZ_PAGE - 1);
            if (c->maplen != 0 && left > __BLZ_READY_MIN) {
                const uintptr_t lo = (uintptr_t)c->buffer + (uintptr_t)left;
                const uintptr_t hi = ((uintptr_t)c->buffer + (uintptr_t)c->warm + __BLZ_PAGE - 1) & ~(uintptr_t)(__BLZ_PAGE - 1);
                if (hi <= lo || madvise((void*)lo, hi - lo, MADV_DONTNEED) == 0) {
                    __blitz_pool_kept -= c->kept - left;
                    c->kept = left;
                    if (c->warm > left) c->warm = left;
                    return;
                }
            }
#endif
            *at = c->next;
            __blitz_pool_kept -= c->kept;
            __blitz_chunk_free(c);   // bumped first, again: a kept chunk was bumped by its give
        }
    }
}
// The pool within its bounds: every chunk within the first, the mappings
// within the second (__BLZ_POOL_MAP_DIV). Under __blitz_pool_mu. Out of line,
// as the rest of the pool is (it runs once per chunk taken or given): inlined
// at each of its callers it grew the runtime enough to change what gcc inlines
// in a program's own hot functions (json_stringify_grow: 877.7M instructions
// inlined, 844.1M out of line). The check that the pool is within both bounds
// stays inline, so a give or take that leaves it there makes no call
// (string_scratch, an arena made and destroyed per item: 2,989.7M with the call).
__attribute__((noinline)) __BLZ_FN void __blitz_pool_trim_walk(void) {
    __blitz_pool_trim_to(1, 0);
    __blitz_pool_trim_to(__BLZ_POOL_MAP_DIV, 1);
}
__BLZ_FN void __blitz_pool_trim(void) {
    // Within min(live / div, peak - live) is within min(live, peak - live) too.
    const int64_t room = __blitz_pool_peak - __blitz_pool_live, keep = __blitz_pool_live / __BLZ_POOL_MAP_DIV;
    if (__blitz_pool_kept <= (room < keep ? room : keep)) return;
    __blitz_pool_trim_walk();
}
// What the arenas hold rises only through the first, and falls through the
// second or a give (which trims once the chunk is kept, or retired), so the
// peak is never below it and the pool is within its bounds after every
// change: a chunk an arena takes (`size` bytes held), one that leaves the
// arenas without going to the pool (a retirement). A take of a chunk a trim
// cut down holds more than the pool counted of it, and a retirement lowers
// both bounds. Under __blitz_pool_mu.
__BLZ_FN void __blitz_pool_held(int64_t size) {
    __blitz_pool_live += size;
    if (__blitz_pool_live > __blitz_pool_peak) __blitz_pool_peak = __blitz_pool_live;
    __blitz_pool_trim();
}
__BLZ_FN void __blitz_pool_left(int64_t size) {
    __blitz_pool_live -= size;
    __blitz_pool_trim();
}

// A chunk of `size` bytes of buffer for an arena: a kept one of that capacity,
// the warmest, else a new one; NULL when there is none to be had — malloc
// refused the block, or the shadow a leaf for its pages (__blitz_chunk_claim):
// never an untagged chunk. With `warm` >= 0, for an arena that has room of its
// own and wants another chunk for its warm pages alone (_arena_grow_slow): a
// kept one at least `warm` bytes warm, else NULL, never a new one. One
// function, so the claim's and the retirement's code is in a program once. Out
// of line, as the rest of the pool is: it runs once per chunk, on an arena's
// slow path, and is not copied into every function whose allocation can grow an
// arena.
#define __BLZ_TAKE_ANY ((int64_t)-1)
__attribute__((noinline)) __BLZ_FN ArenaChunk* __blitz_chunk_take_as(int64_t size, int64_t warm) {
    // Before the block is asked for: a chunk of __BLZ_ALLOC_LIMIT or more is
    // never made (the claim checks it again, for a buffer placed by hand).
    if ((uint64_t)size >= (uint64_t)__BLZ_ALLOC_LIMIT) __blitz_chunk_limit_stop(size);
#ifdef BLITZ_ASAN_POISON
    if (warm >= 0) return NULL;   // nothing is kept
    for (;;) {
        ArenaChunk* c = __blitz_chunk_alloc(size);
        if (c == NULL) return NULL;
        const int k = __blitz_chunk_claim_or_retire(&c, size);
        if (k > 0) {
#ifdef BLITZ_DANGLE_SCAN
            memset(c->buffer, 0, (size_t)c->capacity);
#endif
            return c;
        }
        if (k < 0) { __BLZ_CHUNK_OS_FREE(c); return NULL; }   // no leaf: out of memory
    }
#else
#ifdef BLZ_HAS_FORK
    pthread_once(&__blitz_pool_once, __blitz_pool_init);
#endif
    __blitz_rt_lock(&__blitz_pool_mu);
    int found = 0;
    const int64_t b = __blitz_pool_bin(size, &found);
    ArenaChunk* c;
    // A chunk whose generations ran out is retired by the claim, and is no
    // longer the pool's nor the arenas': what its retirement gives back is
    // claimed in its place, or the next one is taken. A chunk whose
    // pages the shadow has no leaf for, and cannot get one, is the take's out
    // of memory: freed (nothing of it was claimed), and NULL.
    for (;;) {
        c = found ? __blitz_pool_bins[b].head : NULL;
        const int kept = c != NULL && c->warm >= warm;
        if (kept) {
            __blitz_pool_bins[b].head = c->next;
            __blitz_pool_kept -= c->kept;
        } else {
            c = warm >= 0 ? NULL : __blitz_chunk_alloc(size);
            if (c == NULL) break;
        }
        const int k = __blitz_chunk_claim_or_retire(&c, size);
        if (k == 0) continue;
        if (k < 0) { __BLZ_CHUNK_OS_FREE(c); c = NULL; break; }
        __blitz_pool_held(size);
        break;
    }
    __blitz_rt_unlock(&__blitz_pool_mu);
#ifdef BLITZ_DANGLE_SCAN
    if (c != NULL) memset(c->buffer, 0, (size_t)c->capacity);
#endif
    return c;
#endif
}
#define __blitz_chunk_take(size) __blitz_chunk_take_as((size), __BLZ_TAKE_ANY)

// A reset's kept first chunk `c`: every string into it is stale. Its pages move
// to the next generation and `c` is returned — or, when it has none left, it is
// retired and a chunk of its capacity is returned instead: the one its
// retirement gives back, else a fresh one. Out of line: once per reset, never
// on an allocation's path.
__attribute__((noinline)) __BLZ_FN ArenaChunk* __blitz_chunk_restart(ArenaChunk* c) {
    const int64_t cap = c->capacity;   // read first: a retired chunk is not read again
    __blitz_chunk_reached(c);
    if (__blitz_chunk_bump(c)) return c;
    ArenaChunk* moved = __blitz_chunk_retire(c, 1);
    if (moved != NULL) {
        const int k = __blitz_chunk_claim_or_retire(&moved, cap);
        if (k > 0) { moved->next = NULL; return moved; }
        if (k < 0) __BLZ_CHUNK_OS_FREE(moved);
    }
    __blitz_rt_lock(&__blitz_pool_mu);
    __blitz_pool_left(cap);   // the retired chunk is no longer the arenas'
    __blitz_rt_unlock(&__blitz_pool_mu);
    ArenaChunk* fresh = __blitz_chunk_take(cap);
    if (!fresh) {
        __blitz_stopf("Arena OOM: malloc(%lld) failed replacing a retired chunk", (long long)cap);
    }
    fresh->next = NULL;
    return fresh;
}

// An arena gives `c` back: kept for the next take of its capacity, within the
// pool's bounds.
__attribute__((noinline)) __BLZ_FN void __blitz_chunk_give(ArenaChunk* c) {
#if defined(BLITZ_ASAN_POISON) || defined(BLITZ_DANGLE_SCAN)
    __blitz_chunk_free(c);
#else
    const int64_t size = c->capacity;
    __blitz_chunk_reached(c);
    __blitz_rt_lock(&__blitz_pool_mu);
    __blitz_pool_live -= size;
    // Strings into a pooled chunk stop: its pages move on before it is kept.
    // One with none left is retired, and what its retirement gives back is
    // kept in its place — claimed, so it holds a generation above all its
    // pages held, which no string carries: what a bump leaves.
    if (!__blitz_chunk_bump(c)) {
        ArenaChunk* moved = __blitz_chunk_retire(c, 1);
        const int k = moved != NULL ? __blitz_chunk_claim_or_retire(&moved, size) : 0;
        if (k <= 0) {
            __blitz_pool_trim();   // `size` left the arenas above
            __blitz_rt_unlock(&__blitz_pool_mu);
            if (k < 0) __BLZ_CHUNK_OS_FREE(moved);
            return;
        }
        c = moved;
    }
    int found = 0;
    const int64_t b = __blitz_pool_bin(size, &found);
    if (!found) {
        if (__blitz_pool_nbins == __blitz_pool_capbins) {
            const int64_t cap = __blitz_pool_capbins > 0 ? __blitz_pool_capbins * 2 : 16;
            __BlitzChunkBin* bins = (__BlitzChunkBin*)realloc(__blitz_pool_bins, sizeof(__BlitzChunkBin) * (size_t)cap);
            if (bins == NULL) {
                // No room to keep it: it goes back to the C allocator.
                __blitz_rt_unlock(&__blitz_pool_mu);
                __blitz_chunk_let_go(c);   // bumped above
                return;
            }
            __blitz_pool_bins = bins;
            __blitz_pool_capbins = cap;
        }
        memmove(&__blitz_pool_bins[b + 1], &__blitz_pool_bins[b], sizeof(__BlitzChunkBin) * (size_t)(__blitz_pool_nbins - b));
        __blitz_pool_bins[b].size = size;
        __blitz_pool_bins[b].head = NULL;
        __blitz_pool_nbins++;
    }
    // Warmest first: ahead of the first chunk no warmer than it, so among
    // equally warm ones the last given leaves first. A chunk of
    // __BLZ_READY_MIN or less goes to the front, without the walk.
    ArenaChunk** at = &__blitz_pool_bins[b].head;
    while (size > __BLZ_READY_MIN && *at != NULL && (*at)->warm > c->warm) at = &(*at)->next;
    c->next = *at;
    *at = c;
    c->kept = size;
    __blitz_pool_kept += size;
    __blitz_pool_trim();
    __blitz_rt_unlock(&__blitz_pool_mu);
#endif
}

typedef struct {
    char* memory;                  // fast-path cache (current_chunk->buffer)
    int64_t capacity;              // fast-path cache: the USABLE end of the current chunk — its capacity, or less where a cap ends the room first (__blitz_arena_set_end)
    int64_t offset;                // fast-path cache (current_chunk->offset)
    ArenaChunk* first_chunk;
    ArenaChunk* current_chunk;
    int64_t default_chunk_size;
    int64_t growth_cap;            // 0 = unbounded; >0 = the most bytes in use (used_before + offset) the arena may reach without crossing its budget
    int64_t total_capacity;        // running sum of every chunk's capacity: what the arena holds from the C allocator, headroom included (never what a cap counts)
    int64_t used_before;           // bytes in use in the chunks before the current one: the sum of their bump offsets
    int64_t grow_want;             // the size the last failed arena_try_extend asked for, until the slow path or a reset reads it; 0 = none ("Growth reserve")
    void** resource_ptrs;
    Result_void (**close_fns)(void*);
    int64_t resource_count;
    int64_t resource_cap;
    // Structured concurrency
    // Named in the runtime's namespace, as no other field is: what an arena's
    // channels hold is the runtime's alone to reach, and a program's C header
    // that writes the name is refused (E_EXTERN_STD_PRIVATE).
    void* __blitz_tasks;         // BlitzTask* head (opaque here to avoid fwd-decl ordering)
    void* __blitz_channels;      // BlitzChannel* head
    // 0 = normal, 1 = reset in progress. Not `volatile`: every write is an
    // __atomic_store_n, every read without meta_mutex an __atomic_load_n, and
    // the rest read it under meta_mutex. A volatile member made each by-value
    // copy of an Arena a member-by-member copy gcc may not elide — the copy
    // __blitz_arena_created makes cost a hot loop in `main` its inlining (2x,
    // measured; R70 R3).
    int cancelling;
    int grace_ms;                // cooperative join timeout
    pthread_mutex_t meta_mutex;  // guards __blitz_tasks / __blitz_channels / cancelling (written atomically under it: a channel op reads it under its own lock only)
    pthread_cond_t task_done_cv; // signaled by tasks on exit
    int meta_inited;             // 1 once mutex/cond are initialized
    int oom_policy;              // OOM policy (0 = OomPolicy.Abort, 1 = OomPolicy.Fail)
    // Budget overflow. An arena GROWS AUTOMATICALLY — growth_cap 0 (the default)
    // means unbounded, so an arena never runs out on its own; it just mallocs
    // another chunk. Crossing growth_cap under OomPolicy.Fail therefore marks the
    // arena here and KEEPS ALLOCATING: the mark is what the author reads at a
    // work boundary to discard a unit of work. Aborting instead made setting a
    // cap strictly more dangerous than not setting one, since the cap was the
    // only thing that could ever fail.
    int overflowed;              // 1 once growth_cap was crossed under OomPolicy.Fail; cleared by Arena_reset
    int64_t hard_cap;            // 0 = none; >0 = a runaway ceiling that still aborts
    int64_t next_pool_id;        // Monotonic per-arena Pool instance id; survives reset (NOT reinit'd) so a PoolKey can't alias a post-reset pool
    int64_t peak;                // the most bytes in use the arena had at a reset or a slow-path allocation since it was made; Arena_peak adds the bytes in use now
    int grow_geometric;          // 1 = a new chunk is at least the arena's whole capacity, so it doubles as it grows (a channel slab: born small, sized by what crosses it)
    int pt_foreign;              // 1 once the arena was handed to an `@extern` function: foreign C may allocate in it and keep what it allocates, so an `unkept` free retires it by the page ("Pointer tags")
    __blitz_budget* budget;      // its growth-cap crossing since the last reset, or NULL (R70 R3)
    // Where the arena was made, in every build: a budget report names it. Kept
    // IN the struct, like the identity below, so it travels with a by-value
    // move (`mut a = make()`, an arena stored in a field).
    const char* site;            // `app.blz:12` (codegen's __blitz_arena_created), or NULL when no statement of the program made it
    // NULL while the arena lives; from its destroy on, the site of that
    // destroy. An arena with no chunk is not live: destroyed when this is set,
    // never made (a zero `Arena`) when it is not (__blitz_arena_live).
    const char* destroyed_at;
#ifdef __BLZ_MOVES
    // NULL but in a handle its arena was moved out of: where that was ("A moved arena").
    const char* moved_at;
#endif
    // What `--trace=arenas` names this arena by, in every event about it.
    // Written and read only in a traced program.
    int64_t trace_id;            // __blitz_arena_seq: 1, 2, 3, … across the process, never reused
    int64_t trace_task;          // the task that made it (0 = the main thread)
    int trace_runtime;           // 1 = the runtime owns it (a channel's slab, a test's arena), not a statement of the program
    int trace_unannounced;       // 1 = made under a runtime lock: its `create` record is not written yet, and goes ahead of the arena's first other record (__blitz_trace_arena)
    int64_t trace_made_capacity; // the capacity that unwritten `create` record carries
} Arena; // blitz:opaque blitz:public — a handle: its fields are the runtime's state (tools/preamble_fields.sh)

// The scan build reads an arena's chunks up to what each handed out
// (__blitz_dangle_read): the arena's current chunk is told its offset at every
// bump, not only when the arena grows or resets, so a read at a free or at exit
// — where only the chunks are at hand — knows it. Nothing outside the scan build.
#ifdef BLITZ_DANGLE_SCAN
#define __BLZ_DANGLE_SYNC(a) ((a)->current_chunk->offset = (a)->offset)
#else
#define __BLZ_DANGLE_SYNC(a) ((void)0)
#endif

// The scan build takes a fresh chunk where the default build reuses one — at
// every reset, so that a freed address is never an arena's again — and a
// chunk's claim costs its capacity (__blitz_chunk_claim_at reserves and walks
// the generation cells of every page). Sized to the arena's declared chunk, a
// reset of a large arena that holds little cost its whole capacity again: the
// contract verifier's 105 MB `work` arena, reset per declaration, spent 72 s of
// a 78 s compile in chunk takes (#957). So in the scan build an arena's chunks
// are sized to what it needs: it starts on __BLZ_READY_MIN, a reset restarts
// it on what it had handed out (at least that, never past its declared size,
// which stays its chunk size: Arena_chunkSize), and a growth doubles
// what it holds (never past what the default build would take). Every byte the
// program allocates still lands in arena memory the scan reads; only the
// reserve it never used is not taken.
#ifdef BLITZ_DANGLE_SCAN
__BLZ_FN int64_t __blitz_dangle_fresh_size(const Arena* a) {
    int64_t used = 0;
    for (const ArenaChunk* c = a->first_chunk; c != NULL; c = c->next) used += c == a->current_chunk ? a->offset : c->offset;
    if (used < __BLZ_READY_MIN) used = __BLZ_READY_MIN;
    // Never past what the default build restarts it on: its declared size.
    const int64_t cap = a->default_chunk_size > 0 ? a->default_chunk_size : a->first_chunk->capacity;
    return used < cap ? used : cap;
}
#endif

// ── A live arena: the one check every arena operation makes ──────────────────
// An arena is live from its Arena.new to its destroy. An operation on one
// that is not — a reset, a destroy, an allocation, a read or change of its
// state — is a use of a dead handle, a defect of the program, and stops at the
// site the program's call into the runtime carries (`where`, the caller's
// line: __BLZ_HERE), through the one stop. Every runtime function that
// operates on an `Arena*` parameter checks it first, or hands it first to one
// that does (tools/lint_string_site.py, part 4). A live arena always has a
// chunk; a destroyed or never-made one has none, so the check is one load and
// one compare.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_arena_dead(const Arena* a, const char* op, const char* where) {   // arena-core: the check's own stop; reads what a destroy leaves, to name it
#ifdef __BLZ_MOVES
    if (a->moved_at != NULL)
        __blitz_stopf("stale: %s at %s uses the binding of %s%s, which moved out of it at %s", op, where,
                      a->site != NULL ? "the arena made at " : "an arena the runtime made", a->site != NULL ? a->site : "", a->moved_at);
#endif
    if (a->destroyed_at != NULL)
        __blitz_stopf("stale: %s at %s uses %s%s, which was destroyed at %s", op, where,
                      a->site != NULL ? "the arena made at " : "an arena the runtime made", a->site != NULL ? a->site : "", a->destroyed_at);
    __blitz_stopf("arena: %s at %s uses an arena that was never made — an Arena is made by Arena.new", op, where);
}
// (Relaxed atomics, here and where an arena grows: a task may allocate in the
// arena it is joined at while another thread frees that arena, which waits for
// the task, or looks whether it is being reset. Each asks only whether there is
// a chunk, and a growth never leaves none.)
// DEBT(arena-handle-frame): the check reads the handle's own bytes. A handle
// in a frame that has returned (an `*Arena` kept past its function) is stack
// memory the next call reuses: it stops here only while its destroy's zeroed
// fields survive, and its stop then reads a made-site the reuse may have
// overwritten.
__BLZ_FN void __blitz_arena_live(const Arena* a, const char* op, const char* where) {   // arena-core: the check itself
    if (__builtin_expect(__atomic_load_n(&a->current_chunk, __ATOMIC_RELAXED) == NULL, 0)) __blitz_arena_dead(a, op, where);
}

// ── A moved arena ────────────────────────────────────────────────────────────
// An arena is in one place at a time: to copy a value that holds one moves it, and the
// binding it was in holds none. In C both copies hold the bump pointer, so an
// allocation through each gets the same bytes, and nothing that is freed is read:
// neither AddressSanitizer nor a generation sees it. A build that checks
// (__BLZ_MOVES) therefore leaves the binding a dead handle, as a destroy does, and any
// use of it stops there, naming the move.
//
// Codegen writes __BLZ_MOVED(<the binding>, <a __BLZ_GONE for each Arena in it, and
// when it is there: a union's payload is, under one tag>) where
// the value of a binding that holds one is handed on (CodeGen_moves_arena). In
// every other build it is the binding.
#ifdef __BLZ_MOVES
__BLZ_FN void __blitz_arena_moved(Arena* a, const char* where) {   // arena-core: ends a handle, and reads nothing of its arena
    __BLZ_ARENA_IN(a, where);
    if (a->current_chunk == NULL) return;   // never made, destroyed or moved already: it says so itself
    a->memory = NULL;
    a->capacity = 0;
    a->offset = 0;
    a->first_chunk = NULL;
    a->current_chunk = NULL;
    a->moved_at = where;
}
#define __BLZ_GONE(when, m, where) if (when) __blitz_arena_moved((Arena*)&(m), where);
#define __BLZ_MOVED(b, gone) __extension__({ __typeof__(b)* const __blz_at = &(b); __typeof__(b) __blz_moved = *__blz_at; gone __blz_moved; })
#else
#define __BLZ_GONE(when, m, where)
#define __BLZ_MOVED(b, gone) (b)
#endif

// ── What a cap counts: bytes in use ─────────────────────────────────────────
// A cap — the growth cap (a budget) and the hard cap (a ceiling) — is a promise
// about memory IN USE: the bytes the bump pointer has passed since the last
// reset, in every chunk (alignment padding and the buffers a growth left
// behind included). Not what the arena holds from the C allocator: a chunk's
// unbumped room — the headroom a growth reserves (__BLZ_GROW_RESERVE), the
// tail of a chunk the arena moved past — is no byte any allocation got, and a
// cap that charged it would refuse an allocation that fits today.
//
// The fast paths test nothing more for it. They compare against `capacity`,
// the USABLE end of the current chunk: the chunk's own end, or the offset at
// which the tightest cap would be reached, whichever comes first. Reaching it
// goes to _arena_grow_slow, which admits the allocation if the caps allow and
// otherwise refuses or stops exactly as an over-cap allocation always has.
// EVIDENCE(memint-cap): bytes in use
__BLZ_FN int64_t __blitz_arena_in_use(const Arena* a) {
    return a->used_before + a->offset;
}
// The tightest cap set, or 0 for none.
__BLZ_FN int64_t __blitz_arena_cap_limit(const Arena* a) {
    int64_t lim = a->hard_cap > 0 ? a->hard_cap : 0;
    if (a->growth_cap > 0 && (lim == 0 || a->growth_cap < lim)) lim = a->growth_cap;
    return lim;
}
// Set the usable end of the current chunk (`capacity`) from the chunk and the
// caps: never past the chunk's end, never below the bump offset. Called
// wherever the chunk, the bytes in use before it or a cap changes — a chunk
// taken, a reset, a cap set — and by the slow path after it admits an
// allocation past the end.
// EVIDENCE(memint-cap-end): the usable end is lowered to where a cap is reached
__BLZ_FN void __blitz_arena_set_end(Arena* a) {
    if (a->current_chunk == NULL) return;   // destroyed: no chunk, no room
    // The ready bytes, never more: an allocation past them reaches the slow
    // path, which prepares more (the READY pages, __blitz_chunk_prepare).
    int64_t end = a->current_chunk->ready;
    const int64_t lim = __blitz_arena_cap_limit(a);
    if (lim > 0) {
        const int64_t room = lim - a->used_before;   // lim > 0 and used_before >= 0: no overflow
        if (room < end) end = room;
        if (end < a->offset) end = a->offset;
    }
    a->capacity = end;
}

// The tag of bytes placed at `p`: the generation of the page
// they LANDED in, in place. Read off the placed pointer, never off an arena:
// an arena's current chunk before an allocation is not where an allocation that
// grows the arena puts its bytes, and a builder's buffer is not in the chunk
// its arena allocates from now. `p` is in a claimed chunk, so its page has a
// generation; one that has none (no leaf, or past what the shadow covers) is a
// runtime defect, and stops naming this function — it never answers 0, so it
// never makes an untagged string. Two cells a placement may still meet are
// defects of the program, a raw pointer walked off its allocation, and stop
// too: a cell of 0 (a page of a retired chunk, or one no chunk has claimed in a
// GB another chunk has), whose string would carry tag 0 and never be checked,
// and a page past every allocation of its chunk (__BLZ_CELL_UNREADY), whose
// string would carry a generation no reset moves. A stop the program causes
// names no address — a program never observes one, so its stop reads the same
// on every run; the runtime's own defects above keep theirs, for whoever
// debugs the runtime.
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_tag_unplaced(const void* p, uint32_t v) {
#ifdef __BLZ_RETIRES
    const char* const freed = v == 0 ? __blitz_retired_at((uintptr_t)p) : NULL;
    if (freed != NULL) __blitz_stopf("stale: memory freed by %s was used after it, by a string placed in it", freed);
#endif
    if (v == 0)
        __blitz_stopf("shadow: a string placed in memory no live arena chunk holds (a retired chunk, or none; a "
                      "pointer walked off its allocation)");
    __blitz_stopf("shadow: a string placed in arena memory past every allocation of its chunk (a pointer walked off "
                  "its allocation)");
}
__BLZ_FN uint64_t __blitz_tag_at(const void* p) {
    const uintptr_t pg = (uintptr_t)p >> __BLZ_GRAN_BITS;
    uint32_t* leaf = (uint64_t)pg >> (__BLZ_ADDR_BITS - __BLZ_GRAN_BITS) == 0 ? __blitz_shadow_leaf(pg) : NULL;
    if (__builtin_expect(leaf == NULL, 0)) __blitz_shadow_missing("__blitz_tag_at", p);
    const uint32_t v = __BLZ_CELL_NOPUB(__atomic_load_n(&leaf[pg & __BLZ_LEAF_MASK], __ATOMIC_RELAXED));
    // 0, or the unready bit: one unsigned compare (0 - 1 wraps past it).
    if (__builtin_expect(v - 1u >= __BLZ_CELL_UNREADY - 1u, 0)) __blitz_tag_unplaced(p, v);
    return (uint64_t)v << __BLZ_LEN_BITS;
}

// The two ways Blitz code makes a string over bytes (std/string.blz), so that
// no string is ever built without its tag:
//   - String_placed(p, n): `n` bytes newly placed at `p` in an arena — the tag
//     of the page they landed in (__blitz_tag_at, which stops on memory no
//     chunk holds), the length through the one length-word constructor;
//   - String_view(s, start, n): the bytes [start, start + n) of `s` — the
//     parent's tag, and inside the parent or the view's stop.
// `n` is the caller's word: a `*u8` carries no length, so nothing here can
// tell whether `n` bytes are there. Only a negative one is known to be wrong.
__BLZ_FN string String_placed(uint8_t* p, int64_t n, const char* where) {
    if (__builtin_expect(n < 0, 0)) __blitz_size_abort("String.placed takes a length", n, where);
#ifdef __BLZ_PTAGS
    p = __BLZ_PDW(p, "String.placed");   // a string's bytes are checked by the string's own tag
#endif
    return (string){ .data = p, .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define String_placed(...) String_placed(__VA_ARGS__, __BLZ_HERE)
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_view_stop(int64_t start, int64_t n, int64_t len) {
    __blitz_stopf("bounds: a view of %lld bytes at %lld of a string of length %lld reaches outside it", (long long)n, (long long)start, (long long)len);
}
__BLZ_FN string String_view(string s, int64_t start, int64_t n) {   // string-core: makes a string over the parent's bytes and reads none
    const int64_t len = __BLZ_SLEN(s);
    // 0 <= start <= len and 0 <= n <= len - start, as two unsigned compares.
    if (__builtin_expect((uint64_t)start > (uint64_t)len || (uint64_t)n > (uint64_t)(len - start), 0)) __blitz_view_stop(start, n, len);
    return (string){ .data = s.data + start, .tlen = __BLZ_TLEN(n, __BLZ_STAG(s)) };
}

// One record for one event about arena `a`: the event (`op`, a JSON string
// token), who the arena is (`id`), where and by which task it was made
// (`site`, `task`), the one number the event carries
// (`field`: `capacity` for a create, `bytes_freed` for a reset; NULL for a
// destroy), and `"runtime":true` when the runtime owns it.
//
// The site is the arena's own (`site`, plain text, held in every build), so it
// is encoded as a JSON string here, by the writer's one encoder, as the record
// is made; the rest of the record is numbers and the runtime's own field
// names, whose length is bounded by construction.
#ifdef BLITZ_TRACE_ARENAS
__BLZ_STATE int64_t __blitz_arena_seq __BLZ_INIT(0);
__attribute__((format(printf, 3, 4))) __BLZ_FN void __blitz_trace_arena_emit(const char* site, const char* tail, const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    __blitz_trace_emitv(site, tail, fmt, ap);
    va_end(ap);
}
// An arena made while its thread holds a runtime lock (a channel slab, made by
// the send that first claims its slot) cannot write its `create` record then:
// a record made under a lock waits in the thread's buffer until the unlock, and
// the thread that next touches the arena — the receiver resetting the slab —
// can write first, putting a `reset` ahead of the `create` it follows. Such an
// arena is made unannounced (__blitz_arena_created), and its `create` is
// written here, ahead of its first other record and in the same buffer: the
// next record about it is made by whoever takes the lock its creation held, so
// that record is ordered after the creation.
__BLZ_FN void __blitz_trace_arena(const Arena* a, const char* op, const char* field, int64_t value) {   // arena-core: reads the identity a destroy keeps (its trace id), to name the arena in a record — the last one is its destroy
    if (a->trace_unannounced) {
        ((Arena*)a)->trace_unannounced = 0;
        __blitz_trace_arena(a, "\"create\"", "capacity", a->trace_made_capacity);
    }
    char tail[160];   // `,"task":<i64>,"<field>":<i64>,"runtime":true` — at most 8+20+3+11+2+20+15 bytes
    int n = snprintf(tail, sizeof tail, ",\"task\":%lld", (long long)a->trace_task);
    if (field != NULL) n += snprintf(tail + n, sizeof tail - (size_t)n, ",\"%s\":%lld", field, (long long)value);
    if (a->trace_runtime) snprintf(tail + n, sizeof tail - (size_t)n, ",\"runtime\":true");
    if (a->site != NULL) {
        __blitz_trace_arena_emit(a->site, tail, "{\"trace\":\"arena\",\"op\":%s,\"id\":%lld,\"site\":", op, (long long)a->trace_id);
    } else {
        __blitz_trace_arena_emit(NULL, tail, "{\"trace\":\"arena\",\"op\":%s,\"id\":%lld,\"site\":null", op, (long long)a->trace_id);
    }
}
#endif

#ifdef BLITZ_DANGLE_SCAN
// ── The dangling-pointer scan (tools/dangle_scan.sh; MEMORY_INTERNALS.md,
// "The dangling-pointer scan build") ──────────────────────────────────────
// Compiled only with -DBLITZ_DANGLE_SCAN, never by a `blz` command. It answers
// one question about a run: was an arena freed while memory of another arena
// still held a pointer into it?
//
// A chunk an arena gives up is RETIRED: its address range is recorded with the
// function that freed it, its pages go back to the kernel, and the range is
// never an arena's again (the pool and free() are bypassed; a reset starts the
// arena on a fresh chunk). So an address inside a retired range means one
// thing for the rest of the run. Every arena's memory — what it handed out —
// is then read exactly once — when the arena itself is reset or destroyed,
// and at exit for the ones still alive — for a word that holds an address
// inside a retired range. Such
// a word is a pointer its holder kept past the free of what it points at.
//
// No sampling and no stack: every free is covered. What one run cannot tell is
// a pointer from an integer that equals an address: the upper half of a user
// address is a small number, so two 32-bit fields side by side — a count
// beside a line number — read as a pointer into whichever chunk sits there
// (the compiler's own source shows tens of thousands). So each word is
// written with WHERE it is and WHERE it points in terms that do not depend on
// the layout — the serial number of the read, the chunk and offset of the
// word, the serial number of the retired chunk and the offset into it — and
// tools/dangle_scan.sh runs the program twice, under two layouts: a pointer
// names the same chunk and offset in both, an integer does not. A word that is
// overwritten before its holder is read is not seen.
typedef struct { uintptr_t lo, hi; const char* fn; const char* op; const char* made; const char* word; long serial; } __blitz_dangle_range;
// A free written `unkept(...)`, by its site as the program names it
// (__blitz_arena_reset_unkept's `at`), and how many times it ran: what
// tools/unkept_scan.sh files against each such free of the compiler's source.
typedef struct { const char* at; long frees; } __blitz_dangle_word;
#define __BLZ_DANGLE_LIVE (1 << 16)
__BLZ_STATE __blitz_dangle_range* __blitz_dangle_ranges __BLZ_INIT(NULL);   // sorted by lo, disjoint
__BLZ_STATE long __blitz_dangle_nranges __BLZ_INIT(0), __blitz_dangle_capranges __BLZ_INIT(0);
__BLZ_STATE ArenaChunk* __blitz_dangle_live[__BLZ_DANGLE_LIVE];
__BLZ_STATE const char* __blitz_dangle_made[__BLZ_DANGLE_LIVE];
__BLZ_STATE int __blitz_dangle_nlive __BLZ_INIT(0);
__BLZ_STATE long __blitz_dangle_retired __BLZ_INIT(0);     // chunks retired so far: a retired chunk's serial
__BLZ_STATE long __blitz_dangle_reads __BLZ_INIT(0);       // arenas read so far: a read's serial
__BLZ_STATE long __blitz_dangle_words __BLZ_INIT(0);       // words written to the report
__BLZ_STATE long __blitz_dangle_lost __BLZ_INIT(0);        // what did not fit a table: the report says so
__BLZ_STATE long __blitz_dangle_frees __BLZ_INIT(0);       // resets and destroys read
__BLZ_STATE long long __blitz_dangle_bytes __BLZ_INIT(0);  // bytes of arena memory read
__BLZ_STATE const char* __blitz_dangle_site_fn __BLZ_INIT("(runtime)"); // set by the reset/destroy macros
__BLZ_STATE const char* __blitz_dangle_site_op __BLZ_INIT("free");
__BLZ_STATE const char* __blitz_dangle_cur_fn __BLZ_INIT("(runtime)");  // the free in progress
__BLZ_STATE const char* __blitz_dangle_cur_op __BLZ_INIT("free");
__BLZ_STATE const char* __blitz_dangle_cur_made __BLZ_INIT("(runtime)");
__BLZ_STATE const char* __blitz_dangle_site_word __BLZ_INIT(NULL);      // set by the unkept macros: the free about to run is that one
__BLZ_STATE const char* __blitz_dangle_cur_word __BLZ_INIT("-");        // the unkept free in progress, or "-"
__BLZ_STATE __blitz_dangle_word* __blitz_dangle_word_tab __BLZ_INIT(NULL);
__BLZ_STATE long __blitz_dangle_nword __BLZ_INIT(0), __blitz_dangle_capword __BLZ_INIT(0);
__BLZ_STATE FILE* __blitz_dangle_out __BLZ_INIT(NULL);
__BLZ_STATE int __blitz_dangle_on __BLZ_INIT(-1);

__BLZ_FN void __blitz_dangle_report(void);
__BLZ_FN int __blitz_dangle_enabled(void) {
    if (__blitz_dangle_on < 0) {
        // A descriptor the parent opened, not a path: the report is written
        // when the program exits, whatever the program's own grants let it open.
        const char* fd = getenv("BLITZ_DANGLE_SCAN");
        __blitz_dangle_on = fd != NULL && atoi(fd) > 2;
        if (__blitz_dangle_on) {
            __blitz_dangle_out = fdopen(atoi(fd), "a");
            if (__blitz_dangle_out == NULL) __blitz_stopf("dangle scan: descriptor %s is not open for writing", fd);
            atexit(__blitz_dangle_report);
        }
    }
    return __blitz_dangle_on;
}
__BLZ_FN void __blitz_dangle_add(ArenaChunk* c) {
    // The report is armed by the first arena, not the first free: a run
    // that frees nothing — a program the compiler rejects as it parses —
    // still writes its `run` line (frees=0), so a run with no report is one
    // the scan did not see end, never one with nothing to say (#746).
    (void)__blitz_dangle_enabled();
    if (__blitz_dangle_nlive < __BLZ_DANGLE_LIVE) {
        __blitz_dangle_made[__blitz_dangle_nlive] = "(runtime)";
        __blitz_dangle_live[__blitz_dangle_nlive++] = c;
    } else {
        __blitz_dangle_lost++;
    }
}
// The arena just made was made on line `site` of the program (__blitz_arena_created).
__BLZ_FN void __blitz_dangle_made_at(const ArenaChunk* first, const char* site) {
    if (site == NULL) return;
    for (int i = __blitz_dangle_nlive - 1; i >= 0; i--) {
        if (__blitz_dangle_live[i] == first) { __blitz_dangle_made[i] = site; return; }
    }
}
__BLZ_FN const char* __blitz_dangle_maker_of(const ArenaChunk* first) {
    for (int i = __blitz_dangle_nlive - 1; i >= 0; i--) if (__blitz_dangle_live[i] == first) return __blitz_dangle_made[i];
    return "(unknown)";
}
__BLZ_FN void __blitz_dangle_del(ArenaChunk* c) {
    for (int i = __blitz_dangle_nlive - 1; i >= 0; i--) {
        if (__blitz_dangle_live[i] != c) continue;
        __blitz_dangle_nlive--;
        __blitz_dangle_live[i] = __blitz_dangle_live[__blitz_dangle_nlive];
        __blitz_dangle_made[i] = __blitz_dangle_made[__blitz_dangle_nlive];
        return;
    }
}
// The retired range that holds address `v`, or NULL.
__BLZ_FN const __blitz_dangle_range* __blitz_dangle_find(uintptr_t v) {
    long lo = 0, hi = __blitz_dangle_nranges - 1;
    while (lo <= hi) {
        const long mid = lo + (hi - lo) / 2;
        const __blitz_dangle_range* r = &__blitz_dangle_ranges[mid];
        if (v < r->lo) hi = mid - 1;
        else if (v >= r->hi) lo = mid + 1;
        else return r;
    }
    return NULL;
}
// The unkept free at `at` runs once more.
__BLZ_FN void __blitz_dangle_word_ran(const char* at) {
    for (long i = 0; i < __blitz_dangle_nword; i++) {
        if (__blitz_dangle_word_tab[i].at == at || strcmp(__blitz_dangle_word_tab[i].at, at) == 0) { __blitz_dangle_word_tab[i].frees++; return; }
    }
    if (__blitz_dangle_nword == __blitz_dangle_capword) {
        const long cap = __blitz_dangle_capword > 0 ? __blitz_dangle_capword * 2 : 16;
        __blitz_dangle_word* grown = (__blitz_dangle_word*)realloc(__blitz_dangle_word_tab, sizeof(__blitz_dangle_word) * (size_t)cap);
        if (grown == NULL) { __blitz_dangle_lost++; return; }
        __blitz_dangle_word_tab = grown;
        __blitz_dangle_capword = cap;
    }
    __blitz_dangle_word_tab[__blitz_dangle_nword].at = at;
    __blitz_dangle_word_tab[__blitz_dangle_nword].frees = 1;
    __blitz_dangle_nword++;
}
// A chunk an arena gave up: its range is the freed arena's from now on.
// EVIDENCE(memint-retire): a chunk is retired
__BLZ_FN void __blitz_dangle_retire(ArenaChunk* c) {
    if (!__blitz_dangle_enabled()) { free(c); return; }
    if (__blitz_dangle_nranges == __blitz_dangle_capranges) {
        const long cap = __blitz_dangle_capranges > 0 ? __blitz_dangle_capranges * 2 : 1024;
        __blitz_dangle_range* grown = (__blitz_dangle_range*)realloc(__blitz_dangle_ranges, sizeof(__blitz_dangle_range) * (size_t)cap);
        if (grown == NULL) { __blitz_dangle_lost++; return; }
        __blitz_dangle_ranges = grown;
        __blitz_dangle_capranges = cap;
    }
    const uintptr_t at = (uintptr_t)c->buffer;
    long i = __blitz_dangle_nranges;
    while (i > 0 && __blitz_dangle_ranges[i - 1].lo > at) { __blitz_dangle_ranges[i] = __blitz_dangle_ranges[i - 1]; i--; }
    __blitz_dangle_ranges[i].lo = at;
    __blitz_dangle_ranges[i].hi = at + (uintptr_t)c->capacity;
    __blitz_dangle_ranges[i].fn = __blitz_dangle_cur_fn;
    __blitz_dangle_ranges[i].op = __blitz_dangle_cur_op;
    __blitz_dangle_ranges[i].made = __blitz_dangle_cur_made;
    __blitz_dangle_ranges[i].word = __blitz_dangle_cur_word;
    __blitz_dangle_ranges[i].serial = __blitz_dangle_retired++;
    __blitz_dangle_nranges++;
#if defined(__linux__)
    // The pages go back; the addresses do not.
    const uintptr_t pg = (uintptr_t)__BLZ_PAGE;
    const uintptr_t first = (at + pg - 1) & ~(pg - 1);
    const uintptr_t last = (at + (uintptr_t)c->capacity) & ~(pg - 1);
    if (last > first) madvise((void*)first, (size_t)(last - first), MADV_DONTNEED);
#endif
}
__BLZ_FN void __blitz_dangle_note(const __blitz_dangle_range* r, const char* holder, const char* at_fn, const char* at_op, long chunk_index, long long holder_offset, long long into_offset) {
    __blitz_dangle_words++;
    fprintf(__blitz_dangle_out, "word\t%ld\t%ld\t%lld\t%ld\t%lld\tfreed_in=%s\tby=%s\tarena_made_at=%s\theld_by_arena_made_at=%s\tfound_at=%s\t%s\tunkept=%s\n",
            __blitz_dangle_reads, chunk_index, holder_offset, r->serial, into_offset, r->fn, r->op, r->made, holder, at_fn, at_op, r->word);
}
// Every word the chunks from `first` on handed out — each chunk up to its
// offset (__BLZ_DANGLE_SYNC keeps the current one's exact): one inside a retired
// range is noted. Only that prefix can hold a word the program wrote: a chunk is
// never reused in this build, and an arena hands out nothing past its offset.
// So each handed-out byte is read once, at the free that retires its chunk or
// at exit, and the scan costs what the program allocates — not its frees times
// the capacity they reserve: read to its capacity, an arena of 105 MB reset
// 4,267 times with almost nothing in it cost 447 GB per compile (#957).
#if defined(__SANITIZE_ADDRESS__)
__attribute__((no_sanitize_address))
#endif
// EVIDENCE(memint-read): each chunk up to its offset
// EVIDENCE(memint-limits): only an arena's chunks are read
__BLZ_FN void __blitz_dangle_read(const ArenaChunk* first, const char* holder, const char* at_fn, const char* at_op) {
    __blitz_dangle_reads++;
    if (__blitz_dangle_nranges == 0) return;
    long chunk_index = -1;
    const uintptr_t lowest = __blitz_dangle_ranges[0].lo;
    const uintptr_t highest = __blitz_dangle_ranges[__blitz_dangle_nranges - 1].hi;
    for (const ArenaChunk* c = first; c != NULL; c = c->next) {
        const uintptr_t* w = (const uintptr_t*)c->buffer;
        const uintptr_t* e = (const uintptr_t*)(c->buffer + (c->offset & ~(int64_t)(sizeof(uintptr_t) - 1)));
        __blitz_dangle_bytes += c->offset;
        chunk_index++;
        for (; w < e; w++) {
            const uintptr_t v = *w;
            if (v < lowest || v >= highest) continue;
            const __blitz_dangle_range* r = __blitz_dangle_find(v);
            if (r != NULL) __blitz_dangle_note(r, holder, at_fn, at_op, chunk_index, (long long)((const char*)w - c->buffer), (long long)(v - r->lo));
        }
    }
}
// Arena `a` is being reset or destroyed, and continues on `fresh`: its memory
// is read before it is retired, and what it retires is this free's.
__BLZ_FN void __blitz_dangle_leaving(Arena* a, ArenaChunk* fresh) {
    // The read is only as wide as the current chunk's offset, which every bump
    // keeps up with the arena's (__BLZ_DANGLE_SYNC). Checked here, where the
    // arena is at hand, at every reset and destroy: a chunk offset BELOW the
    // arena's is a read that came up short — a bump with no sync — and counts
    // as lost, which tools/dangle_scan.sh fails on. Above is harmless (a line
    // reader that gives bytes back leaves the read wider), so it is not.
    if (a->current_chunk != NULL && a->current_chunk->offset < a->offset) __blitz_dangle_lost++;
    __blitz_dangle_cur_fn = __blitz_dangle_site_fn;
    __blitz_dangle_cur_op = __blitz_dangle_site_op;
    __blitz_dangle_site_fn = "(runtime)";
    __blitz_dangle_site_op = "free";
    __blitz_dangle_cur_made = __blitz_dangle_maker_of(a->first_chunk);
    __blitz_dangle_cur_word = __blitz_dangle_site_word != NULL ? __blitz_dangle_site_word : "-";
    __blitz_dangle_site_word = NULL;
    if (__blitz_dangle_enabled()) {
        __blitz_dangle_frees++;
        if (__blitz_dangle_cur_word[0] != '-') __blitz_dangle_word_ran(__blitz_dangle_cur_word);
        __blitz_dangle_read(a->first_chunk, __blitz_dangle_cur_made, __blitz_dangle_cur_fn, __blitz_dangle_cur_op);
    }
    for (int i = 0; i < __blitz_dangle_nlive; i++) {
        if (__blitz_dangle_live[i] == a->first_chunk) { __blitz_dangle_live[i] = fresh; break; }
    }
}
// The handle `h` of an arena a destroy written `unkept(...)` (at `at`, in `fn`)
// has just retired: every word of every live arena's memory that equals it is
// a `*Arena` kept past the free, and is noted as a data word is — where it is
// in terms of the read's serial, its chunk and offset, and what it points at as
// the handle's own serial (`into` is -1 - serial, never a chunk's), so the two
// layouts agree on it only when it is the handle both times.
//
// Read here, at the free, because the handle is an address on the freeing
// frame's stack: once that frame returns, the next `Arena` the program makes may
// sit at the same address, and a handle kept to the first would read as one of
// the second. What this does NOT see:
//   - a handle kept in memory that is no arena's (a caller's local, the stack),
//     as the data scan sees none there;
//   - a handle kept past a free that is NOT written `unkept(...)`: L015 judges
//     each of those itself, statically, and only a free the word is on waives
//     a keep the scan must then check (tools/unkept_scan.sh files the rest);
//   - a handle whose arena moved by value (returned, handed to an `Arena`
//     parameter) before any destroy: its old address ends with its frame and no
//     destroy is run there (L004's obligation moves with the value, so the
//     destroy, when it comes, is of the copy's address). A word on that destroy
//     answers for keeps of the copy, and a handle kept to the old address is
//     no keep the word waives: L015 judges it at the move;
//   - a `reset`: it retires no handle (the arena stays valid; only its memory
//     goes, and the data scan reads that).
// An integer that happens to equal the address in both layouts is a false
// word, never a missed one: the comparison of two layouts makes it rare, and a
// report is read by hand.
// DEBT(dangle-handle-read-per-free): every execution of an unkept destroy reads
// the memory of every live arena for the handle it retires, so the read grows
// as handles retired x live arena bytes (4.2 TB for src/main.blz; the corpus
// scan 14x master's).
__BLZ_STATE long __blitz_dangle_handles __BLZ_INIT(0);   // handles retired so far: a handle's serial
__BLZ_STATE long long __blitz_dangle_hbytes __BLZ_INIT(0);  // bytes of arena memory read for them
#if defined(__SANITIZE_ADDRESS__)
__attribute__((no_sanitize_address))
#endif
__BLZ_FN void __blitz_dangle_handle(uintptr_t h, const char* made, const char* at, const char* fn) {
    if (!__blitz_dangle_enabled()) return;
    const long serial = __blitz_dangle_handles++;
    for (int i = 0; i < __blitz_dangle_nlive; i++) {
        __blitz_dangle_reads++;
        long chunk_index = -1;
        for (const ArenaChunk* c = __blitz_dangle_live[i]; c != NULL; c = c->next) {
            const uintptr_t* w = (const uintptr_t*)c->buffer;
            // Up to what the chunk handed out, as __blitz_dangle_read reads
            // (__BLZ_DANGLE_SYNC keeps the current chunk's offset exact): a
            // handle the program kept is in what it allocated.
            const uintptr_t* e = (const uintptr_t*)(c->buffer + (c->offset & ~(int64_t)(sizeof(uintptr_t) - 1)));
            __blitz_dangle_hbytes += c->offset;
            chunk_index++;
            for (; w < e; w++) {
                if (*w != h) continue;
                __blitz_dangle_words++;
                fprintf(__blitz_dangle_out, "word\t%ld\t%ld\t%lld\t%ld\t0\tfreed_in=%s\tby=destroy\tarena_made_at=%s\theld_by_arena_made_at=%s\tfound_at=%s\thandle\tunkept=%s\n",
                        __blitz_dangle_reads, chunk_index, (long long)((const char*)w - c->buffer), -1 - serial, fn, made, __blitz_dangle_made[i], fn, at);
            }
        }
    }
}
__BLZ_FN void __blitz_dangle_report(void) {
    if (__blitz_dangle_out == NULL) return;
    // The arenas the program never freed are read now.
    for (int i = 0; i < __blitz_dangle_nlive; i++) __blitz_dangle_read(__blitz_dangle_live[i], __blitz_dangle_made[i], "(exit)", "exit");
    fprintf(__blitz_dangle_out, "run\tfrees=%ld\tretired_chunks=%ld\tbytes_read=%lld\tlive_at_exit=%d\twords=%ld\thandles=%ld\thandle_bytes_read=%lld\n",
            __blitz_dangle_frees, __blitz_dangle_nranges, __blitz_dangle_bytes, __blitz_dangle_nlive, __blitz_dangle_words, __blitz_dangle_handles, __blitz_dangle_hbytes);
    for (long i = 0; i < __blitz_dangle_nword; i++) fprintf(__blitz_dangle_out, "unkept\tat=%s\tfrees=%ld\n", __blitz_dangle_word_tab[i].at, __blitz_dangle_word_tab[i].frees);
    if (__blitz_dangle_lost > 0) fprintf(__blitz_dangle_out, "lost\t%ld\n", __blitz_dangle_lost);
    fclose(__blitz_dangle_out);
    __blitz_dangle_out = NULL;
}
#endif

__BLZ_FN Arena Arena_new(int64_t size) {  // blitz:public
    Arena a;
    if (size < 0) {
        __blitz_stopf("Arena: invalid arena size %lld", (long long)size);
    }
    // The scan build starts an arena as it restarts one: on what it has handed
    // out — nothing yet — so at least __BLZ_READY_MIN, never past its declared
    // size, which stays its chunk size (__blitz_dangle_fresh_size says why).
    // A macro, not a local: every other build compiles the line it always did.
#ifdef BLITZ_DANGLE_SCAN
#define __BLZ_DANGLE_FIRST(size) ((size) < __BLZ_READY_MIN ? (size) : __BLZ_READY_MIN)
#else
#define __BLZ_DANGLE_FIRST(size) (size)
#endif
    ArenaChunk* chunk = __blitz_chunk_take(__BLZ_DANGLE_FIRST(size));
    if (!chunk) {
        __blitz_stopf("Arena OOM: malloc(%lld) failed", (long long)size);
    }
    chunk->offset = 0;
    chunk->next = NULL;
#ifdef BLITZ_DANGLE_SCAN
    __blitz_dangle_add(chunk);
#endif

    a.first_chunk = chunk;
    a.current_chunk = chunk;
    a.default_chunk_size = size;
    a.growth_cap = 0;
    a.total_capacity = __BLZ_DANGLE_FIRST(size);
    a.used_before = 0;
    a.grow_want = 0;
    a.overflowed = 0;
    a.hard_cap = 0;

    a.memory = chunk->buffer;
    a.capacity = chunk->ready;   // the usable end: no cap is set yet (__blitz_arena_set_end)
    a.offset = 0;

    a.resource_cap = 64;
    a.resource_count = 0;
    a.resource_ptrs = (void**)malloc(sizeof(void*) * a.resource_cap);
    a.close_fns = (Result_void (**)(void*))malloc(sizeof(void*) * a.resource_cap);
    /* Checked like every other allocation here. These two were the only
       unchecked mallocs in the runtime, which made them the one path where a
       failure surfaced as a NULL deref inside Arena_track_resource rather than
       a diagnostic — and the realloc of these SAME two arrays is already
       checked below, so this was an inconsistency, not a policy. */
    if (!a.resource_ptrs || !a.close_fns) {
        __blitz_stopf("Arena OOM: resource table malloc(%lld entries) failed",
                      (long long)a.resource_cap);
    }
    a.__blitz_tasks = NULL;
    a.__blitz_channels = NULL;
    a.cancelling = 0;
    #ifdef BLITZ_DEFAULT_GRACE_MS
    a.grace_ms = BLITZ_DEFAULT_GRACE_MS;
    #else
    a.grace_ms = 5000;
    #endif
    static const pthread_mutex_t MUTEX_ZERO = PTHREAD_MUTEX_INITIALIZER;
    static const pthread_cond_t  COND_ZERO  = PTHREAD_COND_INITIALIZER;
    a.meta_mutex   = MUTEX_ZERO;
    a.task_done_cv = COND_ZERO;
    a.meta_inited = 1;
    a.oom_policy = 0; // default to OomPolicy.Abort
    a.next_pool_id = 0;
    a.peak = 0;
    a.grow_geometric = 0;
#ifdef __BLZ_PTAGS
    a.pt_foreign = 0;   // read by that build alone, so written by it alone: any other build's code is the code it was
#endif
    a.budget = NULL;
    // Where it was made is set by __blitz_arena_created, which whoever called
    // this wraps the call in — the caller knows the site, and this function is
    // not told it.
    a.site = NULL;
    a.destroyed_at = NULL;
#ifdef __BLZ_MOVES
    a.moved_at = NULL;
#endif
#ifdef BLITZ_TRACE_ARENAS
    // Its identity is fixed here, where every arena is made; its `create`
    // event is written by __blitz_arena_created, once its site is known.
    a.trace_id = __atomic_add_fetch(&__blitz_arena_seq, 1, __ATOMIC_RELAXED);
    a.trace_task = __blitz_task_self;
    a.trace_runtime = 0;
    a.trace_unannounced = 0;
    a.trace_made_capacity = size;
#endif
    return a;
}

// An arena just made, and the two things only its maker knows: `site`, where
// it was made (codegen passes the `<file>:<line>` of the statement as plain
// text; NULL when there is none), and `runtime`, 1 when the runtime owns the
// arena rather than a statement of the program. Codegen wraps every arena it
// makes in this (CodeGen_arena_made_open), in every build — a budget report
// names the site (R70 R3) — and the runtime its own
// (__BLITZ_ARENA_RUNTIME). Under `trace arenas` it also writes the arena's
// `create` event; test/api_test_trace_arena_id.sh counts that none is left out.
__BLZ_FN Arena __blitz_arena_created(Arena a, const char* site, int runtime) {
    a.site = site;
#ifdef BLITZ_DANGLE_SCAN
    __blitz_dangle_made_at(a.first_chunk, site);
#endif
#ifdef BLITZ_TRACE_ARENAS
    a.trace_runtime = runtime;
    // Under a runtime lock its `create` would wait in this thread's buffer and
    // could land after a later record about it: it is written ahead of the
    // arena's first other record instead (__blitz_trace_arena).
    if (__blitz_trace_locks > 0) {
        a.trace_unannounced = 1;
        a.trace_made_capacity = a.default_chunk_size;
    } else {
        __blitz_trace_arena(&a, "\"create\"", "capacity", a.default_chunk_size);
    }
#else
    (void)runtime;
#endif
    return a;
}
#define __BLITZ_ARENA_RUNTIME(made) __blitz_arena_created((made), NULL, 1)

__BLZ_FN Arena Arena_new_ex(int64_t size, int grace_ms) {  // blitz:public
    Arena a = Arena_new(size);
    a.grace_ms = grace_ms;
    return a;
}

// Forward declaration; defined in the concurrency runtime block below.
__BLZ_FN void _blitz_arena_cancel_and_join(Arena* a, const char* where);
__BLZ_FN void __blitz_arena_retire_channels(Arena* a);
__BLZ_FN void _blitz_arena_await_tasks(Arena* a, const char* where);

// ── Budgets: the record, the registry, the report (R70 R3) ─────────
// The report of one unobserved crossing is one wording wherever it is
// written: at its own stop (__blitz_budget_stop), beneath any other stop
// (__blitz_budget_also), and from a signal handler, which may format nothing
// (__blitz_budget_signal_lines). Each call writes its format as a literal
// (tools/lint_format_literal.sh); test/api_test_arena_budget.sh holds the three
// to the same text. `reached` is the arena's bytes in use since its last reset:
// they never shrink between resets, so it is that unit of work's peak.
// Who the arena is, as the report names it: `the arena made at app.blz:12`.
#define __BLZ_BUDGET_WHO(site) ((site) != NULL ? "the arena made at " : "an arena the runtime made"), ((site) != NULL ? (site) : "")
// What introduces the first Blitz frame of the chain a budget stop records
// (the record's `L` line, tools/stop_chain.sh): the allocation that crossed
// the cap, the bare call that dropped the refusal, or — under OomPolicy.Abort, which
// stops before the chunk is made — the allocation that needed it.
#define __BLZ_BUDGET_CROSSED "crossed by the allocation in"
#define __BLZ_BUDGET_DROPPED "its refusal dropped by the bare call in"
#define __BLZ_BUDGET_NEEDED "needed by the allocation in"

// The record of arena `a`'s crossing, made at the first one since its last
// reset and put on the registry.
__attribute__((noinline, cold)) __BLZ_FN __blitz_budget* __blitz_budget_of(Arena* a) {
    if (a->budget != NULL) return a->budget;
    __blitz_budget* b = (__blitz_budget*)malloc(sizeof(__blitz_budget));
    if (b == NULL) {
        __blitz_stopf("Arena OOM: malloc(%lld) failed recording a growth-cap crossing", (long long)sizeof(__blitz_budget));
    }
    b->id = __atomic_add_fetch(&__blitz_budget_seq, 1, __ATOMIC_RELAXED);
    b->site = a->site;
    b->cap = a->growth_cap;
    b->reached = __blitz_arena_in_use(a);
    b->unseen = 0;
    b->frames = NULL;
    b->nframes = 0;
    b->cut = 0;
    b->label = NULL;
    b->prev = NULL;
    __blitz_rt_lock(&__blitz_budgets_mu);
    b->next = __blitz_budgets;
    if (__blitz_budgets != NULL) __blitz_budgets->prev = b;
    __blitz_budgets = b;
    __blitz_rt_unlock(&__blitz_budgets_mu);
    a->budget = b;
    return b;
}
// From here the crossing is unobserved: keep where it became so, for the
// chain of the stop that will name it (`label` introduces its first frame).
__attribute__((noinline, cold)) __BLZ_FN void __blitz_budget_unseen(__blitz_budget* b, const char* label) {
    b->unseen = 1;
    free(b->frames);
    b->frames = __blitz_chain_capture(&b->nframes, &b->cut);
    b->label = label;
}
__BLZ_FN void __blitz_budget_unlink(__blitz_budget* b) {
    __blitz_rt_lock(&__blitz_budgets_mu);
    if (b->prev != NULL) b->prev->next = b->next; else if (__blitz_budgets == b) __blitz_budgets = b->next;
    if (b->next != NULL) b->next->prev = b->prev;
    b->prev = NULL;
    b->next = NULL;
    __blitz_rt_unlock(&__blitz_budgets_mu);
}
// The arena's reset ends the unit of work its crossing belonged to.
__attribute__((noinline, cold)) __BLZ_FN void __blitz_budget_free(Arena* a) {
    __blitz_budget* b = a->budget;
    if (b == NULL) return;
    __blitz_budget_unlink(b);
    free(b->frames);
    free(b);
    a->budget = NULL;
}
// THE budget stop: through the one stop, with the crossing's chain beneath.
__attribute__((noreturn, cold)) __BLZ_FN void __blitz_budget_stop(__blitz_budget* b) {
    // Off the registry first: the stop names every OTHER unobserved one too.
    __blitz_budget_unlink(b);
    // With no chain kept (no driver asked, or none could be kept), the stop
    // records its own stack, introduced as any other.
    __blitz_chain_give(b->frames, b->nframes, b->cut, b->frames != NULL ? b->label : NULL);
    __blitz_stopf("budget: %s%s crossed its growth cap of %lld bytes and reached %lld bytes in use, and the program never observed it \xE2\x80\x94 read arena.overflowed() before the arena is reset or destroyed",
                  __BLZ_BUDGET_WHO(b->site), (long long)b->cap, (long long)b->reached);
}
__attribute__((noinline, cold)) __BLZ_FN void __blitz_budget_also(void) {
    __blitz_rt_lock(&__blitz_budgets_mu);
    for (__blitz_budget* b = __blitz_budgets; b != NULL; b = b->next) {
        if (!b->unseen) continue;
        // The test harness's pipe inside a test child, stderr (unbuffered) otherwise.
        dprintf(__blitz_defect_fd >= 0 ? __blitz_defect_fd : 2,
                "budget: %s%s crossed its growth cap of %lld bytes and reached %lld bytes in use, and the program never observed it \xE2\x80\x94 read arena.overflowed() before the arena is reset or destroyed\n",
                __BLZ_BUDGET_WHO(b->site), (long long)b->cap, (long long)b->reached);
    }
    __blitz_rt_unlock(&__blitz_budgets_mu);
}
#ifdef BLZ_HAS_STOP_CHAIN
// The same lines from a signal handler: write(2) only, and no lock — a handler
// may take none, and the process is ending.
__BLZ_FN void __blitz_budget_signal_lines(void) {
    struct __blitz_chain_out o;
    o.fd = 2;
    o.n = 0;
    for (__blitz_budget* b = __blitz_budgets; b != NULL; b = b->next) {
        if (!b->unseen) continue;
        __blitz_chain_put(&o, "budget: ");
        __blitz_chain_put(&o, b->site != NULL ? "the arena made at " : "an arena the runtime made");
        if (b->site != NULL) __blitz_chain_put(&o, b->site);
        __blitz_chain_put(&o, " crossed its growth cap of ");
        __blitz_chain_num(&o, (uint64_t)b->cap, 10);
        __blitz_chain_put(&o, " bytes and reached ");
        __blitz_chain_num(&o, (uint64_t)b->reached, 10);
        __blitz_chain_put(&o, " bytes in use, and the program never observed it \xE2\x80\x94 read arena.overflowed() before the arena is reset or destroyed\n");
    }
    __blitz_chain_flush(&o);
}
#endif
// A crossing nothing observed and no reset or destroy found: the first one
// stops. Called when a test's body has returned, before the harness reports it
// (codegen-internal, CodeGen_emit_test_report), and as the process exits.
__attribute__((noinline, cold)) __BLZ_FN void __blitz_budget_settle(void) {
    __blitz_budget* hit = NULL;
    __blitz_rt_lock(&__blitz_budgets_mu);
    for (__blitz_budget* b = __blitz_budgets; b != NULL; b = b->next) {
        if (b->unseen) { hit = b; break; }
    }
    __blitz_rt_unlock(&__blitz_budgets_mu);
    if (hit != NULL) __blitz_budget_stop(hit);
}
// Registered by __blitz_start. A stop under way has named them already.
__BLZ_FN void __blitz_budget_at_exit(void) {
    if (__blitz_stopping) return;
    __blitz_stop_in_exit = 1;
    __blitz_budget_settle();
}
// (The budget helpers are out of line and cold: they run only at a crossing,
// a refusal dropped, a reset of a crossed arena or a stop, and a copy inlined
// at every bare call statement would grow every program for nothing.)
//
// A bare call statement dropped an Error (__BLITZ_DROP): the refusal behind it
// was not heard after all. The typechecker lets a Result<void> call stand bare
// only when every Error it returns is LimitError.ArenaBudget, so the Error is
// the refusal this thread delivered last — found by its id, never by a
// pointer, since the arena may be gone (an id is never reused).
__attribute__((noinline, cold)) __BLZ_FN void __blitz_budget_dropped(void) {
    const int64_t id = __blitz_refusal;
    if (id == 0) return;
    __blitz_refusal = 0;
    __blitz_budget* hit = NULL;
    __blitz_rt_lock(&__blitz_budgets_mu);
    for (__blitz_budget* b = __blitz_budgets; b != NULL; b = b->next) {
        if (b->id == id) { hit = b; break; }
    }
    __blitz_rt_unlock(&__blitz_budgets_mu);
    if (hit != NULL && !hit->unseen) __blitz_budget_unseen(hit, __BLZ_BUDGET_DROPPED);
}
// Codegen-internal: the expression-statement form of a call whose Result is
// dropped (CodeGen_emit_stmt). `r` is evaluated once.
#define __BLITZ_DROP(r) ((r).ok ? (void)0 : __blitz_budget_dropped())

// ── Growth reserve: a buffer moved because it could not be extended in place
// takes a chunk with room for its next doubling ─────────────────────────────
// A container's doubling first tries to extend its buffer where it stands
// (arena_try_extend: the arena's last allocation, and the chunk has room); when
// that fails, the extend records the size it was asked for (`grow_want`), and
// the container allocates exactly that size to move the buffer. An allocation
// of that size that reaches the slow path is that move. Without a reserve it
// took a chunk of exactly its size (or the arena's chunk size, if larger), the
// buffer filled that chunk, so the next doubling could never extend in place,
// and every doubling copied the buffer and left the old one behind: 10M i64
// pushed peaked at 206 MB where malloc's realloc takes 79 MB
// (benchmark/arena_memory, w1_vec). Its chunk holds __BLZ_GROW_RESERVE times
// the request instead, so the next doubling extends in place inside it and
// only every other one moves the buffer.
//
// The runtime decides, not the call site: every container that tries the
// extend first — Vec, StringBuilder, Buffer, Deque, the JSON arrays, a
// hand-written one, Stdin_readLine and __blitz_read_pipe_all here — gets it
// with no name to know. A buffer that cannot extend in place (a HashMap's
// rehash, a JSON object's two arrays) never asks, and takes plain chunks: their
// headroom would only hold other allocations. The record is cleared by the
// first slow-path allocation after it and by a reset; a move that fits the
// current chunk leaves it standing, so a later allocation of exactly that size
// past the chunk takes the reserve too (counted in R97 with a scratch
// counter: 0 such allocations compiling the compiler and in every benchmark).
//
// Only above the arena's chunk size (a smaller request takes a whole chunk,
// which is headroom already), never for a geometric arena (a channel slab
// doubles already), never past __BLZ_ALLOC_LIMIT, and never past what the caps
// still allow (room no allocation could use is not reserved). A chunk with
// headroom that the C allocator refuses is asked for again at the exact size,
// so a reserve never fails an allocation that fits today. The headroom costs no
// cap anything: caps count bytes in use (above).
//
// x2, measured (R97): peak RSS below today's at every size of a Vec
// from 0.8 MB to 241 MB live (0.57-0.92x), page faults below today's in a reset
// loop at every size, and the same bytes held from the C allocator as exact
// chunks on average. x4 lowered the peak further on average but raised it at
// some sizes, held a third more, and took five to six times the page faults of
// x2 in a reset loop at 4-14 MB live.
#define __BLZ_GROW_RESERVE ((int64_t)2)

// The caps' verdict on an allocation that puts `need` bytes in use (`wrapped`:
// that sum overflowed). 1 admits it; 0 is a refusal the caller returns as NULL
// (a fallible allocation under OomPolicy.Fail); a stop does not return. `size` and
// `chunk` (the chunk the allocation needs, 0 when it fits the current one) only
// word the reports. The verdicts are the ones a cap has always given, counted
// in bytes in use.
// The crossing itself is out of line and cold: one copy of the reports, not
// one per call of the verdict below.
__attribute__((noinline, cold)) __BLZ_FN int __blitz_arena_cross(Arena* a, int64_t need, int wrapped, int64_t size, int is_try) {
    const int64_t in_use = __blitz_arena_in_use(a);
    // A genuine runaway. hard_cap is the one ceiling that still kills the
    // process — the abort keeps a home, just not the one below.
    if (a->hard_cap > 0 && (wrapped || need > a->hard_cap)) {
        __blitz_stopf("Arena hard cap exceeded! Requested: %lld, In use: %lld, Hard Cap: %lld",
                      (long long)size, (long long)in_use, (long long)a->hard_cap);
    }
    if (a->oom_policy == 1) { // OomPolicy.Fail = 1
        const int was_marked = a->overflowed;
        __blitz_budget* b = __blitz_budget_of(a);
        // The arena records the crossing whichever path met it: the bare
        // spelling of a budget-only command (`v.push(x)`) is legal only
        // because `arena.overflowed()` reads the refusal it drops.
        a->overflowed = 1;
        // A fallible allocation still reports by returning NULL, which is
        // what Vec_push and the other container commands turn into an
        // Error: a refusal DELIVERED, so the crossing is heard — unless
        // the program drops that Error (__blitz_budget_dropped).
        if (is_try) {
            b->unseen = 0;
            __blitz_refusal = b->id;
            return 0;
        }
        // Everything else — the non-fallible allocations of std/ — reaches
        // here, and aborting is what made a growth cap a liability: WITHOUT
        // the cap this same allocation would simply have grown the arena and
        // the program would have kept running. So mark and grow. The
        // overshoot is bounded by one unit of work, which the author ends
        // with Arena_reset — and it is bounded by hard_cap above when one is
        // set. Until `arena.overflowed()` is read, the crossing is
        // unobserved, and a reset or destroy that finds it so stops.
        if (!was_marked) __blitz_budget_unseen(b, __BLZ_BUDGET_CROSSED);
        return 1;
    }
    // OomPolicy.Abort, the default: a crossing the program cannot observe at
    // all, so it stops here, with the chain of this allocation.
    __blitz_chain_give(NULL, 0, 0, __BLZ_BUDGET_NEEDED);
    __blitz_stopf("budget: %s%s had %lld bytes in use and needed %lld more, past its growth cap of %lld bytes \xE2\x80\x94 under OomPolicy.Abort, the default policy, a crossing stops the program; to handle it as a value, call arena.setOomPolicy(1) and read arena.overflowed()",
                  __BLZ_BUDGET_WHO(a->site), (long long)in_use, (long long)size, (long long)a->growth_cap);
}
__BLZ_FN int __blitz_arena_admit(Arena* a, int64_t need, int wrapped, int64_t size, int is_try) {
    if (!wrapped && (a->hard_cap <= 0 || need <= a->hard_cap) && (a->growth_cap <= 0 || need <= a->growth_cap)) return 1;
    return __blitz_arena_cross(a, need, wrapped, size, is_try);
}

// Every allocation the current chunk's usable end does not admit: one past a
// cap's room (placed in the chunk if the caps admit it), one past its ready
// bytes (placed in it, or in a warm chunk of its capacity), or one the chunk has
// no room for (placed at the start of a new chunk). `align` is a power of two.
// EVIDENCE(memint-chunks): an allocation that does not fit links a new chunk
__attribute__((noinline)) __BLZ_FN void* _arena_grow_slow(Arena* a, int64_t size, int64_t align, int is_try, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "an allocation", where);
    // An allocation of the limit or more: no chunk holds one (see
    // __BLZ_ALLOC_LIMIT), so every such request lands here, the fallible ones too.
    if (size >= __BLZ_ALLOC_LIMIT) __blitz_alloc_limit_stop(size);
    // The move of a buffer arena_try_extend could not grow (the reserve above):
    // the record is read once and cleared.
    const int grow = a->grow_want != 0 && a->grow_want == size;
    a->grow_want = 0;
    const int64_t in_use = __blitz_arena_in_use(a);
    int64_t need;
    int64_t new_size;
    ArenaChunk* new_chunk;
    // Room left in the current chunk: the usable end stopped short of the
    // chunk's end, so a cap's room ran out — or a cap changed since the end
    // was set. The caps decide, counting the padding and the allocation.
    {
        const int64_t aligned_off = (a->offset + (align - 1)) & ~(align - 1);
        int64_t end_off;
        if (!__builtin_add_overflow(aligned_off, size, &end_off) && end_off <= a->current_chunk->capacity) {
            const int wrapped = __builtin_add_overflow(a->used_before, end_off, &need);
            if (!__blitz_arena_admit(a, need, wrapped, size, is_try)) return NULL;
            ArenaChunk* const cur = a->current_chunk;
            if (end_off > cur->ready) {
                // Past the ready bytes. Cold pages are not made ready while the
                // pool holds a chunk of this capacity warm for as many ("A
                // chunk RESERVED is not a chunk used"): the arena goes on in
                // that one, as in a new chunk. The caps admitted at least what
                // it puts in use there, the allocation without this padding.
                if (cur != a->first_chunk && cur->maplen != 0) {
                    const int64_t cold = __blitz_chunk_ready_for(cur, end_off) - (cur->warm > cur->ready ? cur->warm : cur->ready);
                    new_chunk = cold > 0 ? __blitz_chunk_take_as(cur->capacity, cold > size ? cold : size) : NULL;
                    if (new_chunk != NULL) {
                        new_size = new_chunk->capacity;
                        need = in_use + size;
                        goto place;
                    }
                }
                __blitz_chunk_prepare(cur, end_off);
            }
            a->offset = end_off;
            __BLZ_DANGLE_SYNC(a);
            __blitz_arena_set_end(a);
            if (need > a->peak) a->peak = need;
            if (a->budget != NULL && need > a->budget->reached) a->budget->reached = need;
            return a->memory + aligned_off;
        }
    }
    // A new chunk. What it puts in use is the allocation alone: the current
    // chunk's unbumped tail is no byte any allocation got (and a fresh chunk's
    // buffer is page-aligned, past any alignment asked for).
    const int wrapped = __builtin_add_overflow(in_use, size, &need);
    if (!__blitz_arena_admit(a, need, wrapped, size, is_try)) return NULL;
    // A chunk reserves max(default, size) bytes.
    // EVIDENCE(memint-chunk-size): at least the default and the request, with headroom given up where the system refuses it
    new_size = a->default_chunk_size;
    // EVIDENCE(memint-chunk-size): the request where it is larger than the default
    if (size > new_size) {
        new_size = size;
    }
    const int64_t exact = new_size;
    // A geometric arena's chunk is at least everything it already holds, so the
    // number of chunks is logarithmic in what was put in it. A channel slab
    // starts small (its first chunk fits a typical message, not the largest
    // one); with a fixed default, a message made of many small allocations past
    // that first chunk would have cost one malloc per allocation.
    if (a->grow_geometric) {
        if (a->total_capacity > new_size) new_size = a->total_capacity;
    } else if (grow && size > a->default_chunk_size) {
        // The growth reserve, within the allocation limit and what the caps
        // still allow (a cap that admitted `need` leaves room >= size).
        int64_t want;
        if (__builtin_mul_overflow(size, __BLZ_GROW_RESERVE, &want) || want >= __BLZ_ALLOC_LIMIT) want = __BLZ_ALLOC_LIMIT - 1;
        const int64_t lim = __blitz_arena_cap_limit(a);
        if (lim > 0 && !wrapped && lim - in_use < want) want = lim - in_use;
        if (want > new_size) new_size = want;
    }
#ifdef BLITZ_DANGLE_SCAN
    // Doubling what the arena holds, never past what the default build takes
    // (__blitz_dangle_fresh_size says why).
    {
        int64_t g = a->total_capacity < __BLZ_READY_MIN ? __BLZ_READY_MIN : a->total_capacity;
        if (g < size) g = size;
        if (g < new_size) new_size = g;
    }
#endif
    new_chunk = __blitz_chunk_take(new_size);
    if (!new_chunk && new_size > exact && !a->grow_geometric) {
        new_size = exact;   // no room for the headroom: the exact chunk, as without a reserve
        new_chunk = __blitz_chunk_take(new_size);
    }
    if (!new_chunk) {
        // The system's refusal is no crossing of a cap, which is all that a NULL says and
        // `arena.overflowed()` records: under OomPolicy.Fail a bare `v.push(x)` would lose the
        // element and nothing would tell.
        __blitz_stopf("Arena OOM: malloc(%lld) failed in auto-grow", (long long)new_size);
    }

place:
    // Sync current chunk's offset before moving to next
    // EVIDENCE(memint-cache): the offset is written back when the arena leaves the chunk
    a->current_chunk->offset = a->offset;
    a->used_before = in_use;

    if (size > new_chunk->ready) __blitz_chunk_prepare(new_chunk, size);
    new_chunk->offset = size; // first allocation placed
    new_chunk->next = NULL;

    // EVIDENCE(memint-stable): growth links a chunk and moves nothing
    a->current_chunk->next = new_chunk;
    __atomic_store_n(&a->current_chunk, new_chunk, __ATOMIC_RELAXED);
    // What the arena holds: no cap reads it, and it cannot wrap before malloc
    // has refused (every chunk is below __BLZ_ALLOC_LIMIT and was malloc'd).
    a->total_capacity += new_size;
    // The peak is kept HERE and at a reset, so no allocation that fits its
    // usable end pays for it (R76 V2.7): bytes in use only grow between
    // resets, and Arena_peak adds the bytes in use now.
    if (in_use > a->peak) a->peak = in_use;
    if (a->budget != NULL && need > a->budget->reached) a->budget->reached = need;

    // Update fast path shortcuts
    a->memory = new_chunk->buffer;
    a->offset = size;
    __blitz_arena_set_end(a);

    return new_chunk->buffer;
}

// The bump primitive. `align` is the allocation's OWN required alignment —
// `_Alignof(T)` at every site that knows T, and BLITZ_ALIGN only where the
// caller genuinely has no type. Callers pass a compile-time constant, so with
// the definition visible in this single TU the whole alignment computation
// folds away and the fast path is the same four instructions it always was:
// the caps are in `capacity` (the usable end), not in a test of their own.
//
// A fresh chunk starts its buffer on a page boundary (__blitz_chunk_buffer) —
// at or above anything _Alignof can hand us, which is why an allocation that
// opens a chunk needs no padding.
//
// `is_try` is a constant at every caller: the two entries below are the one
// body.
//
// No callers depend on same-chunk co-location.
//
// The fast path is the live check too: it admits only an allocation that ENDS
// BELOW the usable end, and an arena with no chunk (destroyed, never made) has
// a usable end of 0, so every allocation in one — of zero bytes too — reaches
// _arena_grow_slow, which checks it (__blitz_arena_live). An allocation that
// exactly fills the usable end takes the slow path, which places it in the
// same chunk.
__attribute__((always_inline)) static inline void* __blitz_bump(Arena* a, int64_t size, int64_t align, int is_try, const char* where) {   // arena-core: its fast path admits no allocation in an arena with no chunk (above), and its slow path checks
    // A non-positive or non-power-of-two alignment can only come from a caller
    // computing one by hand; fall back to the conservative width rather than
    // building a mask that mis-aligns. (`_Alignof` never produces either.)
    if (align <= 0 || (align & (align - 1)) != 0) align = BLITZ_ALIGN;
    int64_t aligned_off = (a->offset + (align - 1)) & ~(align - 1);
    int64_t end_off;
    // Fast path requires a non-negative size and an overflow-free bump; a wrapped
    // `aligned_off + size` must never pass the capacity check (that was the OOB hole).
    // No limit test here: a chunk's capacity is below __BLZ_ALLOC_LIMIT, so
    // `end_off <= a->capacity` rejects an allocation of the limit or more.
    if (size >= 0 && !__builtin_add_overflow(aligned_off, size, &end_off) && end_off < a->capacity) {
        void* ptr = a->memory + aligned_off;
        a->offset = end_off;
        __BLZ_DANGLE_SYNC(a);
        return ptr;
    }
    // The program's defect, on the fallible path too: its NULL says one thing, that
    // the arena's growth cap was reached.
    if (size < 0) __blitz_stopf("Arena: rejected invalid allocation size %lld", (long long)size);
    return (_arena_grow_slow)(a, size, align, is_try, where);
}
// EVIDENCE(memint-cleared): bumps and returns the bytes as they are
__BLZ_FN void* arena_alloc_aligned(Arena* a, int64_t size, int64_t align, const char* where) {
    __BLZ_ARENA_IN(a, where);
    return (__blitz_bump)(a, size, align, 0, where);
}
#define arena_alloc_aligned(...) arena_alloc_aligned(__VA_ARGS__, __BLZ_HERE)  // blitz:public
// The fallible twin of arena_alloc_aligned — same alignment rule, same folding.
__BLZ_FN void* arena_try_alloc_aligned(Arena* a, int64_t size, int64_t align, const char* where) {
    __BLZ_ARENA_IN(a, where);
    return (__blitz_bump)(a, size, align, 1, where);
}
#define arena_try_alloc_aligned(...) arena_try_alloc_aligned(__VA_ARGS__, __BLZ_HERE)  // blitz:public

// What the runtime allocates for the compiler (Arena_allocNode and the
// registries) and what a program allocates by a type (arenaAllocTyped) starts
// zero-filled, as every `T.alloc` does: an arena's memory may
// be a chunk another arena gave back to the chunk pool, still holding that
// arena's bytes, and a field its constructor does not set reads them. A field
// added to the struct later is zero until something stores it — the shape of
// ASTNode.denotes, which ASTNode_new never set and a reused chunk handed back
// as a dangling Ty to the parser's type-argument mangling.
__BLZ_FN void* __blitz_alloc_zeroed(Arena* a, int64_t size, int64_t align, const char* where) {
    __BLZ_ARENA_IN(a, where);
    void* p = (arena_alloc_aligned)(a, size, align, where);
    memset(p, 0, (size_t)size);
    return p;
}
#define __blitz_alloc_zeroed(...) __blitz_alloc_zeroed(__VA_ARGS__, __BLZ_HERE)
// The fallible twin: NULL where the arena refuses, and nothing is written.
__BLZ_FN void* __blitz_try_alloc_zeroed(Arena* a, int64_t size, int64_t align, const char* where) {
    __BLZ_ARENA_IN(a, where);
    void* p = (arena_try_alloc_aligned)(a, size, align, where);
    if (p != NULL) memset(p, 0, (size_t)size);
    return p;
}
#define __blitz_try_alloc_zeroed(...) __blitz_try_alloc_zeroed(__VA_ARGS__, __BLZ_HERE)

// The untyped entry point Blitz source names through its FFI declaration, and
// codegen's for `alloc T {...}`. It cannot read an alignment off anything, so it
// takes the conservative width.
__BLZ_FN void* Arena_allocBytes(Arena* a, int64_t size, const char* where) {   // arena-in: handed on unread to one that checks it, by the same line
    return (arena_alloc_aligned)(a, size, BLITZ_ALIGN, where);
}
#define Arena_allocBytes(...) Arena_allocBytes(__VA_ARGS__, __BLZ_HERE)
// The name a C header may call it by. No emitted call spells it, so a program's
// local of this name hides nothing.
__BLZ_FN void* arena_alloc(Arena* a, int64_t size, const char* where) {   // arena-in: handed on unread to one that checks it, by the same line; blitz:public, a C header calls it
    return (Arena_allocBytes)(a, size, where);
}
#define arena_alloc(...) arena_alloc(__VA_ARGS__, __BLZ_HERE)

// --- @derive(Hash) float-field bit-pattern hashing ---
// Codegen emits a call to one of these, instead of a bare `(u64)self->f` cast,
// for an f64/f32 field of a @derive(Hash) struct (CodeGen_emit_derive_hash,
// src/codegen_types.blz). A float-to-integer VALUE conversion is C undefined
// behaviour whenever the value is out of the target's range, and even in
// range it collapses distinct values to the same integer (0.5 and 0.25 both
// truncate to 0) — so it is not a hash at all, just a coincidence that
// sometimes fails to collide. Hashing the IEEE-754 BIT PATTERN instead is
// always well-defined and injective (modulo NaN) over the float's own domain.
// `memcpy` into the differently-typed integer is the standard's own
// type-punning idiom (a `union` read of the inactive member is *also*
// technically UB pre-C11, and less portable than this). Internal
// (`__blitz_` prefix) — not a public stdlib name, so no std/*.blz decl and no
// is_ffi_builtin entry (same shape as __blitz_fmt_*).
//
// +0.0 and -0.0 compare EQUAL under Blitz's derived Equal (a plain C `==`),
// so the HashMap invariant `a == b => hash(a) == hash(b)` requires them to
// hash equal too — but their bit patterns differ (sign bit). Both helpers
// normalize -0.0 to +0.0 before reading the bits. NaN is unconstrained here
// exactly as it is for Equal (`NaN == NaN` is false in C, so two NaN structs
// are already unequal under the derived Equal; nothing requires their hashes
// to agree, and this reads whatever bit pattern the NaN happens to carry).
__BLZ_FN uint64_t __blitz_hash_bits_f64(f64 v) {
    if (v == 0.0) v = 0.0;   // normalize -0.0 -> +0.0
    uint64_t bits;
    memcpy(&bits, &v, sizeof(bits));
    return bits;
}
__BLZ_FN uint64_t __blitz_hash_bits_f32(f32 v) {
    if (v == 0.0f) v = 0.0f;   // normalize -0.0f -> +0.0f
    uint32_t bits32;
    memcpy(&bits32, &v, sizeof(bits32));
    return (uint64_t)bits32;
}

// --- @derive(Clone) cycle-detection memo ---
// A src-pointer -> dst-pointer map threaded through the `__clone_m` variants the
// codegen emits for potentially-cyclic Clone structs (a struct that reaches
// itself through a pointer field). Before deep-cloning a pointee, the generated
// code looks the source pointer up here: a hit means we've already cloned that
// node, so it returns the existing clone and closes the cycle instead of
// recursing forever. Acyclic Clone structs never touch this — their codegen is
// unchanged and pays zero overhead. Backing storage lives in the destination
// arena (no malloc).
//
// Implemented as an open-addressing (linear-probing) hash table keyed by the
// source pointer, so get/put are O(1) amortized and a clone of N nodes is O(N)
// overall. `cap` is always a power of two; a NULL key marks an empty slot
// (clone sources are never NULL — get is only called on non-NULL pointers, and
// put only stores real nodes).
typedef struct {
    void** keys;   // source pointers; NULL = empty slot
    void** vals;   // destination pointers, parallel to keys
    int64_t len;   // occupied slots
    int64_t cap;   // power of two
    Arena* arena;
} CloneMemo;

__BLZ_FN uint64_t clone_memo_hash(void* p) {
    // fibonacci/murmur-style finalizer over the pointer bits
    uint64_t h = (uint64_t)(uintptr_t)p;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33;
    return h;
}

__BLZ_FN CloneMemo clone_memo_new(Arena* arena, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    CloneMemo m;
    m.cap = 16;
    m.len = 0;
    m.arena = arena;
    m.keys = (void**)(arena_alloc_aligned)(arena, sizeof(void*) * m.cap, _Alignof(void*), where);
    m.vals = (void**)(arena_alloc_aligned)(arena, sizeof(void*) * m.cap, _Alignof(void*), where);
    for (int64_t i = 0; i < m.cap; i++) { m.keys[i] = NULL; }
    return m;
}
#define clone_memo_new(...) clone_memo_new(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN void* clone_memo_get(CloneMemo* m, void* src) {
#ifdef __BLZ_PTAGS
    src = __BLZ_PA(src);   // a node is known by its address: a tag is not part of it
#endif
    uint64_t mask = (uint64_t)m->cap - 1;
    uint64_t i = clone_memo_hash(src) & mask;
    while (m->keys[i] != NULL) {
        if (m->keys[i] == src) return m->vals[i];
        i = (i + 1) & mask;
    }
    return NULL;
}

__BLZ_FN void clone_memo_put(CloneMemo* m, void* src, void* dst, const char* where) {
#ifdef __BLZ_PTAGS
    src = __BLZ_PA(src);
#endif
    // Grow at 3/4 load factor, rehashing every live entry into the new table.
    if ((m->len + 1) * 4 >= m->cap * 3) {
        int64_t ncap = m->cap * 2;
        void** nk = (void**)(arena_alloc_aligned)(m->arena, sizeof(void*) * ncap, _Alignof(void*), where);
        void** nv = (void**)(arena_alloc_aligned)(m->arena, sizeof(void*) * ncap, _Alignof(void*), where);
        for (int64_t i = 0; i < ncap; i++) { nk[i] = NULL; }
        uint64_t nmask = (uint64_t)ncap - 1;
        for (int64_t i = 0; i < m->cap; i++) {
            if (m->keys[i] != NULL) {
                uint64_t j = clone_memo_hash(m->keys[i]) & nmask;
                while (nk[j] != NULL) { j = (j + 1) & nmask; }
                nk[j] = m->keys[i];
                nv[j] = m->vals[i];
            }
        }
        m->keys = nk;
        m->vals = nv;
        m->cap = ncap;
    }
    uint64_t mask = (uint64_t)m->cap - 1;
    uint64_t i = clone_memo_hash(src) & mask;
    while (m->keys[i] != NULL) {
        if (m->keys[i] == src) { m->vals[i] = dst; return; }  // overwrite
        i = (i + 1) & mask;
    }
    m->keys[i] = src;
    m->vals[i] = dst;
    m->len++;
}
#define clone_memo_put(...) clone_memo_put(__VA_ARGS__, __BLZ_HERE)

// --- Generic HashMap<K, V> key hashing ---
// Non-negative i64 hash for integer-scalar keys (splitmix64 finalizer — good
// avalanche, so sequential keys don't cluster under linear probing). Emitted
// by the `__key_hash` codegen intrinsic; no Blitz source ever names it.
__BLZ_FN i64 __blitz_hash_i64(i64 x) {
    u64 z = (u64)x;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    z = z ^ (z >> 31);
    return (i64)(z & 0x7FFFFFFFFFFFFFFFULL);
}

// --- Unit-test assert intrinsics ---
// Self-contained string equality: the `assertEq` string path, and every string
// a `match` compares against a pattern (codegen_match.blz). Forced inline so
// the length test — what rejects nearly every arm — costs no call even in an
// -O0 build; `memcmp` runs only for an equal length, and never on the null
// `data` an empty string may have.
__attribute__((always_inline)) static inline bool __blitz_streq(string a, string b, const char* where) {
    __blitz_live_s(a, where);
    __blitz_live_s(b, where);
    if (__BLZ_SLEN(a) != __BLZ_SLEN(b)) return false;
    return __BLZ_SLEN(a) == 0 || memcmp(BLZ_CSTR(a.data), BLZ_CSTR(b.data), (size_t)__BLZ_SLEN(a)) == 0;
}
#define __blitz_streq(...) __blitz_streq(__VA_ARGS__, __BLZ_HERE)
// A string `match` arm comparing its scrutinee with a literal; under the
// match's hoisted test (`ok`) the scrutinee is checked only when that test
// failed. The literal is checked too, as every string the runtime reads is:
// it owns no arena (tag 0), so its check is one compare a compiler folds.
// Its stop names the arm's line.
__attribute__((always_inline)) static inline bool __blitz_streq_lit(string a, string lit, const char* where) {
    if (__BLZ_SLEN(a) != __BLZ_SLEN(lit)) return false;
    if (__BLZ_SLEN(a) == 0) return true;
    __blitz_live_s(a, where);
    __blitz_live_s(lit, where);
    return memcmp(BLZ_CSTR(a.data), BLZ_CSTR(lit.data), (size_t)__BLZ_SLEN(a)) == 0;
}
#define __blitz_streq_lit(...) __blitz_streq_lit(__VA_ARGS__, __BLZ_HERE)
__attribute__((always_inline)) static inline bool __blitz_streq_lit_if(bool ok, string a, string lit, const char* where) {
    if (__BLZ_SLEN(a) != __BLZ_SLEN(lit)) return false;
    if (__BLZ_SLEN(a) == 0) return true;
    if (!ok) __blitz_live_s(a, where);
    __blitz_live_s(lit, where);
    return memcmp(BLZ_CSTR(a.data), BLZ_CSTR(lit.data), (size_t)__BLZ_SLEN(a)) == 0;
}
#define __blitz_streq_lit_if(...) __blitz_streq_lit_if(__VA_ARGS__, __BLZ_HERE)
// Build a value-aware failure message into the per-test ambient arena. Codegen
// emits a call to one of these from `assertEq` / `assertNe` / `assert`.
__BLZ_FN string __blitz_assert_msg(Arena* a, const char* prefix, const char* got, const char* want, const char* op, const char* where) {
    int n = snprintf(NULL, 0, "%s: expected %s%s, got %s", prefix, op, want, got);
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "%s: expected %s%s, got %s", prefix, op, want, got);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
__BLZ_FN string __blitz_diff_i64(Arena* a, int64_t got, int64_t want, bool ne, const char* where) {
    __BLZ_ARENA_IN(a, where);
    char gb[32]; char wb[32];
    snprintf(gb, sizeof(gb), "%lld", (long long)got);
    snprintf(wb, sizeof(wb), "%lld", (long long)want);
    return (__blitz_assert_msg)(a, "assertion failed", gb, wb, ne ? "!= " : "", where);
}
#define __blitz_diff_i64(...) __blitz_diff_i64(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_diff_u64(Arena* a, uint64_t got, uint64_t want, bool ne, const char* where) {
    __BLZ_ARENA_IN(a, where);
    char gb[32]; char wb[32];
    snprintf(gb, sizeof(gb), "%llu", (unsigned long long)got);
    snprintf(wb, sizeof(wb), "%llu", (unsigned long long)want);
    return (__blitz_assert_msg)(a, "assertion failed", gb, wb, ne ? "!= " : "", where);
}
#define __blitz_diff_u64(...) __blitz_diff_u64(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_diff_f64(Arena* a, double got, double want, bool ne, const char* where) {
    __BLZ_ARENA_IN(a, where);
    // %g, the rendering an f-string uses — unless it prints two different
    // values identically, when the diff would show no difference.
    char gb[40]; char wb[40];
    snprintf(gb, sizeof(gb), "%g", got);
    snprintf(wb, sizeof(wb), "%g", want);
    if (got != want && strcmp(gb, wb) == 0) {
        snprintf(gb, sizeof(gb), "%.17g", got);
        snprintf(wb, sizeof(wb), "%.17g", want);
    }
    return (__blitz_assert_msg)(a, "assertion failed", gb, wb, ne ? "!= " : "", where);
}
#define __blitz_diff_f64(...) __blitz_diff_f64(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_diff_bool(Arena* a, bool got, bool want, bool ne, const char* where) {
    __BLZ_ARENA_IN(a, where);
    return (__blitz_assert_msg)(a, "assertion failed", got ? "true" : "false", want ? "true" : "false", ne ? "!= " : "", where);
}
#define __blitz_diff_bool(...) __blitz_diff_bool(__VA_ARGS__, __BLZ_HERE)
// Two pointers, by what a derived Show renders for each — `null`, or the
// `marker` naming their type — and, when both are non-null, whether they are
// the same pointer. Never an address: a Blitz program never observes one, so
// a failed assertion reads the same on every run.
__BLZ_FN string __blitz_diff_ptr(Arena* a, const void* got, const void* want, const char* marker, bool ne, const char* where) {
    __BLZ_ARENA_IN(a, where);
    char gb[512]; char wb[512];
    snprintf(wb, sizeof(wb), "%s", want ? marker : "null");
    if (got && want) snprintf(gb, sizeof(gb), "%s %s", ne ? "the same" : "a different", marker);
    else snprintf(gb, sizeof(gb), "%s", got ? marker : "null");
    return (__blitz_assert_msg)(a, "assertion failed", gb, wb, ne ? "!= " : "", where);
}
#define __blitz_diff_ptr(...) __blitz_diff_ptr(__VA_ARGS__, __BLZ_HERE)
// An enumeration's two members, by name (unquoted: a name, not a string).
__BLZ_FN string __blitz_diff_name(Arena* a, string got, string want, bool ne, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_live_s(got, where);
    __blitz_live_s(want, where);
    const char* op = ne ? "!= " : "";
    int n = snprintf(NULL, 0, "assertion failed: expected %s%.*s, got %.*s", op, (int)__BLZ_SLEN(want), BLZ_CSTR(want.data), (int)__BLZ_SLEN(got), BLZ_CSTR(got.data));
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "assertion failed: expected %s%.*s, got %.*s", op, (int)__BLZ_SLEN(want), BLZ_CSTR(want.data), (int)__BLZ_SLEN(got), BLZ_CSTR(got.data));
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_diff_name(...) __blitz_diff_name(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_diff_str(Arena* a, string got, string want, bool ne, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_live_s(got, where);
    __blitz_live_s(want, where);
    const char* op = ne ? "!= " : "";
    int n = snprintf(NULL, 0, "assertion failed: expected %s\"%.*s\", got \"%.*s\"", op, (int)__BLZ_SLEN(want), BLZ_CSTR(want.data), (int)__BLZ_SLEN(got), BLZ_CSTR(got.data));
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "assertion failed: expected %s\"%.*s\", got \"%.*s\"", op, (int)__BLZ_SLEN(want), BLZ_CSTR(want.data), (int)__BLZ_SLEN(got), BLZ_CSTR(got.data));
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_diff_str(...) __blitz_diff_str(__VA_ARGS__, __BLZ_HERE)

// --- Numeric format-spec helpers for f-strings ---
// Codegen emits a call to one of these when an f-string interpolation carries a
// numeric format spec (`{x:.2f}`, `{n:#x}`, `{n:b}`, `{n:08}`) or a bare float
// (`{f}`). Each allocates its result into the ambient arena (no GC) and returns
// a Blitz `string`. Internal (`__blitz_` prefix) — not a public stdlib name, so
// no std/*.blz decl and no is_ffi_builtin entry (same shape as __blitz_diff_*).
__BLZ_FN string __blitz_fmt_float(Arena* a, f64 v, const char* where) {
    __BLZ_ARENA_IN(a, where);
    int n = snprintf(NULL, 0, "%g", v);
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "%g", v);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_fmt_float(...) __blitz_fmt_float(__VA_ARGS__, __BLZ_HERE)
// `:.Nf` — fixed-point with N fractional digits.
__BLZ_FN string __blitz_fmt_float_prec(Arena* a, f64 v, i64 prec, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (prec < 0) prec = 0;
    int n = snprintf(NULL, 0, "%.*f", (int)prec, v);
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "%.*f", (int)prec, v);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_fmt_float_prec(...) __blitz_fmt_float_prec(__VA_ARGS__, __BLZ_HERE)
// `:x` / `:#x` / `:b` / `:#b` / `:o` / `:#o` — radix 2/8/16 with optional base
// prefix. Sign-magnitude (matches Python: `{-255:#x}` -> "-0xff"); lowercase hex.
// The digits of a sign and a MAGNITUDE — shared by the signed and the unsigned
// entry points, so a u64 at or above 2^63 is never read through a signed type.
__BLZ_FN string __blitz_fmt_radix_mag(Arena* a, bool neg, uint64_t mag, i64 radix, bool prefix, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (radix < 2 || radix > 16) radix = 10;
    const char* digs = "0123456789abcdef";
    char tmp[80]; int ti = 0;
    if (mag == 0) tmp[ti++] = '0';
    while (mag > 0) { tmp[ti++] = digs[mag % (uint64_t)radix]; mag /= (uint64_t)radix; }
    char buf[80]; int bi = 0;
    if (neg) buf[bi++] = '-';
    if (prefix) { buf[bi++] = '0'; buf[bi++] = (radix == 16) ? 'x' : ((radix == 2) ? 'b' : 'o'); }
    for (int k = ti - 1; k >= 0; k--) buf[bi++] = tmp[k];
    char* p = (char*)(arena_alloc_aligned)(a, bi + 1, _Alignof(char), where);
    memcpy(p, buf, bi); p[bi] = '\0';
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(bi, __blitz_tag_at(p)) };
}
#define __blitz_fmt_radix_mag(...) __blitz_fmt_radix_mag(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_fmt_int_radix(Arena* a, i64 v, i64 radix, bool prefix, const char* where) {
    __BLZ_ARENA_IN(a, where);
    bool neg = v < 0;
    return (__blitz_fmt_radix_mag)(a, neg, neg ? (~(uint64_t)v + 1u) : (uint64_t)v, radix, prefix, where);
}
#define __blitz_fmt_int_radix(...) __blitz_fmt_int_radix(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_fmt_uint_radix(Arena* a, uint64_t v, i64 radix, bool prefix, const char* where) {
    __BLZ_ARENA_IN(a, where);
    return (__blitz_fmt_radix_mag)(a, false, v, radix, prefix, where);
}
#define __blitz_fmt_uint_radix(...) __blitz_fmt_uint_radix(__VA_ARGS__, __BLZ_HERE)
// `:0N` — zero-padded decimal to a minimum width. Sign-aware (matches Python:
// `{-42:08}` -> "-0000042").
__BLZ_FN string __blitz_fmt_int_zeropad(Arena* a, i64 v, i64 width, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (width < 0) width = 0;
    int n = snprintf(NULL, 0, "%0*lld", (int)width, (long long)v);
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "%0*lld", (int)width, (long long)v);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_fmt_int_zeropad(...) __blitz_fmt_int_zeropad(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_fmt_uint_zeropad(Arena* a, uint64_t v, i64 width, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (width < 0) width = 0;
    int n = snprintf(NULL, 0, "%0*llu", (int)width, (unsigned long long)v);
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "%0*llu", (int)width, (unsigned long long)v);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_fmt_uint_zeropad(...) __blitz_fmt_uint_zeropad(__VA_ARGS__, __BLZ_HERE)

// --- Universal f-string interpolation formatter (`__blitz_fmt_auto`) ---
// Codegen wraps an interpolated expression whose Blitz type it CANNOT statically
// resolve (a field access on a monomorphized generic like `v.len`, an index
// `v.data[i]`, a generic call `Pool_len<T>(&p)`, a `fold` result, an
// inferred-type local) in this macro. C11 `_Generic` dispatches on the
// expression's ACTUAL C type — which gcc always knows — so every scalar/string
// value formats correctly with zero Blitz-side type resolution. Struct values
// are still routed to `<T>_toString` by the static resolver BEFORE this fallback;
// only scalars/strings/unresolved-but-string expressions reach here. Each helper
// is `(Arena*, T) -> string`, so the macro's selected callee is uniform.
// Codegen-internal (the `__blitz_` prefix) — no std decl, no is_ffi_builtin.
__BLZ_FN string __blitz_fmt_int(Arena* a, int64_t v, const char* where) {
    __BLZ_ARENA_IN(a, where);
    int n = snprintf(NULL, 0, "%lld", (long long)v);
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "%lld", (long long)v);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_fmt_int(...) __blitz_fmt_int(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_fmt_uint(Arena* a, uint64_t v, const char* where) {
    __BLZ_ARENA_IN(a, where);
    int n = snprintf(NULL, 0, "%llu", (unsigned long long)v);
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    snprintf(p, n + 1, "%llu", (unsigned long long)v);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define __blitz_fmt_uint(...) __blitz_fmt_uint(__VA_ARGS__, __BLZ_HERE)
// A print-ONLY integer render for an enum/machine-state value cast in from
// outside its declared range — the __blitz_enum_print_<T> fallback (codegen,
// CodeGen_emit_enum_print / CodeGen_emit_machine_state_print). Every NAMED
// case of that switch returns String_from("...") on a literal, which wraps
// the pointer with no allocation at all (see String_from above); only this
// out-of-range fallback ever needs to format a number, and it does so into a
// thread-local buffer instead of an Arena, since printing an enum's name is
// otherwise the one thing in the language that needed no arena in scope. The
// string is consumed immediately by the print call that asked for it, so it
// outliving that one statement is never a concern the way a stored value's
// would be. Codegen-internal (the `__blitz_` prefix, per Golden Rule #5's
// 1-place exception): no Blitz source names it, so there is no std decl and
// no is_ffi_builtin entry.
__BLZ_STATE __thread char __blitz_enum_fallback_buf[24];
__BLZ_FN string __blitz_static_itoa(int64_t v) {
    int n = snprintf(__blitz_enum_fallback_buf, sizeof(__blitz_enum_fallback_buf), "%lld", (long long)v);
    if (n < 0) n = 0;
    if ((size_t)n >= sizeof(__blitz_enum_fallback_buf)) n = (int)sizeof(__blitz_enum_fallback_buf) - 1;
    return (string){ .data = BLZ_BYTES(__blitz_enum_fallback_buf), .tlen = __BLZ_TLEN(n, 0) };
}
// `where` is unused: these two make nothing in the arena. It is here because
// __blitz_fmt_auto calls whichever member its _Generic picks with one argument
// list, and the members that allocate take the caller's site.
__BLZ_FN string __blitz_fmt_bool_v(Arena* a, _Bool b, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a call", where);
    (void)a; (void)where; return String_from(b ? "true" : "false");
}
__BLZ_FN string __blitz_fmt_char_v(Arena* a, char c, const char* where) {
    __BLZ_ARENA_IN(a, where);
    char* p = (char*)(arena_alloc_aligned)(a, 2, _Alignof(char), where); p[0] = c; p[1] = '\0';
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(1, __blitz_tag_at(p)) };
}
#define __blitz_fmt_char_v(...) __blitz_fmt_char_v(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN string __blitz_id_str(Arena* a, string s, const char* where) { __BLZ_ARENA_IN(a, where); (void)a; (void)where; return s; }
// Standard C type names (not stdint aliases) so each `_Generic` association is a
// distinct type — int8_t/int32_t/int64_t are typedefs FOR signed char/int/long,
// so listing the canonical types covers every fixed-width integer with no
// duplicate-association error on any platform.
// --- Type-dispatched print / println (codegen-internal) ---
// One `print` and one `println` take any scalar or string; C11 _Generic picks
// the conversion, so there is no typed print per scalar. These emit
// directly instead of routing through __blitz_fmt_auto: the formatter would
// build a string in an arena first, and an integer print must not allocate —
// the compiler's own output loops run these millions of times.
// Codegen-internal (the `__blitz_` prefix) — no std decl, no is_ffi_builtin.
// A string is its length's bytes, so it is written by length: an embedded NUL
// ("a\0b", a byte read off the wire) is printed, not where the output stops.
// A println is ONE write as far as other threads can see — the text and its
// newline under the stream's lock, as a single printf("%s\n") was — so two
// tasks printing at once never interleave mid-line. (__blitz_lock_stream is
// defined beside the trace writer, which holds the same lock on its file.)
__BLZ_FN void __blitz_write_str(FILE* f, string s, int newline, const char* where) {
    __blitz_live_s(s, where);
    __blitz_lock_stream(f);
    if (__BLZ_SLEN(s) > 0) fwrite(s.data, 1, (size_t)__BLZ_SLEN(s), f);
    if (newline) fputc('\n', f);
    __blitz_unlock_stream(f);
}
__BLZ_FN void __blitz_p_str(string s, const char* where)    { __blitz_write_str(stdout, s, 0, where); }
__BLZ_FN void __blitz_p_int(int64_t v, const char* where)   { (void)where; printf("%lld", (long long)v); }
__BLZ_FN void __blitz_p_uint(uint64_t v, const char* where) { (void)where; printf("%llu", (unsigned long long)v); }
__BLZ_FN void __blitz_p_flt(double v, const char* where)    { (void)where; printf("%g", v); }
__BLZ_FN void __blitz_p_bool(_Bool b, const char* where)    { (void)where; printf("%s", b ? "true" : "false"); }
__BLZ_FN void __blitz_p_char(char c, const char* where)     { (void)where; printf("%c", c); }
// Variadic on purpose: the argument may expand to a compound literal
// (`String_from` is a macro), whose braces do NOT protect its commas from
// a second argument split when it is passed on to another macro.
#define __blitz_print_auto(...) _Generic((__VA_ARGS__), \
    string:             __blitz_p_str, \
    _Bool:              __blitz_p_bool, \
    double:             __blitz_p_flt, \
    float:              __blitz_p_flt, \
    char:               __blitz_p_char, \
    signed char:        __blitz_p_int, \
    short:              __blitz_p_int, \
    int:                __blitz_p_int, \
    long:               __blitz_p_int, \
    long long:          __blitz_p_int, \
    unsigned char:      __blitz_p_uint, \
    unsigned short:     __blitz_p_uint, \
    unsigned int:       __blitz_p_uint, \
    unsigned long:      __blitz_p_uint, \
    unsigned long long: __blitz_p_uint, \
    default:            __blitz_p_str \
)(__VA_ARGS__, __BLZ_HERE)
// println dispatches to its OWN helpers, each emitting the newline inside the
// same printf, rather than expanding to `(print(x), printf("\n"))`. Two printf
// calls per line is what the five `__print_*__` aliases existed to avoid — see
// the note above about the compiler's output loops running millions of times —
// so folding the newline in removes the only reason to prefer an alias, and
// makes `println` strictly the better spelling instead of a trade-off.
__BLZ_FN void __blitz_pln_str(string s, const char* where)    { __blitz_write_str(stdout, s, 1, where); }
__BLZ_FN void __blitz_pln_int(int64_t v, const char* where)   { (void)where; printf("%lld\n", (long long)v); }
__BLZ_FN void __blitz_pln_uint(uint64_t v, const char* where) { (void)where; printf("%llu\n", (unsigned long long)v); }
__BLZ_FN void __blitz_pln_flt(double v, const char* where)    { (void)where; printf("%g\n", v); }
__BLZ_FN void __blitz_pln_bool(_Bool b, const char* where)    { (void)where; printf("%s\n", b ? "true" : "false"); }
__BLZ_FN void __blitz_pln_char(char c, const char* where)     { (void)where; printf("%c\n", c); }

#define __blitz_println_auto(...) _Generic((__VA_ARGS__), \
    string:             __blitz_pln_str, \
    _Bool:              __blitz_pln_bool, \
    double:             __blitz_pln_flt, \
    float:              __blitz_pln_flt, \
    char:               __blitz_pln_char, \
    signed char:        __blitz_pln_int, \
    short:              __blitz_pln_int, \
    int:                __blitz_pln_int, \
    long:               __blitz_pln_int, \
    long long:          __blitz_pln_int, \
    unsigned char:      __blitz_pln_uint, \
    unsigned short:     __blitz_pln_uint, \
    unsigned int:       __blitz_pln_uint, \
    unsigned long:      __blitz_pln_uint, \
    unsigned long long: __blitz_pln_uint, \
    default:            __blitz_pln_str \
)(__VA_ARGS__, __BLZ_HERE)

// `eprint`/`eprintln` are `print`/`println`'s STDERR twins — same one-argument,
// type-dispatched shape, so a diagnostic and a piped program's own output
// never have to share a stream. Before these existed, the compiler's OWN
// diagnostic prints (verifier notes, warnings) had nowhere to go but stdout,
// which is what made `blz run foo.blz | diff` unreliable: the informational
// "C001: Proven..." lines landed in the same stream as the program's output.
// Codegen-internal (the `__blitz_` prefix) — no _int/_float pair, same reason
// print/println have none: the argument's C type is enough to dispatch on.
__BLZ_FN void __blitz_ep_str(string s, const char* where)    { __blitz_write_str(stderr, s, 0, where); }
__BLZ_FN void __blitz_ep_int(int64_t v, const char* where)   { (void)where; fprintf(stderr, "%lld", (long long)v); }
__BLZ_FN void __blitz_ep_uint(uint64_t v, const char* where) { (void)where; fprintf(stderr, "%llu", (unsigned long long)v); }
__BLZ_FN void __blitz_ep_flt(double v, const char* where)    { (void)where; fprintf(stderr, "%g", v); }
__BLZ_FN void __blitz_ep_bool(_Bool b, const char* where)    { (void)where; fprintf(stderr, "%s", b ? "true" : "false"); }
__BLZ_FN void __blitz_ep_char(char c, const char* where)     { (void)where; fprintf(stderr, "%c", c); }

#define __blitz_eprint_auto(...) _Generic((__VA_ARGS__), \
    string:             __blitz_ep_str, \
    _Bool:              __blitz_ep_bool, \
    double:             __blitz_ep_flt, \
    float:              __blitz_ep_flt, \
    char:               __blitz_ep_char, \
    signed char:        __blitz_ep_int, \
    short:              __blitz_ep_int, \
    int:                __blitz_ep_int, \
    long:               __blitz_ep_int, \
    long long:          __blitz_ep_int, \
    unsigned char:      __blitz_ep_uint, \
    unsigned short:     __blitz_ep_uint, \
    unsigned int:       __blitz_ep_uint, \
    unsigned long:      __blitz_ep_uint, \
    unsigned long long: __blitz_ep_uint, \
    default:            __blitz_ep_str \
)(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN void __blitz_epln_str(string s, const char* where)    { __blitz_write_str(stderr, s, 1, where); }
__BLZ_FN void __blitz_epln_int(int64_t v, const char* where)   { (void)where; fprintf(stderr, "%lld\n", (long long)v); }
__BLZ_FN void __blitz_epln_uint(uint64_t v, const char* where) { (void)where; fprintf(stderr, "%llu\n", (unsigned long long)v); }
__BLZ_FN void __blitz_epln_flt(double v, const char* where)    { (void)where; fprintf(stderr, "%g\n", v); }
__BLZ_FN void __blitz_epln_bool(_Bool b, const char* where)    { (void)where; fprintf(stderr, "%s\n", b ? "true" : "false"); }
__BLZ_FN void __blitz_epln_char(char c, const char* where)     { (void)where; fprintf(stderr, "%c\n", c); }

#define __blitz_eprintln_auto(...) _Generic((__VA_ARGS__), \
    string:             __blitz_epln_str, \
    _Bool:              __blitz_epln_bool, \
    double:             __blitz_epln_flt, \
    float:              __blitz_epln_flt, \
    char:               __blitz_epln_char, \
    signed char:        __blitz_epln_int, \
    short:              __blitz_epln_int, \
    int:                __blitz_epln_int, \
    long:               __blitz_epln_int, \
    long long:          __blitz_epln_int, \
    unsigned char:      __blitz_epln_uint, \
    unsigned short:     __blitz_epln_uint, \
    unsigned int:       __blitz_epln_uint, \
    unsigned long:      __blitz_epln_uint, \
    unsigned long long: __blitz_epln_uint, \
    default:            __blitz_epln_str \
)(__VA_ARGS__, __BLZ_HERE)

#define __blitz_fmt_auto(a, x) _Generic((x), \
    string:             __blitz_id_str, \
    _Bool:              __blitz_fmt_bool_v, \
    double:             __blitz_fmt_float, \
    float:              __blitz_fmt_float, \
    char:               __blitz_fmt_char_v, \
    signed char:        __blitz_fmt_int, \
    short:              __blitz_fmt_int, \
    int:                __blitz_fmt_int, \
    long:               __blitz_fmt_int, \
    long long:          __blitz_fmt_int, \
    unsigned char:      __blitz_fmt_uint, \
    unsigned short:     __blitz_fmt_uint, \
    unsigned int:       __blitz_fmt_uint, \
    unsigned long:      __blitz_fmt_uint, \
    unsigned long long: __blitz_fmt_uint, \
    default:            __blitz_id_str \
)(a, x, __BLZ_HERE)

__BLZ_FN void Arena_track_resource(Arena* a, void* ptr, void* close_fn, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a resource registered on it", where);
    if (a->resource_count == a->resource_cap) {
        int64_t new_cap = a->resource_cap * 2;
        if (new_cap <= a->resource_cap || new_cap > (int64_t)(SIZE_MAX / sizeof(void*))) {
            __blitz_stopf("Arena: resource table capacity overflow");
        }
        void** np = (void**)realloc(a->resource_ptrs, sizeof(void*) * (size_t)new_cap);
        Result_void (**nf)(void*) = (Result_void (**)(void*))realloc(a->close_fns, sizeof(void*) * (size_t)new_cap);
        if (!np || !nf) {
            __blitz_stopf("Arena OOM: resource table realloc failed");
        }
        a->resource_ptrs = np;
        a->close_fns = nf;
        a->resource_cap = new_cap;
    }
    a->resource_ptrs[a->resource_count] = ptr;
    a->close_fns[a->resource_count] = (Result_void (*)(void*))close_fn;
    a->resource_count++;
}
#define Arena_track_resource(...) Arena_track_resource(__VA_ARGS__, __BLZ_HERE)

// --- Error text leaving a scope that frees its arena ----------------------
// An exit that carries an Error out of a scope — `?` propagation, or a
// `return` of an Error-valued Result — runs the scope's defers AFTER the
// Result is built and BEFORE the caller reads it. When one of those defers
// frees the arena the message was formatted into (a `with arena` block's
// destroy, `defer a.destroy()`, a reset, a wrapper that does either), the
// caller received a string into freed memory: the message printed empty, or
// the reader segfaulted.
//
// So the exit HOLDS the message for the length of its defers (codegen emits
// __blitz_err_hold / __blitz_err_release around them), and the one place
// arena memory is actually given back — Arena_reset, which Arena_destroy
// calls — moves every held message out of the arena being freed: once its
// tasks are joined, before its cleanups run and its memory goes. The
// property is read at the free, not off the spelling of the defer, so a
// cleanup wrapper that destroys an arena internally is covered like a bare
// `a.destroy()`.
//
// Destination: the exit names an arena that outlives it and that none of its
// defers can reach — the function's `*Arena` parameter, an `allocs`/test
// function's injected arena, an arena a closure captures, or, for `?` in
// `main`, an arena made for the exit report — so the text is reclaimed with
// memory its receiver owns. The text is a value like any other: the lifetime
// checker (L015) rejects a function whose Error text may lie in an arena its
// exit frees when it has no such arena, so a move with no destination is
// unreachable in a program that compiled. If one happens anyway it is the
// checker's defect, and the program stops naming it rather than keeping the
// text in memory nothing owns. Rescue is re-evaluated at every free while the
// hold is live.
typedef struct __BlitzErrHold {
    string* msg;                   // the propagating Error's message; NULL = nothing to hold (an Ok return)
    Arena* dest;                   // outliving arena to copy into, or NULL
    const char* where;             // the exit that holds it: the site its rescue reads the message for
    struct __BlitzErrHold* prev;
} __BlitzErrHold;

__BLZ_STATE __thread __BlitzErrHold* __blitz_err_holds __BLZ_INIT(NULL);

__BLZ_FN void __blitz_err_hold(__BlitzErrHold* h, string* msg, Arena* dest, const char* where) {   // arena-core: records where a rescued Error is copied, touching nothing; the copy allocates there and checks it
    __BLZ_ARENA_IN(dest, where);
    h->msg = msg;
    h->dest = dest;
    h->where = where;
    h->prev = __blitz_err_holds;
    __blitz_err_holds = h;
}
#define __blitz_err_hold(...) __blitz_err_hold(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN void __blitz_err_release(__BlitzErrHold* h) {
    __blitz_err_holds = h->prev;
}

__BLZ_FN int __blitz_arena_owns(Arena* a, const unsigned char* p) {
    for (ArenaChunk* c = a->first_chunk; c != NULL; c = c->next) {
        const unsigned char* lo = (const unsigned char*)c->buffer;
        if (p >= lo && p < lo + c->capacity) return 1;
    }
    return 0;
}

__BLZ_FN string __blitz_err_copy(Arena* into, string s, const char* where) {
    __blitz_live_s(s, where);
    char* d = (char*)(arena_alloc_aligned)(into, __BLZ_SLEN(s) + 1, _Alignof(char), where);
    memcpy(d, s.data, (size_t)__BLZ_SLEN(s));
    d[__BLZ_SLEN(s)] = '\0';
    return (string){ .data = BLZ_BYTES(d), .tlen = __BLZ_TLEN(__BLZ_SLEN(s), __blitz_tag_at(d)) };
}

// EVIDENCE(memint-err): a held message is moved out
__BLZ_FN void __blitz_err_rescue(Arena* dying) {
    for (__BlitzErrHold* h = __blitz_err_holds; h != NULL; h = h->prev) {
        if (h->msg == NULL || h->msg->data == NULL) continue;
        if (!__blitz_arena_owns(dying, h->msg->data)) continue;
        Arena* d = h->dest;
        // A program the lifetime check accepted (L015) comes here only with a
        // null `*Arena`: that is the program's defect, and any other the
        // check's. Either stops rather than leaks.
        if (d == NULL || d == dying || d->first_chunk == NULL) {
            __blitz_overflow_abort("error text: an Error's message is leaving a function through an exit that frees the arena it was formatted into, and no arena that outlives the function can hold it. An `*Arena` it was handed or captured is null, or, if none is, this is a compiler defect: the lifetime check (L015) should have rejected this program");
        }
        *h->msg = __blitz_err_copy(d, *h->msg, h->where);
    }
}

// --- A free inside a free (#662) ------------------------------------------
// An arena's reset or destroy runs every cleanup registered on it — a
// `@derive(Destroy)` struct's deep destroy, a resource's `_close` — and a
// cleanup is ordinary code: it may free an arena too, its own among them,
// directly (`self.a.reset()` in a `T_destroy`) or through another arena's
// cleanups (two arenas whose objects reset each other). Each such free ran the
// same list again, until the stack overflowed. The rule:
//
//   - A free of an arena whose free is already running on this thread returns
//     at once: the running free is already freeing it, and finishes as the kind
//     it began as — a reset leaves the arena empty and usable, a destroy leaves
//     it destroyed. So the caller of the running free gets what it asked for,
//     and the cleanups after the nested call still read their objects, whose
//     memory the running free hands back only after the last cleanup.
//   - Each registration's cleanup runs exactly once: the free takes an entry off
//     the list before it runs it, so no other free can find it there.
//   - What a cleanup allocates in the arena being freed belongs to the unit of
//     work that free ends: it is counted in the arena's peak and growth budget
//     (the cleanups run before both are read) and handed back with the rest,
//     and a cleanup it registers runs in that same free — the free runs the
//     list until it is empty. A cleanup that registers another on every run
//     therefore never ends, as any loop the program writes without an exit.
//
// "Running" is per thread and lasts only while the cleanups run: the frame is
// on the stack of the free that runs them. A free with no cleanup to run reads
// one thread-local pointer more, and pushes nothing.
typedef struct __BlitzFreeing {
    const Arena* arena;
    struct __BlitzFreeing* prev;
} __BlitzFreeing;

__BLZ_STATE __thread __BlitzFreeing* __blitz_freeing __BLZ_INIT(NULL);

// Is a free of `a` running its cleanups on this thread?
__BLZ_FN int __blitz_arena_freeing(const Arena* a) {
    for (const __BlitzFreeing* f = __blitz_freeing; f != NULL; f = f->prev) {
        if (f->arena == a) return 1;
    }
    return 0;
}

// Run every cleanup registered on `a`, the last registered first, each once.
// EVIDENCE(memint-cleanups): the last entry first, until none is left
__BLZ_FN void __blitz_arena_run_cleanups(Arena* a) {
    __BlitzFreeing frame = { a, __blitz_freeing };
    __blitz_freeing = &frame;
    while (a->resource_count > 0) {
        const int64_t i = --a->resource_count;
        a->close_fns[i](a->resource_ptrs[i]);
    }
    __blitz_freeing = frame.prev;
}

#ifdef __BLZ_RETIRES
// ── What an `unkept` free retires ─────────────────────────────────────────────
// `unkept(x.reset())` is its author's word that no callee kept memory of `x`
// that is used after the free (IDIOMS, "unkept"); the lifetime checker takes it
// and reports no such keep. Here the word is checked the one way a run can: the
// memory the free gives up is RETIRED. Each chunk is a mapping of its own
// (__blitz_chunk_alloc); the chunks past an arena's first retire whole, and the
// first gives up its header page and the pages its unit of work reached, and
// serves on from the rest (__blitz_chunk_unkept_slide). What is retired becomes
// PROT_NONE and is never an arena's again, so the first read or write through a
// pointer into it faults, and the handler names the free (__blitz_chain_signal).
//
// It fails closed. A range that cannot be retired stops the program at the
// free; none is ever given back, to the pool or to the system, so there is no
// cap past which a stale use goes unseen: what runs out is address space, and
// then a chunk cannot be made and that stops too.
// DEBT(unkept-retire-loop): so a marked free that takes this path in a loop
// pays, on every turn where the plain free reuses its chunk, a system call that
// takes the pages it used away and as many pages new to the process — 7.8 s
// for 1.6 million resets of a 64 KB arena (it was 10.3 s, a mapping made and
// one retired a turn) against 0.19 s for the plain free, and 8 KB of address
// space a turn (it was 68). A unit emitted `--checked` does not take it
// ("Pointer tags": every dereference checks its pointer, so the free reuses its
// memory, 0.38 s for that loop); what still does is a free while a spawned task
// runs, a free of an arena foreign code saw, and a unit or a target without
// the tags. Taking access away is a system call, and one that does nothing
// already costs twice a whole turn of the plain free; every shape that comes
// near the plain free reuses an address a stale pointer may still hold
// (docs/ai/ROADMAP.md has the shapes measured). What it no longer costs is
// memory: __blitz_unkept_shadow_release.
//
// A retired range is recorded with the site of the free that retired it. The
// record is read by the fault handler, on any thread, with no lock: blocks are
// only ever added at the head, and an entry is complete before its block's
// count admits it.
typedef struct { uintptr_t lo, hi; const char* at; } __BlitzRetired;
#define __BLZ_RETIRED_PER_BLOCK 340
typedef struct __BlitzRetiredBlock {
    struct __BlitzRetiredBlock* next;
    size_t n;
    __BlitzRetired e[__BLZ_RETIRED_PER_BLOCK];
} __BlitzRetiredBlock;
__BLZ_STATE __BlitzRetiredBlock* __blitz_retired_head __BLZ_INIT(NULL);

// The site of the `unkept` free that retired the range `addr` is in, or NULL.
__BLZ_FN const char* __blitz_retired_at(uintptr_t addr) {
    for (const __BlitzRetiredBlock* b = __atomic_load_n(&__blitz_retired_head, __ATOMIC_ACQUIRE); b != NULL; b = b->next) {
        const size_t n = __atomic_load_n(&b->n, __ATOMIC_ACQUIRE);
        for (size_t i = 0; i < n; i++) {
            if (addr >= __atomic_load_n(&b->e[i].lo, __ATOMIC_RELAXED) && addr < __atomic_load_n(&b->e[i].hi, __ATOMIC_RELAXED)) return b->e[i].at;
        }
    }
    return NULL;
}

// [lo, hi) is retired by the free at `at`. Called with __blitz_pool_mu held.
// Mappings are handed out next to one another, so a run of them retired by one
// free site is one entry that grows.
__BLZ_FN void __blitz_retired_note(uintptr_t lo, uintptr_t hi, const char* at) {
    __BlitzRetiredBlock* b = __blitz_retired_head;
    if (b != NULL && b->n > 0) {
        __BlitzRetired* last = &b->e[b->n - 1];
        if (last->at == at && last->lo == hi) { __atomic_store_n(&last->lo, lo, __ATOMIC_RELAXED); return; }
        if (last->at == at && last->hi == lo) { __atomic_store_n(&last->hi, hi, __ATOMIC_RELAXED); return; }
    }
    if (b == NULL || b->n == __BLZ_RETIRED_PER_BLOCK) {
        __BlitzRetiredBlock* nb = (__BlitzRetiredBlock*)malloc(sizeof(__BlitzRetiredBlock));
        if (nb == NULL) __blitz_stopf("unkept: no memory to record the range %s retires, so a use of it could not be named", at);
        nb->next = b;
        nb->n = 0;
        __atomic_store_n(&__blitz_retired_head, nb, __ATOMIC_RELEASE);
        b = nb;
    }
    b->e[b->n].lo = lo;
    b->e[b->n].hi = hi;
    b->e[b->n].at = at;
    __atomic_store_n(&b->n, b->n + 1, __ATOMIC_RELEASE);
}

// A process that retires but records no chain under a stop — a build without
// the chain (a gate that builds the suite its own way), or one with it that no
// driver asked for a record (BLITZ_CRASH_FILE unset, so __blitz_chain_signal
// is not installed) — still stops at a use of retired memory: this handler
// takes it to the stop ("The stop point"). Installed at the first retire.
__BLZ_FN void __blitz_retired_fault(int sig, siginfo_t* si, void* ucv) {
    (void)ucv;
    const char* const at = __blitz_retired_at((uintptr_t)si->si_addr);
    if (at != NULL) __blitz_fault_stop(at, 0);
    __blitz_signal_end(sig);   // any other fault is no stop: the program ends by it, as it did
}
__BLZ_STATE int __blitz_retired_fault_set __BLZ_INIT(0);
// Whether the chain's handler is installed, and takes the faults itself.
__BLZ_FN int __blitz_chain_takes_faults(void) {
#ifdef BLZ_HAS_STOP_CHAIN
    return __blitz_chain_path != NULL;
#else
    return 0;
#endif
}

// The handler that names the free behind a use of retired memory, installed
// at the first retirement (with __blitz_pool_mu held). Fails closed: without
// it a use of the memory would end the program unnamed, so the free stops
// instead (MEMORY.md, "Retired memory").
__BLZ_FN void __blitz_retired_fault_install(const char* at) {
    if (__blitz_retired_fault_set || __blitz_chain_takes_faults()) return;
    __blitz_retired_fault_set = 1;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = __blitz_retired_fault;
    sa.sa_flags = SA_SIGINFO;
    sigemptyset(&sa.sa_mask);
    __BLZ_HANDLER(at, SIGSEGV, &sa, "a use of the memory this free retires would end the program unnamed");
    __BLZ_HANDLER(at, SIGBUS, &sa, "a use of the memory this free retires would end the program unnamed");
}

// The generation shadow of what `unkept` frees retire. A retired chunk's cells
// read 0 for good (__blitz_shadow_clear), but a 64 KB chunk's 17 cells never
// fill a page of the shadow, so that page stayed resident: 68 bytes a retired
// chunk, 109 MB after 1.6 million. Mappings are handed out next to one another,
// so the ranges retired one after the other form a RUN, and once a run covers
// every page a page of cells stands for, that page of cells goes back to the
// kernel: it reads zero afterwards, which is what it held. Called with
// __blitz_pool_mu held, after the cells of [lo, hi) were cleared.
//
// The run's lowest page is left out: its cell is also the one past the end of
// the chunk mapped below it (__blitz_shadow_hi), which may be live.
__BLZ_STATE uintptr_t __blitz_unkept_run_lo __BLZ_INIT(0), __blitz_unkept_run_hi __BLZ_INIT(0);
__BLZ_STATE uintptr_t __blitz_unkept_cells_lo __BLZ_INIT(0), __blitz_unkept_cells_hi __BLZ_INIT(0);   // the cells given back, by address
__BLZ_FN void __blitz_unkept_shadow_release(uintptr_t lo, uintptr_t hi) {
#if defined(__linux__) && defined(MADV_DONTNEED)
    if (lo == __blitz_unkept_run_hi) __blitz_unkept_run_hi = hi;
    else if (hi == __blitz_unkept_run_lo) __blitz_unkept_run_lo = lo;
    else { __blitz_unkept_run_lo = lo; __blitz_unkept_run_hi = hi; __blitz_unkept_cells_lo = __blitz_unkept_cells_hi = 0; }
    const uintptr_t pg_lo = (__blitz_unkept_run_lo >> __BLZ_GRAN_BITS) + 1;
    const uintptr_t pg_hi = __blitz_unkept_run_hi >> __BLZ_GRAN_BITS;   // one past the run's last page
    if (pg_hi <= pg_lo) return;
    if ((pg_lo >> __BLZ_LEAF_BITS) != ((pg_hi - 1) >> __BLZ_LEAF_BITS)) {
        // The run crossed into another leaf: it starts over there, with this range.
        __blitz_unkept_run_lo = lo; __blitz_unkept_run_hi = hi;
        __blitz_unkept_cells_lo = __blitz_unkept_cells_hi = 0;
        return;
    }
    uint32_t* leaf = __blitz_shadow_leaf(pg_lo);
    if (leaf == NULL) return;
    const uintptr_t c_lo = ((uintptr_t)&leaf[pg_lo & __BLZ_LEAF_MASK] + __BLZ_PAGE - 1) & ~(uintptr_t)(__BLZ_PAGE - 1);
    const uintptr_t c_hi = ((uintptr_t)&leaf[(pg_hi - 1) & __BLZ_LEAF_MASK] + sizeof(uint32_t)) & ~(uintptr_t)(__BLZ_PAGE - 1);
    if (c_hi <= c_lo) return;
    if (__blitz_unkept_cells_lo == __blitz_unkept_cells_hi) {
        if (madvise((void*)c_lo, c_hi - c_lo, MADV_DONTNEED) == 0) { __blitz_unkept_cells_lo = c_lo; __blitz_unkept_cells_hi = c_hi; }
        return;
    }
    if (c_lo < __blitz_unkept_cells_lo && madvise((void*)c_lo, __blitz_unkept_cells_lo - c_lo, MADV_DONTNEED) == 0) __blitz_unkept_cells_lo = c_lo;
    if (c_hi > __blitz_unkept_cells_hi && madvise((void*)__blitz_unkept_cells_hi, c_hi - __blitz_unkept_cells_hi, MADV_DONTNEED) == 0) __blitz_unkept_cells_hi = c_hi;
#else
    (void)lo; (void)hi;
#endif
}

// Chunk `c`, which the free at `at` gives up, is retired: no string into it is
// live (its shadow cells read 0), and its whole mapping is PROT_NONE for good.
// The range is recorded before its cells are cleared: a string read that fails
// its generation check from the first cleared cell on finds the free that
// retired it (__blitz_stale_stop), on this thread or another.
__attribute__((noinline)) __BLZ_FN void __blitz_chunk_unkept(ArenaChunk* c, const char* at) {
    const size_t len = c->maplen, runway = c->runway;
    const int64_t cap = c->capacity;
    __blitz_rt_lock(&__blitz_pool_mu);
    __blitz_retired_fault_install(at);
    __blitz_pool_left(cap);
    __blitz_retired_note((uintptr_t)c, (uintptr_t)c + len, at);
    __blitz_shadow_clear(c->buffer, (size_t)cap);
    __blitz_unkept_shadow_release((uintptr_t)c, (uintptr_t)c + len);
    __blitz_rt_unlock(&__blitz_pool_mu);
    if (mmap((void*)c, len, PROT_NONE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0) == MAP_FAILED) {
        __blitz_stopf("unkept: the %lld bytes %s frees could not be retired, so a use of them after it would not be caught", (long long)len, at);
    }
    // A runway (__blitz_chunk_retire_mapped) held nothing: it goes back. The
    // page past the chunk, whose cell the clear above set to 0, is then only
    // ever another mapping's first page — the page below it stays retired.
    if (runway != 0) (void)munmap((void*)((uintptr_t)c + len), runway);
}

// How many turns of an `unkept` slide one call makes read-write and faults in
// ahead (__blitz_chunk_unkept_slide): a turn that finds its pages ready makes
// no system call but the retirement. Measured (test/stale_read/unkept_slide.c,
// a 64 KB arena using 2 pages a turn): 4.7 µs a turn against 6.0 with a call to
// make each turn's pages read-write and a fault for each of them.
#define __BLZ_UNKEPT_AHEAD 8
// How many slides the next runway of an `unkept` arena is reserved for, each of
// `step` bytes. A move to a new runway starts the shadow's run over somewhere
// else (__blitz_unkept_shadow_release), and the run it leaves keeps the page
// of cells at its top edge resident, so the runway DOUBLES with every move —
// a free loop of n turns moves O(log n) times — up to a shadow leaf's span of
// address space, where the run starts over anyway (the leaf it crosses into).
// Under __blitz_pool_mu.
__BLZ_STATE size_t __blitz_unkept_slides __BLZ_INIT(0);
__BLZ_FN size_t __blitz_unkept_slides_next(size_t step) {
    const size_t leaf_span = (size_t)1 << (__BLZ_LEAF_BITS + __BLZ_GRAN_BITS);
    __blitz_rt_lock(&__blitz_pool_mu);
    size_t s = __blitz_unkept_slides != 0 ? __blitz_unkept_slides * 2 : (size_t)__BLZ_RUNWAY_SLIDES;
    if (step != 0 && s > leaf_span / step) s = leaf_span / step > 0 ? leaf_span / step : 1;
    __blitz_unkept_slides = s;
    __blitz_rt_unlock(&__blitz_pool_mu);
    return s;
}

// The kept first chunk `c` of an arena an `unkept` free gives up, of which the
// unit of work reached `used` bytes. What the free gives up is those bytes: the
// arena handed out no address at or past its offset. So only the chunk's
// header page and the pages those bytes are on are retired — recorded, their
// cells cleared, PROT_NONE for good, as __blitz_chunk_unkept retires a whole
// chunk — and the rest of its pages, which no allocation reached, are the next
// chunk: its header on the first of them, its mapping grown at the top by what
// it gave up, out of the runway past it (__blitz_map_extend, the slide
// __blitz_chunk_retire_mapped makes). Consecutive frees then retire adjoining
// ranges, one record entry and one run of the shadow (__blitz_retired_note,
// __blitz_unkept_shadow_release), and a turn costs the pages it used, not a
// mapping made and one retired. Returns 0, with `c` untouched, when there is
// no next chunk to make in its pages — a malloc block, no page left past the
// used ones, the address space past it taken: the caller retires `c` whole.
// Returns 1 when `c` is retired, with *next the next chunk, claimed — or NULL
// when it could not be claimed (its generations, a shadow leaf), and the
// caller takes another.
__BLZ_FN int __blitz_chunk_unkept_slide(ArenaChunk* c, int64_t used, const char* at, ArenaChunk** next) {
    *next = NULL;
    if (c->maplen == 0 || used < 0 || used > c->capacity) return 0;
    const uintptr_t m = (uintptr_t)c, end = m + c->maplen, buf = (uintptr_t)c->buffer;
    const uintptr_t kend = (buf + (uintptr_t)used + __BLZ_PAGE - 1) & ~(uintptr_t)(__BLZ_PAGE - 1);
    if (kend >= m + __blitz_chunk_maplen(c->capacity)) return 0;
    const int64_t cap = c->capacity;
    // The next chunk's mapping is [kend, kend + need); what is read-write past
    // that is ahead of it, made so in one call for the turns after this one.
    const size_t need = __blitz_chunk_maplen(cap), step = kend - m;
    const uintptr_t want = kend + need;
    uintptr_t rend = end + c->runway, rw_end = end;
    int extended = 0;
    if (want > end) {
        const size_t ahead = step * (size_t)__BLZ_UNKEPT_AHEAD;
        if (__blitz_map_extend(end, &rend, (want - end) + ahead)) rw_end = want + ahead, extended = 1;
        else if (__blitz_map_extend(end, &rend, want - end)) rw_end = want, extended = 1;
    }
    if (rw_end < want) {
        // No room past it (a mapping is placed below the ones before it, so a
        // new chunk has none): `c` retires whole, and the arena moves to a new
        // mapping with a runway past it for the slides after this one.
        ArenaChunk* f = __blitz_map_runway_n(need, step, __blitz_unkept_slides_next(step));
        if (f == NULL) return 0;
        const int k = __blitz_chunk_claim_or_retire(&f, cap);
        if (k <= 0) { if (k < 0) __BLZ_CHUNK_OS_FREE(f); return 0; }
        __blitz_chunk_unkept(c, at);
        __blitz_rt_lock(&__blitz_pool_mu);
        __blitz_pool_held(cap);   // f replaces c, which the retirement took off
        __blitz_rt_unlock(&__blitz_pool_mu);
        *next = f;
        return 1;
    }
    __blitz_rt_lock(&__blitz_pool_mu);
    __blitz_retired_fault_install(at);
    __blitz_retired_note(m, kend, at);
    // The cells of the used pages and of the next chunk's header page: a
    // string that ends at `kend` reads that page's cell too, and the next
    // chunk's buffer starts on the page past it.
    __blitz_shadow_clear(c->buffer, (size_t)(kend - buf));
    __blitz_unkept_shadow_release(m, kend);
    __blitz_rt_unlock(&__blitz_pool_mu);
    if (mmap((void*)m, kend - m, PROT_NONE, MAP_FIXED | MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0) == MAP_FAILED) {
        __blitz_stopf("unkept: the %lld bytes %s frees could not be retired, so a use of them after it would not be caught", (long long)(kend - m), at);
    }
#if defined(MADV_POPULATE_WRITE)
    // The pages the next turns place their bytes on, at what this one used,
    // faulted in by one call where each would fault on its own. Not a
    // correctness matter: where the kernel has no such advice, they fault.
    if (extended) {
        const uintptr_t pop_end = kend + step * (size_t)__BLZ_UNKEPT_AHEAD < rw_end ? kend + step * (size_t)__BLZ_UNKEPT_AHEAD : rw_end;
        (void)madvise((void*)kend, pop_end - kend, MADV_POPULATE_WRITE);
    }
#else
    (void)extended;
#endif
    ArenaChunk* n = (ArenaChunk*)kend;
    memset(n, 0, sizeof *n);
    n->maplen = rw_end - kend;
    n->runway = rend - rw_end;
    const int k = __blitz_chunk_claim_or_retire(&n, cap);
    if (k > 0) { *next = n; return 1; }
    if (k < 0) __BLZ_CHUNK_OS_FREE(n);
    __blitz_rt_lock(&__blitz_pool_mu);
    __blitz_pool_left(cap);   // no chunk replaces it: the caller takes one
    __blitz_rt_unlock(&__blitz_pool_mu);
    return 1;
}

#ifdef __BLZ_PTAGS
// The generations an `unkept` free moved a chunk past without retiring it: a
// stale pointer's tag and address name the free that made it stale. A run of
// frees by one site of one chunk (the loop that frees the same arena every
// turn) is one entry that grows, so the log is as long as the distinct
// (chunk, site) pairs, not the frees. Under __blitz_pool_mu.
typedef struct { uintptr_t lo, hi; uint32_t g_lo, g_hi; const char* at; } __BlitzPtFreed;
__BLZ_STATE __BlitzPtFreed* __blitz_pt_freed __BLZ_INIT(NULL);
__BLZ_STATE size_t __blitz_pt_freed_n __BLZ_INIT(0), __blitz_pt_freed_cap __BLZ_INIT(0);
__BLZ_FN void __blitz_pt_freed_note(const ArenaChunk* c, const char* at) {
    const uintptr_t lo = (uintptr_t)c->buffer, hi = lo + (uintptr_t)c->capacity;
    const uint32_t g = c->gen;
    for (size_t k = __blitz_pt_freed_n; k > 0 && k + 8 > __blitz_pt_freed_n; k--) {
        __BlitzPtFreed* e = &__blitz_pt_freed[k - 1];
        if (e->lo == lo && e->hi == hi && e->at == at && e->g_hi + 1 == g) { e->g_hi = g; return; }
    }
    if (__blitz_pt_freed_n == __blitz_pt_freed_cap) {
        const size_t cap = __blitz_pt_freed_cap ? __blitz_pt_freed_cap * 2 : 64;
        __BlitzPtFreed* nb = (__BlitzPtFreed*)realloc(__blitz_pt_freed, cap * sizeof(__BlitzPtFreed));
        if (nb == NULL) __blitz_stopf("unkept: no memory to record what %s frees, so a use of it could not be named", at);
        __blitz_pt_freed = nb;
        __blitz_pt_freed_cap = cap;
    }
    __blitz_pt_freed[__blitz_pt_freed_n++] = (__BlitzPtFreed){ lo, hi, g, g, at };
}
// Whether a page any chunk of `a` made ready was published: then code Blitz
// does not emit may hold an address into it, and only retiring the page stops
// that code's read.
__BLZ_FN int __blitz_arena_published(const Arena* a) {
    if (a->pt_foreign) return 1;
    for (const ArenaChunk* c = a->first_chunk; c != NULL; c = c->next) {
        for (uintptr_t g = __blitz_shadow_lo(c->buffer), hi = __blitz_shadow_hi(c->buffer, (size_t)c->ready); g <= hi; g++)
            if (__atomic_load_n(__blitz_shadow_cell(g), __ATOMIC_RELAXED) & __BLZ_CELL_PUB) return 1;
    }
    return 0;
}
// An arena handed to an `@extern` function: foreign C may allocate in it (a
// wrapper that returns a string does), and what it allocates carries no tag
// and is read with no check. The arena is marked for good, and from then on an
// `unkept` free of it retires its pages.
__BLZ_FN Arena* __blitz_pub_arena(Arena* p) {   // arena-core: marks an arena handed to foreign C; what that C does in it goes through the checked operations  // arena-in: it is the check
    Arena* a = (Arena*)__blitz_pub((void*)p, "an arena handed to foreign code");
    if (a != NULL) a->pt_foreign = 1;
    return a;
}
// An arena's address stored where foreign C reads it (__blitz_slot): the C
// may allocate in that arena too, so it is marked the same way — unless the
// pointer is stale, when there is no arena to mark.
__BLZ_FN Arena* __blitz_slot_arena(Arena* p) {   // arena-core: marks an arena stored where foreign C reads it; what that C does in it goes through the checked operations  // arena-in: it is the check
    const uint64_t u = (uint64_t)(uintptr_t)p;
    const uint32_t tag = (uint32_t)(u >> __BLZ_PT_SHIFT);
    Arena* a = (Arena*)__blitz_slot((void*)p);
    if (a != NULL && (tag == 0 || (uint16_t)__atomic_load_n(__blitz_shadow_cell((uintptr_t)a >> __BLZ_GRAN_BITS), __ATOMIC_RELAXED) == tag)) a->pt_foreign = 1;
    return a;
}
__BLZ_FNS const char* __blitz_pt_freed_at(uintptr_t a, uint32_t tag) {
    const char* at = NULL;
    __blitz_rt_lock(&__blitz_pool_mu);
    for (size_t k = __blitz_pt_freed_n; k > 0 && at == NULL; k--) {
        const __BlitzPtFreed* e = &__blitz_pt_freed[k - 1];
        if (a >= e->lo && a < e->hi && tag >= e->g_lo && tag <= e->g_hi) at = e->at;
    }
    __blitz_rt_unlock(&__blitz_pool_mu);
    return at;
}
__attribute__((noreturn, cold, noinline)) __BLZ_FNS void __blitz_ptr_stale_stop(uintptr_t a, uint32_t tag, const char* where, int line) {
    char site[512];
    if (line > 0) snprintf(site, sizeof site, "%s:%d", where, line);
    else snprintf(site, sizeof site, "%s", where);
    const char* at = __blitz_pt_freed_at(a, tag);
    if (at == NULL) at = __blitz_retired_at(a);
    if (at != NULL) __blitz_stopf("stale: memory freed by %s was used after it at %s", at, site);
    __blitz_stopf("stale: a pointer used at %s points into arena memory that was reset or destroyed after it was made", site);
}
#endif

// The site of the `unkept` free this thread is about to make, set by
// __blitz_arena_reset_unkept and __blitz_arena_destroy_unkept and taken — read and cleared — by
// the first statement of the free they call, so no path through a free leaves
// it set and no free a cleanup makes inherits it.
__BLZ_STATE __thread const char* __blitz_unkept_at __BLZ_INIT(NULL);
#endif

// EVIDENCE(memint-reset-keeps): the reset
__BLZ_FN void Arena_reset(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a reset", where);
#ifdef __BLZ_RETIRES
    const char* const unkept_at = __blitz_unkept_at;
    __blitz_unkept_at = NULL;
    // Inside this arena's own free, a free of it is a no-op: the outer one
    // frees. An `unkept` one would then retire nothing.
    if (unkept_at != NULL && __blitz_freeing != NULL && __blitz_arena_freeing(a)) __blitz_stopf("unkept: %s runs inside a free of the same arena, which frees it instead and retires nothing", unkept_at);
#endif
    if (__blitz_freeing != NULL && __blitz_arena_freeing(a)) return;   // inside its own free: see above
    // The tasks first. One may allocate in this arena until it is joined: its
    // chunk list is not read, nor anything a growth writes, before that. So up
    // to here a free asks of the arena only whether it is live
    // (tools/lint_sync_ffi.py holds both frees to it).
    // EVIDENCE(memint-reset-keeps): the tasks are joined here
    (_blitz_arena_cancel_and_join)(a, where);
    // Then the text of an Error on its way out, while its bytes are here. No
    // task reaches the Result that holds it, no task frees this arena, and one
    // that does not end stops the program in the join.
    if (__blitz_err_holds != NULL) __blitz_err_rescue(a);
    // The cleanups: what they allocate is this unit of work's.
    if (a->resource_count > 0) __blitz_arena_run_cleanups(a);
    // A channel a cleanup made, or a task after the retire above: its arena ends
    // here as every channel's does. Nothing is left to make another: the tasks
    // are joined, the cleanups have run, and a spawn one of them asked for on
    // this arena started nothing (blitz_spawn reads `cancelling`).
    __blitz_arena_retire_channels(a);
    // The bytes in use this unit of work reached: they only grew since the
    // last reset, so they are its peak, and what its budget record reached.
    // EVIDENCE(memint-after): peak and budget, then the offset
    const int64_t in_use = __blitz_arena_in_use(a);
    if (in_use > a->peak) a->peak = in_use;
    if (a->budget != NULL && in_use > a->budget->reached) a->budget->reached = in_use;
    a->current_chunk->offset = a->offset;   // what the chunk's owner reached of it (__blitz_chunk_reached)
    // The end of the unit of work: a growth-cap crossing nothing observed is
    // a defect by the program's own declaration, and stops here (R70
    // R3, D1); an observed one is over, with the work it described.
    if (a->budget != NULL) {
        if (a->budget->unseen) __blitz_budget_stop(a->budget);
        __blitz_budget_free(a);
    }
    __BLZ_GC_EPOCH();
#if defined(__BLZ_PTAGS) && defined(BLITZ_PT_COUNT)
    __BLZ_PT_EPOCH();
#endif

#ifdef BLITZ_TRACE_ARENAS
    a->current_chunk->offset = a->offset;
    int64_t bytes_freed = 0;
    ArenaChunk* chunk_trace = a->first_chunk;
    while (chunk_trace) {
        bytes_freed += chunk_trace->offset;
        chunk_trace = chunk_trace->next;
    }
    __blitz_trace_arena(a, "\"reset\"", "bytes_freed", bytes_freed);
#endif

#if defined(BLITZ_ASAN_POISON) || defined(BLITZ_DANGLE_SCAN)
    // A measurement build, never on by default (tools/l015_grid.py --full; the
    // dangling-pointer scan needs the same: no address of a freed chunk is
    // an arena's again):
    // a reset hands EVERY chunk back — the first one too — after filling it,
    // and starts the arena on a fresh chunk, so a value read after the free
    // reads memory the allocator has released. Under -fsanitize=address that
    // read is a heap-use-after-free report naming the line; without it, the
    // fill makes the read print garbage instead of the old value. The default
    // build keeps the first chunk for reuse, which is what makes a stale read
    // after a reset silent there.
    {
#ifdef BLITZ_DANGLE_SCAN
        const int64_t restart = __blitz_dangle_fresh_size(a);
#else
        const int64_t restart = a->first_chunk->capacity;
#endif
        ArenaChunk* fresh = __blitz_chunk_take(restart);
        if (!fresh) {
            __blitz_stopf("Arena OOM: malloc(%lld) failed in a poisoning reset", (long long)restart);
        }
        fresh->offset = 0;
        fresh->next = NULL;
#ifdef BLITZ_DANGLE_SCAN
        __blitz_dangle_leaving(a, fresh);
#endif
        ArenaChunk* p = a->first_chunk;
        while (p) {
            ArenaChunk* next = p->next;
#ifdef BLITZ_ASAN_POISON
            // EVIDENCE(memint-poison): every chunk filled and freed
            memset(p->buffer, 0xDB, (size_t)p->capacity);
#endif
            // EVIDENCE(memint-poison): and then freed
            __blitz_chunk_free(p);
            p = next;
        }
        // EVIDENCE(memint-poison): the arena starts on the fresh chunk
        a->first_chunk = fresh;
    }
#else
#ifdef __BLZ_RETIRES
    int seal = unkept_at != NULL;
#ifdef __BLZ_PTAGS
    // An arena no foreign code saw: every pointer into it is checked, so the
    // plain free below (a bump of its pages' generations) stops every later
    // use of what it freed, and the free is recorded to name it.
    if (seal && __blitz_unit_checked && __atomic_load_n(&__blitz_tasks_live, __ATOMIC_SEQ_CST) == 0 && !__blitz_arena_published(a)) {
        __blitz_rt_lock(&__blitz_pool_mu);
        for (const ArenaChunk* c = a->first_chunk; c != NULL; c = c->next) __blitz_pt_freed_note(c, unkept_at);
        __blitz_rt_unlock(&__blitz_pool_mu);
        __BLZ_PT_N(__blitz_pt_n_fast);
        seal = 0;
    } else if (seal) {
        __BLZ_PT_N(__blitz_pt_n_seal);
    }
#endif
    if (seal) {
        // Every chunk goes, the first too, and the arena starts on another: no
        // address this free gives up is an arena's again. The chunks past the
        // first retire whole; the first gives up the pages its unit of work
        // reached and serves on from the rest (__blitz_chunk_unkept_slide),
        // or retires whole too, and the arena takes a fresh one.
        ArenaChunk* const first = a->first_chunk;
        const int64_t cap = first->capacity;
        const int64_t used = a->current_chunk == first ? a->offset : first->offset;
        ArenaChunk* p = first->next;
        while (p) {
            ArenaChunk* next = p->next;
            __blitz_chunk_unkept(p, unkept_at);
            p = next;
        }
        ArenaChunk* fresh = NULL;
        const int slid = __blitz_chunk_unkept_slide(first, used, unkept_at, &fresh);
        if (fresh == NULL) {
            fresh = __blitz_chunk_take(cap);
            if (!fresh) __blitz_stopf("Arena OOM: no chunk of %lld bytes to restart the arena %s frees", (long long)cap, unkept_at);
            if (!slid) __blitz_chunk_unkept(first, unkept_at);
        }
        fresh->offset = 0;
        fresh->next = NULL;
        a->first_chunk = fresh;
    } else
#endif
    {
    // EVIDENCE(memint-reset-keeps): each chunk after the first is given up
    ArenaChunk* c = a->first_chunk->next;
    while (c) {
        ArenaChunk* next = c->next;
        __blitz_chunk_give(c);
        c = next;
    }
    // Everything allocated so far is now stale: the kept
    // first chunk's pages move to the next generation — or, when it has none
    // left, it is retired and the arena starts on a fresh chunk of its size.
    a->first_chunk = __blitz_chunk_restart(a->first_chunk);
    }
#endif
    a->first_chunk->next = NULL;
    a->first_chunk->offset = 0;
    a->current_chunk = a->first_chunk;
    a->total_capacity = a->first_chunk->capacity;   // only the retained first chunk remains
    a->used_before = 0;                              // and nothing is in use
    a->grow_want = 0;                                // nor is a buffer being moved
    // Reset IS the transaction boundary: the unit of work that blew the budget
    // is over and its memory is gone, so the mark that described it goes too.
    // growth_cap and hard_cap are policy and deliberately survive — they belong
    // to the arena's configuration, not to the work.
    a->overflowed = 0;

    // Reset fast path shortcuts
    a->memory = a->first_chunk->buffer;
    a->offset = 0;
    __blitz_arena_set_end(a);

    if (a->meta_inited) {
        __blitz_rt_lock(&a->meta_mutex);
        // EVIDENCE(memint-after): the flag is cleared at the end
        __atomic_store_n(&a->cancelling, 0, __ATOMIC_RELEASE);
        a->__blitz_tasks = NULL;
        __blitz_rt_unlock(&a->meta_mutex);
    }
}
#define Arena_reset(...) Arena_reset(__VA_ARGS__, __BLZ_HERE)  // blitz:public

// EVIDENCE(arch-no-gc): an arena is given back here, and by Arena_reset
__BLZ_FN void Arena_destroy(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
#ifdef __BLZ_RETIRES
    const char* const unkept_at = __blitz_unkept_at;
    __blitz_unkept_at = NULL;
    if (unkept_at != NULL && a != NULL && __blitz_freeing != NULL && __blitz_arena_freeing(a)) __blitz_stopf("unkept: %s runs inside a free of the same arena, which frees it instead and retires nothing", unkept_at);
#endif
    if (a == NULL) return;
    // A second destroy, or one of an arena never made, is a use of a dead handle.
    __blitz_arena_live(a, "a destroy", where);
    if (__blitz_freeing != NULL && __blitz_arena_freeing(a)) return;   // inside its own free: "A free inside a free"
    // Destroying the arena ends the scope that spawned the tasks, so wait for
    // them before the reset below raises `cancelling` (which would make any task
    // not yet scheduled skip its body and vanish silently). Nothing of the arena
    // but its live check is read before that, as in the reset, which moves an
    // Error's text out once they are joined.
    (_blitz_arena_await_tasks)(a, where);
#ifdef __BLZ_RETIRES
    // An `unkept` destroy retires every chunk in the reset; the one the arena
    // is left on, in which nothing was allocated, goes to the pool below.
    __blitz_unkept_at = unkept_at;
#endif
    (Arena_reset)(a, where);
    if (a->meta_inited) {
        pthread_mutex_destroy(&a->meta_mutex);
        pthread_cond_destroy(&a->task_done_cv);
        a->meta_inited = 0;
    }
#ifdef BLITZ_DANGLE_SCAN
    __blitz_dangle_del(a->first_chunk);
#endif
    __blitz_chunk_give(a->first_chunk);
    a->first_chunk = NULL;
    a->current_chunk = NULL;

    a->memory = NULL;
    a->capacity = 0;
    a->offset = 0;

    if (a->resource_ptrs != NULL) {
        free(a->resource_ptrs);
        a->resource_ptrs = NULL;
    }
    if (a->close_fns != NULL) {
        free(a->close_fns);
        a->close_fns = NULL;
    }
    a->default_chunk_size = 0;
    a->destroyed_at = where;
    a->growth_cap = 0;
    a->resource_count = 0;
    a->resource_cap = 0;
#ifdef BLITZ_TRACE_ARENAS
    __blitz_trace_arena(a, "\"destroy\"", NULL, 0);
#endif
}
#define Arena_destroy(...) Arena_destroy(__VA_ARGS__, __BLZ_HERE)  // blitz:public

// ── The free written `unkept(...)` ────────────────────────────────────────────
// What codegen emits for `unkept(x.reset())` and `unkept(x.destroy())`, with the
// site as the author wrote it. In a build that retires it is the retiring free
// ("What an `unkept` free retires"); in a release build it is the plain free,
// and the claim is the author's alone. A build asked to retire that cannot — no
// page protection on the platform — stops at the free rather than run the
// claim unchecked while saying it is checked.
#ifdef __BLZ_RETIRES
__BLZ_FN void __blitz_arena_reset_unkept(Arena* a, const char* at, const char* where) { __BLZ_ARENA_IN(a, where); __blitz_unkept_at = at; (Arena_reset)(a, where); }
__BLZ_FN void __blitz_arena_destroy_unkept(Arena* a, const char* at, const char* where) { __blitz_unkept_at = at; (Arena_destroy)(a, where); }
#elif defined(BLITZ_UNKEPT_RETIRE) && !defined(BLITZ_DANGLE_SCAN) && !defined(BLITZ_ASAN_POISON)
__BLZ_FN void __blitz_arena_reset_unkept(Arena* a, const char* at, const char* where) { __BLZ_ARENA_IN(a, where); (void)a; (void)where; __blitz_stopf("unkept: this build cannot retire the memory %s frees, so it cannot check it; a release build runs it unchecked", at); }
__BLZ_FN void __blitz_arena_destroy_unkept(Arena* a, const char* at, const char* where) { (void)a; (void)where; __blitz_stopf("unkept: this build cannot retire the memory %s frees, so it cannot check it; a release build runs it unchecked", at); }
#else
__BLZ_FN void __blitz_arena_reset_unkept(Arena* a, const char* at, const char* where) { __BLZ_ARENA_IN(a, where); (void)at; (Arena_reset)(a, where); }
__BLZ_FN void __blitz_arena_destroy_unkept(Arena* a, const char* at, const char* where) { (void)at; (Arena_destroy)(a, where); }
#endif
#define __blitz_arena_reset_unkept(...) __blitz_arena_reset_unkept(__VA_ARGS__, __BLZ_HERE)
#define __blitz_arena_destroy_unkept(...) __blitz_arena_destroy_unkept(__VA_ARGS__, __BLZ_HERE)

// `?` in main: the report owns the message until it is printed (the defers ran
// while it held it); then the report's arena goes and the process ends.
__attribute__((noreturn, cold)) __BLZ_FN void __blitz_main_error_exit_owned(string msg, Arena* report, const char* where) {
    __BLZ_ARENA_IN(report, where);
    __blitz_main_error_report(msg, where);
    (Arena_destroy)(report, where);
    exit(1);  // ends-process: not a stop — main returned an Error the program chose; this is its exit report
}
#define __blitz_main_error_exit_owned(...) __blitz_main_error_exit_owned(__VA_ARGS__, __BLZ_HERE)

// Extend the arena's MOST RECENT allocation in place. A growing buffer that is
// still sitting at the bump pointer can absorb its new capacity with no copy
// and no orphaned block — the one thing a bump allocator can do that a general
// allocator cannot, and the thing that otherwise costs an arena ~2x footprint
// per grown container (every doubled buffer is stranded until reset).
//
// Returns false, having changed nothing, when the block is not at the tail or
// when the extension would not fit the current chunk's USABLE end. That end
// holds the caps (__blitz_arena_set_end), so an extension never takes a byte
// past a cap: growth inside a chunk's headroom reaches a cap here, and the
// caller's allocation then meets it on the slow path, which refuses or stops
// as for any other allocation past the cap.
__BLZ_FN bool arena_try_extend(Arena* a, void* data, int64_t old_bytes, int64_t new_bytes, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "an allocation", where);
    // Never to __BLZ_ALLOC_LIMIT or past it: end_off <= a->capacity below, and a
    // chunk's capacity is below the limit (__blitz_chunk_claim_at).
    if (data == NULL || old_bytes < 0 || new_bytes < old_bytes) return false;
    // A buffer that cannot grow here is about to be moved: the size it asked
    // for is recorded, and its move takes the growth reserve ("Growth reserve").
    if ((char*)data + old_bytes != a->memory + a->offset) { a->grow_want = new_bytes; return false; }
    int64_t end_off;
    if (__builtin_add_overflow(a->offset, new_bytes - old_bytes, &end_off)) { a->grow_want = new_bytes; return false; }
    if (end_off > a->capacity && end_off <= a->current_chunk->capacity && end_off > a->current_chunk->ready) {
        // Room in the chunk past its ready bytes: they grow, and the usable end
        // with them, as far as the caps allow.
        __blitz_chunk_prepare(a->current_chunk, end_off);
        __blitz_arena_set_end(a);
    }
    if (end_off > a->capacity) { a->grow_want = new_bytes; return false; }
    a->offset = end_off;
    __BLZ_DANGLE_SYNC(a);
    return true;
}
#define arena_try_extend(...) arena_try_extend(__VA_ARGS__, __BLZ_HERE)
// The same for a container of std/, which may also ask for LESS: then the end of
// the buffer goes back to the arena, when the buffer is its last allocation, and
// the arena is as if that had never been asked for. So a container that can't
// know its size takes room as it needs it and leaves none behind. The bytes given
// back were reserved and not used, so they are no part of the peak; and a size an
// extension failed to get is forgotten, since what follows is no doubling
// ("Growth reserve").
// EVIDENCE(memint-shrink): a smaller size gives the rest back
__BLZ_FN bool __blitz_try_resize(Arena* a, void* data, int64_t old_bytes, int64_t new_bytes, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (new_bytes >= old_bytes) return (arena_try_extend)(a, data, old_bytes, new_bytes, where);
    __blitz_arena_live(a, "an allocation", where);
    if (data == NULL || new_bytes < 0 || (char*)data + old_bytes != a->memory + a->offset) return false;
    a->offset -= old_bytes - new_bytes;
    a->grow_want = 0;
    __BLZ_DANGLE_SYNC(a);
    return true;
}
#define __blitz_try_resize(...) __blitz_try_resize(__VA_ARGS__, __BLZ_HERE)
// The same, with the bytes it adds cleared (arenaTryExtendTyped).
__BLZ_FN bool __blitz_try_extend_zeroed(Arena* a, void* data, int64_t old_bytes, int64_t new_bytes, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (!(arena_try_extend)(a, data, old_bytes, new_bytes, where)) return false;
    memset((char*)data + old_bytes, 0, (size_t)(new_bytes - old_bytes));
    return true;
}
#define __blitz_try_extend_zeroed(...) __blitz_try_extend_zeroed(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN void* Arena_tryAllocBytes(Arena* a, int64_t size, const char* where) {
    __BLZ_ARENA_IN(a, where);
    return (arena_try_alloc_aligned)(a, size, BLITZ_ALIGN, where);
}
#define Arena_tryAllocBytes(...) Arena_tryAllocBytes(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN void Arena_setOomPolicy(Arena* a, int64_t policy, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a change to its OOM policy", where);
    a->oom_policy = (int)policy;
}
#define Arena_setOomPolicy(...) Arena_setOomPolicy(__VA_ARGS__, __BLZ_HERE)

// Return the arena's next Pool instance id and increment. The counter is
// monotonic for the arena's whole lifetime (NOT reset by Arena_reset),
// so a pool created after a reset gets a higher id than any pre-reset pool —
// a stale PoolKey then fails the poolId check instead of silently aliasing a
// reused slot.
__BLZ_FN int64_t Arena_nextPoolId(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a pool made in it", where);
    return a->next_pool_id++;
}
#define Arena_nextPoolId(...) Arena_nextPoolId(__VA_ARGS__, __BLZ_HERE)

// A cap counts bytes in use (__blitz_arena_in_use): setting one moves the
// current chunk's usable end to where it would be reached.
__BLZ_FN void Arena_setGrowthCap(Arena* a, int64_t max_bytes, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a change to its growth cap", where);
    a->growth_cap = max_bytes;
    __blitz_arena_set_end(a);
}
#define Arena_setGrowthCap(...) Arena_setGrowthCap(__VA_ARGS__, __BLZ_HERE)

// Has this arena crossed its growth cap since the last reset? Under OomPolicy.Fail a
// crossing marks the arena and allocation CONTINUES, so this is the read that
// turns a budget into a decision: check it at a work boundary and discard the
// unit of work that went over.
//
// Reading it while the mark is set is what OBSERVES the crossing (R70
// R3): from then on a reset or destroy that ends the unit of work is a plain
// one, not a stop.
__BLZ_FN bool Arena_overflowed(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a read of its overflow mark", where);
    if (a->overflowed == 0) return false;
    if (a->budget != NULL) a->budget->unseen = 0;
    return true;
}
#define Arena_overflowed(...) Arena_overflowed(__VA_ARGS__, __BLZ_HERE)

// The arena's footprint as its caps count it — its bytes in use, every byte the
// bump pointer passed since the last reset (__blitz_arena_in_use) — now, and
// the highest it has been since the arena was made (a reset puts the first at
// 0; the peak stays). Not what the arena holds from the C allocator: a chunk's
// unbumped room is not counted. Bytes in use only grow between resets, so the
// peak is kept at a reset and on the slow path and read with the bytes in use
// now: reading them is free and keeping them costs no allocation anything
// (R76 V2.7).
__BLZ_FN int64_t Arena_footprint(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a read of its footprint", where);
    return __blitz_arena_in_use(a);
}
#define Arena_footprint(...) Arena_footprint(__VA_ARGS__, __BLZ_HERE)
__BLZ_FN int64_t Arena_peak(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a read of its peak", where);
    const int64_t now = __blitz_arena_in_use(a);
    return now > a->peak ? now : a->peak;
}
#define Arena_peak(...) Arena_peak(__VA_ARGS__, __BLZ_HERE)
// The capacity of the chunks the arena grows by: what `Arena.new` was given,
// unless one allocation needs more (_arena_grow_slow) or a container's growth
// takes room to keep growing (__BLZ_GROW_RESERVE).
__BLZ_FN int64_t Arena_chunkSize(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a read of its chunk size", where);
    return a->default_chunk_size;
}
#define Arena_chunkSize(...) Arena_chunkSize(__VA_ARGS__, __BLZ_HERE)

// A runaway ceiling. growth_cap is a BUDGET (crossing it is reported); this is
// the point past which the process is presumed to be leaking and still dies.
// 0 = none, which is the default.
__BLZ_FN void Arena_setHardCap(Arena* a, int64_t max_bytes, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a change to its hard cap", where);
    a->hard_cap = max_bytes;
    __blitz_arena_set_end(a);
}
#define Arena_setHardCap(...) Arena_setHardCap(__VA_ARGS__, __BLZ_HERE)


// === Structured Concurrency Runtime ===
//
// Model: arena-scoped tasks + channels, 1:1 pthread mapping. Arena_reset
// cooperatively joins all tasks spawned in the arena (spec §6.4).

typedef struct BlitzTask {
    pthread_t          thread;
    Arena*             arena;
    volatile int       state;         // 0=running, 1=done, 2=force-cancelled
    int64_t            id;            // __blitz_task_seq; what a trace names it by
    struct BlitzTask*  next;
} BlitzTask;

typedef struct BlitzChannel {
    pthread_mutex_t       mutex;
    pthread_cond_t        not_empty;
    pthread_cond_t        not_full;
    void*                 buffer;             // circular; NULL if unbuffered
    int                   capacity;
    int                   elem_size;
    int                   count;
    int                   head;
    int                   tail;
    // Rendezvous (capacity == 0). The slot holds one value at a time, and two
    // counters say whose: `rendezvous_published` is the number of values a
    // send has put in the slot, `rendezvous_taken` the number a recv has taken
    // out of it. They are equal when the slot is empty and differ by exactly
    // one when it is full (nothing publishes into a full slot), so the value
    // in a full slot is always the latest published one. A send is numbered
    // by its publish — its ticket is the count after it — and is complete
    // when `rendezvous_taken` has reached that ticket: a predicate about ITS
    // value, which no other sender can change. A flag "the slot is full" is
    // not that predicate — it is also true while the NEXT sender's value is
    // in the slot, and a sender re-checking it after a wake took the next
    // sender's value for its own and slept on (#250).
    void*                 rendezvous_slot;
    int64_t               rendezvous_published;
    int64_t               rendezvous_taken;
    // Arena tracking. The channel is not IN the arena — see the registry
    // below — but the arena owns its lifetime: a reset retires it.
    Arena*                arena;   // read only while `valid` is 1 (the arena is alive)
    struct BlitzChannel*  next;
    volatile int          valid;   // 1 = live, 0 = arena was reset (R002)
    int64_t               id;      // __blitz_channel_seq; what a trace names it by
    int64_t               seq;     // sends and recvs completed so far, counted under `mutex`: a traced op's number on this channel
    int64_t               handle;  // its registry key, what Channel<T>.handle holds
    // Per-slot slab pool — bounds channel memory to slab_count*slab_bytes.
    // One mini-arena per buffer slot (slab_count == capacity, or 1 for
    // rendezvous). Channel_send deep-clones a payload INTO slabs[tail];
    // Channel_recv deep-clones it OUT into the receiver's arena, then
    // Arena_reset's slabs[head] to return its memory to the pool. `slabs`
    // is NULL for scalar payloads (their deep-clone is a plain copy that never
    // touches the arena — no slab needed), so scalar channels keep their old
    // zero-overhead path. A slot's slab is made by the first send that claims
    // the slot (__blitz_channel_slab), never by blitz_channel_new.
    Arena*                slabs;       // array of `slab_count` Arenas, or NULL; a zeroed entry is a slab not made yet
    int                   slab_count;  // == capacity (or 1 rendezvous); 0 if none
    int64_t               slab_bytes;  // per-slab init size; 0 = scalar, no slabs
} BlitzChannel;

// A channel's slabs are made on demand, one per slot, by the send that first
// claims that slot. A channel is routinely sized to its whole workload — one
// slot per job, so a producer never blocks — and making every slab when the
// channel was made put capacity × slab_bytes on the creating thread before a
// single value moved: two 5,000-slot channels reserved ~660 MB, ~24 MB of it
// resident, and took ~15 ms. A slot that is never used now costs its zeroed
// Arena entry and nothing else. An entry whose first_chunk is NULL is a slab
// not made yet: Arena_new always gives a made one a chunk.
__BLZ_FN int __blitz_slab_made(const Arena* s) {   // arena-core: asks whether a channel's own slab was made, before the runtime operates on it
    return s->first_chunk != NULL;
}

// The slab of `slot`, made if this is its first use. Called under ch->mutex
// by the begin of a send, the only op that writes into a slab.
// EVIDENCE(memint-slabs): a slot's slab is made by its first send
__BLZ_FN Arena* __blitz_channel_slab(BlitzChannel* ch, int slot) {
    Arena* s = &ch->slabs[slot];
    if (!__blitz_slab_made(s)) {
        // Made under ch->mutex: under --trace=arenas its `create` record is
        // written ahead of its first other one (__blitz_arena_created).
        *s = __BLITZ_ARENA_RUNTIME(Arena_new(ch->slab_bytes));
        s->grow_geometric = 1;
    }
    return s;
}

// The most a drained slab keeps. A slab starts at the small size codegen
// passes (__channel_slab_bytes) and grows geometrically while a value is
// cloned into it; when the value is received, a slab that grew keeps ONE chunk
// of the size it reached, so a slot whose messages are a little over the
// initial size stops paying a malloc/free per message. Above this it is reset
// to its first chunk instead, so a burst of large messages is freed as it is
// received rather than held by the channel: at rest a slot never holds more
// than this, which was the fixed size of every slab before slabs started small.
#define __BLITZ_SLAB_RETAIN_MAX ((int64_t)65536)

// Reset a drained slab (recv_commit), keeping what it grew to up to
// __BLITZ_SLAB_RETAIN_MAX. If the larger chunk cannot be had, the slab keeps
// its first chunk — smaller, and just as correct.
// EVIDENCE(memint-slab-reset): a drained slab is reset, keeping at most 64 KB
__BLZ_FN void __blitz_channel_slab_reset(Arena* s) {
    __blitz_arena_live(s, "a reset", __BLZ_RUNTIME_SITE);
    int64_t grown = s->total_capacity;
    (Arena_reset)(s, __BLZ_RUNTIME_SITE);
    if (grown <= s->first_chunk->capacity || grown > __BLITZ_SLAB_RETAIN_MAX) return;
    ArenaChunk* kept = __blitz_chunk_take(grown);
    if (kept == NULL) return;
    kept->offset = 0;
    kept->next = NULL;
    __blitz_chunk_give(s->first_chunk);
    s->first_chunk = kept;
    s->current_chunk = kept;
    s->total_capacity = grown;
    s->memory = kept->buffer;
    s->offset = 0;
    __blitz_arena_set_end(s);
}

// Free every slab that was made, and the table. Under ch->mutex, or on a
// channel no other thread can reach.
__BLZ_FN void __blitz_channel_slabs_free(BlitzChannel* ch) {
    if (ch->slabs == NULL) return;
    for (int i = 0; i < ch->slab_count; i++) {
        if (__blitz_slab_made(&ch->slabs[i])) (Arena_destroy)(&ch->slabs[i], __BLZ_RUNTIME_SITE);
    }
    free(ch->slabs);
    ch->slabs = NULL;
    ch->slab_count = 0;
}

// What `--trace=concurrency` names a task or a channel by: a process-wide
// sequence number, not an address. An address is handed to the next spawn the
// moment a reset recycles the arena, so it cannot tell two tasks of one trace
// apart; a sequence number never repeats, and is the same on every run of a
// program whose spawns happen in one order. The main thread is task 0.
__BLZ_STATE int64_t __blitz_task_seq __BLZ_INIT(0);
__BLZ_STATE int64_t __blitz_channel_seq __BLZ_INIT(0);

// One record per event, made at the synchronization point it records — spawn
// when the task is registered, send and recv inside the channel lock, join
// after pthread_join returns — and WRITTEN once the thread holds no runtime
// lock (the trace writer, above). So the lines of one thread are in its program
// order, and a task's own events follow its spawn line (the spawn gate, below);
// across threads the order of the lines says nothing. Every record names the
// task whose program order it is in — `task` on a send or a recv, `by` on a
// spawn, a join or a cancel (whose `task` is the one it is about). What orders
// a send and the recv that takes it is `seq`: each completed op on a channel
// takes the next number under that channel's lock. The trace carries no clock.
#ifdef BLITZ_TRACE_CONCURRENCY
#define __BLITZ_TRACE_CONC(...) __blitz_trace_record(__VA_ARGS__)
// The same, ended by `"at":` and the author's site @where, as a JSON string.
#define __BLITZ_TRACE_CONC_AT(where, ...) __blitz_trace_record_at(where, __VA_ARGS__)
#else
#define __BLITZ_TRACE_CONC(...) ((void)0)
#define __BLITZ_TRACE_CONC_AT(where, ...) ((void)(where))
#endif

// The two Errors a reset hands to the tasks of its arena, and to one that asks a
// channel it retired. Each is one object, so what made an Error is told by the
// address of its text: a program's own Error with the same words is another.
__BLZ_STATE const char __blitz_cancelled_text[] __BLZ_INIT("arena_cancelled");
__BLZ_STATE const char __blitz_retired_text[] __BLZ_INIT("R002: channel arena was reset");
__BLZ_FN __blitz_failure __blitz_cancelled_error(void) { return (__blitz_failure){ __BLZ_KIND_TaskError_Cancelled, String_from(__blitz_cancelled_text) }; }  // error-text: held for the life of the process
__BLZ_FN __blitz_failure __blitz_retired_error(void) { return (__blitz_failure){ __BLZ_KIND_TaskError_ChannelRetired, String_from(__blitz_retired_text) }; }  // error-text: held for the life of the process

// An op the runtime refused because a reset retired its channel (R002): one
// record, `refused`, at the author's call — `where`, the site a std/ body hands
// on — so a reader sees the refusal where the program asked, not only an
// Error it may drop. `channel` is the channel's number, or null where the reset
// has freed it already: a retired handle then names no channel the trace numbered.
// Made where the op gives up, under the channel's lock when it holds one. Untraced,
// nothing of it exists.
#ifdef BLITZ_TRACE_CONCURRENCY
__BLZ_FN void __blitz_trace_ch_refused(const char* op_json, int64_t id, const char* where) {
    if (id > 0) {
        __blitz_trace_record_at(where, "{\"trace\":\"concurrency\",\"op\":%s,\"task\":%lld,\"channel\":%lld,\"refused\":\"R002\",\"at\":",
                                op_json, (long long)__blitz_task_self, (long long)id);
    } else {
        __blitz_trace_record_at(where, "{\"trace\":\"concurrency\",\"op\":%s,\"task\":%lld,\"channel\":null,\"refused\":\"R002\",\"at\":",
                                op_json, (long long)__blitz_task_self);
    }
}
// @op is a string literal; it reaches the record as a JSON token, quoted here.
#define __BLITZ_TRACE_CH_REFUSED(op, id, where) __blitz_trace_ch_refused("\"" op "\"", id, where)
#else
#define __BLITZ_TRACE_CH_REFUSED(op, id, where) ((void)(where))
#endif

// Per-task trampoline: invokes the user function pointer and marks the task done.
// Task struct is allocated from the arena; `args_with_fn` is a user-controlled
// closure the caller (codegen) packs up.
//
// Every way a body ends comes back here, because the runtime never ends a task
// thread: a reset reaches the body as an Error from send, recv or Arena_checkCancelled,
// and the body returns; a task that does not return within the grace period
// stops the program (R001), so no thread outlives the arena it reads.
// `blz lint-preamble` keeps pthread_exit and pthread_cancel out of lib/.
typedef struct {
    void* (*fn)(void*);
    void* args;
    BlitzTask* task;
    const __blitz_grant_node* grants;
    // The spawn gate of a traced program: set once the spawn record is written.
    // Declared in every build — this struct is allocated in the PROGRAM's arena,
    // and a traced run must take from it exactly what an untraced one does.
    volatile int* said;
    const char* where;   // the spawn's `<file>:<line>`, and `at`, the same as a JSON token
    const char* at;
} _blitz_task_trampoline_args;

// A copy of the grant chain `n` in arena `a`, for a task that may outlive the
// frames that linked it. The tables are static; only the links are copied.
__BLZ_FN const __blitz_grant_node* __blitz_grants_copy(Arena* a, const __blitz_grant_node* n, const char* where) {
    const __blitz_grant_node* head = NULL;
    __blitz_grant_node* tail = NULL;
    for (; n != NULL; n = n->next) {
        __blitz_grant_node* c = (__blitz_grant_node*)(arena_alloc_aligned)(a, sizeof(__blitz_grant_node), _Alignof(__blitz_grant_node), where);
        c->table = n->table;
        c->next = NULL;
        if (tail == NULL) head = c; else tail->next = c;
        tail = c;
    }
    return head;
}

// The task this thread runs: its record, and the `spawn` that started it.
__BLZ_STATE __thread const _blitz_task_trampoline_args* __blitz_task_here __BLZ_INIT(NULL);

// A task ended with an Error, which no caller reads: one line on stderr as it
// ends, naming the task, its `spawn` and the text. The program goes on, and its
// exit code does not change. A cancelled task ended as it was asked to and says
// nothing: its own arena is being reset, and the Error is one a reset made. A
// task that fails by itself during a reset is reported, and so is one that used
// a channel of another arena, retired while its own lives. The text is read by
// the runtime and not by the program, so one freed before the task ended stops
// nothing: the line says it was freed. Called by a spawned function's wrapper
// (codegen_spawn.blz), only where the Result is an Error.
__attribute__((cold)) __BLZ_FN void __blitz_task_error(const char* task, string msg) {   // string-core: the bytes are read only where __blitz_gen_ok_pre says they live; a stop here would end a program that ended well
    const _blitz_task_trampoline_args* t = __blitz_task_here;
    const char* text = BLZ_CSTR(msg.data);
    if ((text == __blitz_cancelled_text || text == __blitz_retired_text)
        && __atomic_load_n(&t->task->arena->cancelling, __ATOMIC_ACQUIRE)) return;
    __BLITZ_TRACE_CONC("{\"trace\":\"concurrency\",\"op\":\"error\",\"task\":%lld,\"at\":%s", (long long)__blitz_task_self, t->at);
    fflush(stdout);
    if (__blitz_gen_ok_pre(msg, t->where)) {
        fprintf(stderr, "%s, spawned at %s, ended with an Error: %.*s\n", task, t->where, (int)__BLZ_SLEN(msg), text);
    } else {
        fprintf(stderr, "%s, spawned at %s, ended with an Error whose text was freed before the task ended\n", task, t->where);
    }
}

#ifdef BLITZ_ASAN_POISON
// === What a truth taken from a run asks of the tasks (tools/asan_truth.py) ===
//
// One run shows one order of events, and a reset drops a task that has not
// started, so a run may show none of it (#1852). The build that decides a
// truth, and no other, reads BLITZ_TASK_RUN. It changes the order of a run and
// nothing a task or its spawner computes:
//   said   each task is told on stderr as it begins, or as it is dropped
//   held   `spawn` returns once the task has begun or was dropped (2 s at
//          most); a task that has begun waits before its first line, so that
//          what its spawner does next, up to a join, is done first, and an
//          older task waits longer than the next one; `Time_sleepMillis` outside a
//          task returns at once, for a sleep joins nothing; and the process
//          waits at its exit for the tasks that still run (1 s at most), or
//          what they read last is not seen
// The waits are on a condition and not a sleep: a contained program may be
// refused the call that sleeps.
#define __BLZ_TASK_SAID  1
#define __BLZ_TASK_HELD  2
#define __BLZ_TASK_SEEN  4096
__BLZ_STATE int __blitz_task_run __BLZ_INIT(0);
__BLZ_STATE int __blitz_task_running __BLZ_INIT(0);
__BLZ_STATE int64_t __blitz_task_seen[__BLZ_TASK_SEEN];
__BLZ_STATE pthread_mutex_t __blitz_task_run_mu __BLZ_INIT(PTHREAD_MUTEX_INITIALIZER);
__BLZ_STATE pthread_cond_t __blitz_task_run_cv __BLZ_INIT(PTHREAD_COND_INITIALIZER);

// Waits up to `ms` for the task `id` to have begun or been dropped; with id 0,
// for no more than `left` tasks to be running; with id -1, the whole time.
__BLZ_FN void __blitz_task_run_wait(int64_t id, int left, int ms) {
    struct timespec until;
    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_sec += ms / 1000;
    until.tv_nsec += (ms % 1000) * 1000000L;
    if (until.tv_nsec >= 1000000000L) { until.tv_sec += 1; until.tv_nsec -= 1000000000L; }
    __blitz_rt_lock(&__blitz_task_run_mu);
    while (id < 0 || (id > 0 ? __blitz_task_seen[id % __BLZ_TASK_SEEN] != id : __blitz_task_running > left)) {
        if (__blitz_rt_timedwait(&__blitz_task_run_cv, &__blitz_task_run_mu, &until) == ETIMEDOUT) break;
    }
    __blitz_rt_unlock(&__blitz_task_run_mu);
}

__BLZ_FN void __blitz_task_run_at_exit(void) {
    // A task that ends the process is itself still running.
    __blitz_task_run_wait(0, __blitz_task_here != NULL ? 1 : 0, 1000);
}

__BLZ_CTOR
__BLZ_FN void __blitz_task_run_read(void) {
    const char* w = getenv("BLITZ_TASK_RUN");
    if (w == NULL) return;
    __blitz_task_run = (strstr(w, "said") ? __BLZ_TASK_SAID : 0) | (strstr(w, "held") ? __BLZ_TASK_HELD : 0);
}

// What the task `t` does before its first line, `dropped` or not.
__BLZ_FN void __blitz_task_run_begins(const _blitz_task_trampoline_args* t, int dropped) {
    if (__blitz_task_run & __BLZ_TASK_SAID) fprintf(stderr, "task %s: %s\n", dropped ? "dropped" : "begun", t->where);
    __blitz_rt_lock(&__blitz_task_run_mu);
    if (!dropped) __blitz_task_running++;
    __blitz_task_seen[t->task->id % __BLZ_TASK_SEEN] = t->task->id;
    pthread_cond_broadcast(&__blitz_task_run_cv);
    __blitz_rt_unlock(&__blitz_task_run_mu);
    if (!dropped && (__blitz_task_run & __BLZ_TASK_HELD)) __blitz_task_run_wait(-1, 0, t->task->id % 2 == 1 ? 120 : 40);
}

__BLZ_FN void __blitz_task_run_ends(void) {
    __blitz_rt_lock(&__blitz_task_run_mu);
    __blitz_task_running--;
    pthread_cond_broadcast(&__blitz_task_run_cv);
    __blitz_rt_unlock(&__blitz_task_run_mu);
}
#endif

__BLZ_FN void* _blitz_task_trampoline(void* raw) {
    _blitz_task_trampoline_args* t = (_blitz_task_trampoline_args*)raw;
    Arena* a = t->task->arena;
    __blitz_task_self = t->task->id;
    __blitz_task_here = t;
#ifdef BLITZ_TRACE_CONCURRENCY
    // The spawn gate. The spawn record is written by the spawner after it has
    // released meta_mutex, so this thread could trace its first event ahead of
    // it; it waits here, holding nothing, until the record is out. The flag is
    // malloc'd, not in the arena: the spawner sets it after releasing the lock
    // that keeps the arena's memory in place. Polled: the wait is one write
    // long.
    for (int spins = 0; !__atomic_load_n(t->said, __ATOMIC_ACQUIRE); spins++) {
        if (spins < 64) { sched_yield(); continue; }
        struct timespec nap = { 0, 50000 };
        nanosleep(&nap, NULL);
    }
    free((void*)t->said);
#endif
    // The task runs under the grants its creator was under.
    *__blitz_grants_top() = t->grants;
    // A stop in this task has its chain, and a stack overflow in it a stack to
    // be reported from: the alternate signal stack is per thread.
    __blitz_chain_thread_enter();
    // And a stop a fault handler finds in it, a frame to be run from.
    __BLZ_STOP_POINT();
    // Early cancellation check before any user code runs. Taking meta_mutex here
    // also waits out blitz_spawn, which holds it until the task is registered.
    __blitz_rt_lock(&a->meta_mutex);
    int cancelling = a->cancelling;
    __blitz_rt_unlock(&a->meta_mutex);
#ifdef BLITZ_ASAN_POISON
    __blitz_task_run_begins(t, cancelling);
#endif
    if (!cancelling) {
        t->fn(t->args);
#ifdef BLITZ_ASAN_POISON
        __blitz_task_run_ends();
#endif
    } else {
        // A reset came before the task's first line: its body never runs.
        __BLITZ_TRACE_CONC("{\"trace\":\"concurrency\",\"op\":\"dropped\",\"task\":%lld,\"at\":%s", (long long)t->task->id, t->at);
    }
    __blitz_chain_thread_leave();
    __BLITZ_TRACE_THREAD_LEAVE();
#ifdef __BLZ_PTAGS
    __atomic_sub_fetch(&__blitz_tasks_live, 1, __ATOMIC_SEQ_CST);
#endif
    // Mark done and signal the joiner.
    __blitz_rt_lock(&a->meta_mutex);
    t->task->state = 1;
    pthread_cond_broadcast(&a->task_done_cv);
    __blitz_rt_unlock(&a->meta_mutex);
    return NULL;
}

// blitz_spawn — create a task in the arena. Returns BlitzTask* or NULL on failure.
// `fn` is the user function, `args` is its single argument (a struct pointer
// the codegen packs). The trampoline args and task record are arena-allocated.
__BLZ_STATE int64_t g_blitz_task_stack_kb __BLZ_INIT(256);
__BLZ_FN void blitz_set_task_stack_kb(int64_t kb) { g_blitz_task_stack_kb = kb; }
// The largest stack this will ask for, in KB (1 GB). Bounds the multiply below
// so a huge `--task-stack-kb` cannot wrap size_t on its way to pthread.
#define BLITZ_TASK_STACK_KB_MAX (1024LL * 1024LL)

// Public API: handles are int64_t for ergonomic FFI from Blitz. Internally
// cast to/from BlitzChannel*/BlitzTask*.
//
// `at` is the spawn site as a quoted JSON string (`"f.blz:12"`), which codegen
// encodes like every trace string (CodeGen_trace_json); the concurrency trace
// prints it and nothing else reads it.
//
// meta_mutex is held from the `cancelling` check until the task is registered.
// A reset raises `cancelling` and takes its snapshot of the task list under the
// same lock, so it either sees this task or this spawn sees `cancelling` — never
// a task that starts after the snapshot and is left unjoined. The spawn record
// is made under the lock and written when it is released (the trace writer
// never writes under a runtime lock); the trampoline waits at the spawn gate
// until it is out, so nothing the task does is traced ahead of its spawn.
#ifdef BLZ_HAS_THREADS
#define __BLZ_SYS_blitz_spawn (__BLZ_SC_THREAD)
__BLZ_FN int64_t blitz_spawn(Arena* a, void* fn_raw, void* args, const char* at, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a spawn into it", where);
    void* (*fn)(void*) = (void* (*)(void*))fn_raw;
    __blitz_rt_lock(&a->meta_mutex);
    if (a->cancelling) {
        __blitz_rt_unlock(&a->meta_mutex);
        // Spawned into an arena being reset: no task is made.
#ifdef BLITZ_ASAN_POISON
        if (__blitz_task_run & __BLZ_TASK_SAID) fprintf(stderr, "task dropped: %s\n", where);
#endif
        __BLITZ_TRACE_CONC("{\"trace\":\"concurrency\",\"op\":\"dropped\",\"task\":null,\"by\":%lld,\"at\":%s", (long long)__blitz_task_self, at != NULL ? at : "null");
        return 0;
    }

    BlitzTask* task = (BlitzTask*)(arena_alloc_aligned)(a, sizeof(BlitzTask), _Alignof(BlitzTask), where);
    task->arena = a;
    task->state = 0;
    task->id = __atomic_add_fetch(&__blitz_task_seq, 1, __ATOMIC_RELAXED);
    task->next = NULL;

    _blitz_task_trampoline_args* ta = (_blitz_task_trampoline_args*)(arena_alloc_aligned)(a, sizeof(_blitz_task_trampoline_args), _Alignof(_blitz_task_trampoline_args), where);
    ta->fn = fn;
    ta->args = args;
    ta->task = task;
    ta->where = where;
    ta->at = at != NULL ? at : "null";
    ta->grants = (__blitz_grants_copy)(a, *__blitz_grants_top(), where);
#ifdef BLITZ_TRACE_CONCURRENCY
    volatile int* said = (volatile int*)malloc(sizeof(int));
    if (said == NULL) {
        __blitz_stopf("spawn: malloc(%lld) failed", (long long)sizeof(int));
    }
    *said = 0;
    ta->said = said;
#endif

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    // Clamp on the SIGNED value, before the cast. A negative kb cast to size_t
    // becomes an enormous number, which is ABOVE the minimum — so the clamp did
    // not fire and pthread rejected the size at runtime instead of it being
    // corrected here. Reachable today: `--task-stack-kb=-1` yields
    // {"error":"spawn_failed","errno":22}. The upper bound stops the multiply
    // from wrapping in the other direction.
    int64_t kb = g_blitz_task_stack_kb;
    if (kb < 0) kb = 0;
    if (kb > BLITZ_TASK_STACK_KB_MAX) kb = BLITZ_TASK_STACK_KB_MAX;
    size_t stacksz = (size_t)kb * 1024u;
    if (stacksz < (size_t)PTHREAD_STACK_MIN) stacksz = (size_t)PTHREAD_STACK_MIN;
    pthread_attr_setstacksize(&attr, stacksz);

#ifdef __BLZ_PTAGS
    __atomic_add_fetch(&__blitz_tasks_live, 1, __ATOMIC_SEQ_CST);
#endif
    int rc = pthread_create(&task->thread, &attr, _blitz_task_trampoline, ta);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
#ifdef __BLZ_PTAGS
        __atomic_sub_fetch(&__blitz_tasks_live, 1, __ATOMIC_SEQ_CST);
#endif
        __blitz_rt_unlock(&a->meta_mutex);
#ifdef BLITZ_TRACE_CONCURRENCY
        free((void*)said);
#endif
        // No thread, so no task: its body never runs.
        __BLITZ_TRACE_CONC("{\"trace\":\"concurrency\",\"op\":\"dropped\",\"task\":null,\"by\":%lld,\"at\":%s", (long long)__blitz_task_self, at != NULL ? at : "null");
        fprintf(stderr, "{\"error\":\"spawn_failed\",\"errno\":%d}\n", rc);
        return 0;
    }

    // Register in arena's task list.
    task->next = (BlitzTask*)a->__blitz_tasks;
    a->__blitz_tasks = task;
    __BLITZ_TRACE_CONC("{\"trace\":\"concurrency\",\"op\":\"spawn\",\"task\":%lld,\"by\":%lld,\"at\":%s",
                       (long long)task->id, (long long)__blitz_task_self, at != NULL ? at : "null");
    // The task's handle is read before the lock goes: after it, a reset on
    // another thread may recycle the arena memory the task record lives in.
    const int64_t handle = (int64_t)(uintptr_t)task;
#ifdef BLITZ_ASAN_POISON
    const int64_t begins = task->id;
#endif
    __blitz_rt_unlock(&a->meta_mutex);   // the spawn record is written here, the lock released
#ifdef BLITZ_ASAN_POISON
    if (__blitz_task_run & __BLZ_TASK_HELD) {
        if (begins == 1) atexit(__blitz_task_run_at_exit);
        __blitz_task_run_wait(begins, 0, 2000);
    }
#endif
#ifdef BLITZ_TRACE_CONCURRENCY
    __atomic_store_n(said, 1, __ATOMIC_RELEASE);
#endif
    return handle;
}
#define blitz_spawn(...) blitz_spawn(__VA_ARGS__, __BLZ_HERE)
#endif // BLZ_HAS_THREADS

// === Channel registry ===
//
// A Channel<T> is `{ handle: i64 }`, copied wherever the channel is passed (a
// worker's parameter, a field), so the handle is all an op ever has. It used to
// be the channel's ADDRESS, inside the arena that made it — and a reset hands
// that memory to the next allocation. A stale handle then named whatever was
// there: a new channel (the stale send delivered into it, the stale recv took
// its value — the shape a PoolKey had before its poolId), or, where the reset
// freed the chunk, unmapped memory. The `valid` flag could not help: it was in
// the recycled memory too.
//
// So the handle is a KEY, `generation << 32 | (slot + 1)`, into this table, and
// the table lives outside every arena. A channel is valid for a handle while
// its slot carries the handle's generation and is LIVE. A reset retires each
// channel of its arena (clears LIVE); the slot's generation moves on when the
// channel is freed, so no later channel ever answers to an earlier handle. The
// handle is still an i64 and still round-trips — nothing at the source level
// changes, which is why the spawn idiom stays as it is taught.
//
// The channel block (lock, condvars, buffer, slab table) is malloc'd, owned by
// the slot rather than by the arena. Each op holds a reference on its slot from
// begin to commit, so a thread of ANOTHER arena blocked inside the channel when
// the reset retires it keeps the block alive until it wakes, sees the
// cancellation and leaves; the last reference out frees it.
//
// The slot word is `generation << 32 | LIVE | references`, updated with atomics
// only, so an op takes no global lock. Segments are allocated once and never
// move; the mutex guards only the free list and segment growth (channel
// creation and destruction).
#define __BLITZ_CHREG_SEG_BITS 12
#define __BLITZ_CHREG_SEG_SIZE ((int64_t)1 << __BLITZ_CHREG_SEG_BITS)
#define __BLITZ_CHREG_SEGS     4096      // x 4096 slots: 16M channels live at once
#define __BLITZ_CHREG_LIVE     ((uint64_t)1 << 31)
#define __BLITZ_CHREG_REFS     (__BLITZ_CHREG_LIVE - 1)
#define __BLITZ_CHREG_GEN_MAX  ((uint64_t)0x7fffffff)   // keeps every handle positive

struct __blitz_chreg_slot {
    uint64_t      word;        // generation << 32 | LIVE | in-flight ops
    BlitzChannel* ch;
    int64_t       next_free;   // free-list link (a slot index); -1 ends it
};
__BLZ_STATE struct __blitz_chreg_slot* __blitz_chreg_segs[__BLITZ_CHREG_SEGS];
__BLZ_STATE int64_t __blitz_chreg_len __BLZ_INIT(0);      // slots ever handed out
__BLZ_STATE int64_t __blitz_chreg_free __BLZ_INIT(-1);    // free-list head
__BLZ_STATE pthread_mutex_t __blitz_chreg_mutex __BLZ_INIT(PTHREAD_MUTEX_INITIALIZER);

__BLZ_FN struct __blitz_chreg_slot* __blitz_chreg_slot_at(int64_t idx) {
    if (idx < 0 || idx >= __atomic_load_n(&__blitz_chreg_len, __ATOMIC_ACQUIRE)) return NULL;
    struct __blitz_chreg_slot* seg = __atomic_load_n(&__blitz_chreg_segs[idx >> __BLITZ_CHREG_SEG_BITS], __ATOMIC_ACQUIRE);
    return &seg[idx & (__BLITZ_CHREG_SEG_SIZE - 1)];
}

__BLZ_FN int64_t __blitz_chreg_index(int64_t handle) {
    return (int64_t)((uint64_t)handle & 0xffffffffu) - 1;
}

// Give `ch` a slot and return its handle.
__BLZ_FN int64_t __blitz_chreg_register(BlitzChannel* ch) {
    __blitz_rt_lock(&__blitz_chreg_mutex);
    int64_t idx = __blitz_chreg_free;
    struct __blitz_chreg_slot* s;
    if (idx >= 0) {
        s = __blitz_chreg_slot_at(idx);
        __blitz_chreg_free = s->next_free;
    } else {
        idx = __blitz_chreg_len;
        if (idx >= (int64_t)__BLITZ_CHREG_SEGS * __BLITZ_CHREG_SEG_SIZE) {
            __blitz_rt_unlock(&__blitz_chreg_mutex);
            __blitz_overflow_abort("channel: more than 16777216 channels are live at once");
        }
        int64_t seg_i = idx >> __BLITZ_CHREG_SEG_BITS;
        if (__blitz_chreg_segs[seg_i] == NULL) {
            struct __blitz_chreg_slot* seg = (struct __blitz_chreg_slot*)calloc((size_t)__BLITZ_CHREG_SEG_SIZE, sizeof(struct __blitz_chreg_slot));
            if (seg == NULL) {
                __blitz_rt_unlock(&__blitz_chreg_mutex);
                __blitz_stopf("channel: malloc(%lld) failed", (long long)(__BLITZ_CHREG_SEG_SIZE * (int64_t)sizeof(struct __blitz_chreg_slot)));
            }
            __atomic_store_n(&__blitz_chreg_segs[seg_i], seg, __ATOMIC_RELEASE);
        }
        s = &__blitz_chreg_segs[seg_i][idx & (__BLITZ_CHREG_SEG_SIZE - 1)];
        __atomic_store_n(&s->word, (uint64_t)1 << 32, __ATOMIC_RELAXED);   // generation 1
        __atomic_store_n(&__blitz_chreg_len, idx + 1, __ATOMIC_RELEASE);
    }
    uint64_t gen = __atomic_load_n(&s->word, __ATOMIC_RELAXED) >> 32;
    __atomic_store_n(&s->ch, ch, __ATOMIC_RELAXED);
    __atomic_store_n(&s->word, (gen << 32) | __BLITZ_CHREG_LIVE, __ATOMIC_RELEASE);
    __blitz_rt_unlock(&__blitz_chreg_mutex);
    return (int64_t)((gen << 32) | (uint64_t)(idx + 1));
}

// Take a reference on the channel `handle` names: 1 and *out set when it is
// live, 0 when it was retired (R002), -1 when no Channel.new ever returned it.
__BLZ_FN int __blitz_chreg_acquire(int64_t handle, BlitzChannel** out) {
    uint64_t gen = (uint64_t)handle >> 32;
    struct __blitz_chreg_slot* s = (handle > 0 && gen > 0) ? __blitz_chreg_slot_at(__blitz_chreg_index(handle)) : NULL;
    if (s == NULL) return -1;
    uint64_t w = __atomic_load_n(&s->word, __ATOMIC_ACQUIRE);
    for (;;) {
        uint64_t wgen = w >> 32;
        if (gen > wgen) return -1;
        if (gen < wgen || (w & __BLITZ_CHREG_LIVE) == 0) return 0;
        if (__atomic_compare_exchange_n(&s->word, &w, w + 1, 1, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) break;
    }
    *out = __atomic_load_n(&s->ch, __ATOMIC_RELAXED);
    return 1;
}

// The channel of a handle this thread holds a reference on (begin took it).
__BLZ_FN BlitzChannel* __blitz_chreg_held(int64_t handle) {
    return __atomic_load_n(&__blitz_chreg_slot_at(__blitz_chreg_index(handle))->ch, __ATOMIC_RELAXED);
}

__BLZ_FN void __blitz_channel_free(BlitzChannel* ch) {
    __blitz_channel_slabs_free(ch);
    free(ch->buffer);
    free(ch->rendezvous_slot);
    pthread_cond_destroy(&ch->not_empty);
    pthread_cond_destroy(&ch->not_full);
    pthread_mutex_destroy(&ch->mutex);
    free(ch);
}

// Free a retired slot's channel, once nothing references it, and hand the slot
// back under its next generation. A slot whose generation is exhausted is never
// reused, so no handle is ever answered by a channel it did not name.
__BLZ_FN void __blitz_chreg_free_slot(int64_t idx, struct __blitz_chreg_slot* s) {
    __blitz_channel_free(__atomic_load_n(&s->ch, __ATOMIC_RELAXED));
    __blitz_rt_lock(&__blitz_chreg_mutex);
    __atomic_store_n(&s->ch, NULL, __ATOMIC_RELAXED);
    uint64_t gen = (__atomic_load_n(&s->word, __ATOMIC_RELAXED) >> 32) + 1;
    if (gen <= __BLITZ_CHREG_GEN_MAX) {
        __atomic_store_n(&s->word, gen << 32, __ATOMIC_RELEASE);
        s->next_free = __blitz_chreg_free;
        __blitz_chreg_free = idx;
    }
    __blitz_rt_unlock(&__blitz_chreg_mutex);
}

__BLZ_FN void __blitz_chreg_release(int64_t handle) {
    int64_t idx = __blitz_chreg_index(handle);
    struct __blitz_chreg_slot* s = __blitz_chreg_slot_at(idx);
    uint64_t old = __atomic_fetch_sub(&s->word, 1, __ATOMIC_ACQ_REL);
    if ((old & __BLITZ_CHREG_REFS) == 1 && (old & __BLITZ_CHREG_LIVE) == 0) __blitz_chreg_free_slot(idx, s);
}

// The reset is done with `ch`: no new op may enter it. Freed now if no op is
// inside, else by the last one out.
__BLZ_FN void __blitz_chreg_retire(BlitzChannel* ch) {
    int64_t idx = __blitz_chreg_index(ch->handle);
    struct __blitz_chreg_slot* s = __blitz_chreg_slot_at(idx);
    uint64_t old = __atomic_fetch_and(&s->word, ~__BLITZ_CHREG_LIVE, __ATOMIC_ACQ_REL);
    if ((old & __BLITZ_CHREG_REFS) == 0) __blitz_chreg_free_slot(idx, s);
}

// Enter the channel an op names. A retired one is R002, an Error: the program
// reset the arena and may well hold the handle still. A handle no Channel.new
// returned — a zero Channel, a number made up — names no channel to report
// about, and is a defect of the program: it stops, like an index out of range.
__BLZ_FN int __blitz_channel_enter(int64_t handle, BlitzChannel** out) {
    int r = __blitz_chreg_acquire(handle, out);
    if (r < 0) {
        char msg[256];
        snprintf(msg, sizeof msg, "channel: handle %lld names no channel -- a Channel<T> is made by Channel.new", (long long)handle);
        __blitz_overflow_abort(msg);
    }
    return r;
}

// Whether an op waiting in `ch` must give up. `valid` first: once the reset has
// retired the channel, its arena may be gone. Read under ch->mutex.
#define __BLITZ_CH_CANCELLED(ch) (!(ch)->valid || __atomic_load_n(&(ch)->arena->cancelling, __ATOMIC_ACQUIRE))

// blitz_channel_new — make a channel whose lifetime is the arena's (its memory
// is the registry's, above) and return its handle. capacity<=0 means
// unbuffered (rendezvous) — a negative capacity is not a distinct case; the
// `cap > 0` check below folds it into the same 0 path, so it never reaches an
// allocation or index arithmetic as a raw negative count. elem_size is the
// payload size in bytes. slab_bytes is the per-slot slab init size; 0 means the
// payload is scalar and needs no slab pool (the Blitz wrapper passes
// __channel_slab_bytes(), which is 0 for scalar T and 64 KB for struct/string T).
#define __BLZ_SYS_blitz_channel_new (__BLZ_SC_NONE)
__BLZ_FN int64_t blitz_channel_new(Arena* a, int64_t capacity, int64_t elem_size, int64_t slab_bytes, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a channel made in it", where);
    // The count is held in an `int`: one past it would be cut to another
    // capacity (4294967296 to 0, a rendezvous), so it stops.
    if (capacity > (int64_t)INT32_MAX) __blitz_stopf("channel: a capacity of %lld is more than the %d a channel holds, at %s", (long long)capacity, INT32_MAX, where);
    int cap = (int)capacity;
    int esz = (int)elem_size;
    BlitzChannel* ch = (BlitzChannel*)calloc(1, sizeof(BlitzChannel));
    if (ch == NULL) {
        __blitz_stopf("channel: malloc(%lld) failed", (long long)sizeof(BlitzChannel));
    }
    pthread_mutex_init(&ch->mutex, NULL);
    pthread_cond_init(&ch->not_empty, NULL);
    pthread_cond_init(&ch->not_full, NULL);
    ch->capacity = cap;
    ch->elem_size = esz;
    ch->count = 0;
    ch->head = 0;
    ch->tail = 0;
    ch->rendezvous_slot = NULL;
    ch->rendezvous_published = 0;
    ch->rendezvous_taken = 0;
    ch->arena = a;
    ch->valid = 1;
    ch->id = __atomic_add_fetch(&__blitz_channel_seq, 1, __ATOMIC_RELAXED);
    ch->seq = 0;
    // The payload type is erased here — `esz` is a runtime byte count, not a
    // `sizeof` — so there is no type to read an alignment off; malloc's is
    // good for any payload.
    size_t bytes = (cap > 0) ? (size_t)cap * (size_t)esz : (size_t)esz;
    void* storage = malloc(bytes > 0 ? bytes : 1);
    if (storage == NULL) {
        __blitz_stopf("channel: malloc(%lld) failed", (long long)bytes);
    }
    if (cap > 0) {
        ch->buffer = storage;
    } else {
        ch->buffer = NULL;
        ch->rendezvous_slot = storage;
    }
    // The per-slot slab table (only when the payload carries heap data).
    // slab_count == capacity so a sender never blocks on a slab while the queue
    // has room — slot index IS slab index, and the circular-buffer discipline
    // already serializes slot reuse. The table is zeroed: each slab is made by
    // the first send into its slot (__blitz_channel_slab).
    ch->slabs = NULL;
    ch->slab_count = 0;
    ch->slab_bytes = slab_bytes;
    if (slab_bytes > 0) {
        int n = (cap > 0) ? cap : 1;   // rendezvous → a single in-flight slab
        ch->slab_count = n;
        ch->slabs = (Arena*)calloc((size_t)n, sizeof(Arena));
        if (ch->slabs == NULL) {
            __blitz_stopf("channel: malloc(%lld) failed", (long long)(sizeof(Arena) * (size_t)n));
        }
    }
    ch->handle = __blitz_chreg_register(ch);
    __blitz_rt_lock(&a->meta_mutex);
    ch->next = (BlitzChannel*)a->__blitz_channels;
    __atomic_store_n(&a->__blitz_channels, ch, __ATOMIC_RELAXED);
    __blitz_rt_unlock(&a->meta_mutex);
    return ch->handle;
}
#define blitz_channel_new(...) blitz_channel_new(__VA_ARGS__, __BLZ_HERE)

// === Two-phase channel send/recv with per-slot slab pool ===
// The per-T deep clone lives in Blitz (the synthesized <T>__deep_clone, invoked
// via the __deep_clone_into intrinsic in std/concurrency.blz), so C cannot run
// it. send/recv therefore split into begin/commit: `begin` claims the slot UNDER
// the channel lock and returns WITH THE LOCK STILL HELD; the Blitz wrapper runs
// the clone against the claimed slab; `commit` finishes the enqueue/dequeue and
// releases the lock. Holding the lock across the (bounded, leaf-only, no-reentry)
// clone serializes clones but keeps FIFO ordering and the "N slabs == capacity"
// memory bound trivially correct — see
// R13 §2.3.
//
// On any error path begin releases the lock and returns Error (so the wrapper
// must NOT call commit). On the Ok path the lock is held and the wrapper is
// guaranteed to reach commit (the only statement in between is the clone, which
// cannot early-return), so the lock is always released exactly once.

// send_begin — block until a slot is free, then hand back (lock held) the slab
// arena to clone INTO via *out_slab (NULL for scalar channels: the scalar clone
// ignores its arena arg, so a NULL slab is safe).
// Every error path leaves the channel: unlocks it, then drops the reference
// (which may free a retired channel, so never the other way round).
#define __BLITZ_CH_LEAVE(ch, h, err) do { __blitz_rt_unlock(&(ch)->mutex); __blitz_chreg_release(h); return (err); } while (0)

// The rendezvous slot holds a value nobody has taken yet. Read under ch->mutex.
// Every waiter on a rendezvous channel re-checks, after each wake, the
// predicate that names ITS OWN completion: a sender waiting to publish and a
// receiver waiting for a value re-check this (the slot's state is what they
// wait for); a sender waiting for its value to be taken re-checks its own
// ticket against `rendezvous_taken` (send_commit), never this.
#define __BLITZ_RDV_FULL(ch) ((ch)->rendezvous_published > (ch)->rendezvous_taken)

// What a traced send or recv reports as `bytes`: the bytes the deep copy of
// the value wrote into the channel — the value itself (`elem_size`, into the
// queue) plus whatever it copied beside it into the slot's slab (a string's
// characters, a Vec's elements). The slab holds this one value and nothing
// else — a slot's slab is reset by the recv that drains it, and a send that a
// reset interrupts leaves a channel no later op completes on — so what the slab
// has used is what this copy wrote, counted here from the allocator's own
// offsets, alignment padding included. A recv reports the number of the value
// it takes, before it resets the slab: the same number its send reported.
#ifdef BLITZ_TRACE_CONCURRENCY
__BLZ_FN int64_t __blitz_channel_value_bytes(const BlitzChannel* ch, int slot) {
    int64_t n = ch->elem_size;
    if (ch->slabs == NULL) return n;
    const Arena* slab = &ch->slabs[slot];
    for (const ArenaChunk* c = slab->first_chunk; c != NULL; c = c->next) {
        n += (c == slab->current_chunk) ? slab->offset : c->offset;
    }
    return n;
}
#endif

#define __BLZ_SYS_blitz_channel_send_begin (__BLZ_SC_NONE)
__BLZ_FN Result_void blitz_channel_send_begin(int64_t ch_handle, void* out_slab, const char* where) {
    BlitzChannel* ch;
#ifdef __BLZ_PTAGS
    out_slab = __BLZ_PDW(out_slab, "Channel.send");
#endif
    Arena** out = (Arena**)out_slab;
    if (!__blitz_channel_enter(ch_handle, &ch)) {
        __BLITZ_TRACE_CH_REFUSED("send", 0, where);
        return __blitz_fail(Result_void, __blitz_retired_error());
    }
    __blitz_rt_lock(&ch->mutex);
    if (!ch->valid) {
        __BLITZ_TRACE_CH_REFUSED("send", ch->id, where);
        __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_retired_error()));
    }
    if (ch->capacity > 0) {
        while (ch->count == ch->capacity) {
            if (__BLITZ_CH_CANCELLED(ch)) __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
            __blitz_rt_wait(&ch->not_full, &ch->mutex);
        }
        if (__BLITZ_CH_CANCELLED(ch)) __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
        if (out != NULL) *out = (ch->slabs != NULL) ? __blitz_channel_slab(ch, ch->tail) : NULL;
    } else {
        while (__BLITZ_RDV_FULL(ch)) {
            if (__BLITZ_CH_CANCELLED(ch)) __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
            __blitz_rt_wait(&ch->not_full, &ch->mutex);
        }
        if (__BLITZ_CH_CANCELLED(ch)) __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
        if (out != NULL) *out = (ch->slabs != NULL) ? __blitz_channel_slab(ch, 0) : NULL;
    }
    return Ok_void();   // lock AND reference HELD — caller must reach send_commit
}
#define blitz_channel_send_begin(...) blitz_channel_send_begin(__VA_ARGS__, __BLZ_HERE)

// send_commit — lock held from a successful begin. `value` points at the
// Blitz-side `copy` whose deep data already lives in the slab; publish the
// shallow struct into the queue and release the lock.
#define __BLZ_SYS_blitz_channel_send_commit (__BLZ_SC_NONE)
__BLZ_FN Result_void blitz_channel_send_commit(int64_t ch_handle, void* value, const char* where) {
    BlitzChannel* ch = __blitz_chreg_held(ch_handle);
    void* v = __BLZ_PDW(value, "Channel.send");
    // The record is MADE here, under the channel lock, where the op takes its
    // number on the channel — the recv that takes this value has a larger one —
    // and written when this thread gives the lock up: at the unlock below, or
    // before a rendezvous send waits for its receiver (__blitz_rt_wait).
#ifdef BLITZ_TRACE_CONCURRENCY
    ch->seq++;
#endif
    __BLITZ_TRACE_CONC_AT(where, "{\"trace\":\"concurrency\",\"op\":\"send\",\"task\":%lld,\"channel\":%lld,\"seq\":%lld,\"bytes\":%lld,\"at\":",
                       (long long)__blitz_task_self, (long long)ch->id, (long long)ch->seq,
                       (long long)__blitz_channel_value_bytes(ch, ch->capacity > 0 ? ch->tail : 0));
    if (ch->capacity > 0) {
        memcpy((char*)ch->buffer + (int64_t)ch->tail * ch->elem_size, v, ch->elem_size);
        ch->tail = (ch->tail + 1) % ch->capacity;
        ch->count++;
        __blitz_rt_unlock(&ch->mutex);
        pthread_cond_signal(&ch->not_empty);   // after the unlock: whoever wakes takes the lock at once
    } else {
        memcpy(ch->rendezvous_slot, v, ch->elem_size);
        // This send's ticket: its value is the `ticket`-th published, and is
        // taken once `rendezvous_taken` reaches it. The wait is on THAT — not
        // on the slot being full, which is as true of the next sender's value
        // as of this one's: a receiver's take wakes every sender, and one
        // blocked in send_begin may publish before this one re-checks (#250).
        int64_t ticket = ++ch->rendezvous_published;
        pthread_cond_broadcast(&ch->not_empty);
        while (ch->rendezvous_taken < ticket && !__BLITZ_CH_CANCELLED(ch)) {
            __blitz_rt_wait(&ch->not_full, &ch->mutex);
        }
        // A rendezvous send is complete when a receiver has TAKEN the value —
        // then it is complete whether or not a reset has since reached the
        // channel. A reset that wakes it with its value still in the slot
        // delivered nothing, so it is the cancellation, reported like every
        // other interrupted op — and the value is withdrawn, so no receiver
        // takes it after the send has said it was not delivered. The value
        // still in the slot is this send's own: nothing publishes into a full
        // slot, so a ticket not yet taken is the latest one published.
        if (ch->rendezvous_taken < ticket) {
            ch->rendezvous_published = ch->rendezvous_taken;
            __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
        }
        __blitz_rt_unlock(&ch->mutex);
    }
    __blitz_chreg_release(ch_handle);
    return Ok_void();
}
#define blitz_channel_send_commit(...) blitz_channel_send_commit(__VA_ARGS__, __BLZ_HERE)

// recv_begin — block until an element is available, copy the queued (shallow)
// struct into *out_struct, and return WITH THE LOCK HELD. The struct's pointers
// still alias the channel's slab, valid until the matching commit resets it.
#define __BLZ_SYS_blitz_channel_recv_begin (__BLZ_SC_NONE)
__BLZ_FN Result_void blitz_channel_recv_begin(int64_t ch_handle, void* out_struct, const char* where) {
    BlitzChannel* ch;
    void* out = __BLZ_PDW(out_struct, "Channel.recv");
    if (!__blitz_channel_enter(ch_handle, &ch)) {
        __BLITZ_TRACE_CH_REFUSED("recv", 0, where);
        return __blitz_fail(Result_void, __blitz_retired_error());
    }
    __blitz_rt_lock(&ch->mutex);
    if (!ch->valid) {
        __BLITZ_TRACE_CH_REFUSED("recv", ch->id, where);
        __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_retired_error()));
    }
    if (ch->capacity > 0) {
        while (ch->count == 0) {
            if (__BLITZ_CH_CANCELLED(ch)) __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
            __blitz_rt_wait(&ch->not_empty, &ch->mutex);
        }
    } else {
        while (!__BLITZ_RDV_FULL(ch)) {
            if (__BLITZ_CH_CANCELLED(ch)) __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
            __blitz_rt_wait(&ch->not_empty, &ch->mutex);
        }
    }
    // A wait can end with a value in the slot AND the reset already through
    // this channel: the sender's wake-up and the reset's both reach a blocked
    // receiver, and the reset may take the lock first. By then it has freed the
    // slabs that value's data lives in, so reading it is a use-after-free. The
    // recv had not completed when the reset reached it — it is the
    // cancellation, like every other interrupted op.
    if (!ch->valid) __BLITZ_CH_LEAVE(ch, ch_handle, __blitz_fail(Result_void, __blitz_cancelled_error()));
    if (ch->capacity > 0) {
        memcpy(out, (char*)ch->buffer + (int64_t)ch->head * ch->elem_size, ch->elem_size);
    } else {
        memcpy(out, ch->rendezvous_slot, ch->elem_size);
    }
    return Ok_void();   // lock AND reference HELD — caller must reach recv_commit
}
#define blitz_channel_recv_begin(...) blitz_channel_recv_begin(__VA_ARGS__, __BLZ_HERE)

// recv_commit — lock held from a successful begin. Reset the drained slot's slab
// (this is what bounds channel memory to slab_count*slab_bytes), advance the
// queue, and release the lock.
#define __BLZ_SYS_blitz_channel_recv_commit (__BLZ_SC_NONE)
__BLZ_FN Result_void blitz_channel_recv_commit(int64_t ch_handle, const char* where) {
    BlitzChannel* ch = __blitz_chreg_held(ch_handle);
    // Made under the channel lock with the op's number; written at the unlock.
#ifdef BLITZ_TRACE_CONCURRENCY
    ch->seq++;
#endif
    __BLITZ_TRACE_CONC_AT(where, "{\"trace\":\"concurrency\",\"op\":\"recv\",\"task\":%lld,\"channel\":%lld,\"seq\":%lld,\"bytes\":%lld,\"at\":",
                       (long long)__blitz_task_self, (long long)ch->id, (long long)ch->seq,
                       (long long)__blitz_channel_value_bytes(ch, ch->capacity > 0 ? ch->head : 0));
    if (ch->capacity > 0) {
        if (ch->slabs != NULL && __blitz_slab_made(&ch->slabs[ch->head])) __blitz_channel_slab_reset(&ch->slabs[ch->head]);
        ch->head = (ch->head + 1) % ch->capacity;
        ch->count--;
        __blitz_rt_unlock(&ch->mutex);
        pthread_cond_signal(&ch->not_full);   // after the unlock: whoever wakes takes the lock at once
    } else {
        if (ch->slabs != NULL && __blitz_slab_made(&ch->slabs[0])) __blitz_channel_slab_reset(&ch->slabs[0]);
        // The value taken is the latest published (the slot holds one). Every
        // sender is woken: the one whose ticket this is, and the ones waiting
        // in send_begin for the slot.
        ch->rendezvous_taken = ch->rendezvous_published;
        pthread_cond_broadcast(&ch->not_full);
        __blitz_rt_unlock(&ch->mutex);
    }
    __blitz_chreg_release(ch_handle);
    return Ok_void();
}
#define blitz_channel_recv_commit(...) blitz_channel_recv_commit(__VA_ARGS__, __BLZ_HERE)

// blitz_channel_slab_footprint — total bytes MALLOC'd across a channel's slab
// pool (sum of each slab arena's total_capacity). Returns 0 for scalar channels
// (no slabs). Introspection helper for the bounded-memory test: a channel that
// streams N heap payloads through a small capacity must keep this constant
// (capacity * slab_bytes) because recv_commit resets each drained slab — without
// the slab pool the single channel arena would grow ~proportionally to N.
#define __BLZ_SYS_blitz_channel_slab_footprint (__BLZ_SC_NONE)
__BLZ_FN int64_t blitz_channel_slab_footprint(int64_t ch_handle) {
    BlitzChannel* ch;
    if (!__blitz_channel_enter(ch_handle, &ch)) return 0;   // retired: its slabs are gone
    int64_t total = 0;
    __blitz_rt_lock(&ch->mutex);
    for (int i = 0; i < ch->slab_count; i++) {
        total += ch->slabs[i].total_capacity;
    }
    __blitz_rt_unlock(&ch->mutex);
    __blitz_chreg_release(ch_handle);
    return total;
}

// Arena_checkCancelled — explicit cancellation check point for CPU-bound loops.
//
// A reset reaches the task as a value, exactly as it does through send and
// recv: Error(TaskError.Cancelled), which the body hands up with `?`. The body
// then ENDS BY RETURNING — its defers run, and control comes back to the
// trampoline, the one place a task is marked done. This used to pthread_exit,
// which left the thread without running either: the joiner never saw the task
// finish, waited out the whole grace period and reported R001 against a task
// that had stopped exactly where it was asked to.
#define __BLZ_SYS_Arena_checkCancelled (__BLZ_SC_NONE)
__BLZ_FN Result_void Arena_checkCancelled(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a yield in it", where);
    __blitz_rt_lock(&a->meta_mutex);
    int cancelling = a->cancelling;
    __blitz_rt_unlock(&a->meta_mutex);
    if (cancelling) return __blitz_fail(Result_void, __blitz_cancelled_error());
    return Ok_void();
}
#define Arena_checkCancelled(...) Arena_checkCancelled(__VA_ARGS__, __BLZ_HERE)

// Retire every channel of `a`. The list is taken whole under the lock
// blitz_channel_new adds under, so each channel is retired by one call. A free
// calls it twice: before the tasks are joined, which wakes those blocked in an
// op, and after the cleanups, for a channel made in between (Arena_reset). An
// arena with none pays a test each time: one made by another thread after the
// first is the second's, and after the second there is no other thread.
__BLZ_FN void __blitz_arena_retire_channels(Arena* a) {
    if (__atomic_load_n(&a->__blitz_channels, __ATOMIC_RELAXED) == NULL) return;
    __blitz_rt_lock(&a->meta_mutex);
    BlitzChannel* chs = (BlitzChannel*)a->__blitz_channels;
    __atomic_store_n(&a->__blitz_channels, NULL, __ATOMIC_RELAXED);
    __blitz_rt_unlock(&a->meta_mutex);

    // Broadcast on every channel so blocked sends/recvs return Error, and
    // flag them invalid so any later send/recv returns R002. Then retire each
    // from the registry: no op enters it again, and it is freed once the last
    // op inside — possibly a task of another arena, which this reset does not
    // join — has left. `next` is read first; the retire may free `c`.
    for (BlitzChannel* c = chs, *next_c; c != NULL; c = next_c) {
        next_c = c->next;
        __blitz_rt_lock(&c->mutex);
        c->valid = 0;
        pthread_cond_broadcast(&c->not_empty);
        pthread_cond_broadcast(&c->not_full);
        // Free the per-slot slab pool. Holding c->mutex here means any
        // in-flight send/recv (which clones UNDER this lock) has already
        // completed; once valid==0 every future begin returns R002 before
        // touching a slab, so this destroy can never race a worker.
        __blitz_channel_slabs_free(c);
        __blitz_rt_unlock(&c->mutex);
        __blitz_chreg_retire(c);
    }
}

// _blitz_arena_cancel_and_join — the heart of Arena_reset (spec §6.4).
// 1. Set cancelling flag.
// 2. Broadcast every channel's condvars so blocked ops observe cancelling.
// 3. Wait (up to grace_ms) for all tasks to mark themselves done.
// 4. Timeout path: R001, which stops the program.
// 5. Normal path: pthread_join all completed tasks.
// EVIDENCE(memint-join): cancels, wakes and waits
__BLZ_FN void _blitz_arena_cancel_and_join(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (!a->meta_inited) return;

    __blitz_rt_lock(&a->meta_mutex);
    // EVIDENCE(memint-join): cancelling is raised under the lock
    __atomic_store_n(&a->cancelling, 1, __ATOMIC_RELEASE);
    BlitzTask* tasks = (BlitzTask*)a->__blitz_tasks;
    int grace_ms = a->grace_ms;
#ifdef BLITZ_TRACE_CONCURRENCY
    // A task is cancelled when it has not finished at the moment `cancelling` is
    // raised — read under the lock the trampoline marks `done` under, so the set
    // is exact. Blocked, computing and not-yet-started tasks alike.
    for (BlitzTask* t = tasks; t != NULL; t = t->next) {
        if (t->state == 0) {
            __blitz_trace_record("{\"trace\":\"concurrency\",\"op\":\"cancel\",\"task\":%lld,\"by\":%lld", (long long)t->id, (long long)__blitz_task_self);
        }
    }
#endif
    __blitz_rt_unlock(&a->meta_mutex);

    // EVIDENCE(memint-join): what waits on the channels is woken
    __blitz_arena_retire_channels(a);

    if (tasks == NULL) return;

    // Wait for all tasks to mark done, with overall grace_ms deadline.
    struct timeval now;
    gettimeofday(&now, NULL);
    struct timespec deadline;
    deadline.tv_sec  = now.tv_sec + grace_ms / 1000;
    deadline.tv_nsec = (now.tv_usec + (grace_ms % 1000) * 1000) * 1000;
    if (deadline.tv_nsec >= 1000000000L) {
        deadline.tv_sec += 1;
        deadline.tv_nsec -= 1000000000L;
    }

    int timed_out = 0;
    __blitz_rt_lock(&a->meta_mutex);
    // EVIDENCE(memint-join): waits until each task is done or the grace period ends
    for (;;) {
        int all_done = 1;
        for (BlitzTask* t = (BlitzTask*)a->__blitz_tasks; t != NULL; t = t->next) {
            if (t->state == 0) { all_done = 0; break; }
        }
        if (all_done) break;
        // EVIDENCE(memint-cv): the join waits on a condition variable
        int rc = __blitz_rt_timedwait(&a->task_done_cv, &a->meta_mutex, &deadline);
        if (rc == ETIMEDOUT) { timed_out = 1; break; }
    }
    __blitz_rt_unlock(&a->meta_mutex);

    // Post-wait: join finished tasks, handle stragglers per policy.
    for (BlitzTask* t = tasks; t != NULL; t = t->next) {
        if (t->state == 1) {
            pthread_join(t->thread, NULL);
            __BLITZ_TRACE_CONC("{\"trace\":\"concurrency\",\"op\":\"join\",\"task\":%lld,\"by\":%lld", (long long)t->id, (long long)__blitz_task_self);
        } else if (timed_out) {
            // R001 is a stop like any other: its one line is the report, on
            // stderr or as the test's FAILED line. The program does not go on
            // past the reset, because the reset would hand the memory the task
            // is still reading to the next allocation.
            __blitz_stopf("{\"error\":\"R001\",\"msg\":\"task_did_not_terminate\",\"grace_ms\":%d}", grace_ms);
        }
    }
}

// _blitz_arena_await_tasks — structured-concurrency join for arena TEARDOWN.
//
// Distinct from _blitz_arena_cancel_and_join, which implements Arena_reset's
// documented "cancel in-flight tasks" semantics by raising a->cancelling. That flag
// makes the task trampoline skip the user body entirely, which is correct for an
// explicit reset but WRONG at scope exit: a task the scheduler had not run yet was
// silently dropped and then marked done, so `spawn` x N ran N-1 bodies with no error
// and a zero exit status. Destroying the arena is the end of the spawning scope, and
// the end of a scope must WAIT for its children, not cancel them.
//
// So: wait (bounded by grace_ms) for every task to finish BEFORE any cancellation
// flag is raised. On timeout we fall through to the reset path, which is where
// R001 is reported.
__BLZ_FN void _blitz_arena_await_tasks(Arena* a, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (!a->meta_inited) return;

    __blitz_rt_lock(&a->meta_mutex);
    if (a->__blitz_tasks == NULL || a->cancelling) { __blitz_rt_unlock(&a->meta_mutex); return; }
    int grace_ms = a->grace_ms;
    __blitz_rt_unlock(&a->meta_mutex);

    struct timeval now;
    gettimeofday(&now, NULL);
    struct timespec deadline;
    deadline.tv_sec  = now.tv_sec + grace_ms / 1000;
    deadline.tv_nsec = (now.tv_usec + (grace_ms % 1000) * 1000) * 1000;
    if (deadline.tv_nsec >= 1000000000L) {
        deadline.tv_sec += 1;
        deadline.tv_nsec -= 1000000000L;
    }

    __blitz_rt_lock(&a->meta_mutex);
    for (;;) {
        int all_done = 1;
        for (BlitzTask* t = (BlitzTask*)a->__blitz_tasks; t != NULL; t = t->next) {
            if (t->state == 0) { all_done = 0; break; }
        }
        if (all_done) break;
        if (__blitz_rt_timedwait(&a->task_done_cv, &a->meta_mutex, &deadline) == ETIMEDOUT) break;
    }
    __blitz_rt_unlock(&a->meta_mutex);
}

// Millisecond sleep. Blitz's legacy `sleep(seconds)` is POSIX libc, so expose
// a dedicated ms-granularity helper here for real demos and tests.
#define __BLZ_SYS_Time_sleepMillis (__BLZ_SC_SLEEP)
__BLZ_FN void Time_sleepMillis(int64_t ms) {
#ifdef BLITZ_ASAN_POISON
    if ((__blitz_task_run & __BLZ_TASK_HELD) && __blitz_task_here == NULL) return;
#endif
    struct timespec ts;
    ts.tv_sec  = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

// === End Concurrency Runtime ===
// The typed Channel<T> helpers (Channel_new / Channel_send / Channel_recv) are
// monomorphized by codegen from std/concurrency.blz — no per-T preamble
// wrappers needed.

// --- Trace Functions ---
// Every string argument of a trace event is a finished JSON token, quotes
// included, that codegen encoded (CodeGen_trace_json) — printed as it is, never
// inside quotes of this format's own, which is what a predicate like
// `s.eq("x")` would close early. `from` is the machine's state when the event
// fired, selected at run time from the tokens codegen encoded for each declared
// state (`__blitz_enum_json_<Machine>__State`). The format opens the record;
// the writer closes it (lib/preamble.h, "The trace writer").
__BLZ_FN void _blitz_trace_transition(const char* machine, const char* event, string from, const char* to, const char* where) {
    __blitz_live_s(from, where);
    __blitz_trace_record("{\"trace\":\"transition\",\"machine\":%s,\"event\":%s,\"from\":%.*s,\"to\":%s", machine, event, (int)__BLZ_SLEN(from), BLZ_CSTR(from.data), to);
}
#define _blitz_trace_transition(...) _blitz_trace_transition(__VA_ARGS__, __BLZ_HERE)

// An event fired from a state it does not leave: the machine stays where it is
// and the call returns an Error, so there is no `to`.
__BLZ_FN void _blitz_trace_refused(const char* machine, const char* event, string from, const char* where) {
    __blitz_live_s(from, where);
    __blitz_trace_record("{\"trace\":\"refused\",\"machine\":%s,\"event\":%s,\"from\":%.*s", machine, event, (int)__BLZ_SLEN(from), BLZ_CSTR(from.data));
}
#define _blitz_trace_refused(...) _blitz_trace_refused(__VA_ARGS__, __BLZ_HERE)

// `at` is the clause's own `<file>:<line>` (a std file as `std/<file>.blz`), so
// a reader tells the program's clauses from std's by the record alone. A
// predicate that compares two integers also carries the operands the check
// compared (`lhs`, `rhs`) — the two 128-bit values its stop would print — as
// exact JSON integers, formatted here because printf has no 128-bit conversion.
__BLZ_FN void _blitz_trace_contract(const char* fn, const char* kind, const char* expr, const char* at, int passed) {
    __blitz_trace_record("{\"trace\":\"contract\",\"fn\":%s,\"kind\":%s,\"expr\":%s,\"passed\":%s,\"at\":%s", fn, kind, expr, passed ? "true" : "false", at);
}
__BLZ_FN void _blitz_trace_contract_vals(const char* fn, const char* kind, const char* expr, const char* at, int passed, __blitz_i128 lhs, __blitz_i128 rhs) {
    char l[48];
    char r[48];
    __blitz_i128_str(l, sizeof l, lhs);
    __blitz_i128_str(r, sizeof r, rhs);
    __blitz_trace_record("{\"trace\":\"contract\",\"fn\":%s,\"kind\":%s,\"expr\":%s,\"passed\":%s,\"at\":%s,\"lhs\":%s,\"rhs\":%s", fn, kind, expr, passed ? "true" : "false", at, l, r);
}


// A text for a C function that reads up to a NUL: a copy of its bytes that
// ends in one. A text need not be followed by a NUL — `s.view(start, n)` and
// `String.placed(p, n)` make texts that are not — so its own bytes are never
// handed to such a function. The copy is in `small` (of `cap` bytes) when it
// fits, else malloc'd: the caller frees what is not `small`. NULL (errno set)
// when the text holds a NUL, which the C function would read as its end, or
// when malloc refused. (A path, a host and a command are copied by their leaf
// checks: __blitz_leaf_path, __blitz_leaf_host, __blitz_leaf_exec.)
__BLZ_FN char* __blitz_c_text(string s, char* small, size_t cap, const char* where) {
    __blitz_live_s(s, where);
    const size_t n = __BLZ_SLEN(s) > 0 && s.data != NULL ? (size_t)__BLZ_SLEN(s) : 0;
    if (n > 0 && memchr(s.data, 0, n) != NULL) { errno = EINVAL; return NULL; }
    char* c = n < cap ? small : (char*)malloc(n + 1);
    if (c == NULL) { errno = ENOMEM; return NULL; }
    if (n > 0) memcpy(c, s.data, n);
    c[n] = '\0';
    return c;
}

// A copy of bytes the runtime itself holds (an argument, an environment
// value, a resolved path): no Blitz string, so nothing to check.
__BLZ_FN string __blitz_str_copy_c(Arena* a, const char* c, const char* where) {
    const int64_t len = (int64_t)strlen(c);
    char* dest = (char*)(arena_alloc_aligned)(a, len + 1, _Alignof(char), where);
    memcpy(dest, c, (size_t)len);
    dest[len] = '\0';
    return (string){ .data = BLZ_BYTES(dest), .tlen = __BLZ_TLEN(len, __blitz_tag_at(dest)) };
}
__BLZ_FN string String_new(Arena* a, string c_str, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_live_s(c_str, where);
    int64_t len = __BLZ_SLEN(c_str);
    char* dest = (char*)(arena_alloc_aligned)(a, len + 1, _Alignof(char), where);
    memcpy(dest, c_str.data, len);
    dest[len] = '\0';
    return (string){ .data = BLZ_BYTES(dest), .tlen = __BLZ_TLEN(len, __blitz_tag_at(dest)) };
}
#define String_new(...) String_new(__VA_ARGS__, __BLZ_HERE)  // blitz:public

// --- Standard Library: File I/O ---
// Every leaf below that takes a path judges it first (__blitz_leaf_path, the
// leaf check of R73 §3.5) and makes its call through the judged path
// (__blitz_at_*): the call a path was always handed where no grant narrows it,
// the same call beneath the grant's directory, through no link, where one does.
// File_read reads regular files only: a directory is EISDIR's own reason, any
// other kind (a FIFO, a device, a socket) says so.
__BLZ_FN __blitz_failure __blitz_not_regular(string path, const struct stat* st, const char* where) {   // error-text: held for the life of the process
    if (S_ISDIR(st->st_mode)) return __blitz_io_failed("read", path, EISDIR, where);
    return __blitz_io_refused("read", path, __BLZ_KIND_FsError_WrongType, "not a regular file", where);
}
// --- Reading to the end ---
// A read of the whole of something ends where the system says that it ends, or it
// is an Error. The size that the system gives of a file is only how much room to
// take: a file of /proc says 0, and one that is written meanwhile says what it was.
// Every length is 64 bits wide.

// Room for as much again behind the `have` bytes of `buf`, which has `*cap`: in
// place while it is the arena's last block, else moved.
__BLZ_FN char* __blitz_read_grow(Arena* a, char* buf, int64_t have, int64_t* cap, const char* where) {
    int64_t grown;
    if (__builtin_mul_overflow(*cap, (int64_t)2, &grown)) grown = INT64_MAX;
    if (!(arena_try_extend)(a, buf, *cap, grown, where)) {
        char* moved = (char*)(arena_alloc_aligned)(a, grown, _Alignof(char), where);
        memcpy(moved, buf, (size_t)have);
        buf = moved;
    }
    *cap = grown;
    return buf;
}
// Hand back what is left of the `cap` bytes of `buf` after the `used` ones: the
// inverse of arena_try_extend, while it is still the arena's last block. The bytes
// in use it reached first are kept as the peak, which no later reading would see.
__BLZ_FN void __blitz_read_trim(Arena* a, const char* buf, int64_t cap, int64_t used) {
    if (buf + cap != a->memory + a->offset) return;
    if (__blitz_arena_in_use(a) > a->peak) a->peak = __blitz_arena_in_use(a);
    a->offset -= cap - used;
}
// The most that one read asks for, which every system takes in one call.
#define __BLZ_READ_MOST ((int64_t)1 << 30)
// One read of `fd`. A signal that breaks it off before the first byte is no
// answer, and it is made again. How many bytes it gave, 0 at the end, or -1 with
// errno set.
__BLZ_FN int64_t __blitz_read_some(int fd, char* buf, int64_t ask) {
    for (;;) {
        const int64_t n = (int64_t)read(fd, buf, (size_t)ask);
        if (n >= 0 || errno != EINTR) return n;
    }
}
#define __BLZ_SYS_File_read (__BLZ_SC_FILE_READ | __BLZ_SC_FILE_STAT)
#define __BLZ_FS_File_read (__BLZ_LL_READ_FILE)
__BLZ_FN Result_string File_read(Arena* a, string path, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a call", where);
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return __blitz_fail(Result_string, __blitz_path_failure("open", path, where));
    struct stat st;
    int fd = -1;
#ifdef BLZ_HAS_AT
    if (at.narrowed) {
        // Opened first and examined through its descriptor, so what is
        // examined is what is read; O_NONBLOCK so a FIFO cannot hold the open.
        // (EWOULDBLOCK is another process that holds a lease on the file, and has
        // been asked to let go: that is waited for.)
        fd = __blitz_at_open(&at, O_RDONLY | O_NONBLOCK, 0);
        if (fd < 0 && errno == EWOULDBLOCK) fd = __blitz_at_open(&at, O_RDONLY, 0);
        __blitz_at_done(&at);
        if (fd < 0) return __blitz_fail(Result_string, __blitz_leaf_failed("open", path, __BLZ_FS_File_read, where));
        if (fstat(fd, &st) != 0) { const int e = errno; close(fd); return __blitz_fail(Result_string, __blitz_io_failed("read", path, e, where)); }
        if (!S_ISREG(st.st_mode)) { close(fd); return __blitz_fail(Result_string, __blitz_not_regular(path, &st, where)); }
        (void)fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK);
    } else
#endif
    {
        // Examined before it is opened: opening a FIFO waits for a writer, and
        // opening a device can start what it drives.
        if (stat(at.name, &st) != 0) return __blitz_fail(Result_string, __blitz_lookup_failed("open", path, errno, where));
        if (!S_ISREG(st.st_mode)) return __blitz_fail(Result_string, __blitz_not_regular(path, &st, where));
        fd = open(at.name, O_RDONLY | O_CLOEXEC | __BLZ_O_BINARY);
        if (fd < 0) return __blitz_fail(Result_string, __blitz_leaf_failed("open", path, __BLZ_FS_File_read, where));
    }
#ifdef __linux__
    // A few files of /proc and /sys (/proc/kmsg, a trace_pipe) have no end, and a
    // read of one waits: so it says that it would. They say 0 too. Set once it is
    // open, for an open waits for whoever holds a lease on the file; and only here,
    // where an open of a file through /dev/fd shares no flag with the descriptor.
    if (st.st_size == 0) (void)fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
#endif
    // One read asks for the size and one byte more, which has room: the
    // terminator's. Without that byte the file still ends where the size said, and
    // that is known without another call: a regular file gives fewer bytes than
    // asked for only at its end. With it, or after fewer than the size, reading
    // goes on until the system gives none.
    // A size of 0 is what an empty file says and what every file of /proc does. Its
    // first bytes are read into the stack, so an empty one takes nothing.
    const int64_t size = (int64_t)st.st_size;
    char first[4096];
    int64_t cap = size > 0 ? size + 1 : (int64_t)sizeof first;
    char* buffer = size > 0 ? (char*)(arena_alloc_aligned)(a, cap, _Alignof(char), where) : first;
    int64_t have = 0;
    for (;;) {
        const int64_t asked = cap - have < __BLZ_READ_MOST ? cap - have : __BLZ_READ_MOST;
        const int64_t n = __blitz_read_some(fd, buffer + have, asked);
        if (n < 0) { have = -1; break; }
        have += n;
        if (n == 0 || (size > 0 && have == size && n < asked)) break;
        if (have < cap) continue;
        if (buffer == first) {
            cap = 2 * (int64_t)sizeof first;
            buffer = (char*)(arena_alloc_aligned)(a, cap, _Alignof(char), where);
            memcpy(buffer, first, (size_t)have);
        } else buffer = __blitz_read_grow(a, buffer, have, &cap, where);
    }
    // A read that the OS refused (EIO) is an Error, never a shorter Ok.
    if (have < 0) {
        const int e = errno;
        close(fd);
        if (e == EAGAIN) return __blitz_fail(Result_string, __blitz_io_refused("read", path, __BLZ_KIND_FsError_Other, "it has no end: what reads it waits for more", where));
        return __blitz_fail(Result_string, __blitz_io_failed("read", path, e, where));
    }
    close(fd);
    // Never full here: the last read asked for a byte at least, and found none.
    if (buffer == first) {
        buffer = (char*)(arena_alloc_aligned)(a, have + 1, _Alignof(char), where);
        memcpy(buffer, first, (size_t)have);
    } else if (cap > have + 1) __blitz_read_trim(a, buffer, cap, have + 1);
    buffer[have] = '\0';
    const string text = (string){ .data = BLZ_BYTES(buffer), .tlen = __BLZ_TLEN(have, __blitz_tag_at(buffer)) };
    return Ok_string(text);
}
#define File_read(...) File_read(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_File_write (__BLZ_SC_FILE_WRITE)
#define __BLZ_FS_File_write (__BLZ_LL_WRITE | __BLZ_LL_MAKE_REG)
__BLZ_FN Result_void File_write(string path, string content, const char* where) {
    __blitz_live_s(content, where);
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return __blitz_fail(Result_void, __blitz_path_failure("open", path, where));
    FILE* f = __blitz_at_fopen(&at, O_WRONLY | O_CREAT | O_TRUNC, "wb");
    __blitz_at_done(&at);
    if (!f) return __blitz_fail(Result_void, __blitz_leaf_failed("open", path, __BLZ_FS_File_write, where));
    // Ok only when every byte reached the file: a short fwrite is the OS
    // refusing (no space, an I/O error), and fclose flushes what the stream
    // still buffers, so a refused flush — /dev/full takes the open and the
    // buffered write, and refuses only here — is the same failure, reported
    // the same way. Each errno is read straight after the call that set it.
    errno = 0;
    const size_t wrote = __BLZ_SLEN(content) > 0 ? fwrite(content.data, 1, (size_t)__BLZ_SLEN(content), f) : 0;
    const int write_err = (int64_t)wrote < __BLZ_SLEN(content) ? (errno != 0 ? errno : EIO) : 0;
    errno = 0;
    const int closed = fclose(f);
    const int close_err = errno;
    if (write_err != 0) return __blitz_fail(Result_void, __blitz_io_failed("write", path, write_err, where));
    if (closed != 0) return __blitz_fail(Result_void, __blitz_io_failed("write", path, close_err, where));
    return Ok_void();
}
#define File_write(...) File_write(__VA_ARGS__, __BLZ_HERE)

// Atomic rename for `blitz graph patch`. POSIX rename() replaces the destination
// atomically; Windows rename() refuses an existing dest, so the Win32 path uses
// MoveFileExA(MOVEFILE_REPLACE_EXISTING).
#define __BLZ_SYS_File_rename (__BLZ_SC_FILE_CHANGE)
// A rename moves an entry of whatever kind it is — a file, a directory, a link
// — out of one directory and into another: removing it there, making one of
// its kind here (Landlock asks the MAKE_ right of the moved entry's kind).
#define __BLZ_FS_File_rename (__BLZ_LL_REFER | __BLZ_LL_REMOVE_FILE | __BLZ_LL_REMOVE_DIR | __BLZ_LL_MAKE_REG | __BLZ_LL_MAKE_DIR | __BLZ_LL_MAKE_SYM | __BLZ_LL_MAKE_SOCK | __BLZ_LL_MAKE_FIFO | __BLZ_LL_MAKE_CHAR | __BLZ_LL_MAKE_BLOCK)
__BLZ_FN Result_void File_rename(string old_path, string new_path, const char* where) {
    __blitz_at from;
    __blitz_at to;
    if (__blitz_leaf_path(old_path, &from, __BLZ_AT_LAST, where) != 0) return __blitz_fail(Result_void, __blitz_path_failure("rename", old_path, where));
    if (__blitz_leaf_path(new_path, &to, __BLZ_AT_LAST, where) != 0) {
        __blitz_at_done(&from);
        return __blitz_fail(Result_void, __blitz_path_failure("rename to", new_path, where));
    }
#ifdef _WIN32
    if (!MoveFileExA(from.name, to.name, MOVEFILE_REPLACE_EXISTING))
        return __blitz_fail(Result_void, __blitz_io_refused("rename", old_path, __blitz_path_kind(__blitz_win_errno(GetLastError())), "MoveFileEx refused it", where));
#else
    const int r = __blitz_at_rename(&from, &to);
    __blitz_at_done(&from);
    __blitz_at_done(&to);
    if (r != 0) {
        const int e = errno;
        if (__blitz_contain_judge(old_path, __BLZ_FS_File_rename, where)) return __blitz_fail(Result_void, __blitz_contain_denial("rename", old_path, where));
        if (__blitz_contain_judge(new_path, __BLZ_FS_File_rename, where)) return __blitz_fail(Result_void, __blitz_contain_denial("rename to", new_path, where));
        return __blitz_fail(Result_void, __blitz_lookup_failed("rename", old_path, e, where));
    }
#endif
    return Ok_void();
}
#define File_rename(...) File_rename(__VA_ARGS__, __BLZ_HERE)

// Another name for the same file. The new name must not exist, so of several
// programs that make one name exactly one succeeds.
#define __BLZ_SYS_File_link (__BLZ_SC_FILE_CHANGE)
#define __BLZ_FS_File_link (__BLZ_LL_REFER | __BLZ_LL_MAKE_REG | __BLZ_LL_MAKE_SYM)
__BLZ_FN Result_void File_link(string existing, string name, const char* where) {
    __blitz_at from;
    __blitz_at to;
    if (__blitz_leaf_path(existing, &from, __BLZ_AT_LAST, where) != 0) return __blitz_fail(Result_void, __blitz_path_failure("link", existing, where));
    if (__blitz_leaf_path(name, &to, __BLZ_AT_LAST, where) != 0) {
        __blitz_at_done(&from);
        return __blitz_fail(Result_void, __blitz_path_failure("link as", name, where));
    }
#ifdef _WIN32
    if (!CreateHardLinkA(to.name, from.name, NULL))
        return __blitz_fail(Result_void, __blitz_lookup_failed("link as", name, __blitz_win_errno(GetLastError()), where));
#else
    const int r = __blitz_at_link(&from, &to);
    const int e = errno;
    struct stat st;   // ENOENT is of either path: of `existing` when it is not there
    const int gone = r != 0 && e == ENOENT && __blitz_at_stat(&from, &st) != 0;
    __blitz_at_done(&from);
    __blitz_at_done(&to);
    if (r != 0) {
        if (__blitz_contain_judge(existing, __BLZ_FS_File_link, where)) return __blitz_fail(Result_void, __blitz_contain_denial("link", existing, where));
        if (__blitz_contain_judge(name, __BLZ_FS_File_link, where)) return __blitz_fail(Result_void, __blitz_contain_denial("link as", name, where));
        const int file = gone || e == EPERM;   // EPERM: a directory, or a file this user may not link
        return __blitz_fail(Result_void, __blitz_lookup_failed(file ? "link" : "link as", file ? existing : name, e, where));
    }
#endif
    return Ok_void();
}
#define File_link(...) File_link(__VA_ARGS__, __BLZ_HERE)

// Exclusive-create (O_EXCL): fails if the file already exists. The lock/tmp
// primitive for `blitz graph patch` — creating <file>.tmp~ exclusively IS the
// patch lock; File_rename over the target commits and releases it.
#define __BLZ_SYS_File_createExclusive (__BLZ_SC_FILE_WRITE)
#define __BLZ_FS_File_createExclusive (__BLZ_LL_MAKE_REG | __BLZ_LL_WRITE_FILE)
__BLZ_FN Result_void File_createExclusive(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return __blitz_fail(Result_void, __blitz_path_failure("create", path, where));
#ifdef _WIN32
    int fd = _open(at.name, _O_CREAT | _O_EXCL | _O_WRONLY, _S_IREAD | _S_IWRITE);
    if (fd < 0) return __blitz_fail(Result_void, __blitz_lookup_failed("create", path, errno, where));
    _close(fd);
#else
    int fd = __blitz_at_open(&at, O_CREAT | O_EXCL | O_WRONLY, 0644);
    __blitz_at_done(&at);
    if (fd < 0) return __blitz_fail(Result_void, __blitz_leaf_failed("create", path, __BLZ_FS_File_createExclusive, where));
    close(fd);
#endif
    return Ok_void();
}
#define File_createExclusive(...) File_createExclusive(__VA_ARGS__, __BLZ_HERE)

// --- Handles: the word a File, a Dir and a Process hold ---
// Each holds what one successful open returned, and its copies share it: after
// one of them closes it, the others name a stream the C library has freed. So
// the word is not the stream's address but a slot of this table and the open
// that filled it (the slot's generation, in the high half), and every use finds
// the stream here first. A close moves the generation on, once, whichever copy
// makes it: a second close, or a use after one, finds another generation and
// stops at its line, in every build. A slot is filled again by a later open,
// under a generation no earlier word has; one whose generations run out is
// left empty. The table grows by whole parts and moves none, so a use takes no
// lock: one load, one compare.
//
// Two tasks that use one handle order their use and its close themselves, as
// with any value they share: a close beside a use that is under way frees the
// stream under it.
#define __BLZ_H_PARTS 24
#define __BLZ_H_FIRST 64u
typedef struct { void* at; const char* closed; uint32_t gen; uint32_t next; } __blitz_handle;
__BLZ_STATE __blitz_handle* __blitz_h_part[__BLZ_H_PARTS];
__BLZ_STATE pthread_mutex_t __blitz_h_mutex __BLZ_INIT(PTHREAD_MUTEX_INITIALIZER);
// The first empty slot, and how many were ever made; a slot is its index + 1.
__BLZ_STATE uint32_t __blitz_h_free __BLZ_INIT(0), __blitz_h_made __BLZ_INIT(0);
// Part k holds __BLZ_H_FIRST << k slots.
__BLZ_FN __blitz_handle* __blitz_h_slot(uint32_t i) {
    uint32_t k = 0, n = __BLZ_H_FIRST;
    while (i >= n) { i -= n; n <<= 1; k++; if (k == __BLZ_H_PARTS) return NULL; }
    __blitz_handle* part = __atomic_load_n(&__blitz_h_part[k], __ATOMIC_ACQUIRE);
    return part == NULL ? NULL : &part[i];
}
// The word of a stream just opened; 0, with errno as the open left it, for none.
__BLZ_FN i64 __blitz_h_open(void* at) {
    if (at == NULL) return 0;
    __blitz_rt_lock(&__blitz_h_mutex);
    uint32_t i = __blitz_h_free;
    __blitz_handle* h;
    if (i != 0) {
        h = __blitz_h_slot(i - 1);
        __blitz_h_free = h->next;
    } else {
        i = ++__blitz_h_made;
        h = __blitz_h_slot(i - 1);
        if (h == NULL) {
            uint32_t k = 0, n = __BLZ_H_FIRST, j = i - 1;
            while (j >= n && k + 1 < __BLZ_H_PARTS) { j -= n; n <<= 1; k++; }
            __blitz_handle* part = (__blitz_handle*)calloc(n, sizeof(__blitz_handle));
            if (part == NULL || j >= n) __blitz_stopf("out of memory: no room for the handle of one more open file");
            __atomic_store_n(&__blitz_h_part[k], part, __ATOMIC_RELEASE);
            h = &part[j];
        }
        h->gen = 1;
    }
    h->at = at;
    const uint32_t gen = h->gen;
    __blitz_rt_unlock(&__blitz_h_mutex);
    return (i64)(((uint64_t)gen << 32) | i);
}
__attribute__((noreturn, cold, noinline)) __BLZ_FN void __blitz_h_stop(i64 word, const char* kind, bool closing, const char* where) {
    const __blitz_handle* h = __blitz_h_slot((uint32_t)word - 1);
    // Where it was closed is known until its slot is closed again.
    const bool last = h != NULL && __atomic_load_n(&h->gen, __ATOMIC_ACQUIRE) == (uint32_t)((uint64_t)word >> 32) + 1;
    const char* at = last ? __atomic_load_n(&h->closed, __ATOMIC_ACQUIRE) : NULL;
    __blitz_stopf("%s: a %s is %s at %s after it was closed%s%s", closing ? "closed twice" : "used after its close", kind,
                  closing ? "closed again" : "used", where, at != NULL ? " at " : "", at != NULL ? at : "");
}
// The stream of word @word, for a use at @where; NULL for the 0 no open made.
__BLZ_FN void* __blitz_h_use(i64 word, const char* kind, const char* where) {
    if (word == 0) return NULL;
    __blitz_handle* h = __blitz_h_slot((uint32_t)word - 1);
    if (__builtin_expect(h == NULL || __atomic_load_n(&h->gen, __ATOMIC_ACQUIRE) != (uint32_t)((uint64_t)word >> 32), 0))
        __blitz_h_stop(word, kind, false, where);
    return h->at;
}
// The same for the close at @where, after which no word leads to the stream: of
// two closes, in two tasks as well, one gets it and the other stops.
__BLZ_FN void* __blitz_h_close(i64 word, const char* kind, const char* where) {
    if (word == 0) return NULL;
    const uint32_t i = (uint32_t)word;
    __blitz_handle* h = __blitz_h_slot(i - 1);
    uint32_t gen = (uint32_t)((uint64_t)word >> 32);
    void* at = NULL;
    if (h != NULL) {
        __blitz_rt_lock(&__blitz_h_mutex);
        if (h->gen == gen) {
            at = h->at;
            h->at = NULL;
            __atomic_store_n(&h->closed, where, __ATOMIC_RELEASE);
            __atomic_store_n(&h->gen, gen + 1, __ATOMIC_RELEASE);
            if (gen + 1 < 0x7FFFFFFFu) { h->next = __blitz_h_free; __blitz_h_free = i; }
        }
        __blitz_rt_unlock(&__blitz_h_mutex);
    }
    if (at == NULL) __blitz_h_stop(word, kind, true, where);
    return at;
}

// --- Open files: one leaf per access kind ---
// The access kind is the function, never a runtime mode string: each leaf
// states the one fopen mode it uses, which is what a grant reads off its
// declaration (R73 D6). They are private to std/io.blz, whose
// File_openWrite / File_openAppend turn the 0 of a failed open into an Error
// carrying File_openFailure() and the path. The handle is a word of the table above, so
// the `File` value holding it crosses a channel like any integer.
#define __BLZ_SYS_File_rawOpenWrite (__BLZ_SC_FILE_WRITE)
#define __BLZ_FS_File_rawOpenWrite (__BLZ_LL_WRITE | __BLZ_LL_MAKE_REG)
__BLZ_FN i64 File_rawOpenWrite(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return 0;
    FILE* f = __blitz_at_fopen(&at, O_WRONLY | O_CREAT | O_TRUNC, "wb");
    __blitz_at_done(&at);
    if (f == NULL && __blitz_leaf_why == NULL) (void)__blitz_contain_judge(path, __BLZ_FS_File_rawOpenWrite, where);
    return __blitz_h_open(f);
}
#define File_rawOpenWrite(...) File_rawOpenWrite(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_File_rawOpenAppend (__BLZ_SC_FILE_WRITE)
#define __BLZ_FS_File_rawOpenAppend (__BLZ_LL_WRITE_FILE | __BLZ_LL_MAKE_REG)
__BLZ_FN i64 File_rawOpenAppend(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return 0;
    FILE* f = __blitz_at_fopen(&at, O_WRONLY | O_CREAT | O_APPEND, "ab");
    __blitz_at_done(&at);
    if (f == NULL && __blitz_leaf_why == NULL) (void)__blitz_contain_judge(path, __BLZ_FS_File_rawOpenAppend, where);
    return __blitz_h_open(f);
}
#define File_rawOpenAppend(...) File_rawOpenAppend(__VA_ARGS__, __BLZ_HERE)

// An owner-only file is created exclusively, with mode 0600 as open(2)'s own
// mode argument: there is no moment the file exists readable by anyone else,
// and no chmod after it. Exclusive because open(2) applies its mode only when
// it creates the file — opening an existing one keeps that file's mode, so a
// leaf that also accepted an existing path could not promise who may read it.
// O_EXCL also refuses a path that is a symbolic link, wherever it leads.
//
// Windows has no mode; who may open a file is its security descriptor, which
// CreateFileA applies, like open(2)'s mode, only to a file it creates
// (CREATE_NEW: an existing path, a link included, is refused). The descriptor
// names the user the process runs as — its token's user SID — as the owner
// and as the one entry of a PROTECTED DACL, `D:P(A;;0x1f01df;;;<sid>)`:
// FILE_ALL_ACCESS less FILE_EXECUTE to that user — 0600 grants its owner read
// and write, not execute, and __blitz_win_stat reads FILE_EXECUTE as the x bit
// — nothing to anyone else, and no entry inherited from the directory. The owner is set too, because a file an elevated administrator
// creates is otherwise owned by BUILTIN\Administrators, and an owner may always
// read and rewrite the DACL.
#ifdef _WIN32
// The descriptor, in `*sd` (LocalFree it), or the Win32 error that stopped it.
// Its own function so tools/cross/win_dacl.c reads back exactly what the leaf
// hands CreateFileA.
__BLZ_FN DWORD __blitz_owner_only_sd(PSECURITY_DESCRIPTOR* sd) {
    *sd = NULL;
    HANDLE tok = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok)) return GetLastError();
    DWORD need = 0;
    (void)GetTokenInformation(tok, TokenUser, NULL, 0, &need);
    TOKEN_USER* user = need > 0 ? (TOKEN_USER*)malloc(need) : NULL;
    char* sid = NULL;
    DWORD err = ERROR_SUCCESS;
    if (user == NULL) err = ERROR_NOT_ENOUGH_MEMORY;
    else if (!GetTokenInformation(tok, TokenUser, user, need, &need) || !ConvertSidToStringSidA(user->User.Sid, &sid)) err = GetLastError();
    CloseHandle(tok);
    free(user);
    if (err == ERROR_SUCCESS) {
        char sddl[256];
        snprintf(sddl, sizeof sddl, "O:%sD:P(A;;0x1f01df;;;%s)", sid, sid);
        if (!ConvertStringSecurityDescriptorToSecurityDescriptorA(sddl, SDDL_REVISION_1, sd, NULL)) err = GetLastError();
    }
    if (sid != NULL) LocalFree(sid);
    return err;
}
__BLZ_FN int __blitz_owner_only_mkdir(const char* name) {
    PSECURITY_DESCRIPTOR sd = NULL;
    DWORD err = __blitz_owner_only_sd(&sd);
    if (err == ERROR_SUCCESS) {
        SECURITY_ATTRIBUTES sa = { sizeof sa, sd, FALSE };
        if (!CreateDirectoryA(name, &sa)) err = GetLastError();
        LocalFree(sd);
    }
    if (err == ERROR_SUCCESS) return 0;
    errno = __blitz_win_errno(err);
    return -1;
}
__BLZ_FN int __blitz_owner_only_create(const char* name) {
    PSECURITY_DESCRIPTOR sd = NULL;
    DWORD err = __blitz_owner_only_sd(&sd);
    int fd = -1;
    if (err == ERROR_SUCCESS) {
        SECURITY_ATTRIBUTES sa = { sizeof sa, sd, FALSE };
        HANDLE h = CreateFileA(name, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                               &sa, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
        if (h == INVALID_HANDLE_VALUE) err = GetLastError();
        else if ((fd = _open_osfhandle((intptr_t)h, _O_WRONLY | _O_BINARY)) < 0) { err = ERROR_TOO_MANY_OPEN_FILES; CloseHandle(h); }
        LocalFree(sd);
    }
    if (fd < 0) errno = __blitz_win_errno(err);
    return fd;
}

// FileStat on Windows. The CRT's stat() emulates st_mode from the read-only
// attribute alone, replicated to group and other — every writable file reads
// 0o666 whatever its DACL says — so it is not who may open the file. Here the
// whole FileStat comes from ONE handle (size, mtime, kind and descriptor read
// from the same file, as one stat(2) reads them), and mode's permission bits
// from its DACL, evaluated as Windows evaluates one: entries in order, the
// first entry that decides a right for a principal decides it.
//
//   owner   the entries for the file's owner SID or OWNER RIGHTS (S-1-3-4)
//   group   the entries for the file's primary group SID
//   other   the entries for Everyone (S-1-1-0), Authenticated Users (S-1-5-11)
//           and BUILTIN\Users (S-1-5-32-545): the principals every account is
//           in. They count for owner and group too — the owner is in them, and
//           a right Windows grants it through them is one it has.
//   r = FILE_READ_DATA (a directory: FILE_LIST_DIRECTORY), w = FILE_WRITE_DATA
//   (FILE_ADD_FILE), x = FILE_EXECUTE (FILE_TRAVERSE); a generic right maps
//   through the file object's mapping first.
//
// An entry for any other SID (SYSTEM, Administrators, a named account) is a
// principal mode has no class for and grants no bit — as an extra ACL entry
// does not show in a POSIX mode. An inherit-only entry does not apply to the
// file itself, and an object or callback entry is not a file's; neither counts.
// A NULL DACL grants everyone everything: 0o777. The read-only attribute
// refuses every write to a file whatever the DACL grants, so it clears the w
// bits (a directory's read-only attribute does not, and is not read). A
// descriptor that cannot be read (no READ_CONTROL on the file) is the stat's
// failure, with the reason — never a mode guessed without it.
__BLZ_FN i64 __blitz_win_rwx(ACCESS_MASK m) {
    return ((m & FILE_READ_DATA) ? 4 : 0) | ((m & FILE_WRITE_DATA) ? 2 : 0) | ((m & FILE_EXECUTE) ? 1 : 0);
}
__BLZ_FN i64 __blitz_win_dacl_mode(PACL dacl, PSID owner, PSID group) {
    if (dacl == NULL) return 0777;
    SID_IDENTIFIER_AUTHORITY world_auth = SECURITY_WORLD_SID_AUTHORITY, nt_auth = SECURITY_NT_AUTHORITY,
                             creator_auth = SECURITY_CREATOR_SID_AUTHORITY;
    BYTE everyone[SECURITY_MAX_SID_SIZE], authenticated[SECURITY_MAX_SID_SIZE], users[SECURITY_MAX_SID_SIZE],
         owner_rights[SECURITY_MAX_SID_SIZE];
    InitializeSid((PSID)everyone, &world_auth, 1);
    *GetSidSubAuthority((PSID)everyone, 0) = SECURITY_WORLD_RID;
    InitializeSid((PSID)authenticated, &nt_auth, 1);
    *GetSidSubAuthority((PSID)authenticated, 0) = SECURITY_AUTHENTICATED_USER_RID;
    InitializeSid((PSID)users, &nt_auth, 2);
    *GetSidSubAuthority((PSID)users, 0) = SECURITY_BUILTIN_DOMAIN_RID;
    *GetSidSubAuthority((PSID)users, 1) = DOMAIN_ALIAS_RID_USERS;
    InitializeSid((PSID)owner_rights, &creator_auth, 1);
    *GetSidSubAuthority((PSID)owner_rights, 0) = SECURITY_CREATOR_OWNER_RIGHTS_RID;
    GENERIC_MAPPING map = { FILE_GENERIC_READ, FILE_GENERIC_WRITE, FILE_GENERIC_EXECUTE, FILE_ALL_ACCESS };
    ACCESS_MASK allow[3] = { 0, 0, 0 }, deny[3] = { 0, 0, 0 };   // owner, group, other
    for (DWORD i = 0; i < dacl->AceCount; i++) {
        ACE_HEADER* a = NULL;
        if (!GetAce(dacl, i, (void**)&a)) continue;
        if (a->AceType != ACCESS_ALLOWED_ACE_TYPE && a->AceType != ACCESS_DENIED_ACE_TYPE) continue;
        if (a->AceFlags & INHERIT_ONLY_ACE) continue;
        ACCESS_ALLOWED_ACE* x = (ACCESS_ALLOWED_ACE*)a;   // allow and deny share the layout
        PSID sid = (PSID)&x->SidStart;
        ACCESS_MASK m = x->Mask;
        MapGenericMask(&m, &map);
        const int world = EqualSid(sid, (PSID)everyone) || EqualSid(sid, (PSID)authenticated) || EqualSid(sid, (PSID)users);
        const int applies[3] = {
            world || (owner != NULL && EqualSid(sid, owner)) || EqualSid(sid, (PSID)owner_rights),
            world || (group != NULL && EqualSid(sid, group)),
            world,
        };
        for (int c = 0; c < 3; c++) {
            if (!applies[c]) continue;
            if (a->AceType == ACCESS_ALLOWED_ACE_TYPE) allow[c] |= m & ~deny[c];
            else deny[c] |= m & ~allow[c];
        }
    }
    return (__blitz_win_rwx(allow[0]) << 6) | (__blitz_win_rwx(allow[1]) << 3) | __blitz_win_rwx(allow[2]);
}
// FILETIME counts 100 ns from 1601-01-01T00:00:00Z; FileStat ns from 1970.
__BLZ_FN i64 __blitz_win_ns(unsigned long long filetime) {
    return ((i64)filetime - 116444736000000000LL) * 100;
}
typedef struct { i64 size, mtimeNs, ctimeNs, dev, ino, mode; int isDir, isFile; } __blitz_win_st;
// The file at `name`, followed through a link as stat(2) follows one: 0, or -1
// with errno set.
__BLZ_FN int __blitz_win_stat(const char* name, __blitz_win_st* st) {
    HANDLE h = CreateFileA(name, READ_CONTROL | FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    if (h == INVALID_HANDLE_VALUE) { errno = __blitz_win_errno(GetLastError()); return -1; }
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(h, &info)) { errno = __blitz_win_errno(GetLastError()); CloseHandle(h); return -1; }
    FILE_BASIC_INFO basic;   // ChangeTime, which BY_HANDLE_FILE_INFORMATION has not
    if (!GetFileInformationByHandleEx(h, FileBasicInfo, &basic, sizeof basic)) { errno = __blitz_win_errno(GetLastError()); CloseHandle(h); return -1; }
    const DWORD type = GetFileType(h);
    PSID owner = NULL, group = NULL;
    PACL dacl = NULL;
    PSECURITY_DESCRIPTOR sd = NULL;
    const DWORD e = GetSecurityInfo(h, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION | GROUP_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                                    &owner, &group, &dacl, NULL, &sd);
    CloseHandle(h);
    if (e != ERROR_SUCCESS) { errno = __blitz_win_errno(e); return -1; }
    st->isDir = (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
    st->isFile = !st->isDir && type == FILE_TYPE_DISK;
    st->size = (i64)(((unsigned long long)info.nFileSizeHigh << 32) | info.nFileSizeLow);
    st->dev = (i64)info.dwVolumeSerialNumber;
    st->ino = (i64)(((unsigned long long)info.nFileIndexHigh << 32) | info.nFileIndexLow);
    st->mtimeNs = __blitz_win_ns((unsigned long long)basic.LastWriteTime.QuadPart);
    st->ctimeNs = __blitz_win_ns((unsigned long long)basic.ChangeTime.QuadPart);
    st->mode = __blitz_win_dacl_mode(dacl, owner, group);
    if (!st->isDir && (info.dwFileAttributes & FILE_ATTRIBUTE_READONLY)) st->mode &= ~(i64)0222;
    LocalFree(sd);
    return 0;
}
#endif
#define __BLZ_SYS_File_rawCreateOwnerOnly (__BLZ_SC_FILE_WRITE)
#define __BLZ_FS_File_rawCreateOwnerOnly (__BLZ_LL_MAKE_REG | __BLZ_LL_WRITE_FILE)
__BLZ_FN i64 File_rawCreateOwnerOnly(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return 0;
#ifdef _WIN32
    const int fd = __blitz_owner_only_create(at.name);
#else
    const int fd = __blitz_at_open(&at, O_CREAT | O_EXCL | O_WRONLY, 0600);
#endif
    __blitz_at_done(&at);
    if (fd < 0) {
        if (__blitz_leaf_why == NULL) (void)__blitz_contain_judge(path, __BLZ_FS_File_rawCreateOwnerOnly, where);
        return 0;
    }
    FILE* f = fdopen(fd, "wb");
    if (f == NULL) { const int e = errno; close(fd); errno = e; }
    return __blitz_h_open(f);
}
#define File_rawCreateOwnerOnly(...) File_rawCreateOwnerOnly(__VA_ARGS__, __BLZ_HERE)

// A directory that only its owner may enter, mode 0700 from the mkdir itself;
// false, with errno set, when the name exists already.
#define __BLZ_SYS_Dir_rawCreateOwnerOnly (__BLZ_SC_FILE_CHANGE)
#define __BLZ_FS_Dir_rawCreateOwnerOnly (__BLZ_LL_MAKE_DIR)
__BLZ_FN bool Dir_rawCreateOwnerOnly(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return false;
#ifdef _WIN32
    const int r = __blitz_owner_only_mkdir(at.name);
#elif defined(BLZ_HAS_AT)
    const int r = mkdirat(at.narrowed ? at.fd : AT_FDCWD, at.name, 0700);
#else
    const int r = mkdir(at.name, 0700);
#endif
    __blitz_at_done(&at);
    if (r != 0 && __blitz_leaf_why == NULL) (void)__blitz_contain_judge(path, __BLZ_FS_Dir_rawCreateOwnerOnly, where);
    return r == 0;
}
#define Dir_rawCreateOwnerOnly(...) Dir_rawCreateOwnerOnly(__VA_ARGS__, __BLZ_HERE)

// File_rawWriteStr / File_close take the `File` struct std/io.blz declares, and
// File_openFailure writes one of its `FsError`, which are emitted after this header:
// their bodies are in preamble_user_ffi.h.

// One whole line, whatever its length: a read either returns the line or says
// it could not, never a prefix the next call continues as if it were the next
// line (#399 — fgets into a buf_size buffer returned a 40-byte line as 15, 15
// and 10). What the arena keeps is the line's own length: a line is read into
// a buffer on the stack and copied out at its exact size, so N short lines
// cost N short lines whatever buf_size says. A line past that buffer moves to
// the arena, starting at buf_size (the length the caller expects, as Vec.new's
// capacity is) when that is larger, doubling otherwise and growing in place
// while it is the arena's last block, whose unused tail is handed back at the
// end. Bytes are read one by one, so an embedded NUL is data, not the end.
__BLZ_FN Result_string __blitz_read_line(Arena* a, FILE* from, i64 buf_size, int of_program, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "an allocation", where);
    // The failure of the read before is not this one's. It stays until here, for
    // Stdin_isEOF, which says that the last read failed.
    if (ferror(from)) clearerr(from);
    char first[4096];
    char* line = first;
    int64_t cap = (int64_t)sizeof first;
    int in_arena = 0;
    int64_t len = 0;
    int c = EOF;
    while ((c = getc(from)) != EOF && c != '\n') {
        if (len + 1 >= cap) {
            int64_t grown;
            if (__builtin_mul_overflow(cap, (int64_t)2, &grown)) grown = INT64_MAX;
            if (!in_arena && buf_size >= grown && buf_size < INT64_MAX) grown = buf_size + 1;
            if (in_arena) line = __blitz_read_grow(a, line, len, &cap, where);
            else {
                char* moved = (char*)(arena_alloc_aligned)(a, grown, _Alignof(char), where);
                memcpy(moved, line, (size_t)len);
                line = moved;
                in_arena = 1;
                cap = grown;
            }
        }
        line[len++] = (char)c;
    }
    // A read that failed (a disk, or an interrupt that OS.catchInterrupt caught)
    // is an Error whatever came before it: the part of a line is no line.
    if (c == EOF && ferror(from)) {
        if (of_program) return __blitz_fail_as(Result_string, ProcessError_Other, "cannot read the program's output: the read failed");
        return __blitz_fail(Result_string, __blitz_fs_failure(errno, "cannot read stdin: the read failed"));
    }
    if (c == EOF && len == 0) return __blitz_fail_as(Result_string, StreamEnd_Reached, "EOF");
    // Strip the line ending: the `\n` was never stored; a `\r` before it is
    // part of a `\r\n` ending.
    while (len > 0 && line[len - 1] == '\r') len--;
    if (!in_arena) {
        char* kept = (char*)(arena_alloc_aligned)(a, len + 1, _Alignof(char), where);
        memcpy(kept, line, (size_t)len);
        line = kept;
    } else __blitz_read_trim(a, line, cap, len + 1);
    line[len] = '\0';
    string result_str = { .data = BLZ_BYTES(line), .tlen = __BLZ_TLEN(len, __blitz_tag_at(line)) };
    return Ok_string(result_str);
}

// --- Standard Library: Programs (the `proc` effect) ---
// The leaves of std/process.blz's Command and Process.
#ifdef BLZ_HAS_PROCESSES
__BLZ_FN Result_string __blitz_read_all(Arena* a, FILE* f, const char* where) {
    __BLZ_ARENA_IN(a, where);
    int64_t cap = 4096, have = 0;
    char* buffer = (char*)(arena_alloc_aligned)(a, cap, _Alignof(char), where);
    if (ferror(f)) clearerr(f);     // the failure of the read before is not this one's

    while (!feof(f) && !ferror(f)) {
        // Asked for as much as there is room for, the terminator's byte too: at the
        // end that byte is free, and more room is taken only for a byte that came.
        if (have == cap) buffer = __blitz_read_grow(a, buffer, have, &cap, where);
        have += (int64_t)fread(buffer + have, 1, (size_t)(cap - have), f);
    }
    // What was read before a failure is not all of it, and says so.
    if (ferror(f)) return __blitz_fail_as(Result_string, ProcessError_Other, "cannot read the program's output: the read failed");
    __blitz_read_trim(a, buffer, cap, have + 1);
    buffer[have] = '\0';
    return Ok_string(((string){ .data = BLZ_BYTES(buffer), .tlen = __BLZ_TLEN(have, __blitz_tag_at(buffer)) }));
}

// ── The leaf check of a program (R73 D5, §3.5) ──────────────────────
// Does the pattern `pn` (in normal form) of an `exec(...)` grant admit the file
// `file`, a path that holds no link? The part of a pattern before its first
// component with a `*` (all of it where there is none) is a name too, and is
// taken for the place that it leads to, as the kernel's rule on it is
// (__blitz_ll_install): `exec("/bin/**")` holds where /bin is a link.
__BLZ_FN int __blitz_exec_admits(const char* pn, size_t pnl, const char* file) {
    const char* star = (const char*)memchr(pn, '*', pnl);
    size_t dl = pnl;
    if (star != NULL) { dl = (size_t)(star - pn); while (dl > 1 && pn[dl - 1] != '/') dl--; }
    char dir[dl + 1], real[4096];
    memcpy(dir, pn, dl);
    dir[dl] = '\0';
    if (realpath(dir, real) == NULL) return 0;
    if (star == NULL) return strcmp(real, file) == 0;
    const size_t rl = strcmp(real, "/") == 0 ? 0 : strlen(real);
    if (strncmp(file, real, rl) != 0 || file[rl] != '/') return 0;
    const char* rest = file + rl + 1;
    return __blitz_glob_match(pn + dl, (int64_t)(pnl - dl), (const unsigned char*)rest, (int64_t)strlen(rest));
}
// The reason for a program whose name a grant admits and whose file it does not.
__BLZ_FN const char* __blitz_leads_outside(const char* file, const __blitz_grant_table* t) {   // error-text: held for the life of the process
    const char* why = __blitz_leaf_reason(t, __BLZ_WHY_EXEC);
    const size_t cap = strlen(file) + strlen(why) + 32;
    char* s = (char*)malloc(cap);
    if (s == NULL) return why;
    snprintf(s, cap, "it leads to '%s', %s", file, why);
    return s;
}

// A program is started by its absolute path. It is judged before that, against
// every `exec(...)` grant on the call path (the chain __blitz_grants_top links,
// as a path is), twice: its lexical normal form, and the file that it leads to
// with every link and `..` resolved as the kernel does. Each grant has to admit
// both, or the Error names it. So a link that a pattern admits is started where
// it leads to a file that the grant names too, and a grant that names a link
// whole names the file it leads to. (A `path(...)` is stricter, and refuses
// every link: a file may be written through one.) The kernel is the boundary
// underneath: Landlock admits executing exactly what the entry's `exec(...)`
// grants name (__blitz_ll_install), so what the program itself starts is held
// there too, and a name that changes after it was judged.
// 0 admitted, with the exact bytes judged, terminated, in `out`; -1 refused,
// its reason recorded (__blitz_leaf_refuse; File_openFailure names it), or not
// there to be judged, with errno.
__BLZ_FN int __blitz_leaf_exec(string program, char* out, size_t cap, const char* where) {
    __blitz_live_s(program, where);
    __blitz_leaf_why = NULL;
    const size_t n = __BLZ_SLEN(program) > 0 && program.data != NULL ? (size_t)__BLZ_SLEN(program) : 0;
    if (n > 0 && memchr(program.data, 0, n) != NULL) return __blitz_leaf_refuse(__BLZ_WHY_NUL, __BLZ_CAUSE_VALUE, EINVAL);
    if (n == 0 || program.data[0] != '/')
        return __blitz_leaf_refuse("a program is named by its absolute path — Command.find(arena, name) looks a name up on the PATH", __BLZ_CAUSE_VALUE, EINVAL);
    if (n + 2 > cap) { errno = ENAMETOOLONG; return -1; }
    memcpy(out, program.data, n);
    out[n] = '\0';
    char prog[n + 2], file[4096];
    const size_t pl = __blitz_path_normal(out, n, prog);
    // The names first, so that what is said of a file is said of one that a grant names.
    int narrowed = 0;
    for (int pass = 0; pass < 2; pass++) {
        if (pass == 1 && (!narrowed || realpath(out, file) == NULL)) return narrowed ? -1 : 0;
        for (const __blitz_grant_node* g = *__blitz_grants_top(); g != NULL; g = g->next) {
            const __blitz_grant_table* t = g->table;
            int has = 0, ok = 0;
            for (int i = 0; i < t->n && !ok; i++) {
                if (strcmp(t->kinds[i], "exec") != 0) continue;
                has = 1;
                const char* pat = t->patterns[i];
                const size_t ql = strlen(pat);
                char pn[ql + 2];
                const size_t pnl = __blitz_path_normal(pat, ql, pn);
                ok = pass == 0 ? __blitz_glob_match(pn, (int64_t)pnl, (const unsigned char*)prog, (int64_t)pl) : __blitz_exec_admits(pn, pnl, file);
                if (ok && pass == 0 && strcmp(pn, "/**") != 0) narrowed = 1;
            }
            if (has && !ok) return __blitz_leaf_refuse(pass == 0 ? __blitz_leaf_reason(t, __BLZ_WHY_EXEC) : __blitz_leads_outside(file, t), __BLZ_CAUSE_GRANT, EACCES);
        }
    }
    return 0;
}

#ifndef _WIN32
// Why the script `prog` could not be started, where that is its interpreter's
// doing: the errno `e` says it of a file it doesn't name, and the script itself
// is there and may be run. NULL for any other program.
__BLZ_FN const char* __blitz_script_why(const char* prog, int e, int* cause, const char* where) {   // error-text: held for the life of the process
    if ((e != EACCES && e != ENOENT) || faccessat(AT_FDCWD, prog, X_OK, AT_EACCESS) != 0) return NULL;
    const int fd = open(prog, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;
    char head[256];
    const ssize_t n = read(fd, head, sizeof head - 1);
    close(fd);
    if (n < 3 || head[0] != '#' || head[1] != '!') return NULL;
    head[n] = '\0';
    char* interp = head + 2;
    interp += strspn(interp, " \t");
    interp[strcspn(interp, " \t\r\n")] = '\0';
    if (interp[0] == '\0') return NULL;
    char judged[sizeof head + 2];
    const char* why = NULL;
    *cause = __BLZ_CAUSE_OTHER;
    if (e == EACCES && __blitz_leaf_exec(String_from(interp), judged, sizeof judged, where) != 0) { why = __blitz_leaf_reason_taken(); if (why != NULL) *cause = __blitz_leaf_cause; }
    if (why == NULL) why = strerror(e);
    const size_t cap = strlen(interp) + strlen(why) + 32;
    char* s = (char*)malloc(cap);
    if (s == NULL) return NULL;
    snprintf(s, cap, "its interpreter '%s': %s", interp, why);
    return s;
}
#endif

// What Process_rawStart is told, beside __BLZ_START_*: std/process.blz's `how` word,
// whose bits its `Command` functions set.
#define __BLZ_HOW_IN_PIPE   64
#define __BLZ_HOW_OUT_PIPE  128
#define __BLZ_HOW_ERR_PIPE  256
#define __BLZ_HOW_IN_PATH   512
#define __BLZ_HOW_DIR       1024
#define __BLZ_HOW_CLEAR_ENV 2048
#define __BLZ_HOW_OUT_FILE  4096
#define __BLZ_HOW_ERR_FILE  8192
#ifndef _WIN32
// A program that was started, until its `wait`.
typedef struct {
    int ctl;                // this end of its reaper's pair
    pid_t reaper;           // the reaper, when it is this process's own child; else -1
    int in, out, err;       // this end of each of its pipes; -1 for none
    FILE* from;             // `out` as a stream, made at its first use
    int known;              // 1: `how` is how it ended
    __blitz_ended how;
    int64_t limit, begun;   // its limit in milliseconds (0: none), counted from `begun`
    char* text[2];          // what `gather` read of its output and its errors
    size_t len[2];
} __blitz_started;

// Written by the handler that OS_catchInterrupt installs: which signal, and a
// byte for whoever waits (Process_rawEnded). The byte only wakes: the signal is
// written before it, and OS_interruptedBy takes the signal alone.
__BLZ_STATE volatile sig_atomic_t __blitz_interrupt_by __BLZ_INIT(0);
__BLZ_STATE int __blitz_interrupt_pipe[2] __BLZ_INIT({ -1, -1 });

__BLZ_FN int __blitz_env_named(const char* entry, const char* name_eq) {
    const size_t n = (size_t)(strchr(name_eq, '=') - name_eq) + 1;
    return strncmp(entry, name_eq, n) == 0;
}
#endif

// Start the program. `words` holds its arguments and `env` the variables it
// gets beside this program's, NAME=value, each ended by a NUL; `dir`, `input`,
// `text`, `out` and `err` are read when `how` says so. The word of the program
// started; -1 when the program could not be, -2 its folder, -3 its input file,
// -4 a File given for a stream that is not open, errno or the reason recorded.
#define __BLZ_SYS_Process_rawStart (__BLZ_SC_PROC)
#define __BLZ_FS_Process_rawStart (__BLZ_LL_READ_FILE | __BLZ_LL_READ_DIR)
__BLZ_FN i64 Process_rawStart(string program, string words, i64 nargs, string env, i64 nenv, string dir, string input, string text, i64 out, i64 err, i64 limit, i64 how, const char* where) {
    __blitz_live_s(words, where);
    __blitz_live_s(env, where);
    __blitz_live_s(text, where);
    char prog[4098];
    if (__blitz_leaf_exec(program, prog, sizeof prog, where) != 0) return -1;
#ifdef _WIN32
    (void)nargs; (void)nenv; (void)dir; (void)input; (void)out; (void)err; (void)limit; (void)how;
    (void)__blitz_leaf_refuse("starting a program is not written for Windows yet", __BLZ_CAUSE_OTHER, ENOSYS);
    return -1;
#else
    extern char** environ;
    int fds[4] = { -1, -1, -1, -1 };                        // the program's
    int its[3][2] = { { -1, -1 }, { -1, -1 }, { -1, -1 } };  // the pipes
    int mine[4] = { 0, 0, 0, 0 };                           // 1: fds[k] was opened here, and is closed here
    i64 bad = 0;
    int64_t begun = 0;
    __blitz_started* s = NULL;
    char* blob = NULL;
    if (how & __BLZ_HOW_DIR) {
        __blitz_at at;
        if (__blitz_leaf_path(dir, &at, __BLZ_AT_LAST, where) != 0) bad = -2;
        else {
            fds[3] = __blitz_at_open(&at, O_RDONLY | O_DIRECTORY, 0);
            __blitz_at_done(&at);
            if (fds[3] < 0) bad = -2; else mine[3] = 1;
        }
    }
    if (bad == 0 && (how & __BLZ_HOW_IN_PATH)) {
        __blitz_at at;
        if (__blitz_leaf_path(input, &at, __BLZ_AT_LAST, where) != 0) bad = -3;
        else {
            fds[0] = __blitz_at_open(&at, O_RDONLY, 0);
            __blitz_at_done(&at);
            if (fds[0] < 0) bad = -3; else mine[0] = 1;
        }
    }
    for (int k = 1; k < 3 && bad == 0; k++) {
        if ((how & (k == 1 ? __BLZ_HOW_OUT_FILE : __BLZ_HOW_ERR_FILE)) == 0) continue;
        FILE* f = (FILE*)__blitz_h_use(k == 1 ? out : err, "File", where);
        // What this program wrote to the file is there before what the other writes.
        if (f == NULL) { errno = EBADF; bad = -4; }
        else if (fflush(f) != 0) bad = -4;
        else fds[k] = fileno(f);
    }
    const int piped[3] = { __BLZ_HOW_IN_PIPE, __BLZ_HOW_OUT_PIPE, __BLZ_HOW_ERR_PIPE };
    for (int k = 0; k < 3 && bad == 0; k++) {
        if ((how & piped[k]) == 0) continue;
        if (__blitz_pipe(its[k]) != 0) bad = -1;
        else { fds[k] = its[k][k == 0 ? 0 : 1]; mine[k] = 1; }
    }
    __blitz_start_req rq;
    memset(&rq, 0, sizeof rq);
    if (bad == 0) {
        // Its whole environment: this program's, less the names that `env` gives,
        // then `env`, the last of two entries of one name.
        const size_t pl = strlen(prog) + 1, wl = (size_t)__BLZ_SLEN(words), el = (size_t)__BLZ_SLEN(env);
        size_t cap = pl + wl + el + 1;
        if (!(how & __BLZ_HOW_CLEAR_ENV)) for (char** e = environ; *e != NULL; e++) cap += strlen(*e) + 1;
        s = (__blitz_started*)calloc(1, sizeof *s);
        blob = (char*)malloc(cap);
        if (s == NULL || blob == NULL) { errno = ENOMEM; bad = -1; }
        else {
            char* p = blob;
            memcpy(p, prog, pl); p += pl;
            if (wl > 0) { memcpy(p, words.data, wl); p += wl; }
            const char* add = (const char*)env.data;
            if (!(how & __BLZ_HOW_CLEAR_ENV)) for (char** e = environ; *e != NULL; e++) {
                int given = 0;
                const char* a = add;
                for (i64 i = 0; i < nenv && !given; i++) { given = __blitz_env_named(*e, a); a += strlen(a) + 1; }
                if (given) continue;
                const size_t l = strlen(*e) + 1;
                memcpy(p, *e, l); p += l; rq.nenv++;
            }
            for (i64 i = 0; i < nenv; i++) {
                const size_t l = strlen(add) + 1;
                int later = 0;
                const char* a = add + l;
                for (i64 j = i + 1; j < nenv && !later; j++) { later = __blitz_env_named(a, add); a += strlen(a) + 1; }
                if (!later) { memcpy(p, add, l); p += l; rq.nenv++; }
                add += l;
            }
            rq.nargs = (unsigned int)nargs + 1;
            rq.flags = (unsigned int)how & __BLZ_START_ALL;
            rq.limit = limit;
            for (int k = 0; k < 4; k++) if (fds[k] >= 0) rq.given |= 1u << k;
            rq.words = (unsigned long long)(p - blob);
            rq.text = (how & __BLZ_START_TEXT) && __BLZ_SLEN(text) > 0 ? (unsigned long long)__BLZ_SLEN(text) : 0;
            // What this program printed comes before what the other prints.
            fflush(stdout);
            begun = __blitz_now_ms();
            int e;
#ifdef BLZ_HAS_CONTAINMENT
            if (__blitz_spawner_fd >= 0) { s->reaper = -1; e = __blitz_spawner_launch(&rq, blob, (const char*)text.data, fds, &s->ctl); }
            else
#endif
            e = __blitz_launch(&rq, blob, (const char*)text.data, fds, &s->ctl, &s->reaper);
            if (e != 0) {
                int cause = __BLZ_CAUSE_OTHER;
                const char* why = __blitz_script_why(prog, e, &cause, where);
                __blitz_leaf_why = NULL;
                if (why != NULL) (void)__blitz_leaf_refuse(why, cause, e);
                errno = e;
                bad = -1;
            }
        }
    }
    const int e = errno;
    for (int k = 0; k < 4; k++) if (mine[k]) close(fds[k]);
    free(blob);
    if (bad != 0) {
        for (int k = 0; k < 3; k++) if (its[k][0] >= 0) close(its[k][k == 0 ? 1 : 0]);
        free(s);
        errno = e;
        return bad;
    }
    s->limit = limit;
    s->begun = begun;
    s->in = its[0][1];
    s->out = its[1][0];
    s->err = its[2][0];
    return __blitz_h_open(s);
#endif
}
#define Process_rawStart(...) Process_rawStart(__VA_ARGS__, __BLZ_HERE)

#ifndef _WIN32
// Read how `s` ended off its reaper, which waits for it: 0, or -1.
__BLZ_FN int __blitz_started_end(__blitz_started* s) {
    if (s->known) return 0;
    if (__blitz_full_io(s->ctl, &s->how, sizeof s->how, 0) != 0) { errno = ECHILD; return -1; }
    s->known = 1;
    return 0;
}
__BLZ_FN void __blitz_started_drop(int* fd, FILE** f) {
    if (f != NULL && *f != NULL) { fclose(*f); *f = NULL; }
    else if (*fd >= 0) close(*fd);
    *fd = -1;
}
#endif

// Whether it has ended: 1 or 0, after at most `ms` (none less than 0: no
// limit), and early, 0, for an interrupt nobody has asked about
// (OS_interruptedBy); -1 when there is no answer.
#define __BLZ_SYS_Process_rawEnded (__BLZ_SC_PROC)
__BLZ_FN i64 Process_rawEnded(i64 word, i64 ms, const char* where) {
#ifdef _WIN32
    (void)word; (void)ms; (void)where;
    return -1;
#else
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    if (s == NULL) { errno = EBADF; return -1; }
    if (s->known) return 1;
    const int64_t begun = __blitz_now_ms();
    for (;;) {
        struct pollfd p[2] = { { s->ctl, POLLIN, 0 }, { __blitz_interrupt_pipe[0], POLLIN, 0 } };
        const int64_t left = ms < 0 ? -1 : ms - (__blitz_now_ms() - begun);
        const int r = poll(p, 2, ms < 0 ? -1 : left <= 0 ? 0 : left > 0x7fffffff ? 0x7fffffff : (int)left);
        if (r < 0 && errno != EINTR) return -1;
        if (r > 0 && p[0].revents != 0) return __blitz_started_end(s) == 0 ? 1 : -1;
        if (r > 0 && p[1].revents != 0) {
            if (__blitz_interrupt_by != 0) return 0;
            // The byte of one that somebody has asked about by now. One that comes
            // here meanwhile writes its own, which wakes the next turn.
            char c;
            if (poll(&p[1], 1, 0) > 0 && read(p[1].fd, &c, 1) < 0) {}
        }
        if (ms >= 0 && __blitz_now_ms() - begun >= ms) return 0;
    }
#endif
}
#define Process_rawEnded(...) Process_rawEnded(__VA_ARGS__, __BLZ_HERE)

// Send it a signal: SIGKILL, or SIGTERM. 0, or -1. One that has ended takes none.
#define __BLZ_SYS_Process_rawSignal (__BLZ_SC_PROC)
__BLZ_FN i64 Process_rawSignal(i64 word, bool kill_it, const char* where) {
#ifdef _WIN32
    (void)word; (void)kill_it; (void)where;
    return -1;
#else
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    if (s == NULL) { errno = EBADF; return -1; }
    unsigned char sig = kill_it ? SIGKILL : SIGTERM;
    return __blitz_full_io(s->ctl, &sig, 1, 2) == 0 ? 0 : -1;
#endif
}
#define Process_rawSignal(...) Process_rawSignal(__VA_ARGS__, __BLZ_HERE)

// Close its pipes, wait for its end, and give its word up: its status, or less
// than 0 the signal that ended it, negated; -500 when it was killed at its
// limit; -1000 when there is no answer.
#define __BLZ_SYS_Process_rawWait (__BLZ_SC_PROC)
__BLZ_FN i64 Process_rawWait(i64 word, const char* where) {
#ifdef _WIN32
    (void)word; (void)where;
    return -1000;
#else
    __blitz_started* s = (__blitz_started*)__blitz_h_close(word, "Process", where);
    if (s == NULL) return -1000;
    __blitz_started_drop(&s->in, NULL);
    __blitz_started_drop(&s->out, &s->from);
    __blitz_started_drop(&s->err, NULL);
    const int r = __blitz_started_end(s);
    const __blitz_ended how = s->how;
    close(s->ctl);
    if (s->reaper > 0) while (waitpid(s->reaper, NULL, 0) < 0 && errno == EINTR) {}
    free(s->text[0]);
    free(s->text[1]);
    free(s);
    if (r != 0) return -1000;
    return how.by == 2 ? -500 : how.by == 1 ? -(i64)how.value : (i64)how.value;
#endif
}
#define Process_rawWait(...) Process_rawWait(__VA_ARGS__, __BLZ_HERE)

// Read its output and its errors, side by side, to the end of both, so neither
// pipe fills while the other is read: 0, or -1. Process_rawText gives them. A
// program that it started may hold the pipes open, and print, for as long as it
// likes: once it has ended and its limit is over, killed at it or not, what it
// had printed is taken and no more is waited for. A pipe holds 1 MiB at most
// (Linux's pipe-max-size), so all of it is within the next 1 MiB.
#define __BLZ_SYS_Process_rawGather (__BLZ_SC_PROC)
__BLZ_FN i64 Process_rawGather(i64 word, const char* where) {
#ifdef _WIN32
    (void)word; (void)where;
    return -1;
#else
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    if (s == NULL) { errno = EBADF; return -1; }
    size_t cap[2] = { 0, 0 };
    int fd[2] = { s->out, s->err };
    size_t after[2] = { 0, 0 };
    while (fd[0] >= 0 || fd[1] >= 0) {
        const int64_t left = s->known && s->how.by != 2 && s->limit > 0 ? s->limit - (__blitz_now_ms() - s->begun) : 0;
        const int late = s->known && s->limit > 0 && left <= 0;
        struct pollfd p[3] = { { fd[0], POLLIN, 0 }, { fd[1], POLLIN, 0 }, { s->known ? -1 : s->ctl, POLLIN, 0 } };
        const int r = poll(p, 3, late ? 0 : left <= 0 ? -1 : left > 0x7fffffff ? 0x7fffffff : (int)left);
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        if (r == 0) { if (late) return 0; continue; }
        if (p[2].revents != 0 && __blitz_started_end(s) != 0) return -1;
        for (int k = 0; k < 2; k++) {
            if (fd[k] < 0 || p[k].revents == 0) continue;
            if (cap[k] - s->len[k] < 4096) {
                const size_t more = cap[k] == 0 ? 8192 : cap[k] * 2;
                char* grown = (char*)realloc(s->text[k], more);
                if (grown == NULL) { errno = ENOMEM; return -1; }
                s->text[k] = grown;
                cap[k] = more;
            }
            const ssize_t n = read(fd[k], s->text[k] + s->len[k], cap[k] - s->len[k]);
            if (n > 0) {
                s->len[k] += (size_t)n;
                if (late && (after[k] += (size_t)n) >= 1048576) fd[k] = -1;
            }
            else if (n == 0) fd[k] = -1;
            else if (errno != EINTR) return -1;
        }
    }
    return 0;
#endif
}
#define Process_rawGather(...) Process_rawGather(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Process_rawText (__BLZ_SC_NONE)
__BLZ_FN string Process_rawText(Arena* a, i64 word, bool errors, const char* where) {
    __BLZ_ARENA_IN(a, where);
#ifdef _WIN32
    __blitz_arena_live(a, "an allocation", where);
    (void)word; (void)errors;
    return String_from("");
#else
    __blitz_arena_live(a, "an allocation", where);
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    const int k = errors ? 1 : 0;
    if (s == NULL || s->len[k] == 0) return String_from("");
    char* to = (char*)(arena_alloc_aligned)(a, (int64_t)s->len[k] + 1, _Alignof(char), where);
    memcpy(to, s->text[k], s->len[k]);
    to[s->len[k]] = '\0';
    // It is given once, and only the caller's copy stays.
    const int64_t len = (int64_t)s->len[k];
    free(s->text[k]);
    s->text[k] = NULL;
    s->len[k] = 0;
    return (string){ .data = BLZ_BYTES(to), .tlen = __BLZ_TLEN(len, __blitz_tag_at(to)) };
#endif
}
#define Process_rawText(...) Process_rawText(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Process_rawReadLine (__BLZ_SC_PROC)
__BLZ_FN Result_string Process_rawReadLine(Arena* a, i64 word, const char* where) {
    __BLZ_ARENA_IN(a, where);
#ifndef _WIN32
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    if (s != NULL && s->out >= 0 && s->from == NULL) s->from = fdopen(s->out, "r");
    if (s != NULL && s->from != NULL) return __blitz_read_line(a, s->from, 0, 1, where);
#else
    (void)a; (void)word; (void)where;
#endif
    return __blitz_fail_as(Result_string, ProcessError_Other, "the program's output is not a pipe: c.stdoutPipe() before c.start(arena) makes it one");
}
#define Process_rawReadLine(...) Process_rawReadLine(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Process_rawReadAll (__BLZ_SC_PROC)
__BLZ_FN Result_string Process_rawReadAll(Arena* a, i64 word, const char* where) {
    __BLZ_ARENA_IN(a, where);
#ifndef _WIN32
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    if (s != NULL && s->out >= 0 && s->from == NULL) s->from = fdopen(s->out, "r");
    if (s != NULL && s->from != NULL) return __blitz_read_all(a, s->from, where);
#else
    (void)a; (void)word; (void)where;
#endif
    return __blitz_fail_as(Result_string, ProcessError_Other, "the program's output is not a pipe: c.stdoutPipe() before c.start(arena) makes it one");
}
#define Process_rawReadAll(...) Process_rawReadAll(__VA_ARGS__, __BLZ_HERE)

// Write to its input pipe, all of it: 0, or -1. One that reads no more is
// EPIPE, never a SIGPIPE that ends this program.
#define __BLZ_SYS_Process_rawWrite (__BLZ_SC_PROC)
__BLZ_FN i64 Process_rawWrite(i64 word, string text, const char* where) {
    __blitz_live_s(text, where);
#ifdef _WIN32
    (void)word;
    return -1;
#else
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    if (s == NULL || s->in < 0) return __blitz_leaf_refuse("its input is not an open pipe: c.stdinPipe() before c.start(arena) makes it one", __BLZ_CAUSE_OTHER, EBADF);
    sigset_t pipe_only, old;
    sigemptyset(&pipe_only);
    sigaddset(&pipe_only, SIGPIPE);
    if (pthread_sigmask(SIG_BLOCK, &pipe_only, &old) != 0) return -1;
    const int r = __BLZ_SLEN(text) > 0 ? __blitz_full_io(s->in, (void*)text.data, (size_t)__BLZ_SLEN(text), 1) : 0;
    const int e = errno;
    if (r != 0 && e == EPIPE && !sigismember(&old, SIGPIPE)) {
        // The SIGPIPE this write raised is taken here, before it is let in.
        sigset_t raised;
        int got = 0;
        if (sigpending(&raised) == 0 && sigismember(&raised, SIGPIPE)) (void)sigwait(&pipe_only, &got);
    }
    (void)pthread_sigmask(SIG_SETMASK, &old, NULL);
    errno = e;
    return r;
#endif
}
#define Process_rawWrite(...) Process_rawWrite(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Process_rawCloseStdin (__BLZ_SC_PROC)
__BLZ_FN i64 Process_rawCloseStdin(i64 word, const char* where) {
#ifdef _WIN32
    (void)word; (void)where;
    return -1;
#else
    __blitz_started* s = (__blitz_started*)__blitz_h_use(word, "Process", where);
    if (s == NULL || s->in < 0) return __blitz_leaf_refuse("its input is not an open pipe: c.stdinPipe() before c.start(arena) makes it one", __BLZ_CAUSE_OTHER, EBADF);
    __blitz_started_drop(&s->in, NULL);
    return 0;
#endif
}
#define Process_rawCloseStdin(...) Process_rawCloseStdin(__VA_ARGS__, __BLZ_HERE)
#endif // BLZ_HAS_PROCESSES

// --- Standard Library: Stdin ---
#define __BLZ_SYS_Stdin_readLine (__BLZ_SC_STDIN)
__BLZ_FN Result_string Stdin_readLine(Arena* a, i64 buf_size, const char* where) {
    __BLZ_ARENA_IN(a, where);
    return __blitz_read_line(a, stdin, buf_size, 0, where);
}
#define Stdin_readLine(...) Stdin_readLine(__VA_ARGS__, __BLZ_HERE)

// Stdin_isEOF lives in preamble_user_ffi.h, after the program's Result
// typedefs, for the Result_bool it returns.

// --- TTY detection ---
// Returns true when the corresponding standard stream is connected to a
// terminal (interactive). Used by CLI tools to decide whether to enable
// color, pagination, or human-readable formatting vs pipe/file output.
// Wraps POSIX isatty(2) on Unix and _isatty/_fileno on Windows.
#ifdef _WIN32
#include <io.h>
__BLZ_FN int _blitz_isatty(int fd) { return _isatty(fd); }
#else
#include <unistd.h>
__BLZ_FN int _blitz_isatty(int fd) { return isatty(fd); }
#endif

// Result<bool> (R70 D7): a descriptor attached to anything but a
// terminal is Ok(false) — isatty's ENOTTY, or EINVAL on older libcs — and a
// descriptor that is not open (EBADF) is the question left unanswered. The
// helper answers 1 (a terminal), 0 (anything else) or -1 (not open); each
// predicate turns -1 into its own literal Error (L015: a builtin's Error is
// static).
__BLZ_FN int __blitz_isatty_state(int fd) {
    if ((__blitz_std_closed >> fd) & 1) return -1;   // the null device is there in its place
    errno = 0;
    if (_blitz_isatty(fd) != 0) return 1;
    return errno == EBADF ? -1 : 0;
}

#define __BLZ_SYS_Stdin_isTTY (__BLZ_SC_TTY)
__BLZ_FN Result_bool Stdin_isTTY() {
    int st = __blitz_isatty_state(0);
    if (st < 0) return __blitz_fail_as(Result_bool, FsError_Other, "cannot tell whether stdin is a terminal: it is not open");
    return Ok_bool(st == 1);
}

#define __BLZ_SYS_Stdout_isTTY (__BLZ_SC_TTY)
__BLZ_FN Result_bool Stdout_isTTY() {
    int st = __blitz_isatty_state(1);
    if (st < 0) return __blitz_fail_as(Result_bool, FsError_Other, "cannot tell whether stdout is a terminal: it is not open");
    return Ok_bool(st == 1);
}

#define __BLZ_SYS_Stderr_isTTY (__BLZ_SC_TTY)
__BLZ_FN Result_bool Stderr_isTTY() {
    int st = __blitz_isatty_state(2);
    if (st < 0) return __blitz_fail_as(Result_bool, FsError_Other, "cannot tell whether stderr is a terminal: it is not open");
    return Ok_bool(st == 1);
}

// String concat helpers
// `where` goes before the count: a variadic function's arguments end at `...`.
// Each string is checked as it is read (a `...` is no parameter the string
// lint can see, so the check is written at the one `va_arg` that reads one).
__BLZ_FN string String_concat_many(Arena* a, const char* where, int n, ...) {
    __BLZ_ARENA_IN(a, where);
    va_list args, args2;
    va_start(args, n);
    va_copy(args2, args);
    i64 total = 0;
    for (int i = 0; i < n; i++) {
        string s = va_arg(args2, string);
        __blitz_live_s(s, where);
        if (__builtin_add_overflow(total, __BLZ_SLEN(s), &total)) {
            va_end(args2); va_end(args);
            __blitz_stopf("string: the concatenation at %s is longer than a string can be", where);
        }
    }
    va_end(args2);
    char* buf = (char*)(arena_alloc_aligned)(a, total + 1, _Alignof(char), where);
    i64 off = 0;
    for (int i = 0; i < n; i++) { string s = va_arg(args, string); memcpy(buf + off, s.data, __BLZ_SLEN(s)); off += __BLZ_SLEN(s); }
    buf[total] = '\0';
    va_end(args);
    return (string){.data = BLZ_BYTES(buf), .tlen = __BLZ_TLEN(total, __blitz_tag_at(buf)) };
}
#define String_concat_many(a, ...) String_concat_many(a, __BLZ_HERE, __VA_ARGS__)

// --- Decimal <-> f64 ---------------------------------------------------
//
// Correctly-rounded conversion in both directions. Neither can be written in
// Blitz: decimal-to-binary64 rounding needs arbitrary-precision arithmetic to
// be exact, and the shortest-round-trip search below needs the parser to check
// its own output. Both delegate to libc, which is required to round correctly.

// Is `s` a decimal floating-point literal, exactly?
//   -? digit+ ( '.' digit+ )? ( [eE] [+-]? digit+ )?
// Written as a grammar walk rather than a list of things to reject, so the
// forms strtod would otherwise accept — leading whitespace, "inf", "nan",
// hex floats like 0x1p3, a leading '+', a bare "." or "1." — are all outside
// it by construction instead of each needing its own guard.
// (`out`, of n + 1 bytes: the text as it is accepted, then a NUL — what strtod
// is handed, since `p` need not be followed by one.)
__BLZ_FN bool __blitz_is_decimal_float(const char* p, i64 n, char* out) {
    i64 i = 0;
    if (i < n && p[i] == '-') { out[i] = p[i]; i++; }
    i64 digits = 0;
    while (i < n && p[i] >= '0' && p[i] <= '9') { out[i] = p[i]; i++; digits++; }
    if (digits == 0) return false;
    if (i < n && p[i] == '.') {
        out[i] = p[i];
        i++;
        i64 frac = 0;
        while (i < n && p[i] >= '0' && p[i] <= '9') { out[i] = p[i]; i++; frac++; }
        if (frac == 0) return false;
    }
    if (i < n && (p[i] == 'e' || p[i] == 'E')) {
        out[i] = p[i];
        i++;
        if (i < n && (p[i] == '+' || p[i] == '-')) { out[i] = p[i]; i++; }
        i64 exp = 0;
        while (i < n && p[i] >= '0' && p[i] <= '9') { out[i] = p[i]; i++; exp++; }
        if (exp == 0) return false;
    }
    out[i] = '\0';
    return i == n;
}

// Parse a decimal float. Strict about the grammar (see above) so that a
// caller who gets Ok knows the WHOLE text was a number — the failure mode this
// replaces is a parser that consumed a prefix and reported success.
__BLZ_FN Result_f64 String_toFloat(string s, const char* where) {
    __blitz_live_s(s, where);
    if (__BLZ_SLEN(s) == 0) return __blitz_fail_as(Result_f64, NumberError_NotANumber, "empty string");
    // strtod reads up to a NUL, and a text need not be followed by one (a
    // view of "12345" that is "12" is followed by "345"): it is given a copy
    // that ends where the text does, made by the grammar check as it accepts
    // each byte. A number is short, so the copy is on the stack but for a text
    // of 64 bytes or more. The check proved the extent, so `end` only confirms
    // libc agreed.
    char small[64];
    const size_t n = (size_t)__BLZ_SLEN(s);
    char* c = n < sizeof small ? small : (char*)malloc(n + 1);
    if (c == NULL) __blitz_stopf("String.toFloat: malloc(%lld) failed", (long long)n + 1);
    if (!__blitz_is_decimal_float(BLZ_CSTR(s.data), __BLZ_SLEN(s), c)) {
        if (c != small) free(c);
        return __blitz_fail_as(Result_f64, NumberError_NotANumber, "not a decimal number");
    }
    errno = 0;
    char* end = NULL;
    double v = strtod(c, &end);
    const int range = errno;
    const i64 read = (i64)(end - c);
    if (c != small) free(c);
    errno = range;
    if (read != __BLZ_SLEN(s)) {
        return __blitz_fail_as(Result_f64, NumberError_NotANumber, "not a decimal number");
    }
    if (errno == ERANGE && isinf(v)) {
        // ERANGE alone is not the question -- strtod raises it for UNDERFLOW as
        // well as overflow, and the two do not have the same answer.
        //
        // Overflow: the value has no f64 representation at all and strtod
        // returns +/-HUGE_VAL. Reporting a clamped infinity as a parsed number
        // would be a wrong number presented as a right one. Rejected.
        //
        // Underflow: strtod returns the correctly-rounded subnormal (or zero),
        // which IS the representable answer -- there is nothing wrong with it
        // to report. Rejecting it threw away a valid value, and because callers
        // propagate this error upward, one subnormal anywhere in a JSON
        // document failed the WHOLE parse rather than the single number.
        //
        // isinf is the discriminator: it asks what came BACK, not merely
        // whether libc raised a flag.
        return __blitz_fail_as(Result_f64, NumberError_OutOfRange, "number out of range for f64");
    }
    return Ok_f64(v);
}
#define String_toFloat(...) String_toFloat(__VA_ARGS__, __BLZ_HERE)

// Render a float as the SHORTEST decimal that reads back as the same double.
// "%g" alone (6 significant digits) silently drops precision — 0.1234567 comes
// back 0.123457 — and "%.17g" is exact but ugly (0.95 -> 0.94999999999999996).
// Trying increasing precision and stopping at the first that round-trips gives
// both: 6.0 -> "6", 0.95 -> "0.95", 0.1234567 -> "0.1234567".
__BLZ_FN string String_fromFloat(Arena* a, f64 v, const char* where) {
    __BLZ_ARENA_IN(a, where);
    char tmp[64];
    int n = 0;
    if (isnan(v)) { n = snprintf(tmp, sizeof(tmp), "nan"); }
    else if (isinf(v)) { n = snprintf(tmp, sizeof(tmp), "%s", v < 0 ? "-inf" : "inf"); }
    else {
        for (int prec = 15; prec <= 17; prec++) {
            n = snprintf(tmp, sizeof(tmp), "%.*g", prec, v);
            if (strtod(tmp, NULL) == v) break;
        }
    }
    char* p = (char*)(arena_alloc_aligned)(a, n + 1, _Alignof(char), where);
    memcpy(p, tmp, (size_t)n + 1);
    return (string){ .data = BLZ_BYTES(p), .tlen = __BLZ_TLEN(n, __blitz_tag_at(p)) };
}
#define String_fromFloat(...) String_fromFloat(__VA_ARGS__, __BLZ_HERE)

// SIMD-accelerated substring search. Wraps glibc memmem() which uses
// two-way + SIMD memchr for short needles. Falls back to a scalar loop
// on non-GNU platforms (Windows). Returns -1 if not found; matches
// semantics of std/string.blz's pure-Blitz String_indexOf.
__BLZ_FN i64 String_indexOf(string haystack, string needle, const char* where) {
    __blitz_live_s(haystack, where);
    __blitz_live_s(needle, where);
    if (__BLZ_SLEN(needle) == 0) return 0;
    if (__BLZ_SLEN(haystack) < __BLZ_SLEN(needle)) return -1;
#if defined(__GLIBC__) || defined(__BIONIC__)
    void* p = memmem(haystack.data, (size_t)__BLZ_SLEN(haystack),
                     needle.data,   (size_t)__BLZ_SLEN(needle));
    if (p == NULL) return -1;
    return (i64)((char*)p - BLZ_CSTR(haystack.data));
#else
    // Portable fallback: scalar two-loop. Still uses memchr to skip to
    // candidate first-bytes, so much faster than per-byte compare.
    char first = needle.data[0];
    i64 limit = __BLZ_SLEN(haystack) - __BLZ_SLEN(needle);
    i64 i = 0;
    while (i <= limit) {
        void* hit = memchr(haystack.data + i, first, (size_t)(__BLZ_SLEN(haystack) - i));
        if (hit == NULL) return -1;
        i64 idx = (i64)((char*)hit - BLZ_CSTR(haystack.data));
        if (idx > limit) return -1;
        if (memcmp(BLZ_CSTR(haystack.data) + idx, BLZ_CSTR(needle.data), (size_t)__BLZ_SLEN(needle)) == 0) {
            return idx;
        }
        i = idx + 1;
    }
    return -1;
#endif
}
#define String_indexOf(...) String_indexOf(__VA_ARGS__, __BLZ_HERE)

__BLZ_STATE bool blitz_initialized __BLZ_INIT(false);
__BLZ_GLOBAL int ___blitz_argc;
__BLZ_GLOBAL char** ___blitz_argv;

__BLZ_FN void init_blitz(int argc, char** argv) { 
    if(!blitz_initialized) {
        ___blitz_argc = argc;
        ___blitz_argv = argv;
        srand((unsigned int)time(NULL));
        blitz_initialized = true;
    }
}

__BLZ_FN i64 OS_argCount() {
    return ___blitz_argc;
}

__BLZ_FN string OS_getArg(Arena* a, i64 index, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a call", where);
    if (index < 0 || index >= ___blitz_argc) return String_from("");
    return (__blitz_str_copy_c)(a, ___blitz_argv[index], where);
}
#define OS_getArg(...) OS_getArg(__VA_ARGS__, __BLZ_HERE)

// --- Standard Library: OS Environment ---
#define __BLZ_SYS_OS_getenv (__BLZ_SC_NONE)
__BLZ_FN string OS_getenv(Arena* a, string name, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a call", where);
    // getenv reads its name up to a NUL: it is given a copy that ends where
    // the text does. No variable's name holds a NUL, so such a name is unset.
    char small[256];
    char* c = __blitz_c_text(name, small, sizeof small, where);
    if (c == NULL) {
        if (errno == ENOMEM) __blitz_stopf("OS.getenv: malloc(%lld) failed", (long long)__BLZ_SLEN(name) + 1);
        return (string){ .data = BLZ_BYTES(""), .tlen = 0 };
    }
    const char* val = getenv(c);
    if (c != small) free(c);
    if (!val) return (string){ .data = BLZ_BYTES(""), .tlen = 0 };
    return (__blitz_str_copy_c)(a, val, where);
}
#define OS_getenv(...) OS_getenv(__VA_ARGS__, __BLZ_HERE)

// --- Standard Library: processors ---
// Those this process may run on, which a container or `taskset` makes fewer
// than the machine has; at least 1.
#define __BLZ_SYS_OS_cpuCount (__BLZ_SC_CPUS)
__BLZ_FN i64 OS_cpuCount(void) {
#if defined(_WIN32)
    DWORD_PTR mine = 0, all = 0;
    if (!GetProcessAffinityMask(GetCurrentProcess(), &mine, &all)) return 1;
    i64 n = 0;
    for (; mine != 0; mine &= mine - 1) n++;
    return n > 0 ? n : 1;
#elif defined(__linux__)
    // The kernel's own call: a mask of any size, where cpu_set_t stops at 1024.
    unsigned long mask[1024];
    const long got = syscall(__NR_sched_getaffinity, 0, sizeof mask, mask);
    if (got <= 0) return 1;
    i64 n = 0;
    for (size_t i = 0; i < (size_t)got / sizeof mask[0]; i++) n += __builtin_popcountl(mask[i]);
    return n > 0 ? n : 1;
#elif defined(_SC_NPROCESSORS_ONLN)
    const long n = sysconf(_SC_NPROCESSORS_ONLN);
    return n > 0 ? (i64)n : 1;
#else
    return 1;
#endif
}

// --- Standard Library: build identity ---
// What this binary was built from, as its driver stated it at LINK time:
// `blitz.sh rebuild` passes -DBLITZ_BUILD_ID="442.gf7d9bf48.dirty" (commits
// past the last release tag, the commit, whether the tree was dirty — read off
// git by tools/build_id.sh), and `blz --version` prints the language line plus
// it. It is a fact of the link and never of the source: a tree cannot contain
// its own hash, and the emitted C must be the same whoever builds it (the
// fixpoint gate, ci.yml's verified-tree reuse). A binary nobody named — a user
// program, a recovery seed, a release rebuilt from its output.c — answers
// empty, and the line alone names the build (#234).
#ifndef BLITZ_BUILD_ID
#define BLITZ_BUILD_ID ""
#endif
__BLZ_FN string OS_buildId(void) {
    return String_from(BLITZ_BUILD_ID);
}

// The leaf of std/io.blz's Path_canonical: the canonical absolute path, or ""
// with errno set when it cannot be resolved (realpath answers an absolute path,
// never an empty one, so "" is no path). Used by the parser's import cache: two
// spellings of ONE file — `std/io.blz` from the repo root and `../std/io.blz`
// from examples/ — are different text but the same file, and a textual cache
// parsed it twice, defining every declaration in it twice.
#define __BLZ_SYS_Path_rawCanonical (__BLZ_SC_PATH_RESOLVE)
#define __BLZ_FS_Path_rawCanonical (0ULL)
__BLZ_FN string Path_rawCanonical(Arena* a, string path, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a call", where);
    __blitz_live_s(path, where);
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return (string){ .data = BLZ_BYTES(""), .tlen = 0 };
    char buf[4096];
#ifdef BLZ_HAS_AT
    if (at.narrowed) {
        // Resolved beneath the grant's directory through no link first — the
        // check every other leaf makes — then canonicalised by realpath, which
        // opens nothing: what it may still see differently is a name, never a
        // file's contents (R73 §6, metadata).
        struct stat st;
        const int ok = __blitz_at_stat(&at, &st);
        __blitz_at_done(&at);
        if (ok != 0) return (string){ .data = BLZ_BYTES(""), .tlen = 0 };
        memcpy(at.buf, path.data, (size_t)__BLZ_SLEN(path));
        at.buf[__BLZ_SLEN(path)] = '\0';
        at.name = at.buf;
    }
#endif
    char* r = realpath(at.name, buf);
    if (!r) return (string){ .data = BLZ_BYTES(""), .tlen = 0 };
    return (__blitz_str_copy_c)(a, r, where);
}
#define Path_rawCanonical(...) Path_rawCanonical(__VA_ARGS__, __BLZ_HERE)

// --- Standard Library: File System ---
// The one stat(2) behind File_exists / File_isDir / File_isFile (std/io.blz,
// where the three are Blitz functions that turn BLZ_FILE_KIND_UNKNOWN into an
// Error carrying File_openFailure() and the path). "Absent" is what the
// kernel answers when it has DETERMINED there is no such entry: ENOENT (no
// entry of that name) and ENOTDIR (a component of the path is not a
// directory, so nothing can exist under it). Every other failure — EACCES on
// a parent, ENAMETOOLONG, ELOOP, EIO, EOVERFLOW — is the question left
// unanswered, with errno saying why.
// The values are std/io.blz's FILE_KIND_* constants; keep the two in step.
#define BLZ_FILE_KIND_UNKNOWN (-1)
#define BLZ_FILE_KIND_ABSENT  0
#define BLZ_FILE_KIND_DIR     1
#define BLZ_FILE_KIND_FILE    2
#define BLZ_FILE_KIND_OTHER   3
#define BLZ_FILE_KIND_PROGRAM 4   // a regular file that this process may execute
// May this process execute the file at `at`, whose mode is `mode`? The kernel's
// answer, for the user and the groups it runs as. Asked only of a file that
// somebody may execute, so the question costs a plain file nothing.
__BLZ_FN int __blitz_at_runs(const __blitz_at* at, mode_t mode) {
#ifdef _WIN32
    (void)at;
    return (mode & S_IEXEC) != 0;
#elif defined(BLZ_HAS_AT) && !defined(__wasi__)
    return (mode & 0111) != 0 && faccessat(at->narrowed ? at->fd : AT_FDCWD, at->name, X_OK, AT_EACCESS) == 0;
#else
    (void)at;
    return (mode & 0111) != 0;
#endif
}
#define __BLZ_SYS_File_rawKind (__BLZ_SC_FILE_STAT)
#define __BLZ_FS_File_rawKind (0ULL)
__BLZ_FN i64 File_rawKind(string path, const char* where) {
    __blitz_at at;
    struct stat st;
    int r = __blitz_leaf_path(path, &at, __BLZ_AT_LAST, where);
    if (r == 0) {
        r = __blitz_at_stat(&at, &st);
        if (r == 0 && S_ISREG(st.st_mode) && __blitz_at_runs(&at, st.st_mode)) r = 1;
        __blitz_at_done(&at);
        if (r == 1) return BLZ_FILE_KIND_PROGRAM;
    }
    if (r != 0) {
        // A refusal is the question left unanswered, never "absent".
        if (__blitz_leaf_why != NULL) return BLZ_FILE_KIND_UNKNOWN;
        if (errno == ENOENT || errno == ENOTDIR) return BLZ_FILE_KIND_ABSENT;
        return BLZ_FILE_KIND_UNKNOWN;
    }
    if (S_ISDIR(st.st_mode)) return BLZ_FILE_KIND_DIR;
    if (S_ISREG(st.st_mode)) return BLZ_FILE_KIND_FILE;
    return BLZ_FILE_KIND_OTHER;
}
#define File_rawKind(...) File_rawKind(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_File_remove (__BLZ_SC_FILE_CHANGE)
#define __BLZ_FS_File_remove (__BLZ_LL_REMOVE_FILE | __BLZ_LL_REMOVE_DIR)
__BLZ_FN Result_void File_remove(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return __blitz_fail(Result_void, __blitz_path_failure("remove", path, where));
    const int r = __blitz_at_remove(&at);
    __blitz_at_done(&at);
    if (r != 0) return __blitz_fail(Result_void, __blitz_leaf_failed("remove", path, __BLZ_FS_File_remove, where));
    return Ok_void();
}
#define File_remove(...) File_remove(__VA_ARGS__, __BLZ_HERE)

// File_size and File_mtime are Blitz functions over File_stat (std/io.blz),
// which is one over the File_rawStat leaf in preamble_user_ffi.h: their Error
// names the path and the OS's reason, which no C body here can build (L015).

// --- Standard Library: Directory iteration ---
// The leaf of std/os.blz's Dir_open, which turns its 0 into an Error carrying
// File_openFailure() and the path. The handle is a word of the handles' table, so the
// `Dir` value holding it crosses a channel like any integer; Dir_read and
// Dir_close take that struct, so they live in preamble_user_ffi.h.
#define __BLZ_SYS_Dir_rawOpen (__BLZ_SC_DIR_READ)
#define __BLZ_FS_Dir_rawOpen (__BLZ_LL_READ_DIR)
__BLZ_FN i64 Dir_rawOpen(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return 0;
    DIR* d = __blitz_at_opendir(&at);
    __blitz_at_done(&at);
    if (d == NULL && __blitz_leaf_why == NULL) (void)__blitz_contain_judge(path, __BLZ_FS_Dir_rawOpen, where);
    return __blitz_h_open(d);
}
#define Dir_rawOpen(...) Dir_rawOpen(__VA_ARGS__, __BLZ_HERE)

// The next entry name, copied into the caller's arena so the DIR* state stays
// opaque and the caller never sees libc's static buffer — the body of Dir_read
// (preamble_user_ffi.h). EOF is signalled as Error("EOF") like Stdin_readLine.
// Skips "." and ".." — every real-world caller wants that, and it is painful
// to strip on the Blitz side.
__BLZ_FN Result_string __blitz_dir_read(Arena* a, i64 word, const char* where) {
    DIR* d = (DIR*)__blitz_h_use(word, "Dir", where);
    if (!d) return __blitz_fail_as(Result_string, FsError_Other, "Invalid directory handle");
    for (;;) {
        errno = 0;
        struct dirent* e = readdir(d);
        if (!e) {
            if (errno != 0) return __blitz_fail(Result_string, __blitz_fs_failure(errno, "readdir failed"));
            return __blitz_fail_as(Result_string, StreamEnd_Reached, "EOF");
        }
        const char* n = e->d_name;
        if (n[0] == '.' && (n[1] == '\0' || (n[1] == '.' && n[2] == '\0'))) continue;
        return Ok_string(String_new(a, String_from(n)));
    }
}

// closedir fails only on a handle that is not open (EBADF) — the body of
// Dir_close (preamble_user_ffi.h).
__BLZ_FN Result_void __blitz_dir_close(i64 word, const char* where) {
    DIR* d = (DIR*)__blitz_h_close(word, "Dir", where);
    if (!d || closedir(d) != 0)
        return __blitz_fail_as(Result_void, FsError_Other, "cannot close the directory");
    return Ok_void();
}

// --- Standard Library: Directory creation ---
// `mkdir -p` semantics: every missing parent is created, and an already-existing
// directory is success rather than an error. One spelling instead of a
// create/createAll pair — the recursive idempotent form answers both questions,
// so a caller never has to know which one it wanted.
//
// The failures a caller can act on get distinct messages: the path already
// exists as a FILE (a name collision only the caller can resolve) and permission
// denial (a mount/ownership problem). Every other errno reports its own category
// rather than a generic "failed" — a mkdir that cannot resolve must diagnose.
#ifdef _WIN32
#include <direct.h>
#endif
__BLZ_FN int _blitz_mkdir_one(const char* p) {
#ifdef _WIN32
    return _mkdir(p);
#else
    return mkdir(p, 0777);   // umask trims this to 0755 in the usual setup
#endif
}

// Create ONE component, treating "already a directory" as success. Split out of
// the walk so parents and leaf take the identical error mapping — an
// intermediate EACCES is as fatal as a final one, and silently walking past it
// would report success for a tree that was never created.
// The Error of a component that could not be made: `cannot create directory
// '<path>': <strerror>`, naming the path the caller asked for. EEXIST is the
// path itself existing as something other than a directory, which is what the
// reason says; a file partway down the path is ENOTDIR, as the OS says of a
// path walked through a file.
__BLZ_FN Result_void _blitz_mkdir_failure(string path, int e, const char* where) {
    if (e == EEXIST) return __blitz_fail(Result_void, __blitz_io_refused("create directory", path, __BLZ_KIND_FsError_WrongType, "it exists and is not a directory", where));
    return __blitz_fail(Result_void, __blitz_lookup_failed("create directory", path, e, where));
}
__BLZ_FN Result_void _blitz_mkdir_component(const char* p, string path, int last, const char* where) {
    if (_blitz_mkdir_one(p) == 0) return Ok_void();
    int e = errno;
    if (e == EEXIST) {
        struct stat st;
        if (stat(p, &st) != 0) return __blitz_fail(Result_void, __blitz_lookup_failed("create directory", path, errno, where));
        if (S_ISDIR(st.st_mode)) return Ok_void();   // idempotent: already a directory
        if (!last) e = ENOTDIR;
    }
    return _blitz_mkdir_failure(path, e, where);
}

#ifdef BLZ_HAS_AT
// `mkdir -p` beneath a narrowing grant's directory: each component made
// relative to the one before and entered through no link (a link is the
// grant's refusal, __blitz_at_failed); a `..` goes back one, never above the
// directory (the leaf check refused that already). 0, or -1 with errno —
// EEXIST for a component that exists and is not a directory.
__BLZ_FN int _blitz_mkdir_beneath(__blitz_at* at) {
    const char* rel = at->name;
    size_t n = 1;
    for (const char* q = rel; *q != '\0'; q++) if (*q == '/') n++;
    int stack[n + 1];
    int top = 0;
    stack[0] = at->dfd;
    char comp[strlen(rel) + 1];
    const char* q = rel;
    int err = 0;
    while (*q != '\0') {
        while (*q == '/') q++;
        const char* e = q;
        while (*e != '\0' && *e != '/') e++;
        const size_t len = (size_t)(e - q);
        if (len == 0) break;
        if (len == 1 && q[0] == '.') { q = e; continue; }
        if (len == 2 && q[0] == '.' && q[1] == '.') {
            if (top == 0) { err = EXDEV; break; }
            close(stack[top--]);
            q = e;
            continue;
        }
        memcpy(comp, q, len);
        comp[len] = '\0';
        if (mkdirat(stack[top], comp, 0777) != 0 && errno != EEXIST) { err = errno; break; }
        const int fd = openat(stack[top], comp, __BLZ_DIR_OPEN | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) {
            err = errno;
            struct stat st;
            const char* more = e;
            while (*more == '/') more++;
            if (fstatat(stack[top], comp, &st, AT_SYMLINK_NOFOLLOW) == 0) err = S_ISLNK(st.st_mode) ? ELOOP : S_ISDIR(st.st_mode) ? err : *more != '\0' ? ENOTDIR : EEXIST;
            break;
        }
        stack[++top] = fd;
        q = e;
    }
    while (top > 0) close(stack[top--]);
    if (err == 0) return 0;
    errno = err;
    return __blitz_at_failed(at, 0);
}
#endif

#define __BLZ_SYS_Dir_create (__BLZ_SC_FILE_CHANGE | __BLZ_SC_FILE_STAT)
#define __BLZ_FS_Dir_create (__BLZ_LL_MAKE_DIR)
__BLZ_FN Result_void Dir_create(string path, const char* where) {
    if (__BLZ_SLEN(path) == 0) return __blitz_fail(Result_void, __blitz_lookup_failed("create directory", path, ENOENT, where));
    // A cap that DIAGNOSES rather than truncating (the leaf check's
    // ENAMETOOLONG): a silently-shortened path would create a different
    // directory than the one asked for.
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_WHOLE, where) != 0) {
        if (__blitz_leaf_why != NULL) return __blitz_fail(Result_void, __blitz_path_failure("create", path, where));
        return _blitz_mkdir_failure(path, errno, where);
    }
#ifdef BLZ_HAS_AT
    if (at.narrowed) {
        const int r = _blitz_mkdir_beneath(&at);
        const int e = errno;
        __blitz_at_done(&at);
        if (r == 0) return Ok_void();
        errno = e;
        if (__blitz_leaf_why != NULL || __blitz_contain_judge(path, __BLZ_FS_Dir_create, where)) return __blitz_fail(Result_void, __blitz_path_failure("create", path, where));
        return _blitz_mkdir_failure(path, e, where);
    }
#endif
    char* buf = at.buf;

    // Walk the separators, creating each prefix in turn. Starts at 1 so a
    // leading "/" is never a component of its own (mkdir("") always fails), and
    // runs through i == length so the leaf is created by the same code path.
    for (int64_t i = 1; i <= __BLZ_SLEN(path); i++) {
        char c = buf[i];
        if (c != '/' && c != '\\' && c != '\0') continue;
        buf[i] = '\0';
        // "a//b" yields an empty component and "C:" on Windows names a drive;
        // neither is a directory this can create.
        char prev = buf[i - 1];
        if (prev != '/' && prev != '\\' && prev != ':') {
            int last = 1;
            for (int64_t j = i + 1; j < __BLZ_SLEN(path); j++) if (buf[j] != '/' && buf[j] != '\\') { last = 0; break; }
            Result_void r = _blitz_mkdir_component(buf, path, last, where);
            if (!r.ok) {
                buf[i] = c;
                if (__blitz_contain_judge(path, __BLZ_FS_Dir_create, where)) return __blitz_fail(Result_void, __blitz_contain_denial("create", path, where));
                return r;
            }
        }
        buf[i] = c;
    }
    return Ok_void();
}
#define Dir_create(...) Dir_create(__VA_ARGS__, __BLZ_HERE)

// --- Standard Library: Time ---
// One function per clock and unit, and the name says which clock: the epoch
// ones read the wall clock (CLOCK_REALTIME, both of them, so the seconds are
// always the milliseconds divided down — time(2) may read a coarser clock that
// lags it), the monotonic one counts from an arbitrary origin (boot, on Linux)
// and is only meaningful as a difference.
#define __BLZ_SYS_Time_epochSeconds (__BLZ_SC_NONE)
__BLZ_FN i64 Time_epochSeconds() {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (i64)ts.tv_sec;
}

#define __BLZ_SYS_Time_epochMillis (__BLZ_SC_NONE)
__BLZ_FN i64 Time_epochMillis() {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (i64)ts.tv_sec * 1000 + (i64)(ts.tv_nsec / 1000000);
}

#define __BLZ_SYS_Time_monotonicMillis (__BLZ_SC_NONE)
__BLZ_FN i64 Time_monotonicMillis() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (i64)ts.tv_sec * 1000 + (i64)(ts.tv_nsec / 1000000);
}

// --- ISO-8601 timestamps ---------------------------------------------------
//
// Time_toISO and Time_fromISO are INVERSES: for every epoch this can represent,
// Time_fromISO(Time_toISO(a, t)) is t again, and for every string the parser
// accepts, re-emitting it reproduces the same 20 bytes. They are kept adjacent
// here and in std/io.blz so a change to one is written next to the other; the
// same reason JSON_appendEscaped and JSONParser_decodeString sit together.
//
// The representable domain is years 0000..9999 UTC — exactly what the fixed
// 20-byte layout "2026-08-09T20:38:00Z" can spell. Both directions REFUSE
// anything outside it rather than emitting a truncated year or accepting a
// string that would not round trip, which is what makes the inverse property
// total instead of approximate.
//
// There is deliberately no strftime-style Time_format(fmt, ...): a format
// string is a second way to spell every timestamp, it moves layout errors from
// compile time to run time, and a parser for the general case cannot stay the
// inverse of the emitter.
//
// Out of scope, and rejected rather than guessed at: leap seconds (POSIX epoch
// time does not have them, so a ":60" input names no instant) and non-UTC
// offsets (the trailing "Z" is literal — a "+05:00" input is refused, never
// silently shifted).

// Read exactly n decimal digits at p, or -1 when any byte is not one.
__BLZ_FN int _blitz_iso_digits(const unsigned char* p, int n) {
    int v = 0;
    for (int i = 0; i < n; i++) {
        unsigned char c = p[i];
        if (c < '0' || c > '9') return -1;
        v = v * 10 + (int)(c - '0');
    }
    return v;
}

// Portable UTC breakdown. gmtime (unlike localtime) consults no timezone.
__BLZ_FN int _blitz_gmtime(time_t t, struct tm* out) {
#ifdef _WIN32
    return gmtime_s(out, &t) == 0;
#else
    return gmtime_r(&t, out) != NULL;
#endif
}

__BLZ_FN Result_string Time_toISO(Arena* a, i64 epoch, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_arena_live(a, "a call", where);
    struct tm tmv;
    if (!_blitz_gmtime((time_t)epoch, &tmv))
        return __blitz_fail_as(Result_string, TimeError_OutOfRange, "Time_toISO: epoch outside the representable range");
    // The layout fixes the year at 4 digits, so a year outside 0000..9999 has
    // no spelling here. Refusing it is what keeps the pair inverse: "%04d" on
    // year 12345 would emit 21 bytes, which Time_fromISO then rejects — the
    // failure would surface at the parse step, blaming the wrong direction.
    int year = tmv.tm_year + 1900;
    if (year < 0 || year > 9999)
        return __blitz_fail_as(Result_string, TimeError_OutOfRange, "Time_toISO: year outside 0000-9999 has no ISO-8601 spelling");
    char buf[24];
    snprintf(buf, sizeof(buf), "%04d-%02d-%02dT%02d:%02d:%02dZ",
             year, tmv.tm_mon + 1, tmv.tm_mday, tmv.tm_hour, tmv.tm_min, tmv.tm_sec);
    return Ok_string(String_new(a, String_from(buf)));
}
#define Time_toISO(...) Time_toISO(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN Result_i64 Time_fromISO(string s, const char* where) {
    __blitz_live_s(s, where);
    if (__BLZ_SLEN(s) != 20)
        return __blitz_fail_as(Result_i64, TimeError_Malformed, "Time_fromISO: expected exactly 20 bytes, YYYY-MM-DDTHH:MM:SSZ");
    const unsigned char* p = s.data;
    if (p[4] != '-' || p[7] != '-' || p[10] != 'T' ||
        p[13] != ':' || p[16] != ':' || p[19] != 'Z')
        return __blitz_fail_as(Result_i64, TimeError_Malformed, "Time_fromISO: malformed separators, expected YYYY-MM-DDTHH:MM:SSZ");

    int year = _blitz_iso_digits(p,      4);
    int mon  = _blitz_iso_digits(p +  5, 2);
    int day  = _blitz_iso_digits(p +  8, 2);
    int hh   = _blitz_iso_digits(p + 11, 2);
    int mm   = _blitz_iso_digits(p + 14, 2);
    int ss   = _blitz_iso_digits(p + 17, 2);
    if (year < 0 || mon < 0 || day < 0 || hh < 0 || mm < 0 || ss < 0)
        return __blitz_fail_as(Result_i64, TimeError_Malformed, "Time_fromISO: non-digit where a digit was required");

    struct tm tmv;
    memset(&tmv, 0, sizeof(tmv));
    tmv.tm_year  = year - 1900;
    tmv.tm_mon   = mon - 1;
    tmv.tm_mday  = day;
    tmv.tm_hour  = hh;
    tmv.tm_min   = mm;
    tmv.tm_sec   = ss;
    tmv.tm_isdst = 0;

#ifdef _WIN32
    time_t t = _mkgmtime(&tmv);
#else
    // timegm is the UTC inverse of mktime. mktime would apply the LOCAL zone,
    // so the round trip would fail for everyone not running on UTC — and pass
    // in CI if CI happens to be UTC, which is the worst version of that bug.
    time_t t = timegm(&tmv);
#endif
    // -1 is a legitimate epoch (1969-12-31T23:59:59Z), so it cannot serve as
    // the error signal on its own. The field comparison below decides instead,
    // and it covers the genuine-failure case too: a -1 returned as failure
    // breaks down to that timestamp, which matches the input only if that IS
    // what the input said.

    // timegm NORMALIZES an impossible date rather than refusing it — 2026-02-31
    // comes back as 2026-03-03, and 2025-02-29 as 2025-03-01. Converting back
    // and comparing every field is what turns that plausible guess into a
    // diagnostic. It also rejects a ":60" leap second, which normalizes to the
    // next minute.
    struct tm chk;
    if (!_blitz_gmtime(t, &chk))
        return __blitz_fail_as(Result_i64, TimeError_OutOfRange, "Time_fromISO: timestamp outside the representable range");
    if (chk.tm_year + 1900 != year || chk.tm_mon + 1 != mon || chk.tm_mday != day ||
        chk.tm_hour != hh || chk.tm_min != mm || chk.tm_sec != ss)
        return __blitz_fail_as(Result_i64, TimeError_NoSuchDate, "Time_fromISO: that date does not exist");

    return Ok_i64((i64)t);
}
#define Time_fromISO(...) Time_fromISO(__VA_ARGS__, __BLZ_HERE)

// Helpers Nativos
__BLZ_STATE uint64_t _blitz_rng_state __BLZ_INIT(1);
#define __BLZ_SYS_Random_seed (__BLZ_SC_NONE)
__BLZ_FN void Random_seed() {
    _blitz_rng_state = (uint64_t)time(NULL) ^ 0xdeadbeefcafeULL;
    if (_blitz_rng_state == 0) _blitz_rng_state = 1;
}
// A WASI module's working directory (R73 §3.8). wasi-libc starts every
// module at `/` and resolves a relative path against it, so `data/x` and
// `/data/x` are one path — while a grant resolves a relative path against the
// directory the program was launched from, and an absolute one against the
// root, as the native kernel does. The driver hands the module the directories
// its grant needs under their absolute names (blitz.sh, blz_wasm_preopens) and
// names the launch directory in BLITZ_LAUNCH_DIR; entering it here, before the
// first line of the program, gives every relative path its native meaning. A
// host that names none leaves the module at `/`; one that names a directory
// the module cannot enter has misdescribed the launch, and the module stops
// rather than resolve the program's paths against the wrong directory.
// A native build has none of it. Codegen-internal: called by __blitz_start,
// named by no Blitz source.
#ifdef __wasi__
__BLZ_FN void __blitz_wasi_enter_launch_dir(void) {
    const char* dir = getenv("BLITZ_LAUNCH_DIR");
    if (dir == NULL || dir[0] == '\0') return;
    if (chdir(dir) != 0) __blitz_stopf("cannot enter the launch directory %s the host named: %s", dir, strerror(errno));
    // The request is the runtime's, not the program's: OS.getenv never sees it.
    unsetenv("BLITZ_LAUNCH_DIR");
}
#endif

// The program's startup, run first by the emitted `main` (and the test
// harness's): the runtime's own work, kept out of the author's `main` body so
// what that body calls is only what the author's `main` does.
__BLZ_FN void __blitz_start(int argc, char** argv) {
#ifdef __wasi__
    __blitz_wasi_enter_launch_dir();   // before anything resolves a relative path
#endif
    __BLITZ_TRACE_INIT();   // where the records go, before the first one (lib/preamble.h, "The trace writer")
    __blitz_mark_init(argc > 0 ? argv[0] : NULL);   // before a grant closes the filesystem ("The stop mark")
    atexit(__blitz_budget_at_exit);   // a growth-cap crossing no reset found is named as the process ends (R70 R3)
    __blitz_contain_report_init();   // before a grant closes the filesystem (lib/preamble.h, "Containment")
    init_blitz(argc, argv);
    Random_seed();
}
#define __BLZ_SYS_Random_float (__BLZ_SC_NONE)
__BLZ_FN f64 Random_float() {
    uint64_t x = _blitz_rng_state;
    x ^= x << 13; x ^= x >> 7; x ^= x << 17;
    _blitz_rng_state = x;
    return (double)(x >> 11) * (1.0 / (double)(1ULL << 53));
}
__BLZ_FN f64 sqrt_f64(f64 x) { return sqrt(x); }
__BLZ_FN f64 floor_f64(f64 x) { return floor(x); }
__BLZ_FN f64 ceil_f64(f64 x) { return ceil(x); }
__BLZ_FN f64 round_f64(f64 x) { return round(x); }
__BLZ_FN f64 trunc_f64(f64 x) { return trunc(x); }
__BLZ_FN f64 pow_f64(f64 base, f64 e) { return pow(base, e); }
__BLZ_FN f64 fmod_f64(f64 a, f64 b) { return fmod(a, b); }
__BLZ_FN f64 atan2_f64(f64 y, f64 x) { return atan2(y, x); }
__BLZ_FN f64 sin_f64(f64 x) { return sin(x); }
__BLZ_FN f64 cos_f64(f64 x) { return cos(x); }
__BLZ_FN f64 tan_f64(f64 x) { return tan(x); }
__BLZ_FN f64 exp_f64(f64 x) { return exp(x); }
__BLZ_FN f64 log_f64(f64 x) { return log(x); }
__BLZ_FN f64 log2_f64(f64 x) { return log2(x); }
// The f32 twins: libm's single-precision functions, so an f32 value never round-trips through double.
__BLZ_FN f32 sqrt_f32(f32 x) { return sqrtf(x); }
__BLZ_FN f32 floor_f32(f32 x) { return floorf(x); }
__BLZ_FN f32 ceil_f32(f32 x) { return ceilf(x); }
__BLZ_FN f32 round_f32(f32 x) { return roundf(x); }
__BLZ_FN f32 trunc_f32(f32 x) { return truncf(x); }
__BLZ_FN f32 pow_f32(f32 base, f32 e) { return powf(base, e); }
__BLZ_FN f32 fmod_f32(f32 a, f32 b) { return fmodf(a, b); }
__BLZ_FN f32 atan2_f32(f32 y, f32 x) { return atan2f(y, x); }
__BLZ_FN f32 sin_f32(f32 x) { return sinf(x); }
__BLZ_FN f32 cos_f32(f32 x) { return cosf(x); }
__BLZ_FN f32 tan_f32(f32 x) { return tanf(x); }
__BLZ_FN f32 exp_f32(f32 x) { return expf(x); }
__BLZ_FN f32 log_f32(f32 x) { return logf(x); }
__BLZ_FN f32 log2_f32(f32 x) { return log2f(x); }
// The fused multiply-add, asked for by name (std/math.blz): C's fma and fmaf are
// correctly rounded on every target, one instruction where it exists.
__BLZ_FN f64 fma_f64(f64 x, f64 y, f64 z) { return fma(x, y, z); }
__BLZ_FN f32 fma_f32(f32 x, f32 y, f32 z) { return fmaf(x, y, z); }
// The ONE way to narrow a float to an integer, and therefore a CHECKED one.
//
// It was `return (i64)x;`. C99 6.3.1.4 leaves that UNDEFINED when the integral
// part is not representable, and NaN has no integral part at all, so the bare
// cast answered with whatever the hardware left behind. That was tolerable only
// while the implicit narrowing existed beside it; now that the typechecker
// refuses the implicit form and points every author here, this is the whole
// escape hatch and it cannot be the unsafe one.
//
// The bounds are the exact powers of two either side of the range, deliberately:
// 9223372036854775807 is NOT representable as a double (it rounds UP to 2^63),
// so testing against i64 MAX would admit the single value that overflows. 2^63
// is exact, so `>= 2^63` rejects precisely. The low side needs no such care —
// -2^63 IS i64 MIN exactly, and is admitted.
__BLZ_FN Result_i64 toInt_f64(f64 x) {
    if (x != x) return __blitz_fail_as(Result_i64, NumberError_NotANumber, "not a number");
    if (x >= 9223372036854775808.0) return __blitz_fail_as(Result_i64, NumberError_OutOfRange, "out of range for i64");
    if (x < -9223372036854775808.0) return __blitz_fail_as(Result_i64, NumberError_OutOfRange, "out of range for i64");
    return Ok_i64((i64)x);
}
__BLZ_FN f64 toFloat_i64(i64 x) { return (f64)x; }

// Raw stdout byte writer — bypasses printf format parsing and strlen.
// stdout is fully buffered by libc when redirected to a pipe/file.
// A write to stdout reports its failure (R70 R2): fwrite's short
// count is the OS refusing (ENOSPC, EPIPE, EIO), and dropping it made a
// program whose output never landed byte-identical to one whose output did.
// The Error is a literal because an FFI builtin's error is static (L015);
// stdout has no path to name, and the stream holds errno for a caller that
// wants the reason.
#define __BLZ_SYS_Stdout_writeBytes (__BLZ_SC_NONE)
// `len` is the caller's word, as String_placed's is: only a negative one is
// known to be wrong, and it never reaches fwrite as a `size_t`.
__BLZ_FN Result_void Stdout_writeBytes(u8* data, i64 len, const char* where) {
    if (__builtin_expect(len < 0, 0)) __blitz_size_abort("Stdout.writeBytes takes a length", len, where);
#ifdef __BLZ_PTAGS
    data = __BLZ_PDW(data, "Stdout.writeBytes");
#endif
    if (fwrite(data, 1, (size_t)len, stdout) != (size_t)len)
        return __blitz_fail(Result_void, __blitz_fs_failure(errno, "cannot write to stdout"));
    return Ok_void();
}
#define Stdout_writeBytes(...) Stdout_writeBytes(__VA_ARGS__, __BLZ_HERE)
// The flush is where a fully buffered stdout's write failure surfaces: a
// program that printed into the buffer and could not flush it has lost that
// output, and this is the one place that can say so.
#define __BLZ_SYS_Stdout_flush (__BLZ_SC_NONE)
__BLZ_FN Result_void Stdout_flush() {
    if (fflush(stdout) != 0) return __blitz_fail(Result_void, __blitz_fs_failure(errno, "cannot flush stdout"));
    return Ok_void();
}
// Ignore SIGPIPE so writes to a dead pipe fail with EPIPE instead of killing
// the process. Transactional commands (graph patch) call this so their
// deferred lock cleanup runs even when the output consumer stops reading.
// Windows and WASI have no SIGPIPE; a write to a closed pipe already just fails there.
__BLZ_FN Result_void OS_ignoreSigpipe() {
#ifdef BLZ_HAS_SIGPIPE
    void (*was)(int);
    if ((was = signal(SIGPIPE, SIG_IGN)) == SIG_ERR)
        return __blitz_fail_as(Result_void, SystemError_Refused, "cannot ignore SIGPIPE");
#if defined(BLZ_HAS_PROCESSES) && !defined(_WIN32)
    if (was != SIG_IGN) __blitz_sigpipe_own = 1;
#endif
#endif
    return Ok_void();
}
#ifdef BLZ_HAS_PROCESSES
#ifndef _WIN32
// An interrupt after OS_catchInterrupt is noted, and wakes whoever waits in
// Process_rawEnded; one more before OS_interruptedBy has answered for it ends the
// program as if it had not been caught. Async-signal-safe: write, sigaction, raise.
__BLZ_FN void __blitz_interrupted(int sig) {
    const int e = errno;
    if (__atomic_exchange_n(&__blitz_interrupt_by, sig, __ATOMIC_SEQ_CST) != 0) { __blitz_signal_end(sig); return; }
    if (write(__blitz_interrupt_pipe[1], "", 1) < 0) {}
    errno = e;
}
#endif
#ifndef _WIN32
// OS_catchInterrupt could not do it: the next call tries again.
__BLZ_FN void __blitz_interrupt_undone(void) {
    close(__blitz_interrupt_pipe[0]);
    close(__blitz_interrupt_pipe[1]);
    __blitz_interrupt_pipe[0] = __blitz_interrupt_pipe[1] = -1;
}
#endif
// From here SIGINT, SIGTERM and SIGHUP no longer end the program at once. One
// the program was started ignoring (nohup's SIGHUP) stays ignored.
#define __BLZ_SYS_OS_catchInterrupt (__BLZ_SC_PROC)
__BLZ_FN Result_void OS_catchInterrupt(void) {
#ifdef _WIN32
    return __blitz_fail_as(Result_void, SystemError_Refused, "OS.catchInterrupt is not written for Windows yet");
#else
    if (__blitz_interrupt_pipe[0] >= 0) return Ok_void();
    if (__blitz_pipe(__blitz_interrupt_pipe) != 0) return __blitz_fail_as(Result_void, SystemError_Refused, "cannot catch an interrupt: no pipe for it");
    // The handler never waits: a program may answer its interrupts and wait for no
    // process, so nobody empties the pipe, and a full one wakes a waiter as well.
    if (fcntl(__blitz_interrupt_pipe[1], F_SETFL, O_NONBLOCK) != 0) { __blitz_interrupt_undone(); return __blitz_fail_as(Result_void, SystemError_Refused, "cannot catch an interrupt: its pipe can't be set not to wait"); }
    const int sigs[3] = { SIGINT, SIGTERM, SIGHUP };
    for (int i = 0; i < 3; i++) {
        struct sigaction sa;
        if (sigaction(sigs[i], NULL, &sa) != 0) { __blitz_interrupt_undone(); return __blitz_fail_as(Result_void, SystemError_Refused, "cannot catch an interrupt: its handler can't be read"); }
        if (sa.sa_handler == SIG_IGN) continue;
        memset(&sa, 0, sizeof sa);
        sa.sa_handler = __blitz_interrupted;
        sigemptyset(&sa.sa_mask);
        if (sigaction(sigs[i], &sa, NULL) != 0) { __blitz_interrupt_undone(); return __blitz_fail_as(Result_void, SystemError_Refused, "cannot catch an interrupt: its handler can't be set"); }
    }
    return Ok_void();
#endif
}
#endif // BLZ_HAS_PROCESSES
// The signal that asked the program to end since this last answered, or 0. The
// answer is given once: the next Process_rawEnded waits again, and the next
// signal is the first again.
// Where nothing can be caught (Windows, a WASI module) it is 0.
#define __BLZ_SYS_OS_interruptedBy (__BLZ_SC_NONE)
__BLZ_FN i64 OS_interruptedBy(void) {
#if defined(_WIN32) || !defined(BLZ_HAS_PROCESSES)
    return 0;
#else
    return __atomic_exchange_n(&__blitz_interrupt_by, 0, __ATOMIC_SEQ_CST);
#endif
}
// End the program by the signal @p signal, as if it had come and nothing had caught
// it. It comes back where that does not end a program: the signal's default is to be
// ignored, or to stop the program until it is continued, the C library keeps the
// signal to itself, or the platform has none (Windows, WASI). Raising a signal in
// oneself is what every process may (__blitz_sc_family), so it asks for no family.
#define __BLZ_SYS_OS_rawEndBySignal (__BLZ_SC_NONE)
__BLZ_FN void OS_rawEndBySignal(i64 signal) {
#if defined(_WIN32) || !defined(BLZ_HAS_PROCESSES)
    (void)signal;
#else
    // What was printed is owed, as at an exit(n).
    fflush(NULL);
    struct sigaction dfl;
    memset(&dfl, 0, sizeof dfl);
    dfl.sa_handler = SIG_DFL;
    sigemptyset(&dfl.sa_mask);
    // SIGKILL and SIGSTOP have their default always, and the call refuses them. For
    // any other it gave no default to, raising it would run what catches it instead.
    if (signal != SIGKILL && signal != SIGSTOP && sigaction((int)signal, &dfl, NULL) != 0) return;
    sigset_t one;
    sigemptyset(&one);
    (void)sigaddset(&one, (int)signal);
    (void)sigprocmask(SIG_UNBLOCK, &one, NULL);
    (void)raise((int)signal);
#endif
}
// Vectorized byte copy, the C leaf under std/'s Memcpy. GCC does not recognize
// the equivalent .blz loop as memcpy due to aliasing assumptions on struct
// fields; this wrapper bypasses.
// `len` is the caller's word; a negative one stops at the line of the program
// that called the std/ function this copy is made for (`Memcpy`,
// `bw.writeBytes`), never reaching memcpy as a `size_t`.
__BLZ_FN void Mem_rawCopy(u8* dst, u8* src, i64 len, const char* where) {
    if (__builtin_expect(len < 0, 0)) __blitz_size_abort("a byte copy takes a length", len, where);
#ifdef __BLZ_PTAGS
    dst = __BLZ_PDW(dst, "Mem.rawCopy");
#endif
#ifdef __BLZ_PTAGS
    src = __BLZ_PDW(src, "Mem.rawCopy");
#endif
    memcpy(dst, src, (size_t)len);
}
#define Mem_rawCopy(...) Mem_rawCopy(__VA_ARGS__, __BLZ_HERE)
// Its twin for a comparison: are the `len` bytes at `a` those at `b`? For the
// same reason: a .blz loop stays one load and one branch for each byte.
// Its name is one that no program can write (E_RESERVED_NAME): a name that a
// program could have for a function of its own would be refused there from now on.
__BLZ_FN bool __Mem_rawEqual(u8* a, u8* b, i64 len, const char* where) {
    if (__builtin_expect(len < 0, 0)) __blitz_size_abort("a byte comparison takes a length", len, where);
#ifdef __BLZ_PTAGS
    a = __BLZ_PDW(a, "Mem.rawEqual");
    b = __BLZ_PDW(b, "Mem.rawEqual");
#endif
    return memcmp(a, b, (size_t)len) == 0;
}
#define __Mem_rawEqual(...) __Mem_rawEqual(__VA_ARGS__, __BLZ_HERE)

// --- Standard Library: Crypto ---

// SHA-1 implementation (RFC 3174)
__BLZ_FN void _sha1_transform(uint32_t state[5], const uint8_t block[64]) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)block[i*4] << 24) | ((uint32_t)block[i*4+1] << 16)
              | ((uint32_t)block[i*4+2] << 8) | block[i*4+3];
    }
    for (int i = 16; i < 80; i++) {
        uint32_t t = w[i-3] ^ w[i-8] ^ w[i-14] ^ w[i-16];
        w[i] = (t << 1) | (t >> 31);
    }
    uint32_t a=state[0], b=state[1], c=state[2], d=state[3], e=state[4];
    for (int i = 0; i < 80; i++) {
        uint32_t f, k;
        if (i < 20)      { f = (b & c) | ((~b) & d); k = 0x5A827999; }
        else if (i < 40) { f = b ^ c ^ d;             k = 0x6ED9EBA1; }
        else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
        else              { f = b ^ c ^ d;             k = 0xCA62C1D6; }
        uint32_t tmp = ((a << 5) | (a >> 27)) + f + e + k + w[i];
        e = d; d = c; c = (b << 30) | (b >> 2); b = a; a = tmp;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d; state[4] += e;
}

__BLZ_FN string Crypto_sha1(Arena* arena, string input, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    __blitz_live_s(input, where);
    uint32_t state[5] = { 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0 };
    uint64_t total_bits = (uint64_t)__BLZ_SLEN(input) * 8;
    int64_t pos = 0;
    uint8_t block[64];
    // Process full blocks
    while (pos + 64 <= __BLZ_SLEN(input)) {
        memcpy(block, input.data + pos, 64);
        _sha1_transform(state, block);
        pos += 64;
    }
    // Final block with padding
    int remaining = (int)(__BLZ_SLEN(input) - pos);
    memset(block, 0, 64);
    if (remaining > 0) memcpy(block, input.data + pos, remaining);
    block[remaining] = 0x80;
    if (remaining >= 56) {
        _sha1_transform(state, block);
        memset(block, 0, 64);
    }
    for (int i = 0; i < 8; i++) block[63 - i] = (uint8_t)(total_bits >> (i * 8));
    _sha1_transform(state, block);
    // Output as 20-byte raw string
    char* out = (char*)(arena_alloc_aligned)(arena, 21, _Alignof(char), where);
    for (int i = 0; i < 5; i++) {
        out[i*4]   = (char)(state[i] >> 24);
        out[i*4+1] = (char)(state[i] >> 16);
        out[i*4+2] = (char)(state[i] >> 8);
        out[i*4+3] = (char)(state[i]);
    }
    out[20] = '\0';
    return (string){ .data = BLZ_BYTES(out), .tlen = __BLZ_TLEN(20, __blitz_tag_at(out)) };
}
#define Crypto_sha1(...) Crypto_sha1(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN string Crypto_sha1Hex(Arena* arena, string input, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    string raw = (Crypto_sha1)(arena, input, where);
    char* hex = (char*)(arena_alloc_aligned)(arena, 41, _Alignof(char), where);
    const char* hexchars = "0123456789abcdef";
    for (int i = 0; i < 20; i++) {
        uint8_t b = (uint8_t)raw.data[i];
        hex[i*2]   = hexchars[b >> 4];
        hex[i*2+1] = hexchars[b & 0x0F];
    }
    hex[40] = '\0';
    return (string){ .data = BLZ_BYTES(hex), .tlen = __BLZ_TLEN(40, __blitz_tag_at(hex)) };
}
#define Crypto_sha1Hex(...) Crypto_sha1Hex(__VA_ARGS__, __BLZ_HERE)

// SHA-256 implementation (FIPS 180-4). Used by `blitz install` to verify
// package tarballs against blitz.lock before anything touches the cache.
__BLZ_STATE const uint32_t _sha256_k[64] __BLZ_INIT({
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
});

#define _SHA256_ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))

__BLZ_FN void _sha256_transform(uint32_t state[8], const uint8_t block[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = ((uint32_t)block[i*4] << 24) | ((uint32_t)block[i*4+1] << 16)
              | ((uint32_t)block[i*4+2] << 8) | block[i*4+3];
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = _SHA256_ROR(w[i-15], 7) ^ _SHA256_ROR(w[i-15], 18) ^ (w[i-15] >> 3);
        uint32_t s1 = _SHA256_ROR(w[i-2], 17) ^ _SHA256_ROR(w[i-2], 19) ^ (w[i-2] >> 10);
        w[i] = w[i-16] + s0 + w[i-7] + s1;
    }
    uint32_t a=state[0], b=state[1], c=state[2], d=state[3];
    uint32_t e=state[4], f=state[5], g=state[6], h=state[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = _SHA256_ROR(e, 6) ^ _SHA256_ROR(e, 11) ^ _SHA256_ROR(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + _sha256_k[i] + w[i];
        uint32_t S0 = _SHA256_ROR(a, 2) ^ _SHA256_ROR(a, 13) ^ _SHA256_ROR(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
    state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

// The same compression, by the CPU's own SHA-256 instructions where it has them
// (x86-64's SHA extensions, arm64's FEAT_SHA256), decided at run time: a
// program is built for its architecture's baseline and runs on any of its CPUs.
// The portable _sha256_transform is what every other CPU and target runs, and
// what defines the answer.
//
// The loop is assembly, not intrinsics, for two reasons. <immintrin.h> and
// <arm_neon.h> declare thousands of names no Blitz program could then declare
// (T046, src/c_env.blz); and `blz run` compiles at -O0, where intrinsics keep
// every value in memory and run at a fifth of the speed.
#if defined(BLITZ_SHA256_PORTABLE)   // the portable one everywhere, for the test that compares the two
#elif defined(__x86_64__)
#define __BLZ_HAS_SHA256_CPU 1
__BLZ_FN int __blitz_sha256_cpu_asks(void) {
    uint32_t a = 0, b = 0, c = 0, d = 0;
    __asm__("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
    if (a < 7) return 0;                      // the highest leaf it answers
    a = 1; c = 0;
    __asm__("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
    if (!(c & (1u << 9))) return 0;           // SSSE3: pshufb, palignr
    a = 7; c = 0;
    __asm__("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
    return (b & (1u << 29)) != 0;             // SHA
}
// Four rounds with the message words in `m`. xmm1 is the state's A B E F and
// xmm2 its C D G H; two rounds leave each in the other's place, so four leave
// both where they were.
#define __BLZ_SHA256_4(i, m) \
    "movdqu " #i "*16(%[k]), %%xmm0\n\t" \
    "paddd " m ", %%xmm0\n\t" \
    "sha256rnds2 %%xmm0, %%xmm1, %%xmm2\n\t" \
    "pshufd $0x0e, %%xmm0, %%xmm0\n\t" \
    "sha256rnds2 %%xmm0, %%xmm2, %%xmm1\n\t"
// The next four message words, in place of the oldest: m0 the sixteen-back, m3 the newest.
#define __BLZ_SHA256_W(m0, m1, m2, m3) \
    "sha256msg1 " m1 ", " m0 "\n\t" \
    "movdqa " m3 ", %%xmm7\n\t" \
    "palignr $4, " m2 ", %%xmm7\n\t" \
    "paddd %%xmm7, " m0 "\n\t" \
    "sha256msg2 " m3 ", " m0 "\n\t"
#define __BLZ_SHA256_LOAD(i, m) \
    "movdqu " #i "*16(%[p]), " m "\n\t" \
    "pshufb %%xmm10, " m "\n\t"
#define __BLZ_SHA256_16(i0, i1, i2, i3) \
    __BLZ_SHA256_W("%%xmm3", "%%xmm4", "%%xmm5", "%%xmm6") __BLZ_SHA256_4(i0, "%%xmm3") \
    __BLZ_SHA256_W("%%xmm4", "%%xmm5", "%%xmm6", "%%xmm3") __BLZ_SHA256_4(i1, "%%xmm4") \
    __BLZ_SHA256_W("%%xmm5", "%%xmm6", "%%xmm3", "%%xmm4") __BLZ_SHA256_4(i2, "%%xmm5") \
    __BLZ_SHA256_W("%%xmm6", "%%xmm3", "%%xmm4", "%%xmm5") __BLZ_SHA256_4(i3, "%%xmm6")
__BLZ_FN void __blitz_sha256_cpu(uint32_t state[8], const uint8_t* p, int64_t blocks) {
    if (blocks <= 0) return;
    uint32_t s[8] = { state[5], state[4], state[1], state[0], state[7], state[6], state[3], state[2] };
    const uint8_t bswap[16] = { 3, 2, 1, 0, 7, 6, 5, 4, 11, 10, 9, 8, 15, 14, 13, 12 };
    __asm__ volatile(   // volatile: what it leaves is in memory, and its outputs go unread
        "movdqu (%[s]), %%xmm1\n\t"
        "movdqu 16(%[s]), %%xmm2\n\t"
        "movdqu (%[bswap]), %%xmm10\n\t"
        "1:\n\t"
        "movdqa %%xmm1, %%xmm8\n\t"
        "movdqa %%xmm2, %%xmm9\n\t"
        __BLZ_SHA256_LOAD(0, "%%xmm3") __BLZ_SHA256_4(0, "%%xmm3")
        __BLZ_SHA256_LOAD(1, "%%xmm4") __BLZ_SHA256_4(1, "%%xmm4")
        __BLZ_SHA256_LOAD(2, "%%xmm5") __BLZ_SHA256_4(2, "%%xmm5")
        __BLZ_SHA256_LOAD(3, "%%xmm6") __BLZ_SHA256_4(3, "%%xmm6")
        __BLZ_SHA256_16(4, 5, 6, 7)
        __BLZ_SHA256_16(8, 9, 10, 11)
        __BLZ_SHA256_16(12, 13, 14, 15)
        "paddd %%xmm8, %%xmm1\n\t"
        "paddd %%xmm9, %%xmm2\n\t"
        "addq $64, %[p]\n\t"
        "decq %[n]\n\t"
        "jnz 1b\n\t"
        "movdqu %%xmm1, (%[s])\n\t"
        "movdqu %%xmm2, 16(%[s])\n\t"
        : [p] "+&r"(p), [n] "+&r"(blocks)
        : [s] "r"(s), [k] "r"(_sha256_k), [bswap] "r"(bswap)
        : "memory", "cc", "xmm0", "xmm1", "xmm2", "xmm3", "xmm4", "xmm5", "xmm6", "xmm7", "xmm8", "xmm9", "xmm10");
    state[0] = s[3]; state[1] = s[2]; state[2] = s[7]; state[3] = s[6];
    state[4] = s[1]; state[5] = s[0]; state[6] = s[5]; state[7] = s[4];
}
#undef __BLZ_SHA256_4
#undef __BLZ_SHA256_W
#undef __BLZ_SHA256_LOAD
#undef __BLZ_SHA256_16
#elif defined(__aarch64__) && !defined(__AARCH64EB__) && (defined(__ARM_FEATURE_SHA2) || defined(__linux__))
#define __BLZ_HAS_SHA256_CPU 1
#ifdef __ARM_FEATURE_SHA2
__BLZ_FN int __blitz_sha256_cpu_asks(void) { return 1; }   // the baseline has them (every Apple arm64)
#else
unsigned long getauxval(unsigned long type);   // spelled here: <sys/auxv.h> brings every HWCAP_ name
__BLZ_FN int __blitz_sha256_cpu_asks(void) {
    return (getauxval(16) & (1ul << 6)) != 0;             // AT_HWCAP, HWCAP_SHA2
}
#endif
// Four rounds with the message words in v`m`: v2 is the state's A B C D, v3 its E F G H.
#define __BLZ_SHA256_4(m) \
    "ld1 {v16.4s}, [%[k]], #16\n\t" \
    "add v16.4s, v16.4s, v" #m ".4s\n\t" \
    "mov v17.16b, v2.16b\n\t" \
    "sha256h q2, q3, v16.4s\n\t" \
    "sha256h2 q3, q17, v16.4s\n\t"
#define __BLZ_SHA256_W4(m0, m1, m2, m3) \
    "sha256su0 v" #m0 ".4s, v" #m1 ".4s\n\t" \
    "sha256su1 v" #m0 ".4s, v" #m2 ".4s, v" #m3 ".4s\n\t" \
    __BLZ_SHA256_4(m0)
#define __BLZ_SHA256_16 \
    __BLZ_SHA256_W4(4, 5, 6, 7) __BLZ_SHA256_W4(5, 6, 7, 4) \
    __BLZ_SHA256_W4(6, 7, 4, 5) __BLZ_SHA256_W4(7, 4, 5, 6)
__BLZ_FN void __blitz_sha256_cpu(uint32_t state[8], const uint8_t* p, int64_t blocks) {
    if (blocks <= 0) return;
    const uint32_t* k = _sha256_k;
    __asm__ volatile(   // volatile: what it leaves is in memory, and its outputs go unread
        ".arch_extension sha2\n\t"               // the baseline's assembler refuses them otherwise
        "ld1 {v0.4s, v1.4s}, [%[s]]\n\t"
        "1:\n\t"
        "ld1 {v4.16b, v5.16b, v6.16b, v7.16b}, [%[p]], #64\n\t"
        "rev32 v4.16b, v4.16b\n\t"
        "rev32 v5.16b, v5.16b\n\t"
        "rev32 v6.16b, v6.16b\n\t"
        "rev32 v7.16b, v7.16b\n\t"
        "mov v2.16b, v0.16b\n\t"
        "mov v3.16b, v1.16b\n\t"
        __BLZ_SHA256_4(4) __BLZ_SHA256_4(5) __BLZ_SHA256_4(6) __BLZ_SHA256_4(7)
        __BLZ_SHA256_16 __BLZ_SHA256_16 __BLZ_SHA256_16
        "sub %[k], %[k], #256\n\t"
        "add v0.4s, v0.4s, v2.4s\n\t"
        "add v1.4s, v1.4s, v3.4s\n\t"
        "subs %[n], %[n], #1\n\t"
        "b.ne 1b\n\t"
        "st1 {v0.4s, v1.4s}, [%[s]]\n\t"
        : [p] "+&r"(p), [n] "+&r"(blocks), [k] "+&r"(k)
        : [s] "r"(state)
        : "memory", "cc", "v0", "v1", "v2", "v3", "v4", "v5", "v6", "v7", "v16", "v17");
}
#undef __BLZ_SHA256_4
#undef __BLZ_SHA256_W4
#undef __BLZ_SHA256_16
#endif

#ifdef __BLZ_HAS_SHA256_CPU
// Asked once per process: in a virtual machine a cpuid leaves for the
// hypervisor, which costs more than hashing a short string. 0 not asked, 1 no,
// 2 yes; two threads that ask at once write the same answer.
__BLZ_STATE int __blitz_sha256_cpu_known __BLZ_INIT(0);
#endif
__BLZ_FN void __blitz_sha256_blocks(uint32_t state[8], const uint8_t* p, int64_t blocks) {
#ifdef __BLZ_HAS_SHA256_CPU
    int known = __atomic_load_n(&__blitz_sha256_cpu_known, __ATOMIC_RELAXED);
    if (known == 0) {
        known = __blitz_sha256_cpu_asks() ? 2 : 1;
        __atomic_store_n(&__blitz_sha256_cpu_known, known, __ATOMIC_RELAXED);
    }
    if (known == 2) {
        __blitz_sha256_cpu(state, p, blocks);
        return;
    }
#endif
    for (; blocks > 0; blocks--, p += 64) _sha256_transform(state, p);
}

__BLZ_FN string Crypto_sha256Hex(Arena* arena, string input, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    __blitz_live_s(input, where);
    uint32_t state[8] = {
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    };
    uint64_t total_bits = (uint64_t)__BLZ_SLEN(input) * 8;
    const int64_t blocks = __BLZ_SLEN(input) / 64;
    const int remaining = (int)(__BLZ_SLEN(input) % 64);
    __blitz_sha256_blocks(state, (const uint8_t*)input.data, blocks);
    // What is left, the 0x80 that ends the message and its length in bits: one
    // block, or two when the length does not fit after the rest.
    uint8_t tail[128] = { 0 };
    if (remaining > 0) memcpy(tail, input.data + blocks * 64, remaining);
    tail[remaining] = 0x80;
    const int tail_blocks = remaining >= 56 ? 2 : 1;
    for (int i = 0; i < 8; i++) tail[tail_blocks * 64 - 1 - i] = (uint8_t)(total_bits >> (i * 8));
    __blitz_sha256_blocks(state, tail, tail_blocks);
    char* hex = (char*)(arena_alloc_aligned)(arena, 65, _Alignof(char), where);
    const char* hexchars = "0123456789abcdef";
    for (int i = 0; i < 8; i++) {
        for (int b = 0; b < 4; b++) {
            uint8_t byte = (uint8_t)(state[i] >> (24 - b * 8));
            hex[i*8 + b*2]     = hexchars[byte >> 4];
            hex[i*8 + b*2 + 1] = hexchars[byte & 0x0F];
        }
    }
    hex[64] = '\0';
    return (string){ .data = BLZ_BYTES(hex), .tlen = __BLZ_TLEN(64, __blitz_tag_at(hex)) };
}
#define Crypto_sha256Hex(...) Crypto_sha256Hex(__VA_ARGS__, __BLZ_HERE)

// Base64 (RFC 4648 §4) — hand-written against Blitz's arena/string ABI, not
// vendored. Stated because this is the one crypto-adjacent block here with no
// upstream, which is exactly the shape that invites a false report in an audit.
__BLZ_STATE const char _b64_table[] __BLZ_INIT("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/");

__BLZ_FN string Crypto_base64Encode(Arena* arena, string input, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    __blitz_live_s(input, where);
    int64_t out_len = ((__BLZ_SLEN(input) + 2) / 3) * 4;
    char* out = (char*)(arena_alloc_aligned)(arena, out_len + 1, _Alignof(char), where);
    int64_t j = 0;
    for (int64_t i = 0; i < __BLZ_SLEN(input); i += 3) {
        uint8_t b0 = (uint8_t)input.data[i];
        uint8_t b1 = (i + 1 < __BLZ_SLEN(input)) ? (uint8_t)input.data[i+1] : 0;
        uint8_t b2 = (i + 2 < __BLZ_SLEN(input)) ? (uint8_t)input.data[i+2] : 0;
        out[j++] = _b64_table[b0 >> 2];
        out[j++] = _b64_table[((b0 & 3) << 4) | (b1 >> 4)];
        out[j++] = (i + 1 < __BLZ_SLEN(input)) ? _b64_table[((b1 & 0x0F) << 2) | (b2 >> 6)] : '=';
        out[j++] = (i + 2 < __BLZ_SLEN(input)) ? _b64_table[b2 & 0x3F] : '=';
    }
    out[j] = '\0';
    return (string){ .data = BLZ_BYTES(out), .tlen = __BLZ_TLEN(j, __blitz_tag_at(out)) };
}
#define Crypto_base64Encode(...) Crypto_base64Encode(__VA_ARGS__, __BLZ_HERE)

__BLZ_FN int8_t _b64_decode_char(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

// Standard base64 (RFC 4648 §4), read strictly — one text per value:
//   - the length is a multiple of 4 (an unpadded "YQ" is refused);
//   - every byte is a digit of the alphabet, but for padding: `=` in the last
//     place of the last group, or in its last two ("YWI=", "YQ==");
//   - the bits of the last digit that no byte takes are 0 ("YR==" is refused:
//     "YQ==" is the one spelling of "a").
// Anything else is an Error, never a guess at what was meant.
__BLZ_FN Result_string Crypto_base64Decode(Arena* arena, string input, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    __blitz_arena_live(arena, "a call", where);
    __blitz_live_s(input, where);
    const int64_t len = __BLZ_SLEN(input);
    if (len % 4 != 0) return __blitz_fail_as(Result_string, CryptoError_Malformed, "Invalid base64 length");
    int64_t pad = 0;
    if (len > 0 && input.data[len - 1] == '=') pad = input.data[len - 2] == '=' ? 2 : 1;
    const int64_t out_len = (len / 4) * 3 - pad;
    char* out = (char*)(arena_alloc_aligned)(arena, out_len + 1, _Alignof(char), where);
    int64_t j = 0;
    for (int64_t i = 0; i < len; i += 4) {
        // The digits of this group: 4, or in the last one 4 less its padding.
        const int k = i + 4 == len ? 4 - (int)pad : 4;
        int8_t v[4] = { 0, 0, 0, 0 };
        for (int t = 0; t < k; t++) {
            v[t] = _b64_decode_char((char)input.data[i + t]);
            if (v[t] < 0 && input.data[i + t] == '=') return __blitz_fail_as(Result_string, CryptoError_Malformed, "Invalid base64 padding");
            if (v[t] < 0) return __blitz_fail_as(Result_string, CryptoError_Malformed, "Invalid base64 character");
        }
        out[j++] = (char)((v[0] << 2) | (v[1] >> 4));
        if (k >= 3) out[j++] = (char)(((v[1] & 0x0F) << 4) | (v[2] >> 2));
        else if ((v[1] & 0x0F) != 0) return __blitz_fail_as(Result_string, CryptoError_Malformed, "Invalid base64 padding");
        if (k == 4) out[j++] = (char)(((v[2] & 3) << 6) | v[3]);
        else if (k == 3 && (v[2] & 3) != 0) return __blitz_fail_as(Result_string, CryptoError_Malformed, "Invalid base64 padding");
    }
    out[j] = '\0';
    string result_str = (string){ .data = BLZ_BYTES(out), .tlen = __BLZ_TLEN(j, __blitz_tag_at(out)) };
    return Ok_string(result_str);
}
#define Crypto_base64Decode(...) Crypto_base64Decode(__VA_ARGS__, __BLZ_HERE)

// Random bytes from the operating system's CSPRNG — the source for anything an
// adversary must not predict (a key seed, a token, a nonce), where Random_float
// is a clock-seeded xorshift. Each platform's own interface, never /dev/urandom
// by path: a path is an `fs` reach a grant would have to admit, and it fails
// in a chroot. getrandom(2) is in every contained process's syscall set
// already (__blitz_sc_family), so the leaf asks no family of its own.
#if defined(_WIN32)
#include <bcrypt.h>
#pragma comment(lib, "bcrypt.lib")
#elif defined(__linux__) && !defined(__wasi__)
#include <sys/random.h>
#endif

// Fills `buf` with `n` bytes; NULL on success, else the OS's reason.
__BLZ_FN const char* __blitz_os_random_fill(unsigned char* buf, size_t n) {
#if defined(_WIN32)
    while (n > 0) {
        ULONG chunk = n > 0x7fffffffUL ? 0x7fffffffUL : (ULONG)n;
        if (!BCRYPT_SUCCESS(BCryptGenRandom(NULL, buf, chunk, BCRYPT_USE_SYSTEM_PREFERRED_RNG)))
            return "BCryptGenRandom failed";
        buf += chunk; n -= chunk;
    }
    return NULL;
#elif defined(__wasi__)
    while (n > 0) {   // getentropy takes at most 256 bytes per call
        size_t chunk = n > 256 ? 256 : n;
        if (getentropy(buf, chunk) != 0) return strerror(errno);
        buf += chunk; n -= chunk;
    }
    return NULL;
#elif defined(__linux__)
    while (n > 0) {   // a read past 256 bytes may return short, or be interrupted
        ssize_t got = getrandom(buf, n, 0);
        if (got < 0) {
            if (errno == EINTR) continue;
            return strerror(errno);
        }
        buf += got; n -= (size_t)got;
    }
    return NULL;
#else
    arc4random_buf(buf, n);   // macOS and the BSDs: cannot fail
    return NULL;
#endif
}

// `the operating system gave no random bytes: <why>`. Held for the life of the
// process, as every leaf's Error is (L015); where even that allocation fails,
// the reason alone.
__BLZ_FN __blitz_failure __blitz_os_random_failure(const char* why) {   // error-text: held for the life of the process
    static const char lead[] = "the operating system gave no random bytes: ";
    const size_t n = sizeof(lead) - 1 + strlen(why);
    char* s = (char*)malloc(n + 1);
    if (s == NULL) return (__blitz_failure){ __BLZ_KIND_SystemError_Refused, String_from(why) };
    snprintf(s, n + 1, "%s%s", lead, why);
    return (__blitz_failure){ __BLZ_KIND_SystemError_Refused, (string){ .data = BLZ_BYTES(s), .tlen = __BLZ_TLEN(n, 0) } };
}

// The leaf of Crypto_randomBytes / Crypto_randomHex (std/crypto.blz), which
// carry the `require n >= 0` an FFI declaration cannot. `hex` spells each byte
// as two lowercase hex digits, the form Crypto_ed25519_* take a seed in.
#define __BLZ_SYS_Crypto_os_random (__BLZ_SC_NONE)
__BLZ_FN Result_string Crypto_os_random(Arena* arena, int64_t n, bool hex, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    __blitz_arena_live(arena, "a call", where);
    if (n < 0 || (hex && n > (INT64_MAX - 1) / 2))
        return __blitz_fail_as(Result_string, SystemError_Refused, "Crypto_os_random: no string holds that many bytes");
    const int64_t len = hex ? 2 * n : n;
    unsigned char* out = (unsigned char*)(arena_alloc_aligned)(arena, len + 1, _Alignof(char), where);
    unsigned char* raw = hex ? out + n : out;   // the raw bytes, in the half the digits overwrite last
    const char* why = __blitz_os_random_fill(raw, (size_t)n);
    if (why != NULL) return __blitz_fail(Result_string, __blitz_os_random_failure(why));
    if (hex) {
        const char* digits = "0123456789abcdef";
        for (int64_t i = 0; i < n; i++) {   // front to back: digit pair i ends at 2i+1 < n+i+1, past no unread byte
            const unsigned char b = raw[i];
            out[2 * i]     = (unsigned char)digits[b >> 4];
            out[2 * i + 1] = (unsigned char)digits[b & 0x0F];
        }
    }
    out[len] = '\0';
    return Ok_string(((string){ .data = out, .tlen = __BLZ_TLEN(len, __blitz_tag_at(out)) }));
}
#define Crypto_os_random(...) Crypto_os_random(__VA_ARGS__, __BLZ_HERE)

// Vendored Ed25519 (publish-only, N.5) — kept in its own file. Included here,
// after Arena/string/arena_alloc are defined, since its FFI wrappers use them.
#include <preamble_crypto_ed25519.h>

// --- Standard Library: Net — TCP Sockets (the `net` effect) ---
#ifdef BLZ_HAS_SOCKETS
#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#pragma comment(lib, "ws2_32.lib")
typedef SOCKET blitz_socket_t;  // blitz:public
#define BLITZ_INVALID_SOCKET INVALID_SOCKET
__BLZ_STATE bool _blitz_wsa_init __BLZ_INIT(false);
__BLZ_FN void _blitz_wsa_ensure() {
    if (!_blitz_wsa_init) { WSADATA d; WSAStartup(MAKEWORD(2,2), &d); _blitz_wsa_init = true; }
}
#else
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <netdb.h>
typedef int blitz_socket_t;
#define BLITZ_INVALID_SOCKET (-1)
__BLZ_FN void _blitz_wsa_ensure() {}
#endif

// What the socket call that just failed left, and the kind it is. Winsock has
// numbers of its own, and tells them apart from errno's.
#ifdef _WIN32
#define __BLZ_NET_ERRNO() WSAGetLastError()
#define __BLZ_NET_E(name) WSA##name
#else
#define __BLZ_NET_ERRNO() errno
#define __BLZ_NET_E(name) name
#endif
__BLZ_FN int __blitz_net_kind(int e) {
#if !defined(_WIN32) && EAGAIN != EWOULDBLOCK
    if (e == EAGAIN) return __BLZ_KIND_NetError_WouldBlock;
#endif
#ifdef EPIPE
    if (e == EPIPE) return __BLZ_KIND_NetError_Closed;
#endif
#ifdef EPERM
    if (e == EPERM) return __BLZ_KIND_NetError_Denied;
#endif
    switch (e) {
        case __BLZ_NET_E(ECONNREFUSED): return __BLZ_KIND_NetError_Refused;
        case __BLZ_NET_E(ENETUNREACH):
        case __BLZ_NET_E(EHOSTUNREACH):
        case __BLZ_NET_E(ETIMEDOUT): return __BLZ_KIND_NetError_Unreachable;
        case __BLZ_NET_E(EADDRINUSE): return __BLZ_KIND_NetError_AddressInUse;
        case __BLZ_NET_E(EACCES): return __BLZ_KIND_NetError_Denied;
        case __BLZ_NET_E(EWOULDBLOCK):
        case __BLZ_NET_E(EINPROGRESS): return __BLZ_KIND_NetError_WouldBlock;
        case __BLZ_NET_E(ECONNRESET):
        case __BLZ_NET_E(ECONNABORTED): return __BLZ_KIND_NetError_Closed;
        default: return __BLZ_KIND_NetError_Other;
    }
}
// What the resolver's answer @r means, asked before anything else sets errno.
// It has numbers of its own, which a platform may give two names: a chain of
// comparisons, not a switch.
__BLZ_FN int __blitz_resolver_kind(int r, int e) {
    (void)e;
    if (r == EAI_NONAME) return __BLZ_KIND_NetError_HostNotFound;
#ifdef EAI_NODATA
    if (r == EAI_NODATA) return __BLZ_KIND_NetError_HostNotFound;       // the name is there, and has no address
#endif
#ifdef EAI_ADDRFAMILY
    if (r == EAI_ADDRFAMILY) return __BLZ_KIND_NetError_HostNotFound;   // none of the family asked for
#endif
    if (r == EAI_AGAIN) return __BLZ_KIND_NetError_Unreachable;         // no name server answered: ask again
#ifdef EAI_SYSTEM
    if (r == EAI_SYSTEM) return __blitz_net_kind(e);
#endif
    return __BLZ_KIND_NetError_Other;
}
// The failure of a socket's call: its kind, and a literal for its text.
// EVIDENCE(errors-c-fail): errno chooses the kind
#define __blitz_net_failure(e, s) ((__blitz_failure){ .kind = (uint16_t)__blitz_net_kind(e), .text = String_lit(s) })
#define __blitz_net_failed(R, s) __blitz_fail(R, __blitz_net_failure(__BLZ_NET_ERRNO(), s))

// The leaf check of a host (`@host`): its exact bytes, NUL-terminated, in
// `buf` (`cap` bytes) — a host holding a NUL is refused as a path is — judged
// against every `host(...)` grant on the call path AS THE LEAF USES IT. A name
// handed to the resolver (__BLZ_HOST_NAME, Net_connect) is judged as written:
// the grant names the host, never the address a name server answers. A local
// address a socket is bound to (__BLZ_HOST_BIND, Net_bind) is judged as the
// address bound, in dotted quads — `""` and `0.0.0.0` both bind every
// interface and are both `0.0.0.0`, `127.1` is `127.0.0.1` — so a spelling
// cannot bind an address its grant does not name, nor be refused one it does.
// A spelling that names no address is judged as written (the bind then fails).
// 0 admitted; -1 refused, its reason recorded (__blitz_leaf_failure), or too
// long for `buf` (ENAMETOOLONG).
#define __BLZ_HOST_NAME 0
#define __BLZ_HOST_BIND 1
__BLZ_FN int __blitz_leaf_host(string host, char* buf, size_t cap, int use, const char* where) {
    __blitz_live_s(host, where);
    __blitz_leaf_why = NULL;
    const int64_t len = __BLZ_SLEN(host) > 0 && host.data != NULL ? __BLZ_SLEN(host) : 0;
    buf[0] = '\0';
    if (len > 0 && memchr(host.data, 0, (size_t)len) != NULL)
        return __blitz_leaf_refuse("the host holds a NUL byte, where a system call would stop reading it", __BLZ_CAUSE_VALUE, EINVAL);
    if (len >= (int64_t)cap) { errno = ENAMETOOLONG; return -1; }
    if (len > 0) memcpy(buf, host.data, (size_t)len);
    buf[len] = '\0';
    const char* v = buf;
    char quad[16];
    if (use == __BLZ_HOST_BIND) {
        uint32_t a = 0;   // host order
        int named = 1;
        if (buf[0] != '\0' && strcmp(buf, "0.0.0.0") != 0) {
            const uint32_t n = (uint32_t)inet_addr(buf);
            named = n != (uint32_t)INADDR_NONE || strcmp(buf, "255.255.255.255") == 0;
            a = ntohl(n);
        }
        if (named) {
            snprintf(quad, sizeof quad, "%u.%u.%u.%u", (a >> 24) & 255u, (a >> 16) & 255u, (a >> 8) & 255u, a & 255u);
            v = quad;
        }
    }
    const size_t vl = strlen(v);
    for (const __blitz_grant_node* n = *__blitz_grants_top(); n != NULL; n = n->next) {
        const __blitz_grant_table* t = n->table;
        int has = 0;
        int ok = 0;
        for (int i = 0; i < t->n && !ok; i++) {
            if (strcmp(t->kinds[i], "host") != 0) continue;
            has = 1;
            ok = __blitz_glob_match(t->patterns[i], (int64_t)strlen(t->patterns[i]), (const unsigned char*)v, (int64_t)vl);
        }
        if (has && !ok) return __blitz_leaf_refuse(__blitz_leaf_reason(t, __BLZ_WHY_HOST), __BLZ_CAUSE_GRANT, EACCES);
    }
    return 0;
}

// The system's socket that the number @sock names. A number outside what the
// platform's type holds is none, and every call says so of the invalid one: cut to
// the type, it would be another socket, open in this program.
__BLZ_FN blitz_socket_t __blitz_sock(i64 sock) {
    const blitz_socket_t s = (blitz_socket_t)sock;
    return sock >= 0 && (i64)s == sock ? s : BLITZ_INVALID_SOCKET;
}

// How many connections may wait, in the type `listen` takes: the system lowers what
// is more than it allows, and a count cut to an `int` could come out as none.
__BLZ_FN int __blitz_backlog(i64 n) {
    return n > INT32_MAX ? INT32_MAX : n < 0 ? 0 : (int)n;
}

// A send to a peer that has gone is an Error, and never the SIGPIPE that ends the
// program: said with each send (POSIX), or of the socket (SO_NOSIGPIPE, macOS).
// Windows has no such signal.
#ifdef _WIN32
#define __BLZ_SEND_FLAGS 0
#elif defined(MSG_NOSIGNAL)
#define __BLZ_SEND_FLAGS MSG_NOSIGNAL
#elif defined(SO_NOSIGPIPE)
#define __BLZ_SEND_FLAGS 0
#else
#error "this platform has no way named here to send without SIGPIPE"
#endif

#define __BLZ_SYS_Net_socket (__BLZ_SC_NET)
__BLZ_FN Result_i64 Net_socket() {
    _blitz_wsa_ensure();
    blitz_socket_t s = socket(AF_INET, SOCK_STREAM, 0);
    if (s == BLITZ_INVALID_SOCKET) return __blitz_net_failed(Result_i64, "Failed to create socket");
    return Ok_i64((i64)s);
}

#define __BLZ_SYS_Net_bind (__BLZ_SC_NET)
__BLZ_FN Result_void Net_bind(i64 sock, string host, i64 port, const char* where) {
    char h[1024];
    if (__blitz_leaf_host(host, h, sizeof h, __BLZ_HOST_BIND, where) != 0) return __blitz_fail(Result_void, __blitz_leaf_failure("bind", host, "Bind failed", where));
    // A port is 16 bits (0 asks the system for one): a larger number cut to
    // them would bind another port than the one asked for, as Net_connect says.
    if (port < 0 || port > 65535) return __blitz_fail_as(Result_void, NetError_InvalidAddress, "Bind failed: port out of range");
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    if (h[0] == '\0' || strcmp(h, "0.0.0.0") == 0) {
        addr.sin_addr.s_addr = INADDR_ANY;
    } else {
        addr.sin_addr.s_addr = inet_addr(h);
        // What names no address gives this one, which bind takes: the socket
        // was then bound to the broadcast address, and nobody told.
        if (addr.sin_addr.s_addr == INADDR_NONE && strcmp(h, "255.255.255.255") != 0)
            return __blitz_fail_as(Result_void, NetError_InvalidAddress, "Bind failed");
    }
    int opt = 1;
    setsockopt(__blitz_sock(sock), SOL_SOCKET, SO_REUSEADDR, (const char*)&opt, sizeof(opt));
    if (bind(__blitz_sock(sock), (struct sockaddr*)&addr, sizeof(addr)) < 0) {
        // An address that none of this machine's interfaces has, or that is none.
        if (__BLZ_NET_ERRNO() == __BLZ_NET_E(EADDRNOTAVAIL)) return __blitz_fail_as(Result_void, NetError_InvalidAddress, "Bind failed");
        return __blitz_net_failed(Result_void, "Bind failed");
    }
    return Ok_void();
}
#define Net_bind(...) Net_bind(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Net_connect (__BLZ_SC_NET | __BLZ_SC_NET_RESOLVE)
__BLZ_FN Result_i64 Net_connect(string host, i64 port, const char* where) {
    _blitz_wsa_ensure();
    if (port < 1 || port > 65535) return __blitz_fail_as(Result_i64, NetError_InvalidAddress, "Connect failed: port out of range");
    char h[1024];
    if (__blitz_leaf_host(host, h, sizeof h, __BLZ_HOST_NAME, where) != 0) return __blitz_fail(Result_i64, __blitz_leaf_failure("connect", host, "Connect failed: cannot resolve host", where));
    char portbuf[8];
    snprintf(portbuf, sizeof(portbuf), "%d", (int)port);
    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo* res = NULL;
    const int found = getaddrinfo(h, portbuf, &hints, &res);
    if (found != 0) {
        const int e = errno;
        const char* why = gai_strerror(found);
#ifdef EAI_SYSTEM
        if (found == EAI_SYSTEM) why = strerror(e);
#endif
        return __blitz_fail(Result_i64, __blitz_io_refused("resolve host", host, __blitz_resolver_kind(found, e), why, where));
    }
    blitz_socket_t s = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if (s == BLITZ_INVALID_SOCKET) {
        const int e = __BLZ_NET_ERRNO();
        freeaddrinfo(res);
        return __blitz_fail(Result_i64, __blitz_net_failure(e, "Failed to create socket"));
    }
    int rc = connect(s, res->ai_addr, (int)res->ai_addrlen);
    const int e = __BLZ_NET_ERRNO();   // before the close, which has an errno of its own
    freeaddrinfo(res);
    if (rc < 0) {
#ifdef _WIN32
        closesocket(s);
#else
        close(s);
#endif
        return __blitz_fail(Result_i64, __blitz_net_failure(e, "Connect failed"));
    }
    return Ok_i64((i64)s);
}
#define Net_connect(...) Net_connect(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Net_localPort (__BLZ_SC_NET)
__BLZ_FN Result_i64 Net_localPort(i64 sock) {
    struct sockaddr_in addr;
    socklen_t len = sizeof(addr);
    if (getsockname(__blitz_sock(sock), (struct sockaddr*)&addr, &len) < 0) {
        return __blitz_net_failed(Result_i64, "Local port query failed");
    }
    return Ok_i64((i64)ntohs(addr.sin_port));
}

#define __BLZ_SYS_Net_listen (__BLZ_SC_NET)
__BLZ_FN Result_void Net_listen(i64 sock, i64 backlog) {
    if (listen(__blitz_sock(sock), __blitz_backlog(backlog)) < 0) {
        return __blitz_net_failed(Result_void, "Listen failed");
    }
    return Ok_void();
}

#define __BLZ_SYS_Net_accept (__BLZ_SC_NET)
__BLZ_FN Result_i64 Net_accept(i64 sock) {
    struct sockaddr_in client;
    socklen_t len = sizeof(client);
    blitz_socket_t cs = accept(__blitz_sock(sock), (struct sockaddr*)&client, &len);
    if (cs == BLITZ_INVALID_SOCKET) return __blitz_net_failed(Result_i64, "Accept failed");
    return Ok_i64((i64)cs);
}

// The length a socket call is handed: the count itself, in the type the
// platform's call takes. A cast to `int` of a count past INT_MAX is negative,
// and a negative `int` is the largest `size_t`: the call would then read or
// write past the bytes it was given. (Winsock takes an `int`: the most it
// holds; a send or a recv may always move fewer bytes than asked.)
#ifdef _WIN32
#define __BLZ_SOCK_LEN(n) ((int)((n) > (int64_t)INT32_MAX ? (int64_t)INT32_MAX : (n)))
#else
#define __BLZ_SOCK_LEN(n) ((size_t)(n))
#endif
#define __BLZ_SYS_Net_send (__BLZ_SC_NET)
__BLZ_FN Result_i64 Net_send(i64 sock, string data, const char* where) {
    __blitz_live_s(data, where);
    const blitz_socket_t s = __blitz_sock(sock);
#ifdef SO_NOSIGPIPE
    // Asked at each send, whoever made the socket: that costs a call, and holds for
    // one that was accepted or handed over too. It fails with EINVAL on a socket whose
    // peer has gone, where the send itself is what is to say so: not made, it would
    // raise the signal.
    const int on = 1;
    if (setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) != 0) {
        if (errno == EINVAL) errno = EPIPE;
        return __blitz_net_failed(Result_i64, "Send failed");
    }
#endif
    int64_t sent = send(s, data.data, __BLZ_SOCK_LEN(__BLZ_SLEN(data)), __BLZ_SEND_FLAGS);
    if (sent < 0) return __blitz_net_failed(Result_i64, "Send failed");
    return Ok_i64(sent);
}
#define Net_send(...) Net_send(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Net_recv (__BLZ_SC_NET)
// Net_recv and Net_peek: up to `buf_size` bytes into `buf_size + 1` allocated.
// A size below 0 stops at the call's line: `buf_size + 1` of -1 is an
// allocation of 0 bytes, and the size as recv's length the largest there is.
__BLZ_FN Result_string __blitz_net_recv(Arena* arena, i64 sock, i64 buf_size, int flags, const char* what, const char* where) {
    if (__builtin_expect(buf_size < 0, 0)) __blitz_size_abort(what, buf_size, where);
    if (buf_size == INT64_MAX) __blitz_alloc_limit_stop(buf_size);   // no `buf_size + 1`
    char* buf = (char*)(arena_alloc_aligned)(arena, buf_size + 1, _Alignof(char), where);
#ifdef _WIN32
    // Winsock can't be told not to wait for one call: ask whether it is a
    // connection, and read nothing.
    struct sockaddr_in peer;
    int peer_len = sizeof(peer);
    int64_t n = buf_size > 0 ? recv(__blitz_sock(sock), buf, __BLZ_SOCK_LEN(buf_size), flags)
                             : getpeername(__blitz_sock(sock), (struct sockaddr*)&peer, &peer_len);
#else
    // Asked for no bytes, recv waits as for one: here it must not, and that
    // none are there yet is no failure of a call that wants none.
    int64_t n = recv(__blitz_sock(sock), buf, __BLZ_SOCK_LEN(buf_size), buf_size > 0 ? flags : flags | MSG_DONTWAIT);
    if (n < 0 && buf_size == 0 && __blitz_net_kind(errno) == __BLZ_KIND_NetError_WouldBlock) n = 0;
#endif
    if (n < 0) return __blitz_net_failed(Result_string, "Recv failed");
    // 0 bytes are the stream's end only as the answer to a question for some.
    if (n == 0 && buf_size > 0) return __blitz_fail_as(Result_string, StreamEnd_Reached, "Connection closed");
    buf[n] = '\0';
    string result_str = (string){ .data = BLZ_BYTES(buf), .tlen = __BLZ_TLEN(n, __blitz_tag_at(buf)) };
    return Ok_string(result_str);
}
__BLZ_FN Result_string Net_recv(Arena* arena, i64 sock, i64 buf_size, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    return __blitz_net_recv(arena, sock, buf_size, 0, "Net.recv takes a size", where);
}
#define Net_recv(...) Net_recv(__VA_ARGS__, __BLZ_HERE)

// Look at up to buf_size bytes WITHOUT consuming them: the next Net_recv or
// Net_peek sees the same bytes again. Blocks like Net_recv until there is at
// least one byte. This is what lets a framing reader take exactly one frame off
// a stream and leave the next one where it was.
#define __BLZ_SYS_Net_peek (__BLZ_SC_NET)
__BLZ_FN Result_string Net_peek(Arena* arena, i64 sock, i64 buf_size, const char* where) {
    __BLZ_ARENA_IN(arena, where);
    return __blitz_net_recv(arena, sock, buf_size, MSG_PEEK, "Net.peek takes a size", where);
}
#define Net_peek(...) Net_peek(__VA_ARGS__, __BLZ_HERE)

#define __BLZ_SYS_Net_close (__BLZ_SC_NET)
__BLZ_FN Result_void Net_close(i64 sock) {
#ifdef _WIN32
    if (closesocket(__blitz_sock(sock)) != 0) return __blitz_net_failed(Result_void, "Close failed");
#else
    // A close that a signal broke off has let go of the socket all the same.
    if (close(__blitz_sock(sock)) != 0 && errno != EINTR) return __blitz_net_failed(Result_void, "Close failed");
#endif
    return Ok_void();
}

#define __BLZ_SYS_Net_setNonblocking (__BLZ_SC_NET)
__BLZ_FN Result_void Net_setNonblocking(i64 sock) {
#ifdef _WIN32
    u_long mode = 1;
    if (ioctlsocket(__blitz_sock(sock), FIONBIO, &mode) != 0) return __blitz_net_failed(Result_void, "Failed to set non-blocking");
#else
    int flags = fcntl(__blitz_sock(sock), F_GETFL, 0);
    if (fcntl(__blitz_sock(sock), F_SETFL, flags | O_NONBLOCK) < 0) return __blitz_net_failed(Result_void, "Failed to set non-blocking");
#endif
    return Ok_void();
}
#endif // BLZ_HAS_SOCKETS

// --- Global Structs & Enums ---
// Enum: TokenType

#ifdef BLITZ_DANGLE_SCAN
// The dangling-pointer scan, continued: last in the file, so that these rename
// only the program's own calls. Each says which function frees the arena —
// what the report names, beside the line that made it (Arena.site).
__BLZ_FN void __blitz_dangle_destroy(Arena* a, const char* fn, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_dangle_site_fn = __blitz_said_fn(fn);
    __blitz_dangle_site_op = "destroy";
    (Arena_destroy)(a, where);
}
__BLZ_FN void __blitz_dangle_reset(Arena* a, const char* fn, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_dangle_site_fn = __blitz_said_fn(fn);
    __blitz_dangle_site_op = "reset";
    (Arena_reset)(a, where);
}
// A free written `unkept(...)` is the same free, filed under its own site too.
// A destroy so written also retires the arena's HANDLE — the address of the
// `Arena` itself, which is what a `*Arena` holds — and the memory of every
// arena still live is read for it at once, at this free (__blitz_dangle_handle):
// the word answers for the memory a callee allocated through the arena, and a
// keep of that memory may carry the arena's handle beside it (a container's own
// `arena`), so the scan has to see a kept handle too.
__BLZ_FN void __blitz_dangle_destroy_unkept(Arena* a, const char* at, const char* fn, const char* where) {
    __BLZ_ARENA_IN(a, where);
    if (a != NULL) __blitz_arena_live(a, "a destroy", where);
    const char* made = (a != NULL && a->first_chunk != NULL) ? __blitz_dangle_maker_of(a->first_chunk) : "(unknown)";
    __blitz_dangle_site_word = at;
    __blitz_dangle_destroy(a, fn, where);
    if (a != NULL) __blitz_dangle_handle((uintptr_t)a, made, at, __blitz_said_fn(fn));
}
__BLZ_FN void __blitz_dangle_reset_unkept(Arena* a, const char* at, const char* fn, const char* where) {
    __BLZ_ARENA_IN(a, where);
    __blitz_dangle_site_word = at;
    __blitz_dangle_reset(a, fn, where);
}
#undef Arena_destroy
#undef Arena_reset
#undef __blitz_arena_destroy_unkept
#undef __blitz_arena_reset_unkept
#define Arena_destroy(a) __blitz_dangle_destroy((a), __func__, __BLZ_HERE)
#define Arena_reset(a) __blitz_dangle_reset((a), __func__, __BLZ_HERE)
#define __blitz_arena_destroy_unkept(a, at) __blitz_dangle_destroy_unkept((a), (at), __func__, __BLZ_HERE)
#define __blitz_arena_reset_unkept(a, at) __blitz_dangle_reset_unkept((a), (at), __func__, __BLZ_HERE)
#endif // BLITZ_DANGLE_SCAN

#endif // BLITZ_PREAMBLE_H
