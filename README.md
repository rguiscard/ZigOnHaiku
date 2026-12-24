# Zig on Haiku OS

This is an attempt to build zig compiler on Haiku with `zig-bootstrap`.

## Concept

Everything needs to build zig is in the `zig-bootstrap`, including the matching LLVM with patches.
The steps in the `build.sh` includes:

1. build host llvm
2. build host zig
3. build target zlib
4. build target zstd
5. build target llvm
6. build target zig

This is designed to allow cross-compiling zig for target platform from the host one.
If you plan to compile the zig for Haiku on Haiku OS, only step 1 and 2 are required.
To cross-compile zig, please read [README_CC.md](README_CC.md) instead.
It is an example of compiling Haiku zig on Mac. Most of issues are finding the right path to headers and libraries.

[1] https://codeberg.org/ziglang/zig-bootstrap

## Build

### Get `zig-bootstrap`

```
$ git clone --depth 1 --branch 0.17.x https://codeberg.org/ziglang/zig-bootstrap.git
$ git log
commit b806c06f81cd9597fe72cf4a1bbc2f00359f2fa9 (grafted, HEAD -> 0.17.x, tag: 0.17.1, origin/0.17.x)
Author: Alex Rønne Petersen <alex@alexrp.com>
Date:   Mon Nov 2 17:50:18 2026 +0100

    Release 0.17.1
```

A modified `build.sh` is provided as `build-haiku.sh`.
It divides the whole process into steps and we only need step 1 and 2 here.
You need to copy it to `zig-bootstrap/`.

### Build LLVM

```
$ cd zig-bootstrap
$ ./build-haiku.sh x86_64-haiku baseline 1
```

If you run it in Haiku OS in qemu, it will take 8-10 hours.
Everything should work without any modification.

### Build Zig

```
$ ./build-haiku.sh x86_64-haiku baseline 2
```

It will build zig1 and zig2 straight, then fail by not finding `libstdc++`.
Haiku provides `libstdc++.so` as dynamic library, not static one.
So we need to modify `zig-bootstrap/zig/build.zig` to use it as dynamic library.

```
    .haiku => {
//    try addCxxKnownPath(b, cfg, exe, b.fmt("libstdc++.{s}", .{lib_suffix}), null, need_cpp_includes);
    try addCxxKnownPath(b, cfg, exe, b.fmt("libstdc++.{s}", .{target.dynamicLibSuffix()[1..]}), null, need_cpp_includes);
            },
``` 

It used to core dump at making language reference.
Therefore, in this `build-haiku.sh`, the generation of document is disabled.

```
  -DZIG_EXTRA_BUILD_ARGS="-Dno-langref" \
```

These are the two places to modify and it will work.
The output is at `zig-bootstrap/out/build-zig-host/stage3/`
You can move it somewhere and set the `PATH` to the `zig` exectuable.

You can also check it to see what libraries it uses.

```
$ readelf -d bin/zig
Dynamic section at offset 0xedb0c48 contains 28 entries:
  Tag        Type                         Name/Value
 0x000000000000001d (RUNPATH)            Library runpath: [/boot/home/ZigOnHaiku/zig-bootstrap/out/host/lib]
 0x0000000000000001 (NEEDED)             Shared library: [libbsd.so]
 0x0000000000000001 (NEEDED)             Shared library: [libz.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libstdc++.so.6]
 0x0000000000000001 (NEEDED)             Shared library: [libroot.so]
 0x0000000000000001 (NEEDED)             Shared library: [libnetwork.so]
```

It shows only the libraries of Haiku OS are used.

## Patches

There are some bugs need to be fixed.

### Missing MIN and TIME in termios.h

```
# lib/std/c.zig
    .haiku => enum {
        INTR,
        QUIT,
        ERASE,
        KILL,
        EOF,
        EOL,
        EOL2,
        SWTCH,
        START,
        STOP,
        SUSP,
        pub const MIN: @This() = .EOF; // <--- Add this and below
        pub const TIME: @This() = .EOL;
    },
```

### Add Haiku support to libcxx

Edit `lib/zig/libcxx/include/__config` and add `__HAIKU__`

```
// Thread API
// clang-format off
#  if _LIBCPP_HAS_THREADS &&                                                                                           \
      !_LIBCPP_HAS_THREAD_API_PTHREAD &&                                                                               \
      !_LIBCPP_HAS_THREAD_API_WIN32 &&                                                                                 \
      !_LIBCPP_HAS_THREAD_API_EXTERNAL

#    if defined(__FreeBSD__) ||                                                                                        \
        defined(__wasi__) ||                                                                                           \
        defined(__NetBSD__) ||                                                                                         \
        defined(__OpenBSD__) ||                                                                                        \
        defined(__NuttX__) ||                                                                                          \
        defined(__linux__) ||                                                                                          \
        defined(__GNU__) ||                                                                                            \
        defined(__APPLE__) ||                                                                                          \
        defined(__MVS__) ||                                                                                            \
        defined(_AIX) ||                                                                                               \
        defined(__HAIKU__) || \  # <--- add this
        defined(__EMSCRIPTEN__)
```

```
#  if defined(__BIONIC__) || defined(__NuttX__) || defined(__Fuchsia__) || defined(__wasi__) ||                        \
      _LIBCPP_HAS_MUSL_LIBC || defined(__OpenBSD__) || defined(__LLVM_LIBC__) \
        defined(__HAIKU__) <--- add this
#    define _LIBCPP_PROVIDES_DEFAULT_RUNE_TABLE
#  endif
```

Edit `lib/zig/libcxx/include/__locale_dir/locale_base_api.h`

```
// TODO: This is a temporary definition to bridge between the old way we defined the locale base API
//       (by providing global non-reserved names) and the new API. As we move individual platforms
//       towards the new way of defining the locale base API, this should disappear since each platform
//       will define those directly.
#    if defined(__MVS__)
#      include <__locale_dir/locale_base_api/ibm.h>
#    elif defined(__OpenBSD__) || defined(__HAIKU__) <--- add this
#      include <__locale_dir/locale_base_api/openbsd.h>
#    endif
```

### Fix for `zig build test`

```
+++ lib/zig/std/Io/Threaded.zig
@@ -2850,12 +2850,13 @@
                 @memcpy(slice[0..poll_buffer_len], storage.slice);
                 storage.slice = slice;
             }
             storage.slice[len] = .{
                 .fd = fd,
                 .events = events,
+                .revents = 0, // fix for haiku
             };
             storage.len = len + 1;
         }
     } = .{ .gpa = t.allocator, .batch = b, .slice = &poll_buffer, .len = 0 };
     {
         var index = b.submitted.head;
@@ -10048,13 +10049,16 @@
             }
         }
     }
 
     const syscall: Syscall = try .start();
     while (true) {
-        const rc = posix.system.readv(file.handle, dest.ptr, @intCast(dest.len));
+        const rc = if (native_os == .haiku)
+            posix.system.read(file.handle, dest[0].base, dest[0].len)
+        else
+            posix.system.readv(file.handle, dest.ptr, @intCast(dest.len));
         switch (posix.errno(rc)) {
             .SUCCESS => {
                 syscall.finish();
                 if (rc == 0) return error.EndOfStream;
                 return @intCast(rc);
             },

```

```
+++ lib/zig/std/c.zig
@@ -4550,13 +4550,13 @@
         events: c_short,
         revents: c_short = undefined,
     },
     else => extern struct {
         fd: fd_t,
         events: i16,
-        revents: i16 = undefined,
+        revents: i16 = 0,
     },
 };
 pub const rlim_t = switch (native_os) {
     .linux => linux.rlim_t,
     .emscripten => emscripten.rlim_t,
     .openbsd, .netbsd, .illumos, .driverkit, .ios, .maccatalyst, .macos, .tvos, .visionos, .watchos => u64,
```

### Fix `zig fetch`

```
// netReadPosix
    var msg: posix.msghdr = .{
        .name = null,
        .namelen = 0,
        .iov = dest.ptr,
        .iovlen = @intCast(dest.len),
        .control = if (control.len == 0) null else control.ptr, <--- this
        .controllen = @intCast(control.len),
        .flags = 0,
    };
```

```
// netReceivePosix
    var msg: posix.msghdr = .{
        .name = &storage.any,
        .namelen = @sizeOf(PosixAddress),
        .iov = (&iov)[0..1],
        .iovlen = 1,
        .control = if (message.control.len == 0) null else message.control.ptr, <--- this
        .controllen = @intCast(message.control.len),
        .flags = 0,
    };
```

Error handling for `_kern_rewind_dir`:

```
// dirReadHaiku, after posix.system._kern_rewind_dir()
                        @as(posix.E, @enumFromInt(posix.E.B_UNSUPPORTED)) => {
                            syscall.finish();
                            const new_fd = posix.system._kern_open_dir(dr.dir.handle, ".");
                            if (new_fd < 0) return error.Unexpected;
                            defer closeFd(new_fd);
                            dup2(new_fd, dr.dir.handle) catch |err| switch (err) {
                                error.ProcessFdQuotaExceeded => return error.SystemResources,
                                else => |e| return e,
                            };
                            break;
                        },

```
