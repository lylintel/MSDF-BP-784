import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { freemem } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { shapes, shift, seed, irisData, vectors } from './reference.mjs';

const root = fileURLToPath(new URL('.',import.meta.url));
const runs = join(root,'runs');
const library = join(root,'../../code/new');
const clip = join(root,'../../code/mac_test2/mac_test2.srcs/sources_1/new/RELU_MSDF.v');
const online = ['online_tree.sv','online_layer.sv','online_train.sv'].map(file=>join(root,file));
const read = path=>readFileSync(path,'utf8');
const json = path=>JSON.parse(read(path));
const hash = bytes=>createHash('sha256').update(bytes).digest('hex');
const mode = process.argv[2];
const requested = process.argv.slice(3);
let resume;
if (requested[0]==='--resume') {
    resume=requested[1];
    if (mode!=='synth' || !/^compare-synth-\d+$/.test(resume)) throw Error('Expected synth --resume compare-synth-<timestamp>');
    requested.splice(0,2);
}
const selected=requested.length ? shapes.filter(shape=>requested.includes(shape.join('-'))) : shapes;
if (!['test','synth','route'].includes(mode) || (requested.length && requested.length!==selected.length))
    throw Error('Usage: node compare.mjs test|synth|route [topology ...]');
const started = Date.now();
const output = join(runs,`compare-${mode}-${started}`);
mkdirSync(output,{recursive:true});
console.log(output);
function baselineFolder(stage,key) {
    const pattern=new RegExp(`^${stage}-[0-9]+$`);
    for (const folder of readdirSync(runs).filter(name=>pattern.test(name)).sort().reverse()) {
        const file=join(runs,folder,'summary.json');
        if (!existsSync(file)) continue;
        const data=json(file);
        if (data.mode===stage && data.seed===seed && data.shift===shift && data.results[key]) return folder;
    }
    throw Error(`Missing A baseline: node run.mjs ${stage} ${key}`);
}
const operators=['DFF','full_adder','parallel_online_adder_block','parallel_online_adder','vector_append','selector',
    'append_and_select','output_and_update','MSDF_MUL_ADD','serial_online_adder_block','MSDF_ADD'];
const sources=[...online,clip,...operators.map(name=>join(library,`${name}.v`)),
    ...['bp_layer.sv','bp_train.sv','clock.xdc'].map(file=>join(root,file))];
const designHash=hash(Buffer.concat(sources.map(file=>readFileSync(file))));
const summary = {mode,seed,shift,designHash,started:new Date(started).toISOString(),results:{}};
const save = ()=>writeFileSync(join(output,'summary.json'),JSON.stringify(summary,null,2)+'\n');

async function run(dir,tool,args,logfile) {
    const path=join(dir,logfile);
    const log=openSync(path,'wx');
    const begin=Date.now();
    const timeout=mode==='test' ? 1800000 : 14400000;
    const child=spawn(tool,args,{cwd:dir,stdio:['ignore',log,log],timeout});
    closeSync(log);
    console.log(`${tool} pid=${child.pid} ${new Date(begin).toISOString()} timeout=${timeout/60000}min`);
    const heartbeat=setInterval(()=>console.log(`${tool} pid=${child.pid} elapsed=${Math.round((Date.now()-begin)/1000)}s`),30000);
    try {
        const status=await new Promise((resolve,reject)=>{
            child.once('error',reject);
            child.once('close',resolve);
        });
        if (status!==0) throw Error(`${tool} exit=${status} ${path}\n${read(path).slice(-1800)}`);
    } finally { clearInterval(heartbeat); }
    return read(path);
}

function stimulus(dir,shape,batch,baseline,baseTest) {
    const key=shape.join('-');
    const lines=batch.text.trim().split('\n');
    const predictions=read(join(baseTest,key,'predictions.csv')).trim().split(/\r?\n/).slice(1);
    assert.equal(hash(batch.text),baseline.vectors);
    assert.equal(predictions.length,batch.records.length);
    assert.match(read(join(baseTest,key,'simulation.log')),/BP_COMPARE_PASS/);
    const text=[`${batch.records.length} ${lines[1].split(' ')[1]}`];
    for (const [index,item] of batch.records.entries()) {
        const [record,phase,epoch,sample,label,,cycles,scores]=predictions[index].split(',');
        assert.deepEqual([+record,phase,+epoch,+sample,label,+cycles,scores],
            [item.record,item.phase,item.epoch,item.id,String(item.label),item.phase==='train'?baseline.training:baseline.inference,item.scores.join(' ')]);
        const flag=phase==='test' ? batch.records[index-1]?.phase!=='test' : phase==='validation' && batch.records[index+1]?.phase!=='validation';
        const target=phase==='test' || item.label<0 ? 0 : 1<<item.label;
        const features=lines[item.record+1].split(' ')[1];
        text.push(`${phase==='test'?3:phase==='train'?1:0} ${epoch} ${Number(flag)} ${features} ${target.toString(16)}`);
    }
    const payload=text.join('\n')+'\n';
    writeFileSync(join(dir,'stimulus.txt'),payload);
    return hash(payload);
}

async function simulate(dir,shape,config) {
    const key=shape.join('-');
    const source=baselineFolder('test',key);
    const baseTest=join(runs,source);
    const baseline=json(join(baseTest,'summary.json')).results[key];
    const iris=baseline.iris ? await irisData(join(runs,'iris.data')) : undefined;
    if (iris) assert.equal(iris.sha256,baseline.iris.sha256);
    const batch=vectors(shape,iris);
    const stimulusHash=stimulus(dir,shape,batch,baseline,baseTest);
    const names=['INPUTS','HIDDEN','SECOND','OUTPUTS','LR_SHIFT'];
    await run(dir,'iverilog',['-g2012','-s','tb_online','-y',library,...config.map((value,index)=>`-Ptb_online.${names[index]}=${value}`),
        '-o','online.vvp',...online,clip,join(root,'tb_online.sv')],'compile.log');
    const log=await run(dir,'vvp',['online.vvp'],'simulation.log');
    const match=log.match(/ONLINE_PASS records=(\d+) params=(\d+) train=(\d+) inference=(\d+) interval=(\d+) best=(\d+) maxerr=(\d+) changes=([\d,]+)/);
    if (!match) throw Error(log.slice(-1200));
    const [records,params,training,inference,interval,bestEpoch,maxError]=match.slice(1,8).map(Number);
    const latency=width=>7+3*Math.ceil(Math.log2(width));
    const outputStart=shape.slice(0,-1).reduce((sum,width)=>sum+latency(width),0);
    const lastBack=outputStart+8+latency(shape.at(-1));
    const hiddenBack=lastBack+(shape.length===4 ? latency(shape[2]) : 0);
    const updateStart=Math.max(hiddenBack,(shape.length===4?lastBack:outputStart+8)+21);
    assert.deepEqual([records,params,training,inference,interval],[batch.records.length,batch.params,updateStart+20+shift,outputStart+8,training+1]);
    const raw=read(join(dir,'online_scores.txt')).trim().split(/\r?\n/);
    assert.equal(raw.length,records);
    const predictions=['phase,sample,label,epoch_A,epoch_B,cycles_B,scores_A_q7,scores_B_q7'];
    const errors=new Map();
    const matrix=Array.from({length:3},()=>[0,0,0]);
    let correct=0, ties=0, total=0, absolute=0, maximum=0, firstGap=0;
    for (const [index,line] of raw.entries()) {
        const [number,cycles,packed]=line.split(' ');
        const item=batch.records[index];
        assert.equal(+number,index);
        assert.equal(+cycles,item.phase==='train'?training:inference);
        const scores=item.scores.map((_,col)=>Number((BigInt('0x'+packed)>>BigInt(col*9))&511n));
        const epoch=item.phase==='test'?bestEpoch:item.epoch;
        predictions.push([item.phase,item.id,item.label,item.epoch,epoch,cycles,item.scores.join(' '),scores.join(' ')].join(','));
        for (const [col,value] of scores.entries()) {
            const diff=Math.abs(value-item.scores[col]);
            if (!index) firstGap=Math.max(firstGap,diff);
            maximum=Math.max(maximum,diff);
            absolute+=diff;
        }
        if (item.phase==='validation') {
            const loss=scores.reduce((sum,value,col)=>sum+(value-(col===item.label?128:0))**2,0);
            errors.set(epoch,(errors.get(epoch)??0)+loss);
        } else if (item.phase==='test') {
            const best=Math.max(...scores);
            const predicted=scores.indexOf(best);
            matrix[item.label][predicted]++;
            correct+=Number(predicted===item.label);
            ties+=Number(scores.filter(value=>value===best).length>1);
            total++;
        }
    }
    assert.equal(bestEpoch,[...errors].sort((left,right)=>left[1]-right[1])[0][0]);
    if (iris) assert.equal(total,45);
    writeFileSync(join(dir,'paired.csv'),predictions.join('\n')+'\n');
    return {params,records,stimulusHash,A:{...baseline,source},B:{training,inference,interval,maxLocalErrorLsb:maxError/128,
        weightChanges:match[8].split(',').slice(0,shape.length-1).map(Number),
        iris:iris && {bestEpoch,correct,total,ties,matrix,validationLoss:Object.fromEntries(errors)}},
        trajectory:{firstMaxLsb:firstGap,meanAbsLsb:absolute/(records*shape.at(-1)),maxLsb:maximum}};
}

function resources(dir,file='utilization.rpt') {
    const report=read(join(dir,file));
    assert.match(report,/Device\s*:\s*xcku060-ffva1156-2-i/);
    const rows=report.split(/\r?\n/).map(line=>line.split('|').map(cell=>cell.trim().replaceAll(',','').replace(/\*$/,'')));
    const resource=name=>{
        const row=rows.find(fields=>fields[1]===name);
        if (!row || !row[2] || !row[5] || !Number.isFinite(+row[2]) || !(+row[5]>0)) throw Error(`Bad ${name} in ${dir}`);
        return {used:+row[2],available:+row[5]};
    };
    const lut=resource('CLB LUTs'), ff=resource('Register as Flip Flop');
    const bram=resource('Block RAM Tile'), dsp=resource('DSPs'), memory=resource('LUT as Memory');
    const srl=Number(rows.find(fields=>fields[1]==='LUT as Shift Register')?.[2]??0);
    assert.ok(srl>=0 && srl<=memory.used);
    assert.ok(lut.used>0 && ff.used>0);
    return {lut:lut.used,ff:ff.used,bram:bram.used,dsp:dsp.used,lutram:memory.used-srl,srl,lutCapacity:lut.available,
        fits:[lut,ff,bram,dsp,memory].every(item=>item.used<=item.available)};
}

function verifyA(key,config) {
    const source=baselineFolder('synth',key);
    const dir=join(runs,source,key);
    const result=json(join(runs,source,'summary.json')).results[key];
    const fields=resources(dir);
    const command=read(join(dir,'console.log'));
    const generics=['INPUTS','HIDDEN','SECOND','OUTPUTS','LR_SHIFT'].map((name,index)=>`${name}=${config[index]}`).join(' ');
    assert.ok(command.includes(`-top bp_train -part xcku060-ffva1156-2-i -mode out_of_context -generic {${generics}}`));
    assert.match(command,/BP_SYNTH_PASS/);
    assert.match(read(join(dir,'timing.rpt')),/bp_clk\s+\{0\.000 5\.000\}\s+10\.000/);
    assert.deepEqual([fields.lut,fields.ff,fields.bram,fields.dsp],[result.lut,result.ff,result.br36+result.br18/2,result.dsp]);
    return {...fields,setup:result.slackNs,source};
}

const vivado=process.env.VIVADO_BAT ?? 'C:\\Xilinx\\Vivado\\2024.2\\bin\\vivado.bat';
async function hardware(dir,variant,config,checkpoint='none') {
    mkdirSync(dir);
    const log=await run(dir,'cmd.exe',['/d','/c',vivado,'-mode','batch','-notrace','-nojournal','-source',
        join(root,'compare_hw.tcl'),'-tclargs',mode,variant,...config.map(String),checkpoint],'console.log');
    assert.doesNotMatch(log,/^ERROR:/m);
    if (mode==='synth') {
        const marker=log.match(/^COMPARE_SYNTH B setup=([-+.\d]+)/m);
        assert.ok(marker && existsSync(join(dir,'model.dcp')),dir);
        return {...resources(dir),setup:Number(marker[1])};
    }
    const match=log.match(/^COMPARE_ROUTE ([AB]) setup=([-+.\d]+) hold=([-+.\d]+) drc=(\d+)/m);
    assert.equal(match?.[1],variant);
    const report=read(join(dir,'route_status.rpt'));
    const nets=label=>{
        const line=report.split(/\r?\n/).find(line=>line.toLowerCase().includes(label));
        const count=line?.replaceAll(',','').match(/:\s*(\d+)/);
        if (!count) throw Error(`Unknown routing status: ${label}`);
        return +count[1];
    };
    const routable=nets('of routable nets');
    const routed=routable>0 && nets('of fully routed nets')===routable && nets('of nets with routing errors')===0;
    const setup=+match[2], hold=+match[3], drc=+match[4];
    const timing=read(join(dir,'timing.rpt'));
    const met=routed && !drc && setup>=0 && hold>=0 && timing.includes('All user specified timing constraints are met.');
    return {pre:resources(dir),post:resources(dir,'routed_utilization.rpt'),routed,setup,hold,drc,met,
        estimatedMHz:routed && !drc && hold>=0 && setup<10 ? 1000/(10-setup) : null};
}

let synthesis;
if (mode==='route' || resume) {
    const folder=resume??readdirSync(runs).filter(name=>/^compare-synth-\d+$/.test(name) && existsSync(join(runs,name,'summary.json'))).sort().at(-1);
    if (!folder) throw Error('Run node compare.mjs synth first');
    summary.synthesis=folder;
    synthesis=json(join(runs,folder,'summary.json'));
    assert.equal(synthesis.designHash,designHash,'RTL or constraints changed since synthesis');
}
for (const shape of selected) {
    const key=shape.join('-');
    const config=[shape[0],shape[1],shape.length===4?shape[2]:0,shape.at(-1),shift];
    const dir=join(output,key);
    const required=mode==='test' ? (shape[0]===30?1.5:0.65) : (shape[0]===30?7:shape[1]===50?5:3);
    const previous=synthesis?.results[key];
    if (mode==='route' && !previous?.B) {
        const baseline=verifyA(key,config);
        summary.results[key]={A:{excluded:baseline.fits?'missing paired B':'over capacity'},B:{excluded:'incomplete synthesis'}};
        console.log('Excluded',key,summary.results[key]);
        save();
        continue;
    }
    if (resume && previous?.B) {
        const source=previous.B.source??resume;
        const prior=join(runs,source,key,'B');
        const fields=resources(prior);
        assert.ok(existsSync(join(prior,'model.dcp')));
        for (const field of ['lut','ff','bram','dsp']) assert.equal(fields[field],previous.B[field]);
        const marker=read(join(prior,'console.log')).match(/^COMPARE_SYNTH B setup=([-+.\d]+)/m);
        assert.equal(Number(marker?.[1]),previous.B.setup);
        summary.results[key]={A:verifyA(key,config),B:{...fields,setup:previous.B.setup,source}};
        save();
        console.log('Reused',key,source);
        continue;
    }
    if (mode==='route' && previous?.A && !previous.A.fits && !previous.B.fits) {
        summary.results[key]={A:{excluded:'over capacity'},B:{excluded:'over capacity'}};
        save();
        continue;
    }
    if (freemem()/2**30<required) {
        summary.results[key]={skipped:`RAM below ${required} GiB`};
        save();
        continue;
    }
    mkdirSync(dir);
    console.log('Starting',key);
    if (mode==='test') summary.results[key]=await simulate(dir,shape,config);
    else if (mode==='synth') {
        const baseline=verifyA(key,config);
        summary.results[key]={A:baseline,B:await hardware(join(dir,'B'),'B',config)};
    } else {
        const pair=summary.results[key]={};
        for (const variant of ['A','B']) {
            if (!previous[variant].fits) pair[variant]={excluded:'over capacity'};
            else if (freemem()/2**30<required) pair[variant]={skipped:`RAM below ${required} GiB`};
            else {
                const checkpoint=variant==='B'?join(runs,previous.B.source??summary.synthesis,key,'B','model.dcp'):'none';
                const result=await hardware(join(dir,variant),variant,config,checkpoint);
                pair[variant]=result;
                for (const field of ['lut','ff','bram','dsp','lutram','srl']) assert.equal(result.pre[field],previous[variant][field],`${key}/${variant} ${field}`);
            }
            save();
            console.log(key,variant,JSON.stringify(pair[variant]));
        }
    }
    save();
    console.log(key,JSON.stringify(summary.results[key].B));
}
summary.seconds=(Date.now()-started)/1000;
save();
if (Object.values(summary.results).some(item=>item.skipped || item.A?.skipped || item.B?.skipped)) throw Error('Incomplete: see skipped in summary');
const excluded=Object.values(summary.results).filter(item=>item.A?.excluded || item.B?.excluded).length;
console.log(excluded?'COMPARE_PARTIAL':'COMPARE_PASS',mode,selected.length-excluded,'excluded',excluded);