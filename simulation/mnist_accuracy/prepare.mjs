import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const raw = fileURLToPath(new URL('../../MNIST/MNIST/raw/', import.meta.url));
const [destination, trainText = '100', testText = '10000', mode = '100'] = process.argv.slice(2);
assert(destination && ['100', '784', 'rom784'].includes(mode), 'Usage: node prepare.mjs OUTPUT_DIR [train_count] [test_count] [100|784|rom784]');
const fullSize = mode !== '100';
const trainCount = Number(trainText), testCount = Number(testText);
fs.mkdirSync(destination, { recursive: true });

const windows = Array.from({ length: 10 }, (_, cell) => {
  const weights = [];
  for (let pixel = 0; pixel < 28; pixel++) {
    const overlap = Math.min((pixel + 1) * 5, (cell + 1) * 14) - Math.max(pixel * 5, cell * 14);
    if (overlap > 0) weights.push([pixel, overlap]);
  }
  assert.equal(weights.reduce((sum, [, weight]) => sum + weight, 0), 14);
  return weights;
});
const boxes = windows.flatMap(rows => windows.map(columns => rows.flatMap(([row, height]) =>
  columns.map(([column, width]) => [row * 28 + column, height * width]))));
const pixelBits = Array.from({ length: fullSize ? 784 : 100 }, (_, index) => 1n << BigInt(index));

function convert(split, count) {
  const images = fs.readFileSync(path.join(raw, `${split}-images-idx3-ubyte`));
  const labels = fs.readFileSync(path.join(raw, `${split}-labels-idx1-ubyte`));
  const total = images.readUInt32BE(4);
  assert.deepEqual([images.readUInt32BE(0), images.readUInt32BE(8), images.readUInt32BE(12)], [2051, 28, 28]);
  assert.deepEqual([labels.readUInt32BE(0), labels.readUInt32BE(4)], [2049, total]);
  assert.equal(images.length, 16 + total * 784);
  assert.equal(labels.length, 8 + total);
  assert(Number.isInteger(count) && count >= 1 && count <= total);
  const histogram = Array(10).fill(0);
  const words = [];
  for (let sample = 0; sample < count; sample++) {
    const label = labels[8 + sample];
    assert(label < 10);
    histogram[label]++;
    const offset = 16 + sample * 784;
    const planes = Array(8).fill(0n);
    for (let index = 0; index < pixelBits.length; index++) {
      let mean = images[offset + index];
      if (!fullSize) {
        let sum = 0;
        for (const [source, weight] of boxes[index]) sum += images[offset + source] * weight;
        mean = sum / (14 * 14);
      }
      const value = Math.round(128 * mean / 255);
      for (let plane = 0; plane < 8; plane++) {
        if (value & (128 >> plane)) planes[plane] |= pixelBits[index];
      }
    }
    assert(planes.some(Boolean), `Empty ${split} image ${sample}`);
    words.push(...planes.map(plane => plane.toString(16).padStart(pixelBits.length / 4, '0')));
  }
  console.log(split, count, 'labels:', histogram.join(','));
  return { words, labels: Array.from(labels.subarray(8, 8 + count), label => (1 << label).toString(16).padStart(3, '0')) };
}

const train = convert('train', trainCount);
if (mode === 'rom784') {
  assert.equal(trainCount, 100);
  for (const [name, words] of [['mnist784_q7', train.words], ['mnist784_labels', train.labels]]) {
    fs.writeFileSync(path.join(destination, `${name}.coe`), `memory_initialization_radix=16;\nmemory_initialization_vector=\n${words.join(',\n')};\n`);
  }
} else {
  const test = convert('t10k', testCount);
  fs.writeFileSync(path.join(destination, 'images.mem'), [...train.words, ...test.words].join('\n') + '\n');
  fs.writeFileSync(path.join(destination, 'labels.mem'), [...train.labels, ...test.labels].join('\n') + '\n');
}