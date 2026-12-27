// Executes only shipped rendering/poll callbacks in an isolated JS context (no actual DOM or network).
import {readFileSync} from "node:fs"; import vm from "node:vm"; import {performance} from "node:perf_hooks";
const html=readFileSync(process.argv[2] || new URL("../../windows/RouteSweep.Windows/wwwroot/index.html",import.meta.url),"utf8");
const vmSrc=html.match(/<script>([\s\S]*?)<\/script>/)[1].replace(/\bboot\(\);\s*$/,'');
for(let rep=0;rep<4;rep++){
 const els=new Map();let writes=0,chars=0,cb; const get=id=>{if(!els.has(id))els.set(id,{style:{},classList:{toggle(){},add(){},remove(){}},set innerHTML(s){writes++;chars+=s.length;this.s=s;}});return els.get(id);};
 const box=vm.createContext({URLSearchParams,location:{search:''},localStorage:{getItem:()=>null},window:{addEventListener(){}},document:{getElementById:get,querySelectorAll:()=>[]},setInterval:f=>(cb=f,1),setTimeout:f=>(cb=f,1),clearInterval:()=>{},clearTimeout:()=>{}});
 vm.runInContext(vmSrc,box); vm.runInContext(`
 app.uiMode='advanced';
 const rows=Array.from({length:1200},(_,i)=>({id:'i'+i,target:{location:{city:'City'+i,node:'N',country:'AA',countryCode:'XX'},routeLabel:'TCP'},score:i,verdict:'Good',pingMs:100+i%30}));
 app.locations=rows.map((r,i)=>({...r.target.location,id:'L'+i}));
 const initial = {resultsEpoch:1,resultsOffset:0,results:rows,completedCount:1200,totalCount:1201,isRunning:true,activity:"fixture"};
 app.snapshot=initial; renderAll();
 api= async path=>path.includes('count=1200')?{...initial,results:[],resultsOffset:1200}:initial;
 startPolling();
 `,box);writes=chars=0; const t=performance.now();
 for(let i=0;i<20;i++) await cb();
 console.log(JSON.stringify({ms:performance.now()-t,markupWrites:writes,markupChars:chars,tableRows:(get('tour-results').s.match(/<tr class=/g)||[]).length}));
}
