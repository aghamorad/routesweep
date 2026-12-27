// Optional real-renderer gate. Supply a local playwright installation and browser;
// this uses a disposable, offline context and fulfills its one document in memory.
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const assert = require('node:assert/strict');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');
const source = readFileSync(join(__dirname,'../windows/RouteSweep.Windows/wwwroot/index.html'),'utf8');
(async () => {
  const browser = await chromium.launch({executablePath:process.env.CHROMIUM_PATH || undefined, chromiumSandbox:true, headless:true,
    args:['--disable-component-update','--disable-background-networking','--disable-extensions','--host-resolver-rules=MAP * ~NOTFOUND','--disable-sync']});
  try {
    const ctx = await browser.newContext({offline:true,serviceWorkers:'block'}), page = await ctx.newPage();
    const seen = [];
    await ctx.route('**/*', route => {
      seen.push(route.request().url());
      return route.request().url() === 'https://fixture.invalid/' ? route.fulfill({contentType:'text/html',
        body:source.replace(/\bboot\(\);\s*<\/script>/,'</script>')}) : route.abort();
    });
    await page.goto('https://fixture.invalid/');
    for (const mode of ['simple','advanced']) {
      const outcome = await page.evaluate(mode => {
        app.uiMode = mode; app.advSort='ping'; app.advSelectedId=null;
        const make = (id,score,pingMs,verdict) => ({id,score,pingMs,verdict,target:{location:{city:id,node:id,country:'Test',countryCode:'XX'},routeLabel:'TCP',proto:'tcp'}});
        const rows=[make('old-failed',10,6,'Failed'),make('old-winner',3,20,'Good'),make('old-last',5,50,'Good')];
        app.snapshot={resultsEpoch:1,results:rows,completedCount:3,totalCount:5,isRunning:true,plainPhase:'Testing'};
        renderResultsStage();
        const stage=document.getElementById('tour-results'), selector=mode==='advanced' ? 'tbody tr' : '.ranked-item';
        const retained=Array.from(stage.querySelectorAll(selector)).find(n=>n.textContent.includes('old-last'));
        if (mode==='advanced') retained.click();
        const delta=[make('new-winner',1,20,'Good'),make('also-tied',1,null,'Good'),make('new-fast',7,1,'Failed')];
        rows.push(...delta); app.snapshot.completedCount=6; app.snapshot.totalCount=6; app.snapshot.isRunning=false;
        if(!patchResultView(3,delta)) throw new Error('did not patch');
        const nodes=Array.from(stage.querySelectorAll(selector)); const kept=nodes.includes(retained);
        const first=nodes.map(n=>n.innerText);
        const normalize=() => stage.innerHTML.replace(/>\s+</g,'><').trim();
        const before=normalize(); renderResultsStage(); const reference=normalize();
        return {kept, count:nodes.length, equivalent:before===reference,selected:app.advSelectedId,first};
      },mode);
      assert.equal(outcome.kept,true,mode+': unchanged row must survive append');
      assert.equal(outcome.count,6); assert.equal(outcome.equivalent,true,mode+': incremental result must match full render');
      if(mode==='advanced') assert.equal(outcome.selected,'old-last');
      console.log('PASS '+mode+' stable insert, ties, winner, final state and exact full-render equivalence');
    }
    assert.deepEqual(seen,['https://fixture.invalid/']); await ctx.close();
  } finally { await browser.close(); }
})().catch(err=>{console.error(err);process.exitCode=1;});
