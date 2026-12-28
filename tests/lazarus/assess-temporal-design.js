// Synthetic calibration of the proposed matched-block percentile bootstrap.
// This is a sensitivity analysis, never native evidence or a qualification pass.
// Usage: node assess-temporal-design.js [simulations] [bootstrap-replicates] [blocks]
const simulations = +(process.argv[2] || 100);
const replicates = +(process.argv[3] || 20000);
const blocks = +(process.argv[4] || 30);
if (![simulations, replicates, blocks].every(Number.isSafeInteger) || simulations < 1 || replicates < 20 || blocks < 2) throw Error('Invalid counts');
let state = 8303;
function uniform() {
  state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
  return (state + 0.5) / 4294967296;
}
function normal() { return Math.sqrt(-2 * Math.log(uniform())) * Math.cos(2 * Math.PI * uniform()); }
function quantile(a, p) { return a.slice().sort((x,y) => x-y)[Math.max(0, Math.ceil(p*a.length)-1)]; }
function ar(rho, previous, first) { return first ? normal() : rho*previous + Math.sqrt(1-rho*rho)*normal(); }
function trial(rho) {
  let common=0, on=0, off=0;
  const a=[], b=[];
  for(let i=0;i<blocks;i++) {
    common=ar(rho,common,!i); on=ar(rho,on,!i); off=ar(rho,off,!i);
    a.push([]); b.push([]);
    for(let j=0;j<2;j++) {
      // Equal marginal variance, known population p95 difference of 10 ms.
      a[i].push(500+10+12*common+8*on+5*normal());
      b[i].push(500+12*common+8*off+5*normal());
    }
  }
  const draws=[];
  for(let r=0;r<replicates;r++) {
    const x=[], y=[];
    for(let i=0;i<blocks;i++) { const k=Math.floor(uniform()*blocks); x.push(...a[k]); y.push(...b[k]); }
    draws.push(quantile(x,.95)-quantile(y,.95));
  }
  return quantile(draws,1-.05/84) >= 10;
}
function wilson(success,n) {
  const z=1.95996398454, p=success/n, d=1+z*z/n;
  const mid=(p+z*z/(2*n))/d, half=z*Math.sqrt(p*(1-p)/n+z*z/(4*n*n))/d;
  return [mid-half,mid+half].map(x=>+x.toFixed(4));
}
const results=[];
for(const rho of [0,.4,.8]) {
  let covered=0;
  for(let s=0;s<simulations;s++) if(trial(rho)) covered++;
  results.push({rho,covered,simulations,coverage:covered/simulations,wilson95:wilson(covered,simulations)});
}
console.log(JSON.stringify({kind:'synthetic sensitivity only',seed:8303,blocks,replicates,
  marginalNominal:1-.05/84,results,limitations:'Illustrative 84-comparison family with separate explicit scenarios. Gaussian stationary AR(1), two attempts per block; marginal coverage only. No empirical dependence or simultaneous coverage established.'},null,2));
