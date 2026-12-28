// Exploratory precision analysis. Does not produce a qualification verdict.
// Usage: node analyze-clean-pilot.js <pilot-output-directory>
const fs=require('fs'), path=require('path');
const root=process.argv[2]; if(!root) throw Error('Pass pilot output directory');
const read=f=>JSON.parse(fs.readFileSync(f,'utf8').replace(/^\uFEFF/,''));
const manifest=read(path.join(root,'pilot-manifest.json'));
if(manifest.blocks!==3)throw Error('Expected three exploratory blocks');
const lanes=['py-0-natural','cpp-1-natural','cpp-0-natural','c-1-natural','py-0-explicit','cpp-1-explicit'];
const groups=new Map(), problems=[];
function p95(a){if(!a.length)throw Error('empty');return a.slice().sort((x,y)=>x-y)[Math.ceil(.95*a.length)-1]}
for(let b=1;b<=3;b++)for(const lane of lanes){
 const dir=path.join(root,`b${b}-${lane}`);let status;
 try{status=read(path.join(dir,'driver-status.json'));if(status.exit!==0)throw Error('driver failed');
 const files=fs.readdirSync(dir).filter(f=>f.endsWith('.json')&&f!=='driver-status.json');
 if(files.length!==2)throw Error(`expected 2 receipts, got ${files.length}`);
 const seen=new Set();
 for(const file of files){const m=read(path.join(dir,file));if(m.status!=='complete'||!['m7','candidate'].includes(m.variant)||seen.has(m.variant))throw Error('invalid receipt');seen.add(m.variant);
 const csv=path.join(dir,file.replace(/\.json$/,'.csv')); const lines=fs.readFileSync(csv,'utf8').trim().split(/\r?\n/);const counts=new Map();
 for(const line of lines){const r=line.split(',');if(r.length!==48||!Number.isFinite(+r[10])||r[46]!=='1')throw Error('malformed or failed delivery');if(+r[7]<=3)continue;
 const arm=m.variant==='m7'?'m7':r[5].endsWith('off')?'off':'on';const scenario=r[4],op=r[6];
 if(!['completion','definition','rename','diagnostics'].includes(op))continue;
 const k=[lane,scenario,op,arm].join('|');if(!groups.has(k))groups.set(k,new Map());let byBlock=groups.get(k);if(!byBlock.has(b))byBlock.set(b,[]);byBlock.get(b).push(+r[10]);counts.set(`${scenario}|${op}|${arm}`,(counts.get(`${scenario}|${op}|${arm}`)||0)+1);
 }
 const natural=lane.endsWith('natural');const scenarios=natural?['stream']:lane.startsWith('py')?['incoming','edit-incoming']:['references','edit-references'];
 for(const s of scenarios)for(const op of natural?['diagnostics']:s.startsWith('edit-')?['completion','definition','rename']:['completion','definition','rename','diagnostics'])for(const arm of m.variant==='m7'?['m7']:['off','on']){
 const expected=natural?12:2;const actual=counts.get(`${s}|${op}|${arm}`)||0;if(actual!==expected)throw Error(`${s}/${op}/${arm}: ${actual} of ${expected}`);
 }
 }
 }catch(e){problems.push(`${dir}: ${e.message}`)}
}
if(problems.length){console.error('INCOMPLETE pilot. No sample-size recommendation.');console.error(problems.join('\n'));process.exit(2)}
// One-sided Gaussian Chernoff bound with Bonferroni across a conservative 56-member
// planned family (24 passive, 32 explicit). Sigma upper bound assumes normal
// independent block influences and df=2, chi-square 5th percentile=0.10258659.
const family=56,alpha=.05,z=Math.sqrt(2*Math.log(family/alpha))+.841621;
console.log('Exploratory only. Fixed-project/time-block assumption unverified.');
console.log('Family planning bound',family,'Gaussian multiplier',z.toFixed(3));
let maxN=0,unresolved=0;
for(const key of [...groups.keys()].filter(k=>k.endsWith('|on')).sort()){
 const prefix=key.slice(0,-2),on=groups.get(key);for(const control of ['m7','off']){
 const other=groups.get(prefix+control);if(!other||[1,2,3].some(b=>!on.has(b)||!other.has(b))){unresolved++;console.log(prefix,control,'missing');continue}
 const diff=blocks=>p95(blocks.flatMap(b=>on.get(b)))-p95(blocks.flatMap(b=>other.get(b)));
 const blocks=[1,2,3],d=diff(blocks),pseudo=blocks.map(b=>3*d-2*diff(blocks.filter(x=>x!==b)));
 const mean=pseudo.reduce((a,x)=>a+x,0)/3;const sd=Math.sqrt(pseudo.reduce((a,x)=>a+(x-mean)**2,0)/2);
 if(!Number.isFinite(sd)||sd===0){unresolved++;console.log(prefix,control,'delta',d.toFixed(2),'variance unresolved');continue}
 const upperSd=sd*Math.sqrt(2/.10258659);
 const op=key.split('|')[2],limit=key.includes('natural')?60:op==='rename'?150:100;
 const headroom=limit-d;
 if(headroom<=0){unresolved++;console.log(prefix,control,'delta',d.toFixed(2),'limit',limit,'no positive headroom');continue}
 const margin=Math.min(key.includes('natural')?5:25,headroom);
 const n=Math.ceil((z*upperSd/margin)**2);maxN=Math.max(maxN,n);
 console.log(prefix,control,'delta',d.toFixed(2),'jackknifeSD',sd.toFixed(2),'upperSD',upperSd.toFixed(2),'planningMargin',margin,'modelN',n);
 }
}
console.log('Largest model N',maxN,'unresolved comparisons',unresolved);
console.log('No fixed N validated. Client-stage and contention-conditioned endpoints need complete attribution.');
