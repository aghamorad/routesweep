import { readFileSync } from 'node:fs';
import { Script, createContext } from 'node:vm';
import assert from 'node:assert/strict';
import test from 'node:test';

// Run the shipped Windows view-model logic only. No WebView, DOM, host commands or network.
const html = readFileSync(new URL('../windows/RouteSweep.Windows/wwwroot/index.html', import.meta.url), 'utf8');
const program = html.match(/<script>([\s\S]*?)<\/script>/)[1].replace(/\bboot\(\);\s*$/, '');
function fixture() {
  const box = createContext({ URLSearchParams, location:{search:''}, localStorage:{getItem:()=>null}, window:{addEventListener(){}}, assert });
  new Script(program).runInContext(box);
  return src => new Script(src).runInContext(box);
}
test('distinct unknown-country cities, unavailable ports and globally ambiguous commands', () => {
  fixture()(`
     app.provider = 'windscribe'; app.managesSystemTunnel = true;
     app.locations = ['North Isles', 'South Isles'].map(country => ({id:country, country, countryCode:'', city:'Shared', node:'Echo'}));
     app.protocols = [{id:'tcp', availability:'LiveTunnel',ports:[443]}, {id:'udp', availability:'Unavailable',ports:[53]}];
     app.selectedPorts = new Set([443,53]); app.selectedProtocols = new Set(['tcp','udp']);
     assert.equal(getGroupedRows('').length, 2);
     assert.deepEqual(Array.from(getAvailablePorts()).join(','), '443');
     for (const gran of ['city', 'datacenter']) {
       app.granularity=gran; app.selectedKeys=new Set([getGroupedRows('')[0].id]); assert.equal(computeTargetCount(),0);
     }
     app.locations.pop(); app.selectedKeys=new Set([getGroupedRows('')[0].id]); assert.equal(computeTargetCount(),1);
  `);
});
test('late provider responses do not replace the current catalog', async () => {
  await fixture()(`(async () => {
    app.uiMode='advanced'; hideBanner=()=>{}; showBanner=()=>{}; initDefaultSelections=()=>{}; renderAll=()=>{};
    let resolveOld;
    api = async path => path.includes('windscribe') ? await new Promise(resolve=>resolveOld=resolve) :
        path.includes('expressvpn') ? {locations:[{id:'fresh'}],protocols:[],status:{}} : {};
    const old = selectProvider('windscribe'); await selectProvider('expressvpn');
    resolveOld({locations:[{id:'late'}],protocols:[],status:{}}); await old;
    assert.equal(app.provider,'expressvpn'); assert.equal(app.locations[0].id, 'fresh');
  })()`);
});
test('failed capability refresh preserves saved route choices', async () => {
  await fixture()(`(async () => {
    app.provider = 'windscribe'; app.managesSystemTunnel = true; app.uiMode = 'simple';
    app.selectedKeys = new Set(['saved']); app.selectedProtocols = new Set(['second']); app.selectedPorts = new Set([8443]);
    hideBanner=()=>{}; showBanner=()=>{}; renderAll=()=>{}; applyProviderStatuses=()=>{};
    api=async path => path.includes('/data') ? {managesSystemTunnel:true, locations:[], protocols:[], status:{}} : {};
    await refreshAll();
    assert.equal([...app.selectedProtocols].join(','), 'second'); assert.equal([...app.selectedPorts].join(','),'8443');
  })()`);
});
test('active status is single flight, does not repaint unchanged rows, and ends after teardown', async () => {
  await fixture()(`(async () => {
    let timer = null, reply, scheduled = 0, stages = 0, controls = 0, urls = [];
    globalThis.setTimeout = cb => { assert.equal(timer, null); timer = cb; return ++scheduled; };
    globalThis.clearTimeout = () => { timer = null; };
    const tick = () => { const cb = timer; assert.ok(cb); timer = null; return cb(); };
    api = path => { urls.push(path); return new Promise(resolve => reply = resolve); };
    renderAll = renderSimplePanel = renderAdvancedServers = renderAdvancedProtocols = () => assert.fail('unchanged setup repainted');
    renderResultsStage = () => { stages++; }; renderExecutionControls = () => { controls++; };
    renderProviderHeader = renderFooterActivity = () => {};
    app.uiMode = 'advanced';
    const initial = {isRunning:true,isStopping:false,resultsEpoch:7,resultsOffset:0,results:[{id:'a'}],completedCount:1,totalCount:3};
    app.snapshot = initial;
    startPolling();
    const active = tick();
    assert.equal(timer,null); assert.ok(urls.at(-1).endsWith('epoch=7&count=1'));
    reply({...initial,results:[],resultsOffset:1,activity:'phase changed'}); await active;
    assert.equal(stages,0); assert.equal(controls,1); assert.ok(timer);
    const add = tick();
    reply({...initial,results:[{id:'b'}],resultsOffset:1,completedCount:2}); await add;
    assert.equal(app.snapshot.results.map(r=>r.id).join(','),'a,b'); assert.equal(stages,1);
    const replace = tick();
    reply({...initial,isRunning:false,isStopping:true,resultsEpoch:8,resultsOffset:0,results:[{id:'replacement'}]}); await replace;
    assert.equal(app.snapshot.results.map(r=>r.id).join(','),'replacement'); assert.ok(timer);
    const final = tick();
    reply({...app.snapshot,isStopping:false,resultsOffset:1,results:[]}); await final;
    assert.equal(timer,null); assert.equal(app.snapshot.results[0].id,'replacement');
    startPolling(); assert.equal(timer,null); // no idle wake
    app.snapshot={...initial,isRunning:true};
    startPolling(); const stale=tick(); stopPolling();
    reply({...initial,results:[{id:'stale'}]}); await stale;
    assert.notEqual(app.snapshot.results[0].id,'stale'); assert.equal(timer,null);
  })()`);
});
test('advanced summary preserves tied winners and ping across failed rows; selection is not a repaint', () => {
  fixture()(`
    app.uiMode='advanced';
    app.snapshot={completedCount:3,totalCount:3};
    const row=(id,score,verdict,pingMs)=>({id,target:{location:{city:id,country:'Test',countryCode:'XX'},routeLabel:'sample'},score,verdict,pingMs});
    const rows=[row('A',1,'Good',21),row('B',1,'Good',null),row('C',5,'Failed',10)];
    const markup=renderAdvancedResultsHtml(rows,false);
    assert.ok(markup.includes('A · SAMPLE')); assert.ok(!markup.includes('B · SAMPLE'));
    assert.ok(markup.includes('10 ms')); assert.equal((markup.match(/<tr class=/g)||[]).length,3);
    const selected = new Set(['old']);
    const clicked = { parentElement:{querySelector:()=>({classList:{remove:()=>selected.delete('old')}})}, classList:{add:()=>selected.add('new')} };
    renderResultsStage = () => assert.fail('selection regenerated table');
    selectResultRow(clicked,'new'); assert.equal([...selected].join(','),'new'); assert.equal(app.advSelectedId,'new');
  `);
});
