import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';

export const shapes = [[10,3,1], [4,5,3], [10,50,1], [10,6,3,2], [30,30,10,2]];
export const shift = 2;
export const epochs = 20;
export const seed = 20261215;
export const irisURL = 'https://archive.ics.uci.edu/ml/machine-learning-databases/iris/iris.data';
const scale = 128;
const quantize = value => Math.sign(value) * Math.min(scale, Math.floor(Math.abs(value) + 0.5));

function generator(initial) {
    let state = initial;
    return () => {
        state ^= state << 13;
        state ^= state >>> 17;
        state ^= state << 5;
        return (state >>> 0) / 4294967296;
    };
}

function shuffle(data, random) {
    const items = data.slice();
    for (let end=items.length-1; end>0; end--) {
        const other = Math.floor(random()*(end+1));
        [items[end],items[other]] = [items[other],items[end]];
    }
    return items;
}

export async function irisData(path) {
    let bytes;
    if (existsSync(path)) bytes = readFileSync(path);
    else bytes = execFileSync(process.platform==='win32' ? 'curl.exe' : 'curl',
        ['--fail','--silent','--show-error','--location','--max-time','30',irisURL]);
    const classes = ['Iris-setosa','Iris-versicolor','Iris-virginica'];
    const samples = bytes.toString('utf8').trim().split(/\r?\n/).map((line,id) => {
        const fields = line.split(',');
        const label = classes.indexOf(fields.pop());
        const features = fields.map(Number);
        if (label < 0 || features.length !== 4 || !features.every(value => value > 0 && value < 10))
            throw Error(`Invalid UCI Iris row ${id}`);
        return {id,features,label};
    });
    const random = generator(seed);
    const train = [], validation = [], test = [];
    for (const label of classes.keys()) {
        const group = shuffle(samples.filter(item => item.label === label),random);
        if (group.length !== 50) throw Error(`Expected 50 Iris examples per class: ${label}`);
        train.push(...group.slice(0,25));
        validation.push(...group.slice(25,35));
        test.push(...group.slice(35));
    }
    for (let column=0;column<4;column++) {
        const values = train.map(item => item.features[column]);
        const min = Math.min(...values), max = Math.max(...values);
        if (min === max) throw Error('Constant feature');
        for (const item of samples)
            item.features[column] = quantize(scale*(2*(item.features[column]-min)/(max-min)-1));
    }
    if (!existsSync(path)) writeFileSync(path,bytes,{flag:'wx'});
    return {train,validation,test,sha256:createHash('sha256').update(bytes).digest('hex')};
}

function createModel(shape) {
    const random = generator(seed);
    return shape.slice(1).map((width,index) => {
        const inputs = shape[index];
        const magnitude = 80 / Math.sqrt(inputs);
        const weights = Array.from({length:width}, () =>
            Array.from({length:inputs}, () => quantize((2*random()-1)*magnitude)));
        return {weights, bias:Array(width).fill(40)};
    });
}

const snapshot = layers => layers.flatMap(layer => [...layer.weights.flat(),...layer.bias]);
const pack = words => words.reduceRight((packed,value) => (packed<<9n) | BigInt(value & 511),0n).toString(16);

function step(layers,features,target,train) {
    const activations = [features];
    const gates = [];
    for (const layer of layers) {
        const inputs = activations.at(-1);
        const sums = layer.weights.map((row,index) => row.reduce((sum,weight,col) =>
            sum + weight*inputs[col],layer.bias[index]*scale));
        gates.push(sums.map(sum => sum>0 && sum<scale*scale));
        activations.push(sums.map(sum => Math.max(0,quantize(sum/scale))));
    }
    const scores = activations.at(-1);
    if (!train) return scores;
    let feedback = scores.map((value,index) => ((target>>index)&1)*scale-value);
    for (let index=layers.length-1;index>=0;index--) {
        const {weights,bias} = layers[index];
        const delta = feedback.map((value,row) => gates[index][row] ? value : 0);
        const inputs = activations[index];
        if (index>0) feedback = inputs.map((_,col) => quantize(weights.reduce((sum,row,out) =>
            sum + row[col]*delta[out],0)/scale));
        for (const [out,row] of weights.entries()) {
            for (let col=0;col<inputs.length;col++)
                row[col] = quantize(row[col]+delta[out]*inputs[col]/(scale*(1<<shift)));
            bias[out] = quantize(bias[out]+delta[out]/(1<<shift));
        }
    }
    return scores;
}

export function vectors(shape,iris) {
    const model = createModel(shape);
    const random = generator(seed+1);
    const records = [], lines = [];
    const load = () => lines.push(`2 ${pack(snapshot(model))}`);
    function append(phase,epoch,item) {
        const training = phase==='train';
        const target = training && item.label >= 0 ? 1<<item.label : 0;
        const scores = step(model,item.features,target,training);
        records.push({record:lines.length,phase,epoch,id:item.id,label:item.label,scores});
        lines.push(`${Number(training)} ${pack(item.features)} ${target.toString(16)} ${pack(scores)} ${pack(snapshot(model))}`);
        return scores.reduce((sum,score,index) => sum+(score-(index===item.label ? scale : 0))**2,0);
    }
    load();
    const changed = model.map(()=>0);
    let bestEpoch=0, bestError=Infinity, best;
    const synthetic = Array.from({length:6},(_,id) => ({id,label:shape.at(-1)===1 ? -(id%2) : id%shape.at(-1),
        features:Array.from({length:shape[0]},()=>quantize((random()-0.5)*192))}));
    for (let epoch=1;epoch<=(iris ? epochs : 1);epoch++) {
        for (const item of (iris ? shuffle(iris.train,random) : synthetic)) {
            const before = model.map(layer => layer.weights.flat());
            append('train',epoch,item);
            model.forEach((layer,index) => {
                changed[index] += layer.weights.flat().filter((weight,pos)=>weight!==before[index][pos]).length;
            });
        }
        const error = (iris ? iris.validation : synthetic.slice(0,2)).reduce((sum,item)=>sum+append('validation',epoch,item),0);
        if (error<bestError) {
            bestError=error;
            bestEpoch=epoch;
            best=structuredClone(model);
        }
    }
    if (changed.includes(0)) throw Error(`${shape}: no weight change in a layer: ${changed}`);
    if (iris) {
        model.splice(0,model.length,...best);
        load();
        for (const item of iris.test) append('test',bestEpoch,item);
    }
    return {text:`${lines.length}\n${lines.join('\n')}\n`,records,bestEpoch,changed,params:snapshot(model).length};
}