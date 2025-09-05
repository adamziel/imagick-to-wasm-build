// Simple Node.js demo that uses the generated wand_ops.mjs to resize an image.
// Usage:
//   node examples/resize_demo.js input.jpg output.ppm 128 128
// Assumes you exported the Docker /dist into ./dist, so the module is at:
//   ./dist/dist/examples/wand_ops.mjs

import fs from 'node:fs/promises';
import path from 'node:path';

// Adjust this path if your dist output lives elsewhere
const MODULE_PATH = path.resolve('dist/dist/examples/wand_ops.mjs');

async function main() {
  const [,, inPath, outPath, wArg, hArg] = process.argv;
  if (!inPath || !outPath) {
    console.error('Usage: node examples/resize_demo.js <input> <output.ppm> [width] [height]');
    process.exit(1);
  }
  const width = Number(wArg || 128);
  const height = Number(hArg || 128);

  const input = await fs.readFile(inPath);

  const ModuleFactory = (await import(`file://${MODULE_PATH}`)).default;
  const Module = await ModuleFactory();

  const im_resize_ppm = Module.cwrap('im_resize_ppm', 'number', ['number','number','number','number','number']);
  const im_free = Module.cwrap('im_free', null, ['number']);

  // Allocate input buffer on the WASM heap
  const inPtr = Module._malloc(input.length);
  Module.HEAPU8.set(input, inPtr);

  // Allocate space for size_t out_len (assume 32-bit for wasm32; emscripten maps size_t to 32-bit)
  const outLenPtr = Module._malloc(4);
  Module.setValue(outLenPtr, 0, 'i32');

  const outPtr = im_resize_ppm(inPtr, input.length, width, height, outLenPtr);
  Module._free(inPtr);

  if (outPtr === 0) {
    Module._free(outLenPtr);
    throw new Error('im_resize_ppm failed');
  }

  const outLen = Module.getValue(outLenPtr, 'i32');
  Module._free(outLenPtr);

  const outBuf = Buffer.from(Module.HEAPU8.subarray(outPtr, outPtr + outLen));
  await fs.writeFile(outPath, outBuf);
  im_free(outPtr);

  console.log(`Wrote ${outPath} (${outLen} bytes) ${width}x${height} PPM`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});

