import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { freemem } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { shapes, shift, vectors, irisData, irisURL, epochs, seed } from './reference.mjs';

const root = fileURLToPath(new URL('.', import.meta.url));
const library = fileURLToPath(new URL('../../code/new/', import.meta.url));
const [mode,...requested] = process.argv.slice(2);
const selected = requested.length ? shapes.filter(shape=>requested.includes(shape.join('-'))) : shapes;
if (!['test','synth'].includes(mode) || (requested.length && selected.length!==requested.length))
    throw Error(`Usage: node run.mjs test|synth [topology ...]; choose each at most once: ${shapes.map(shape=>shape.join('-')).join(', ')}`);
const output = join(root,'runs',`${mode}-${Date.now()}`);
mkdirSync(output,{recursive:true});
console.log(output);
const sources = ['bp_layer.sv','bp_train.sv'].map(name=>join(root,name));
const hash = data => createHash('sha256').update(data).digest('hex');
const save = (file,data) => writeFileSync(file, JSON.stringify(data,null,2)+'\n');

function run(cwd, tool, args, logfile) {
    const timeout = mode === 'synth' ? 4*60*60*1000 : 30*60*1000;
    const result = spawnSync(tool,args,{cwd,encoding:'utf8',timeout,maxBuffer:32*1024*1024});
    const log = (result.stdout ?? '') + (result.stderr ?? '');
    writeFileSync(join(cwd,logfile),log);
    if (result.error) throw result.error;
    if (result.status !== 0) throw Error(`${tool} failed (${result.status}): ${log.slice(-2200)}`);
    return log;
}

function compile(dir,top,options,files) {
    run(dir,'iverilog',['-g2012','-s',top,'-y',library,...options,'-o','dut.vvp',...files],'compile.log');
}

function score(dir, expected, outputs) {
    const lines = readFileSync(join(dir,'scores.txt'),'utf8').trim().split(/\r?\n/);
    assert.equal(lines.length,expected.length);
    const predictions = ['record,phase,epoch,sample,label,prediction,cycles,scores_q7'];
    const matrix = Array.from({length:outputs},()=>Array(outputs).fill(0));
    let correct=0, ties=0, total=0;
    for (const [index,line] of lines.entries()) {
        const [record,cycles,raw] = line.split(' ');
        const item = expected[index];
        assert.equal(Number(record),item.record);
        const packed = BigInt('0x'+raw);
        const scores = Array.from({length:outputs},(_,column)=>Number((packed>>BigInt(9*column))&511n));
        assert.deepEqual(scores,item.scores);
        const best = Math.max(...scores);
        const predicted = outputs===1 ? (best>=64 ? 0 : -1) : scores.indexOf(best);
        predictions.push([record,item.phase,item.epoch,item.id,item.label,predicted,cycles,scores.join(' ')].join(','));
        if (item.phase==='test') {
            total++;
            matrix[item.label][predicted]++;
            correct += Number(predicted===item.label);
            ties += Number(scores.filter(value=>value===best).length>1);
        }
    }
    writeFileSync(join(dir,'predictions.csv'),predictions.join('\n')+'\n');
    if (total) {
        assert.equal(total,45);
        return {correct,total,ties,matrix};
    }
}

function simulate(dir,shape,config,iris) {
    const batch = vectors(shape,iris);
    writeFileSync(join(dir,'vectors.txt'),batch.text);
    compile(dir,'tb_train',config.map(value=>`-Ptb_train.${value}`),[...sources,join(root,'tb_train.sv')]);
    const log = run(dir,'vvp',['dut.vvp'],'simulation.log');
    const match = log.match(/BP_COMPARE_PASS records=(\d+) params=(\d+) train=(\d+) inference=(\d+) interval=(\d+)/);
    if (!match) throw Error(log.slice(-1200));
    const [,records,params,training,inference,interval] = match.map(Number);
    assert.equal(records,batch.records.length+(iris ? 2 : 1));
    assert.equal(params,batch.params);
    assert.equal(interval,training+1);
    const test = score(dir,batch.records,shape.at(-1));
    return {params,training,inference,interval,weightChanges:batch.changed,vectors:hash(batch.text),
        iris:iris && {source:irisURL,sha256:iris.sha256,epochs,bestEpoch:batch.bestEpoch,...test}};
}

function synthesize(dir,config) {
    const batch = process.env.VIVADO_BAT || 'C:\\Xilinx\\Vivado\\2024.2\\bin\\vivado.bat';
    const args = config.map(value=>value.split('=')[1]);
    const log = run(dir,'cmd.exe',['/d','/c',batch,'-mode','batch','-notrace','-nojournal','-source',join(root,'synth.tcl'),'-tclargs',...args],'console.log');
    const match = log.match(/BP_SYNTH_PASS lut=(\d+) ff=(\d+) br18=(\d+) br36=(\d+) dsp=(\d+) slack=([-+.\d]+)/);
    if (!match) throw Error(log.slice(-1200));
    const [,lut,ff,br18,br36,dsp,slackNs] = match.map(Number);
    return {lut,ff,br18,br36,dsp,slackNs};
}

const summary = {mode,seed,shift,results:{}};
if (mode==='test') {
    compile(output,'tb_digit',[],[join(root,'tb_digit.sv')]);
    assert.match(run(output,'vvp',['dut.vvp'],'digit.log'),/BP_DIGIT_PASS/);
}
for (const shape of selected) {
    const key = shape.join('-');
    const dir = join(output,key);
    const config = [`INPUTS=${shape[0]}`,`HIDDEN=${shape[1]}`,`SECOND=${shape.length===4 ? shape[2] : 0}`,`OUTPUTS=${shape.at(-1)}`,`LR_SHIFT=${shift}`];
    const available = freemem()/2**30;
    const required = mode==='test' ? (shape[0]===30 ? 1.5 : 0.65) : (shape[0]===30 ? 7 : shape[1]===50 ? 5 : 3);
    if (available<required) throw Error(`${key} not started: ${available.toFixed(2)} GiB physical RAM free, require ${required} GiB`);
    console.log('Starting',key);
    mkdirSync(dir);
    if (mode==='test') {
        const iris = key==='4-5-3' ? await irisData(join(root,'runs','iris.data')) : undefined;
        summary.results[key] = simulate(dir,shape,config,iris);
    } else summary.results[key] = synthesize(dir,config);
    save(join(output,'summary.json'),summary);
    console.log(key,JSON.stringify(summary.results[key]));
}
console.log(`BP_${mode.toUpperCase()}_PASS ${selected.length}`);