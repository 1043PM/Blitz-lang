// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
// lib/preamble_user_ffi.h — FFI bodies that return `Result<UserStruct>`.
//
// This header is included by every Blitz output.c AFTER user struct typedefs
// and their Result_<T> / Ok_<T> / Error_<T> macros have been emitted.
// Each function below that needs a type of the program's stands behind its own
// name, `__BLZ_CALLS_<name>`, which the program's C defines for the ones it calls
// (CodeGen_say_called in src/codegen.blz, read off the declaration in std/). So the
// types are there, and a program that doesn't call it pays nothing. C with no
// `__BLZ_CALLS` in it says nothing of its calls: a compiler from before wrote it,
// and what one of those builds against this lib/ is the compiler, which has them all.
//
// To add a new FFI returning `Result<UserStruct>`:
//   1. Declare `struct Foo` in a stdlib `.blz` module (e.g. std/io.blz).
//   2. Declare `fn Foo_make(...) -> Result<Foo> performs <effect>` next to it.
//   3. Add `Foo_make` to the codegen FFI allowlist
//      (`CodeGen_is_ffi_builtin` in src/codegen.blz).
//   4. Write the C body below inside `#if defined(__BLZ_CALLS_Foo_make) || !defined(__BLZ_CALLS)`
//      (tools/lint_user_ffi.py holds each function here to its own name).

#ifndef BLITZ_PREAMBLE_USER_FFI_H
#define BLITZ_PREAMBLE_USER_FFI_H

// --- File_rawStat: single-syscall stat() metadata ---
// The leaf of std/io.blz's File_stat, a Blitz function that reads errno
// straight after this returned and builds `cannot stat '<path>': <why>` in the
// caller's arena: an FFI builtin's Error is one literal (L015), so this one
// only says THAT the stat failed, and its kind is nobody's to read. File_size and the path
// predicates are the narrow questions over the same stat.
#if defined(__BLZ_CALLS_File_rawStat) || !defined(__BLZ_CALLS)
#define __BLZ_SYS_File_rawStat (__BLZ_SC_FILE_STAT)
#define __BLZ_FS_File_rawStat (0ULL)
static inline Result_FileStat File_rawStat(string path, const char* where) {
    __blitz_at at;
    if (__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) return __blitz_fail_as(Result_FileStat, FsError_Other, "cannot stat the path");
#ifdef _WIN32
    // The CRT's st_mode is not who may open the file: lib/preamble.h's
    // __blitz_win_stat reads every field from one handle, mode from the DACL.
    __blitz_win_st ws;
    const int wr = __blitz_win_stat(at.name, &ws);
    __blitz_at_done(&at);
    if (wr != 0) return __blitz_fail_as(Result_FileStat, FsError_Other, "cannot stat the path");
    FileStat fs = {
        .size = ws.size, .mtimeNs = ws.mtimeNs, .ctimeNs = ws.ctimeNs,
        .isDir = ws.isDir ? true : false, .isFile = ws.isFile ? true : false,
        .mode = ws.mode, .dev = ws.dev, .ino = ws.ino,
        .owner = -1   // a SID, which is no number
    };
    return Ok_FileStat(fs);
#else
    struct stat st;
    const int r = __blitz_at_stat(&at, &st);
    __blitz_at_done(&at);
    if (r != 0) {
        return __blitz_fail_as(Result_FileStat, FsError_Other, "cannot stat the path");
    }
#ifdef __APPLE__
    const struct timespec m = st.st_mtimespec, c = st.st_ctimespec;
#else
    const struct timespec m = st.st_mtim, c = st.st_ctim;
#endif
    FileStat fs = {
        .size  = (i64)st.st_size,
        .mtimeNs = (i64)m.tv_sec * 1000000000 + (i64)m.tv_nsec,
        .ctimeNs = (i64)c.tv_sec * 1000000000 + (i64)c.tv_nsec,
        .isDir  = S_ISDIR(st.st_mode) ? true : false,
        .isFile = S_ISREG(st.st_mode) ? true : false,
        .mode    = (i64)(st.st_mode & 07777),
        .dev     = (i64)st.st_dev,
        .ino     = (i64)st.st_ino,
        .owner   = (i64)st.st_uid
    };
    return Ok_FileStat(fs);
#endif
}
#define File_rawStat(...) File_rawStat(__VA_ARGS__, __BLZ_HERE)
#endif

// --- Why the call that just failed did ---
// What errno, or the refusal a leaf recorded, says of a file, a folder or a
// program: the reason, and through @kind which member of std/io.blz's FsError it
// is; @of_path says whether the call was given a path (__blitz_path_kind).
// One call gives both, since taking the reason forgets it. The text is
// strerror's, which has static storage (or the C library's own per-thread buffer
// for an errno it does not know), or the grant's: never arena memory, and the
// caller copies it into its Error at once.
#if defined(__BLZ_CALLS_File_openFailure) || !defined(__BLZ_CALLS)
static inline string File_openFailure(FsError* kind, bool of_path) {
    const int e = errno;
    const char* why = __blitz_leaf_reason_taken();
    const int k = why != NULL ? __blitz_fs_refused_kind() : of_path ? __blitz_path_kind(e) : __blitz_fs_kind(e);
    if (why == NULL) why = strerror(e);
    *kind = (FsError)(k - __BLZ_KIND_FsError_NotFound);
    return (string){ .data = BLZ_BYTES(why), .tlen = __BLZ_TLEN(strlen(why), 0) };
}
#endif

// --- File: writing to and closing an open file ---
// std/io.blz declares `struct File { fd: i64 }`; the i64 is the word its
// open leaf returned (lib/preamble.h, "Handles"). These two take the struct, so they
// live here, after its typedef.
// The leaf of std/io.blz's File_writeStr: how many bytes the stream took. A
// short count with errno still 0 would read "Success" in the Error, so it
// says EIO — fwrite need not set errno itself.
#if defined(__BLZ_CALLS_File_rawWriteStr) || !defined(__BLZ_CALLS)
#define __BLZ_SYS_File_rawWriteStr (__BLZ_SC_NONE)
static inline i64 File_rawWriteStr(File file, string data, const char* where) {
    __blitz_live_s(data, where);
    FILE* f = (FILE*)__blitz_h_use(file.fd, "File", where);
    if (!f) { errno = EBADF; return 0; }
    errno = 0;
    size_t n = fwrite(data.data, 1, (size_t)__BLZ_SLEN(data), f);
    if ((i64)n < __BLZ_SLEN(data) && errno == 0) errno = EIO;
    return (i64)n;
}
#define File_rawWriteStr(...) File_rawWriteStr(__VA_ARGS__, __BLZ_HERE)
#endif

// fclose flushes what the stream still buffers and releases the descriptor;
// either half can be refused (ENOSPC, EIO), and that refusal is the last
// report a written file can make (R70 R2). The Error is a literal
// because an FFI builtin's error is static (L015), and a File carries no path.
#if defined(__BLZ_CALLS_File_close) || !defined(__BLZ_CALLS)
#define __BLZ_SYS_File_close (__BLZ_SC_NONE)
static inline Result_void File_close(File file, const char* where) {
    FILE* f = (FILE*)__blitz_h_close(file.fd, "File", where);
    if (!f) return __blitz_fail_as(Result_void, FsError_Other, "cannot close the file");
    errno = 0;
    if (fclose(f) != 0) return __blitz_fail(Result_void, __blitz_fs_failure(errno, "cannot close the file"));
    return Ok_void();
}
#define File_close(...) File_close(__VA_ARGS__, __BLZ_HERE)
#endif

// --- Dir: reading and closing an open directory ---
// std/os.blz declares `struct Dir { handle: i64 }`, the word Dir_rawOpen
// returned.
#if defined(__BLZ_CALLS_Dir_read) || !defined(__BLZ_CALLS)
#define __BLZ_SYS_Dir_read (__BLZ_SC_DIR_READ)
static inline Result_string Dir_read(Arena* a, Dir dir, const char* where) {
    __BLZ_ARENA_IN(a, where);
    return __blitz_dir_read(a, dir.handle, where);
}
#define Dir_read(...) Dir_read(__VA_ARGS__, __BLZ_HERE)
#endif

#if defined(__BLZ_CALLS_Dir_close) || !defined(__BLZ_CALLS)
#define __BLZ_SYS_Dir_close (__BLZ_SC_NONE)
static inline Result_void Dir_close(Dir dir, const char* where) {
    return __blitz_dir_close(dir.handle, where);
}
#define Dir_close(...) Dir_close(__VA_ARGS__, __BLZ_HERE)
#endif

// --- Stdin_isEOF: Result<bool> (R70 D7, #165 D4) ---
// The end of input is Ok(true); a read that failed instead (ferror) is
// neither the end nor more to come, and answering false for it made a
// reader's loop spin forever on a broken stream. It lives here, after the
// program's Result typedefs, for the Result_bool it returns.
#define __BLZ_SYS_Stdin_isEOF (__BLZ_SC_NONE)
static inline Result_bool Stdin_isEOF() {
    if (feof(stdin) != 0) return Ok_bool(true);
    if (ferror(stdin) != 0) return __blitz_fail_as(Result_bool, FsError_Other, "cannot read stdin: the last read failed");
    return Ok_bool(false);
}

#endif // BLITZ_PREAMBLE_USER_FFI_H
