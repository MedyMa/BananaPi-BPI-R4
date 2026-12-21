// node cpu-page.cjs LUCI_FEED BEFORE_JS AFTER_JS
const {chromium}=require('playwright');
const fs=require('node:fs'),assert=require('node:assert/strict');
const [feed,oldFile,newFile]=process.argv.slice(2);
const read=p=>fs.readFileSync(p,'utf8');
async function run(b,width) {
 const p=await b.newPage({offline:true,viewport:{width,height:870}});
 const errors=[];
 p.on('pageerror',e=>errors.push(e.message));
 await p.setContent('<main></main>');
 await p.addScriptTag({content:read(feed+'/modules/luci-base/htdocs/luci-static/resources/luci.js')});
 await p.clock.install({time:new Date('2026-01-01T00:00:00Z')});
 await p.clock.pauseAt(new Date('2026-01-01T00:00:01Z'));
 const rows=await p.evaluate(async ([old,src])=>{
  window.L=Object.create(LuCI.prototype);
  const E=L.dom.create.bind(L.dom);
  const input={board:{model:'Banana Pi BPI-R4',board_name:'bananapi,bpi-r4',system:'aarch64'},
   info:{},getCPUInfo:{cpuinfo:'Cortex-A73 x 4 (1100MHz)'},getCPUBench:{cpubench:''},getUnixtime:0,
   getVersion:{branch:'LuCI',revision:'test'},getAccelerationStatus:{},getTempInfo:{}};
  window.queue=[{cpuusage:'?'}];window.calls=0;
  const rpc={declare:o=>()=> {
   if(o.method!=='getCPUUsage')return Promise.resolve(input[o.method]);
   calls++;const r=queue.shift();
   if(r==='wait')return new Promise(resolve=>{window.release=resolve;});
   if(r==='fail')return Promise.reject(Error('offline'));
   return Promise.resolve(r);
  }};
  window.make=s=>new Function('baseclass','fs','rpc','uci','E','L','_',s)(
   {extend:x=>x},{},rpc,{load:()=>Promise.resolve(),get:()=>null},E,L,s=>s);
  const render=async v=>document.querySelector('main').replaceChildren(v.render(await v.load()));
  const readRows=()=>Array.from(document.querySelectorAll('tr'),r=>[r.cells[0].textContent,r.cells[1].textContent]);
  await render(make(old));const before=readRows();
  window.v=make(src);window.calls=0;
  window.refresh=async(...responses)=>{queue.push(...responses);await render(v);};
  window.cpu=()=>readRows().find(r=>r[0]==='CPU usage (%)')[1];
  await refresh({state:'warming'},{state:'fresh',cpuusage:'0%',age_ms:0});
  return [before,readRows()];
 },[read(oldFile),read(newFile)]);
 const unaffected=r=>r.filter(x=>!['CPU usage (%)','Hardware acceleration engines'].includes(x[0]));
 assert.deepEqual(rows[0].map(x=>x[0]),rows[1].map(x=>x[0]));
 assert.deepEqual(unaffected(rows[0]),unaffected(rows[1]));
 assert.equal(rows[1].find(r=>r[0]==='Architecture')[1],'Cortex-A73 x 4 (1100MHz)');
 const check=async expected=>assert.equal(await p.evaluate(()=>cpu()),expected);
 await check('—');await p.clock.runFor(349);assert.equal(await p.evaluate(()=>calls),1);
 await p.clock.runFor(1);await check('0%');assert.equal(await p.evaluate(()=>calls),2);
 await p.evaluate(()=>refresh('fail'));await check('0% *');
 await p.clock.runFor(7999);await check('0% *');await p.clock.runFor(1);await check('—');
 await p.evaluate(()=>refresh({state:'fresh',cpuusage:'100%',age_ms:0}));await check('100%');
 await p.evaluate(()=>refresh({state:'cached',cpuusage:'100%',age_ms:7999}));await check('100% *');
 await p.clock.runFor(1);await check('—');
 await p.evaluate(()=>refresh('wait'));await p.clock.runFor(1200);
 await p.evaluate(()=>release({state:'fresh',cpuusage:'92%',age_ms:0}));await check('—');
 await p.evaluate(()=>refresh('wait'));
 await p.evaluate(()=>refresh({state:'fresh',cpuusage:'47%',age_ms:0}));
 await p.evaluate(()=>release({state:'fresh',cpuusage:'12%',age_ms:0}));await check('47%');
 await p.evaluate(()=>refresh({state:'warming'},{state:'warming'}));await p.clock.runFor(1000);
 await check('—');assert.equal(await p.evaluate(()=>calls),10);
 assert.deepEqual(errors,[]);
 console.log('PASS',width,'layout and MHz, warm once, 0/100, stale, expiry, timeout, late reply, concurrent renders');
 await p.close();
}
(async()=>{const b=await chromium.launch({executablePath:process.env.CHROMIUM||'/usr/bin/chromium',args:['--no-sandbox']});
 try{for(const w of [390,1280])await run(b,w);}finally{await b.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
