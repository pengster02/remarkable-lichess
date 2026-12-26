// Test tool: makes the backend's saves fail as a read-only or full tablet
// would (docs/DEVELOPER_HANDOFF.md, rounds 202 to 205). Preloaded into the
// backend, it fails the creation of the backend's temporary sibling files
// (".remarkable-lichess-*.tmp", which every atomic save writes first) and
// the removal of the saved sign-in file, "token", with EROFS, or with the
// errno in EROFS_ERRNO (28 plays a full disk). It does so only under the
// directory in EROFS_DIR and only while the file named in EROFS_SWITCH
// exists, so a run can turn the fault on and off. Nothing else is touched.
//
//   gcc -shared -fPIC -o write-fault.so scripts/write-fault-shim.c -ldl
//
// AppLoad passes the backend most of its environment but not LD_PRELOAD, so
// in the emulator put a wrapper in place of backend/entry, with the real
// binary beside it:
//
//   #!/bin/sh
//   LD_PRELOAD=/path/to/write-fault.so exec /path/to/backend/entry.real "$@"
//
// and set EROFS_DIR (the backend's config folder) and EROFS_SWITCH for
// appload, which passes them on.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/stat.h>

static int fault_errno(void) { const char *e = getenv("EROFS_ERRNO"); return e ? atoi(e) : EROFS; }

static int faulting(const char *path, int temp) {
    const char *dir = getenv("EROFS_DIR"), *sw = getenv("EROFS_SWITCH");
    if (!dir || !sw || !path) return 0;
    if (strncmp(path, dir, strlen(dir)) != 0) return 0;
    if (access(sw, F_OK) != 0) return 0;
    const char *base = strrchr(path, '/'); base = base ? base + 1 : path;
    if (temp) return strncmp(base, ".remarkable-lichess-", 20) == 0;
    return strcmp(base, "token") == 0;
}

#define OPENER(name) \
int name(const char *path, int flags, ...) { \
    static int (*real)(const char *, int, ...); \
    if (!real) real = dlsym(RTLD_NEXT, #name); \
    mode_t mode = 0; \
    if (flags & (O_CREAT | O_TMPFILE)) { va_list ap; va_start(ap, flags); mode = va_arg(ap, int); va_end(ap); } \
    if ((flags & O_CREAT) && faulting(path, 1)) { errno = fault_errno(); return -1; } \
    return real(path, flags, mode); \
}
OPENER(open)
OPENER(open64)

#define OPENATER(name) \
int name(int fd, const char *path, int flags, ...) { \
    static int (*real)(int, const char *, int, ...); \
    if (!real) real = dlsym(RTLD_NEXT, #name); \
    mode_t mode = 0; \
    if (flags & (O_CREAT | O_TMPFILE)) { va_list ap; va_start(ap, flags); mode = va_arg(ap, int); va_end(ap); } \
    if ((flags & O_CREAT) && faulting(path, 1)) { errno = fault_errno(); return -1; } \
    return real(fd, path, flags, mode); \
}
OPENATER(openat)
OPENATER(openat64)

int unlink(const char *path) {
    static int (*real)(const char *);
    if (!real) real = dlsym(RTLD_NEXT, "unlink");
    if (faulting(path, 0)) { errno = fault_errno(); return -1; }
    return real(path);
}
int unlinkat(int fd, const char *path, int flags) {
    static int (*real)(int, const char *, int);
    if (!real) real = dlsym(RTLD_NEXT, "unlinkat");
    if (faulting(path, 0)) { errno = fault_errno(); return -1; }
    return real(fd, path, flags);
}
