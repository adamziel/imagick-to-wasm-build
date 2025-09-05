# Build ImageMagick libraries for WebAssembly (Emscripten)
# - Compiles ImageMagick from official source using emscripten/emsdk
# - Produces static libs (MagickCore, MagickWand) suitable for linking
# - Copies headers and a tiny link-test into /dist

ARG EMSDK_VERSION=3.1.64
ARG IMAGEMAGICK_VERSION=7.1.1-34

FROM --platform=linux/amd64 emscripten/emsdk:${EMSDK_VERSION} AS build
ARG IMAGEMAGICK_VERSION

SHELL ["/bin/bash", "-lc"]

# Install build helpers that aren’t preinstalled in the base image
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
       ca-certificates curl xz-utils autoconf automake libtool pkg-config \
       make cmake ninja-build git file python3 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src

# Fetch ImageMagick source from Git (avoid release tarball 404s)
RUN git clone https://github.com/ImageMagick/ImageMagick.git ImageMagick \
    && cd ImageMagick \
    && (git checkout "refs/tags/${IMAGEMAGICK_VERSION}" -b build-ref || git checkout "${IMAGEMAGICK_VERSION}")

WORKDIR /src/ImageMagick

# Configure for Emscripten
# Notes:
# - Disable features requiring OS/threads or delegates we won’t provide here.
# - Build static only; these .a archives are LLVM bitcode built by emcc.
# - Use emconfigure/emmake to cross-compile tests correctly.
ENV EMCC_CFLAGS="-O3 -s USE_ZLIB=1 -s USE_LIBPNG=1 -s USE_LIBJPEG=1 -s ALLOW_MEMORY_GROWTH=1"
ENV EMCC_LDFLAGS="-O3 -s USE_ZLIB=1 -s USE_LIBPNG=1 -s USE_LIBJPEG=1 -s ALLOW_MEMORY_GROWTH=1"

RUN \
  emconfigure ./configure \
    --host=wasm32-unknown-emscripten \
    --prefix=/opt/wasm-im \
    --disable-shared \
    --enable-static \
    --disable-hdri \
    --with-quantum-depth=16 \
    --disable-openmp \
    --without-utilities \
    --without-perl \
    --without-x \
    --with-modules=no \
    --with-threads=no \
    --enable-delegate-build=no \
    --with-png=yes \
    --with-jpeg=yes \
    --with-zlib=yes \
    --with-tiff=no \
    --with-xml=no \
    --with-lcms=no \
    --with-webp=no \
    --with-openjp2=no \
    --with-heic=no \
    --with-freetype=no \
    CFLAGS="${EMCC_CFLAGS}" CXXFLAGS="${EMCC_CFLAGS}" \
    LDFLAGS="${EMCC_LDFLAGS}" LIBS=""

# Build and install into a staging prefix
RUN emmake make -j"$(nproc)" \
 && emmake make install

# Prepare dist directory with headers, libs, and a tiny link test
WORKDIR /work
RUN mkdir -p /dist/lib /dist/include /dist/examples

# Copy the installed headers and libs from the prefix
RUN cp -R /opt/wasm-im/include/ImageMagick-7 /dist/include/ImageMagick-7 \
    && cp -R /opt/wasm-im/lib/*.a /dist/lib/ \
    && (test -d /opt/wasm-im/lib/ImageMagick-7.*/modules-Q16HDRI || true)

# Minimal link test to verify the toolchain and libs link together
# This doesn’t run in Docker; it only produces a wasm/js pair to prove linking.
RUN cat > /work/wand_version.c <<'EOF' \
    && true
#include <stdio.h>
#include <MagickWand/MagickWand.h>
int main() {
  MagickWandGenesis();
  const char* version = GetMagickVersion(NULL);
  printf("ImageMagick version: %s\n", version ? version : "unknown");
  MagickWandTerminus();
  return 0;
}
EOF

# Build the link test to wasm+js (ES module)
RUN emcc /work/wand_version.c \
      -I/dist/include/ImageMagick-7 \
      -DMAGICKCORE_QUANTUM_DEPTH=16 -DMAGICKCORE_HDRI_ENABLE=0 \
      -L/dist/lib -lMagickWand-7.Q16 -lMagickCore-7.Q16 \
      -s USE_ZLIB=1 -s USE_LIBPNG=1 -s USE_LIBJPEG=1 \
      -s ALLOW_MEMORY_GROWTH=1 \
      -s MODULARIZE=1 -s EXPORT_ES6=1 \
      -s ENVIRONMENT=web,worker,node \
      -o /dist/examples/wand_version.mjs

# Also keep the C source for reference
RUN cp /work/wand_version.c /dist/examples/

# Summarize outputs for reference when building the image
RUN echo "\nBuilt artifacts in /dist:\n" \
 && echo "- include/ImageMagick-7 (headers)" \
 && echo "- lib/*.a (static bitcode libs)" \
 && echo "- examples/wand_version.mjs (wasm+js demo)" \
 && echo

# Additional example: simple resize operation returning PPM from a memory blob
RUN cat > /work/wand_ops.c <<'EOF' \
    && true
#include <stdlib.h>
#include <string.h>
#include <MagickWand/MagickWand.h>

// Resize an image from an input memory blob, output as PPM into a new buffer.
// Returns pointer to malloc'd buffer and writes its size to *out_len.
// Caller must free via im_free(). Returns NULL on failure.
unsigned char* im_resize_ppm(const unsigned char* data, size_t len,
                             int width, int height, size_t* out_len) {
  MagickWandGenesis();
  MagickWand *wand = NewMagickWand();
  if (!wand) { MagickWandTerminus(); return NULL; }
  MagickBooleanType ok = MagickReadImageBlob(wand, data, len);
  if (ok == MagickFalse) { DestroyMagickWand(wand); MagickWandTerminus(); return NULL; }
  // Lanczos is a good default; nearest for speed would be: PointFilter
  ok = MagickResizeImage(wand, width, height, LanczosFilter);
  if (ok == MagickFalse) { DestroyMagickWand(wand); MagickWandTerminus(); return NULL; }
  ok = MagickSetImageFormat(wand, "PPM");
  if (ok == MagickFalse) { DestroyMagickWand(wand); MagickWandTerminus(); return NULL; }
  size_t blob_len = 0;
  unsigned char* blob = MagickGetImageBlob(wand, &blob_len);
  DestroyMagickWand(wand);
  MagickWandTerminus();
  if (!blob || blob_len == 0) return NULL;
  // Copy to malloc'd buffer the JS can manage with _free
  unsigned char* out = (unsigned char*)malloc(blob_len);
  if (!out) { RelinquishMagickMemory(blob); return NULL; }
  memcpy(out, blob, blob_len);
  RelinquishMagickMemory(blob);
  if (out_len) *out_len = blob_len;
  return out;
}

void im_free(void* p) {
  if (p) free(p);
}
EOF

RUN emcc /work/wand_ops.c \
      -I/dist/include/ImageMagick-7 \
      -DMAGICKCORE_QUANTUM_DEPTH=16 -DMAGICKCORE_HDRI_ENABLE=0 \
      -L/dist/lib -lMagickWand-7.Q16 -lMagickCore-7.Q16 \
      -s USE_ZLIB=1 -s USE_LIBPNG=1 -s USE_LIBJPEG=1 \
      -s ALLOW_MEMORY_GROWTH=1 \
      -s MODULARIZE=1 -s EXPORT_ES6=1 \
      -s ENVIRONMENT=web,worker,node \
      -s EXPORTED_FUNCTIONS='["_im_resize_ppm","_im_free","_malloc","_free"]' \
      -s EXPORTED_RUNTIME_METHODS='["ccall","cwrap","getValue","setValue"]' \
      -O3 -o /dist/examples/wand_ops.mjs

RUN echo "- examples/wand_ops.mjs (resize demo: returns PPM blob)" >> /dist/README.txt || true

# Final stage: provide only the dist folder
FROM scratch AS dist
COPY --from=build /dist /dist
