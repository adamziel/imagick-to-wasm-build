# ImageMagick → WebAssembly Build (Docker)

This repository contains a Dockerfile that builds ImageMagick (MagickCore + MagickWand) from source using Emscripten, producing WebAssembly-ready static libraries and a tiny link test.

What you get in `/dist` inside the image:
- `include/ImageMagick-7`: C headers
- `lib/*.a`: static bitcode archives for Emscripten (`libMagickCore-7.Q16.a`, `libMagickWand-7.Q16.a`)
- `examples/wand_version.mjs`: small ES module that links against the libs (build artifact proving linkability)
- `examples/wand_version.c`: the C source for the link test

## Build the image

- Build with defaults (Emscripten 3.1.64, ImageMagick 7.1.1-34):
  `docker build -t imagick-wasm .`

- Override versions:
  `docker build --build-arg EMSDK_VERSION=3.1.64 --build-arg IMAGEMAGICK_VERSION=7.1.1-34 -t imagick-wasm .`

## Extract build artifacts

Option A: export just the final stage using `--target`:
- `docker build --target dist -o type=local,dest=./dist .`
  - Results appear in `./dist`

Option B: copy out from a created container:
- `cid=$(docker create imagick-wasm)`
- `docker cp "$cid":/dist ./dist`
- `docker rm "$cid"`

## Link against the libraries

Typical `emcc` flags (adjust paths if you moved `dist`):
- `-I./dist/include/ImageMagick-7`
- `-L./dist/lib -lMagickWand-7.Q16 -lMagickCore-7.Q16`
- `-s USE_ZLIB=1 -s USE_LIBPNG=1 -s USE_LIBJPEG=1`
- `-s ALLOW_MEMORY_GROWTH=1`

Example linking (non-running demo build):
- `emcc my_wand_app.c -I./dist/include/ImageMagick-7 -L./dist/lib -lMagickWand-7.Q16 -lMagickCore-7.Q16 -s USE_ZLIB=1 -s USE_LIBPNG=1 -s USE_LIBJPEG=1 -s ALLOW_MEMORY_GROWTH=1 -s MODULARIZE=1 -s EXPORT_ES6=1 -o my_wand_app.mjs`

Notes:
- This pipeline disables many delegates (TIFF, LCMS, HEIC, etc.) to keep the build lean. PNG/JPEG/Zlib are enabled via Emscripten ports.
- For additional formats, you’ll need to add/port their dependencies and pass the right flags to `configure` and `emcc`.
- The produced `.a` files are LLVM bitcode archives built by `emcc`; they are intended to be linked into your WASM app rather than used standalone.

## Caveats

- Threads/OpenMP and some OS-dependent features are disabled for WASM compatibility.
- The link test only proves successful linking; it’s not executed in Docker.
- If you target browsers, you may want to wrap/limit APIs and tune exported symbols.

## Configuration switches (in Dockerfile)

Key `./configure` toggles used:
- `--disable-shared --enable-static`: produce static archives only
- `--disable-openmp --with-threads=no`: avoid threading
- `--without-utilities --without-perl --without-x`: build libraries only
- `--with-png=yes --with-jpeg=yes --with-zlib=yes`: basic delegates via Emscripten ports
- `--with-*-no`: disable other heavy/OS-dependent delegates

Feel free to adjust delegate set and flags as your use case demands.

