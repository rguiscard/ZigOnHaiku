# Haiku support for zig-bootstrap

`zig-bootstrap` takes 6 steps to build the target (guest) zig.

- build host llvm
- build host zig
- build target zlib
- build target zstd
- build target llvm
- build target zig

In my case, the host is `aarch64-macos` and target is `x86_64-haiku`.
Because zig has no Haiku headers and libraries, it needs to be provided.

## Pack Haiku System Root

```
# On Haiku
$ tar zcvf haiku-sysroot.tar.gz \
    /boot/system/develop/headers \
    /boot/system/develop/lib \
    /boot/system/develop/tools/lib/gcc \
    /boot/system/lib/libroot.so* \
    /boot/system/lib/libnetwork.so* \
    /boot/system/lib/libbsd.so* \
    /boot/system/lib/libbe.so*

# On host
$ scp -P 2222 user@localhost:/boot/home/haiku-sysroot.tar.gz ./
$ tar zxvf haiku-sysroot.tar.gz
```

Create a file called 'haiku-libc.txt'

```
include_dir={path}/boot/system/develop/headers
sys_include_dir={path}/boot/system/develop/headers/posix
crt_dir={path}/boot/system/develop/lib
gcc_dir={path}/boot/system/develop/tools/lib/gcc/x86_64-unknown-haiku/13.3.0
msvc_lib_dir=
kernel32_lib_dir=
darwin_sdk_dir=
```

Create a very simple c code:

```
# main.c
int main() {
    return 0;
}
```

Compile it with host zig:

```
zig build-exe main.c \
  -target x86_64-haiku \
  --sysroot ./ \
  --libc haiku-libc.txt \
  -lc \
  -L../boot/system/develop/lib \
  -femit-bin=test
```

And test it

```
$ file test
test: ELF 64-bit LSB shared object, x86-64, version 1 (SYSV), dynamically linked, with debug_info, not stripped
```

You will later set `ZIG_LIBC` to this file.

```
export ZIG_LIBC="{path}/haiku-libc.txt"
```

## zig-bootstrap

```
$ git clone --depth 1 --branch 0.17.x https://codeberg.org/ziglang/zig-bootstrap.git
$ git log
commit b806c06f81cd9597fe72cf4a1bbc2f00359f2fa9 (grafted, HEAD -> 0.17.x, tag: 0.17.1, origin/0.17.x)
Author: Alex Rønne Petersen <alex@alexrp.com>
Date:   Mon Nov 2 17:50:18 2026 +0100

    Release 0.17.1
```

Copy `build-haiku-cc.sh` into `zig-bootstrap`.
Inside `zig-bootstrap`, run `build-haiku-cc.sh x86_64-haiku baseline` which includes moditification specific to Haiku.
You can also run it by step like this:

```
$ ./build-haiku-cc.sh x86_64-haiku baseline 2
```

But if a step fails, you may need to delete the output directory to remove the cache.
Output directory usually has a pattern of `out/build-zlib...` or `out/build-llvm...`.

There are a few fixes and check points to confirm whether it builds correctly.

### Check zlib target platform

```
$ ./out/host/bin/llvm-objdump -f out/x86_64-haiku-baseline/lib/libz.a

out/x86_64-haiku-baseline/lib/libz.a(adler32.c.o):      file format elf64-x86-64
architecture: x86_64
start address: 0x0000000000000000
```
### Add Haiku support to LLVM

Edit `out/host/lib/zig/libcxx/include/__config` and add `__HAIKU__`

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

Edit `out/host/lib/zig/libcxx/include/__locale_dir/locale_base_api.h`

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

Edit 'out/llvm/lib/Support/Unix/Unix.h

```
   #if defined(__HAIKU__) <--- add this and below
   #include <bsd/sys/wait.h>
   #else
   #include <sys/wait.h>
   #endif
// #include <sys/wait.h>
```

### Include flags for compiler and linker

Some are compiled through `cmake` and some by `zig`. For `cmake`, a few headers need to be added (step 3 and 5): `isystem=...`.
For `zig`, it is simplier. Just add `--libc`.
I cannot be sure these flags are correct, but they seems to work.

```
# Step 3: build target zlib

Add "-sysroot=$HAIKU_SYSROOT -isystem $HAIKU_SYSROOT/boot/system/develop/headers/posix -isystem $HAIKU_SYSROOT/boot/system/develop/headers -isystem $HAIKU_SYSROOT/boot/system/develop/headers/os -isystem $HAIKU_SYSROOT/boot/system/develop/headers/os/support" to `-DCMAKE_C_FLAGS`. `CXX` and `ASM` flags seem not used.
```

```
# Step 4: build target llvm

  -DCMAKE_C_FLAGS="-fno-sanitize=all -s -target $TARGET -mcpu=$MCPU -D_BSD_SOURCE -D_DEFAULT_SOURCE -I$HAIKU_SYSROOT/boot/system/develop/headers/bsd --sysroot=$HAIKU_SYSROOT -isystem $HAIKU_SYSROOT/boot/system/develop/headers/posix -isystem $HAIKU_SYSROOT/boot/system/develop/headers -isystem $HAIKU_SYSROOT/boot/system/develop/headers/os -isystem $HAIKU_SYSROOT/boot/system/develop/headers/os/support" \
  -DCMAKE_CXX_FLAGS="-fno-sanitize=all -s -target $TARGET -mcpu=$MCPU -D_BSD_SOURCE -D_DEFAULT_SOURCE -I$HAIKU_SYSROOT/boot/system/develop/headers/bsd --sysroot=$HAIKU_SYSROOT" \
  -DCMAKE_ASM_FLAGS="-fno-sanitize=all -s -target $TARGET -mcpu=$MCPU -D_BSD_SOURCE -D_DEFAULT_SOURCE -I$HAIKU_SYSROOT/boot/system/develop/headers/bsd --sysroot=$HAIKU_SYSROOT -isystem $HAIKU_SYSROOT/boot/system/develop/headers/posix -isystem $HAIKU_SYSROOT/boot/system/develop/headers -isystem $HAIKU_SYSROOT/boot/system/develop/headers/os -isystem $HAIKU_SYSROOT/boot/system/develop/headers/os/support" \
  -DCMAKE_EXE_LINKER_FLAGS="-target $TARGET -mcpu=$MCPU --sysroot=$HAIKU_SYSROOT -L/boot/system/develop/lib" \
  -DCMAKE_SHARED_LINKER_FLAGS="-target $TARGET -mcpu=$MCPU --sysroot=$HAIKU_SYSROOT -L/boot/system/develop/lib" \
  -DCMAKE_MODULE_LINKER_FLAGS="-target $TARGET -mcpu=$MCPU --sysroot=$HAIKU_SYSROOT -L/boot/system/develop/lib" \
```

`-D_BSD_SOURCE`, `-D_DEFAULT_SOURCE` and several `isystem` may not be useful.

### Patch zig-bootstrap/zig/build.zig

```
diff --git a/zig/build.zig b/zig/build.zig
index 5cd5edab..0273a5a1 100644
--- a/zig/build.zig
+++ b/zig/build.zig
@@ -210,6 +210,9 @@ pub fn build(b: *std.Build) !void {
         break :blk 4;
     };

+    // for haiku
+    const libc_file = b.option([]const u8, "libc-file", "Path to libc installation file for target");
+
     const exe = addCompilerStep(b, .{
         .optimize = optimize,
         .target = target,
@@ -223,6 +226,11 @@ pub fn build(b: *std.Build) !void {
     exe.entitlements = if (entitlements) |p| .{ .cwd_relative = p } else null;
     exe.use_new_linker = b.option(bool, "new-linker", "Use the new linker");

+    // for haiku
+    if (libc_file) |path| {
+        exe.setLibCFile(.{ .cwd_relative = path });
+    }
+
     const use_llvm = b.option(bool, "use-llvm", "Use the llvm backend");
     exe.use_llvm = use_llvm;
```

## Result

Each step will create its output:

- build host llvm: `out/build-llvm-host`
- build host zig: `out/build-zig-host`
- build target zlib: `out/build-zlib-x86_64-haiku-baseline` and `out/x86_64-haiku-baseline/lib/libz.a`
- build target zstd: `out/x86_64-haiku-baseline/lib/libzstd.a`
- build target llvm: `out/build-llvm-x86_64-haiku-baseline`
- build target zig:
