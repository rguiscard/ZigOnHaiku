#!/bin/sh
zig build-exe main.c \
  -target x86_64-haiku \
  --sysroot ../ \
  --libc ../haiku-libc.txt \
  -lc \
  -L../boot/system/develop/lib \
  -femit-bin=test
