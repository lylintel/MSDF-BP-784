import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const [directory, logName = 'accuracy.log'] = process.argv.slice(2);
assert(directory, 'Usage: node score.mjs RUN_DIR [log_name]');
const log = fs.readFileSync(path.join(directory, logName), 'utf8');
const done = log.match(/^MNIST_ACCURACY_PASS train=(\d+) epochs=(\d+) test=(\d+) digits=(\d+)\s*$/m);
assert(done, 'Incomplete simulation: no MNIST_ACCURACY_PASS marker');
const [trainCount, epochs, testCount, digits] = done.slice(1).map(Number);
const unit = 2 ** (digits - 1);
assert([37, 39].includes(digits));
assert(log.includes(`FROZEN after ${trainCount * epochs} training updates`));
const labels = split => fs.readFileSync(new URL(`../../MNIST/MNIST/raw/${split}-labels-idx1-ubyte`, import.meta.url)).subarray(8);
const trainLabels = labels('train'), testLabels = labels('t10k');
const records = fs.readFileSync(path.join(directory, 'predictions.csv'), 'utf8').trim().split(/\r?\n/);
assert.equal(records.shift(), 'phase,frame,index,label,predicted,ties,score0,score1,score2,score3,score4,score5,score6,score7,score8,score9');
assert.equal(records.length, trainCount * (epochs + 1) + testCount);
const config = log.match(/^BP784 shift=([2-5])\s*$/m);
const metrics = config ? fs.readFileSync(path.join(directory, 'metrics.csv'), 'utf8').trim().split(/\r?\n/).slice(1) : null;
if (metrics) assert.equal(metrics.length, records.length);
const samples = ['phase,frame,index,correct,ties,mse,hidden_saturation,output_saturation,hidden_gradient,output_gradient,w1_change,w2_change,w1_min,w1_max,w2_min,w2_max'];
let cursor = 0;

function score(phase, count, reference) {
  const confusion = Array.from({ length: 10 }, () => Array(10).fill(0));
  const predictions = Array(10).fill(0), tieSizes = Array(11).fill(0);
  let correct = 0, uniqueCorrect = 0, allZero = 0, atOne = 0;
  let mse = 0, outputSaturation = 0, hiddenSaturation = 0;
  let hiddenGradient = 0, outputGradient = 0, w1Changed = 0, w2Changed = 0;
  let minW1 = Infinity, maxW1 = -Infinity, minW2 = Infinity, maxW2 = -Infinity;
  for (let index = 0; index < count; index++) {
    const [tag, ...fields] = records[cursor].split(',');
    assert.equal(tag, phase);
    assert(fields.length === 15 && fields.every(field => /^\d+$/.test(field)), `Bad record ${cursor}`);
    const [frame, sample, truth, predicted, ties, ...scores] = fields.map(Number);
    assert.equal(frame, cursor + Number(phase !== 'online'));
    assert.equal(sample, index);
    assert.equal(truth, reference[index]);
    assert(scores.every(value => value <= unit));
    const maximum = Math.max(...scores);
    assert.equal(predicted, scores.indexOf(maximum));
    assert.equal(ties, scores.filter(value => value === maximum).length);
    const loss = scores.reduce((sum, value, digit) => sum + (value / unit - Number(digit === truth)) ** 2, 0) / 10;
    const saturation = scores.filter(value => value === 0 || value === unit).length / 10;
    mse += loss;
    outputSaturation += saturation;
    if (metrics) {
      const fields = metrics[cursor].split(',').map(Number);
      assert(fields.length === 10 && fields.every(Number.isInteger));
      const [stamp, hiddenSat, hiddenCount, outputCount, first, second, ...ranges] = fields;
      assert.equal(stamp, frame);
      assert(hiddenSat >= 0 && hiddenSat <= 12 && hiddenCount >= 0 && hiddenCount <= 12 && outputCount >= 0 && outputCount <= 10);
      assert(first >= 0 && first <= 9408 && second >= 0 && second <= 120);
      if (phase !== 'online') assert.equal(first + second, 0);
      hiddenSaturation += hiddenSat / 12;
      hiddenGradient += hiddenCount / 12;
      outputGradient += outputCount / 10;
      w1Changed += first / 9408;
      w2Changed += second / 120;
      const limits = ranges.map(value => value / 128);
      minW1 = Math.min(minW1, limits[0]); maxW1 = Math.max(maxW1, limits[1]);
      minW2 = Math.min(minW2, limits[2]); maxW2 = Math.max(maxW2, limits[3]);
      samples.push([phase, frame, sample, Number(truth === predicted), ties, loss, hiddenSat / 12, saturation,
        phase === 'online' ? hiddenCount / 12 : '', phase === 'online' ? outputCount / 10 : '',
        first / 9408, second / 120, ...limits].join(','));
    }
    predictions[predicted]++;
    tieSizes[ties]++;
    confusion[truth][predicted]++;
    if (maximum === 0) allZero++;
    if (maximum === unit) atOne++;
    if (truth === predicted) {
      correct++;
      if (ties === 1) uniqueCorrect++;
    }
    cursor++;
  }
  const tied = count - tieSizes[1];
  const lastFrame = cursor - 1 + Number(phase !== 'online');
  assert(log.includes(`METRIC phase=${phase} frame=${lastFrame} correct=${correct} total=${count} ties=${tied}`));
  const result = { phase, count, correct, accuracyPct: 100 * correct / count, tied, uniqueCorrect,
    mse: mse / count, outputSaturation: outputSaturation / count, tieRate: tied / count,
    allZero, atOne, predictions, tieSizes, confusion };
  if (metrics) {
    Object.assign(result, { hiddenSaturation: hiddenSaturation / count, w1Change: w1Changed / count,
      w2Change: w2Changed / count, minW1, maxW1, minW2, maxW2 });
    if (phase === 'online') Object.assign(result, { hiddenGradient: hiddenGradient / count, outputGradient: outputGradient / count });
  }
  console.log(JSON.stringify({ ...result, confusion: undefined }));
  return result;
}

const online = Array.from({ length: epochs }, () => score('online', trainCount, trainLabels));
const train = score('train_frozen', trainCount, trainLabels);
const test = score('test_frozen', testCount, testLabels);
const report = { trainCount, epochs, testCount, digits, unit, tieBreak: 'lowest class index',
  confusionAxes: 'rows: true digit; columns: predicted digit', online, train, test };
if (metrics) {
  report.learningRate = 2 ** -Number(config[1]);
  fs.writeFileSync(path.join(directory, 'samples.csv'), samples.join('\n') + '\n');
}
fs.writeFileSync(path.join(directory, 'accuracy.json'), JSON.stringify(report, null, 2) + '\n');