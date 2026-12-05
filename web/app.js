(function(){
'use strict';
const D=window.DEPLOY, LOOPS=window.LOOPS;
const $=s=>document.querySelector(s);
const C={
  base:{rpc:'https://sepolia.base.org',scan:'https://sepolia.basescan.org',gap:1050,span:200},
  lasna:{rpc:'https://lasna-rpc.rnk.dev/',scan:'https://lasna.reactscan.net',gap:120,span:29000}
};
const ADDR={oracle:[D.oracle,'base'],morpho:[D.morpho,'base'],reactive:[D.reactive,'lasna'],proxy:[D.proxy,'base'],vault:[D.vault,'base'],tUSD:[D.tUSD,'base'],tWETH:[D.tWETH,'base']};
const short=(a,n=6)=>a.slice(0,n)+'…'+a.slice(-4);
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const nf=new Intl.NumberFormat('en-US');
const fmt=(v,dp=2,d=18)=>{
  const s=v.toString().padStart(d+1,'0'),i=s.slice(0,s.length-d),f=s.slice(s.length-d).padEnd(dp,'0').slice(0,dp);
  return nf.format(BigInt(i))+(dp?'.'+f:'');
};
const txUrl=(c,h)=>C[c].scan+'/tx/'+h;
const adUrl=(c,a)=>C[c].scan+'/address/'+a;

/* rpc: per-host gate keeps public-RPC rate limits (25 req/s on Base) */
const gates={};
async function post(url,calls){
  const body=calls.map((c,i)=>({jsonrpc:'2.0',id:i,method:c[0],params:c[1]}));
  const res=await fetch(url,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)});
  const j=await res.json(), out=[];
  for(const r of Array.isArray(j)?j:[j]) if(r.id!=null) out[r.id]=r;
  return out;
}
function rpc(chain,calls){
  const {rpc:url,gap}=C[chain];
  const run=async()=>{
    const out=new Array(calls.length);
    for(let i=0;i<calls.length;i+=20){
      let idx=calls.slice(i,i+20).map((_,k)=>i+k);
      for(let t=0;t<4&&idx.length;t++){
        if(t) await sleep(1100);
        let rs; try{rs=await post(url,idx.map(k=>calls[k]))}catch(e){rs=[]}
        const again=[];
        idx.forEach((k,n)=>{
          const r=rs[n]||{error:{message:'no reply'}};
          if(r.error) (r.error.code===-32007||!rs[n])?again.push(k):(out[k]=new Error(r.error.message));
          else out[k]=r.result;
        });
        idx=again;
      }
      idx.forEach(k=>out[k]=new Error('rate limited'));
      if(i+20<calls.length) await sleep(gap);
    }
    return out;
  };
  const p=(gates[url]||Promise.resolve()).then(run);
  gates[url]=p.catch(()=>{}).then(()=>sleep(gap));
  return p;
}
const pad=h=>h.replace(/^0x/,'').toLowerCase().padStart(64,'0');
const ec=(to,sel,...args)=>['eth_call',[{to,data:sel+args.map(pad).join('')},'latest']];
const words=h=>{const s=h.slice(2),a=[];for(let i=0;i<s.length;i+=64)a.push(BigInt('0x'+s.slice(i,i+64)));return a};
const hex=n=>'0x'+n.toString(16);
const SEL={totalAssets:'0x01e1d114',totalShares:'0x3a98ef39',balanceOf:'0x70a08231',price:'0xa035b1fe',market:'0x5c60e39a',position:'0x93c52062',
  tba:'0x1aad44c2',tbs:'0x136cf1f7',count:'0x2ebfd2ea',positions:'0x55f57510',health:'0xe2d8ebee',borrowers:'0x7924d93f'};

/* ledger rows */
function mount(el,rows){
  el.innerHTML=rows.map(r=>r==='-'?'<div class="row sep" style="padding:0;margin-top:6px"></div>'
    :typeof r==='string'?'<div class="sub-h">'+r+'</div>'
    :'<div class="row"><span>'+r[1]+'</span><i></i><b id="'+r[0]+'">…</b><u>'+(r[2]||'')+'</u></div>').join('');
}
const prev={};
function set(id,txt){
  const el=document.getElementById(id); if(!el) return;
  el.textContent=txt;
  if(prev[id]!==undefined&&prev[id]!==txt){el.classList.remove('tick');void el.offsetWidth;el.classList.add('tick')}
  prev[id]=txt;
}
mount($('#c-vault'),[['v-ta','Pool value','tUSD'],['v-loan','Loan token held','tUSD'],['v-coll','Seized collateral held','tWETH'],['v-sh','Shares outstanding',''],['v-pps','Pool value per share','tUSD'],'-',['v-px','Oracle price','tUSD'],['v-peak','Debt repaid, 10 recorded loops','tUSD']]);
mount($('#c-morpho'),[['m-sup','Total supply','tUSD'],['m-bor','Total borrow','tUSD'],['m-ut','Utilization','%'],['m-lltv','LLTV','%'],['m-upd','Last accrual','UTC'],'-','Borrower '+short(D.borrower),['m-col','Collateral','tWETH'],['m-bs','Borrow shares','']]);
mount($('#c-react'),[['r-px','Price seen','tUSD'],['r-n','Tracked borrowers',''],['r-tba','Total borrow assets','tUSD'],['r-tbs','Total borrow shares',''],'-','Borrower '+short(D.borrower),['r-col','Collateral','tWETH'],['r-bs','Borrow shares',''],['r-debt','Debt (Morpho rounding)','tUSD'],['r-max','Max debt at LLTV','tUSD'],['r-hf','Health','']]);

let S=null;
async function readState(){
  const b=D.borrower;
  const pBase=rpc('base',[['eth_blockNumber',[]],ec(D.vault,SEL.totalAssets),ec(D.vault,SEL.totalShares),ec(D.tUSD,SEL.balanceOf,D.vault),ec(D.tWETH,SEL.balanceOf,D.vault),ec(D.oracle,SEL.price),ec(D.morpho,SEL.market,D.marketId),ec(D.morpho,SEL.position,D.marketId,b)]);
  const pLas=rpc('lasna',[['eth_blockNumber',[]],ec(D.reactive,SEL.price),ec(D.reactive,SEL.tba),ec(D.reactive,SEL.tbs),ec(D.reactive,SEL.count)]);
  const [bs,ls]=await Promise.all([pBase,pLas]);
  const bad=[...bs,...ls].find(x=>x instanceof Error); if(bad) throw bad;
  const n=Number(words(ls[4])[0]);
  const list=n?await rpc('lasna',Array.from({length:Math.min(n,4)},(_,i)=>ec(D.reactive,SEL.borrowers,hex(i))).concat([ec(D.reactive,SEL.positions,b),ec(D.reactive,SEL.health,b)])):[];
  const m=words(bs[6]),p=words(bs[7]);
  S={bBlock:parseInt(bs[0],16),lBlock:parseInt(ls[0],16),ta:words(bs[1])[0],ts:words(bs[2])[0],loan:words(bs[3])[0],coll:words(bs[4])[0],px:words(bs[5])[0],
     sup:m[0],bor:m[2],upd:m[4],mcol:p[2],mbs:p[1],
     rpx:words(ls[1])[0],tba:words(ls[2])[0],tbs:words(ls[3])[0],n,
     rcol:list.length?words(list[list.length-2])[0]:0n,rbs:list.length?words(list[list.length-2])[1]:0n,
     debt:list.length?words(list[list.length-1])[0]:0n,max:list.length?words(list[list.length-1])[1]:0n};
}
const SEIZED=LOOPS.reduce((a,l)=>a+BigInt(l.seized),0n), REPAID=LOOPS.reduce((a,l)=>a+BigInt(l.repaid),0n);
function renderState(){
  const s=S; if(!s) return;
  set('hb',nf.format(s.bBlock)); set('hl',nf.format(s.lBlock));
  for(const id of ['pb','pl']){const e=$('#'+id);e.classList.remove('beat');void e.offsetWidth;e.classList.add('beat')}
  set('v-ta',fmt(s.ta)); set('v-loan',fmt(s.loan)); set('v-coll',fmt(s.coll,4)); set('v-sh',fmt(s.ts));
  set('v-pps',s.ts?fmt(s.ta*10n**18n/s.ts,4):'n/a'); set('v-px',fmt(s.px,2,36)); set('v-peak',fmt(REPAID));
  set('m-sup',fmt(s.sup)); set('m-bor',fmt(s.bor));
  set('m-ut',s.sup?(Number(s.bor*10000n/s.sup)/100).toFixed(2):'0.00'); set('m-lltv',(Number(BigInt(D.lltv)/10n**14n)/100).toFixed(0));
  set('m-upd',new Date(Number(s.upd)*1000).toISOString().slice(11,19));
  set('m-col',fmt(s.mcol,4)); set('m-bs',fmt(s.mbs,0,0));
  set('r-px',fmt(s.rpx,2,36)); set('r-n',String(s.n)); set('r-tba',fmt(s.tba)); set('r-tbs',fmt(s.tbs,0,0));
  set('r-col',fmt(s.rcol,4)); set('r-bs',fmt(s.rbs,0,0)); set('r-debt',fmt(s.debt)); set('r-max',fmt(s.max));
  set('r-hf',s.debt?(Number(s.max*10000n/s.debt)/10000).toFixed(4):'no debt');
  $('#state-note').textContent='eth_call at head, Base '+nf.format(s.bBlock)+' · Lasna '+nf.format(s.lBlock)+' · '+new Date().toISOString().slice(11,19)+' UTC';
  const chk=[
    ['Reactive price equals Base oracle price',s.rpx===s.px,fmt(s.rpx,2,36)+' vs '+fmt(s.px,2,36)],
    ['Reactive collateral equals Morpho collateral',s.rcol===s.mcol,fmt(s.rcol,4)+' vs '+fmt(s.mcol,4)+' tWETH'],
    ['Reactive borrow shares equal Morpho borrow shares',s.rbs===s.mbs,s.rbs+' vs '+s.mbs],
    ['Vault collateral equals sum seized, 10 recorded loops',s.coll===SEIZED,fmt(s.coll,4)+' vs '+fmt(SEIZED,4)+' tWETH']
  ];
  $('#parity').innerHTML=chk.map(c=>'<li><span class="tag '+(c[1]?'ok':'bad')+'">'+(c[1]?'MATCH':'DIFF')+'</span><span>'+c[0]+'</span><span>'+c[2]+'</span></li>').join('');
}

/* evidence */
const meanS=LOOPS.reduce((a,l)=>a+l.seconds,0)/LOOPS.length, meanB=LOOPS.reduce((a,l)=>a+l.blocks,0)/LOOPS.length, totB=LOOPS.reduce((a,l)=>a+l.blocks,0);
$('#s-n').textContent=LOOPS.length+' / '+LOOPS.length;
$('#s-mean').innerHTML=meanS.toFixed(1)+' <small>s</small>';
$('#s-max').innerHTML=Math.max(...LOOPS.map(l=>l.seconds))+' <small>s</small>';
$('#s-blk').textContent=meanB.toFixed(1);
$('#tape-total').textContent=(totB*0.2).toFixed(1)+' s ('+totB+' blocks)';
$('#tape').innerHTML=LOOPS.map((l,i)=>'<div class="seg" role="listitem" data-i="'+i+'" style="--w:'+l.blocks+'" title="Loop '+l.loop+': '+l.blocks+' blocks, '+l.seconds+' s by block timestamps"><b>'+String(l.loop).padStart(2,'0')+'</b><span>'+l.blocks+' blk</span></div>').join('');
$('#ruler').innerHTML=Array.from({length:Math.floor(totB/5)+1},(_,k)=>'<i class="s" style="left:'+(k*500/totB)+'%"></i><em style="left:'+(k*500/totB)+'%">'+k+' s</em>').join('');
const short10=h=>h.slice(0,10)+'…'+h.slice(-6);
$('#loops tbody').innerHTML=LOOPS.map((l,i)=>'<tr data-i="'+i+'"><td class="liq">'+l.loop+'</td><td class="r">'+nf.format(l.originBlock)+'</td>'
 +'<td><a href="'+txUrl('base',l.originTx)+'">'+short10(l.originTx)+'</a></td>'
 +'<td><a href="'+txUrl('lasna',l.reactiveTx)+'">'+short10(l.reactiveTx)+'</a></td><td class="r" id="lb'+i+'">…</td>'
 +'<td><a href="'+txUrl('base',l.callbackTx)+'">'+short10(l.callbackTx)+'</a></td><td class="r">'+nf.format(l.callbackBlock)+'</td>'
 +'<td class="r">'+l.blocks+'</td><td class="r">'+l.seconds+' s</td><td class="r">'+fmt(BigInt(l.repaid))+'</td><td class="r">'+fmt(BigInt(l.seized),4)+'</td><td id="vc'+i+'">…</td></tr>').join('');

const T_LIQ='0x88f90dd69b07d43ec66ce1969eb49e75dccbee4ba24c64f20ef3915b368f4e87';
async function verify(){
  const [bs,ls]=await Promise.all([
    rpc('base',LOOPS.flatMap(l=>[['eth_getTransactionReceipt',[l.originTx]],['eth_getTransactionReceipt',[l.callbackTx]]])),
    rpc('lasna',LOOPS.map(l=>['eth_getTransactionReceipt',[l.reactiveTx]]))]);
  let ok=0;
  LOOPS.forEach((l,i)=>{
    const o=bs[2*i],c=bs[2*i+1],r=ls[i];
    const good=o&&c&&r&&!(o instanceof Error)&&!(c instanceof Error)&&!(r instanceof Error)
      &&o.status==='0x1'&&parseInt(o.blockNumber,16)===l.originBlock
      &&c.status==='0x1'&&parseInt(c.blockNumber,16)===l.callbackBlock
      &&r.logs.some(x=>x.address.toLowerCase()===D.reactive.toLowerCase()&&x.topics[0]===T_LIQ);
    if(good) ok++;
    $('#lb'+i).textContent=r&&!(r instanceof Error)?nf.format(parseInt(r.blockNumber,16)):'n/a';
    $('#vc'+i).innerHTML='<span class="tag '+(good?'ok':'bad')+'">'+(good?'3 / 3':'FAIL')+'</span>';
  });
  $('#verify-note').textContent='Receipts re-read just now from both RPCs: '+ok+' of '+LOOPS.length+' loops confirmed. Origin and callback receipts succeed in the recorded blocks, and the Lasna receipt carries a LiquidationRequested log from the reactive contract.';
}

/* replay */
let rid=0;
function replay(i){
  const l=LOOPS[i], id=++rid, dur=l.blocks*200, still=matchMedia('(prefers-reduced-motion:reduce)').matches;
  document.querySelectorAll('.seg,#loops tbody tr').forEach(e=>e.classList.toggle('sel',+e.dataset.i===i));
  $('#rp-name').textContent='loop '+l.loop;
  $('#rp-from').textContent='price tick, Base block '+nf.format(l.originBlock);
  $('#rp-to').textContent='liquidation, Base block '+nf.format(l.callbackBlock)+' (+'+l.blocks+')';
  const fl=$('.flow'),fill=$('#fill'),n=[$('#n1'),$('#n2'),$('#n3')];
  n.forEach(e=>e.classList.remove('on','busy','hit')); fl.classList.remove('fly');
  fill.style.transition='none'; fill.style.width='0'; void fill.offsetWidth;
  const done=()=>{n[1].classList.remove('busy');n[1].classList.add('on');fl.classList.remove('fly');n[2].classList.add('hit');fill.style.width='100%';$('#clock').textContent=(dur/1000).toFixed(2)+' s'};
  if(still){n[0].classList.add('on');return done()}
  n[0].classList.add('on');n[1].classList.add('busy');fl.classList.add('fly');
  fill.style.transition='width '+dur+'ms linear'; fill.style.width='100%';
  const t0=performance.now();
  (function tick(){if(id!==rid)return;const t=Math.min(performance.now()-t0,dur);$('#clock').textContent=(t/1000).toFixed(2)+' s';t<dur?requestAnimationFrame(tick):done()})();
}
let cur=LOOPS.length-1;
document.addEventListener('click',e=>{
  const s=e.target.closest('.seg'); if(s){cur=+s.dataset.i;replay(cur);$('#loop').scrollIntoView({behavior:'smooth',block:'start'})}
  if(e.target.id==='rp-btn') replay(cur);
});
replay(cur);
new IntersectionObserver((es,ob)=>{if(es[0].isIntersecting){ob.disconnect();replay(cur)}},{threshold:.5}).observe($('.flow'));

/* feed */
const EV={
 '0xb9168861f131a7992987b3c9e44fe057f7b591a896e993733bbf17ce8b5f21b1':['Backstopped','base',1,(l,w)=>['borrower '+short(ad(l.topics[1])),'repaid '+fmt(w[0])+' tUSD, seized '+fmt(w[1],4)+' tWETH, origin block '+nf.format(w[2])]],
 '0x88f90dd69b07d43ec66ce1969eb49e75dccbee4ba24c64f20ef3915b368f4e87':['LiquidationRequested','lasna',1,(l,w)=>['borrower '+short(ad(l.topics[1])),'debt '+fmt(w[1])+' above max '+fmt(w[2])+', origin block '+nf.format(w[0])]],
 '0x90890809c654f11d6e72a28fa60149770a0d11ec6c92319d6ceb2bb0a4ea1a15':['Deposit','base',0,(l,w)=>['owner '+short(ad(l.topics[1])),fmt(w[0])+' tUSD for '+fmt(w[1])+' shares']],
 '0x02f25270a4d87bea75db541cdfe559334a275b4a233520ed6c0a2429667cca94':['Withdraw','base',0,(l,w)=>['owner '+short(ad(l.topics[1])),fmt(w[1])+' tUSD and '+fmt(w[2],4)+' tWETH for '+fmt(w[0])+' shares']],
 '0x70ad1e2e96325b50c78e11249aaab9da21260ac9e5eb134c0fe2430bdb4519f9':['Skipped','base',0,(l,w)=>['borrower '+short(ad(l.topics[1])),'origin block '+nf.format(w[0])]],
 '0xe974a254e82491c66cc335f25b82f3b2af021be01b5be11397e75ef15afe63fe':['PriceSeen','lasna',0,(l,w)=>['oracle tick',fmt(w[0],2,36)+' tUSD per tWETH, origin block '+nf.format(w[1])]]
};
const ad=t=>'0x'+t.slice(26);
const feed=new Map(); let feedLoaded=false, bHead=0, lHead=0, bScanned=0, lScanned=0;
function addLogs(chain,logs){
  let fresh=0;
  for(const l of logs){
    const k=l.transactionHash+':'+l.logIndex; if(feed.has(k)) continue;
    const d=EV[l.topics[0]]; if(!d) continue;
    feed.set(k,{chain,name:d[0],liq:d[2],blk:parseInt(l.blockNumber,16),ts:l.blockTimestamp?parseInt(l.blockTimestamp,16):0,tx:l.transactionHash,who:d[3](l,words(l.data))[0],txt:d[3](l,words(l.data))[1],li:parseInt(l.logIndex,16),fresh:feedLoaded});
    fresh++;
  }
  return fresh;
}
const ago=ts=>{const s=Math.max(0,Math.floor(Date.now()/1000-ts));return s<90?s+' s':s<5400?Math.round(s/60)+' min':s<172800?(s/3600).toFixed(1)+' h':Math.round(s/86400)+' d'};
function renderFeed(note){
  const rows=[...feed.values()].sort((a,b)=>(b.ts-a.ts)||(b.blk-a.blk)||(b.li-a.li)).slice(0,40);
  $('#evlist').innerHTML=rows.length?rows.map(e=>'<div class="ev'+(e.liq?' liq':'')+(e.fresh?' new':'')+'"><span class="ch">'+(e.chain==='base'?'BASE':'LASNA')+'</span><span class="nm">'+e.name+'</span><span class="bd">'+e.who+' · '+e.txt+'</span><span class="bn">'+nf.format(e.blk)+'</span><span class="age">'+(e.ts?ago(e.ts)+' ago':'')+'</span><a href="'+txUrl(e.chain,e.tx)+'">tx ↗</a></div>').join(''):'<div class="empty">No events in the scanned window.</div>';
  rows.forEach(e=>e.fresh=false);
  if(note) $('#feed-note').textContent=note;
}
const logsCall=(addr,from,to)=>['eth_getLogs',[{address:addr,fromBlock:hex(from),toBlock:hex(to)}]];
async function feedInit(){
  const [bh,lh]=await Promise.all([rpc('base',[['eth_blockNumber',[]]]),rpc('lasna',[['eth_blockNumber',[]]])]);
  bHead=parseInt(bh[0],16); lHead=parseInt(lh[0],16);
  const bq=[],lq=[];
  for(let k=0;k<20;k++) bq.push(logsCall(D.vault,bHead-(k+1)*200+1,bHead-k*200));
  for(let k=0;k<3;k++) lq.push(logsCall(D.reactive,lHead-(k+1)*29000+1,lHead-k*29000));
  const [br,lr]=await Promise.all([rpc('base',bq),rpc('lasna',lq)]);
  br.forEach(r=>Array.isArray(r)&&addLogs('base',r)); lr.forEach(r=>Array.isArray(r)&&addLogs('lasna',r));
  bScanned=bHead; lScanned=lHead;
  const liveCount=[...feed.values()].filter(e=>e.chain==='base').length;
  renderFeed('last 4,000 Base blocks and 87,000 Lasna blocks via eth_getLogs');
  if(liveCount<12){
    const a=LOOPS[0].originBlock-100,z=LOOPS[LOOPS.length-1].callbackBlock,wq=[];
    for(let f=a;f<=z;f+=200) wq.push(logsCall(D.vault,f,Math.min(f+199,z)));
    const wr=await rpc('base',wq); wr.forEach(r=>Array.isArray(r)&&addLogs('base',r));
    renderFeed('recent window of Base and Lasna, plus the vault logs of the recorded loop window, via eth_getLogs');
  }
  await fillTs();
  feedLoaded=true; renderFeed();
}
async function fillTs(){
  for(const chain of ['base','lasna']){
    const miss=[...new Set([...feed.values()].filter(e=>e.chain===chain&&!e.ts).map(e=>e.blk))].slice(0,20);
    if(!miss.length) continue;
    const bl=await rpc(chain,miss.map(b=>['eth_getBlockByNumber',[hex(b),false]]));
    const m=Object.fromEntries(miss.map((b,i)=>[b,bl[i]&&bl[i].timestamp?parseInt(bl[i].timestamp,16):0]));
    feed.forEach(e=>{if(e.chain===chain&&!e.ts)e.ts=m[e.blk]||0});
  }
}
async function feedPoll(){
  const [bh,lh]=await Promise.all([rpc('base',[['eth_blockNumber',[]]]),rpc('lasna',[['eth_blockNumber',[]]])]);
  const nb=parseInt(bh[0],16),nl=parseInt(lh[0],16);
  const bq=[],lq=[];
  for(let f=Math.max(bScanned+1,nb-799);f<=nb;f+=200) bq.push(logsCall(D.vault,f,Math.min(f+199,nb)));
  if(nl>lScanned) lq.push(logsCall(D.reactive,Math.max(lScanned+1,nl-28999),nl));
  const [br,lr]=await Promise.all([bq.length?rpc('base',bq):[],lq.length?rpc('lasna',lq):[]]);
  let fresh=0;
  br.forEach(r=>Array.isArray(r)&&(fresh+=addLogs('base',r))); lr.forEach(r=>Array.isArray(r)&&(fresh+=addLogs('lasna',r)));
  if(!br.some(r=>r instanceof Error)) bScanned=nb; if(!lr.some(r=>r instanceof Error)) lScanned=nl;
  if(fresh) await fillTs();
  renderFeed();
}

/* footer */
$('#mid').textContent=D.marketId;
$('#addrs').innerHTML=Object.entries(ADDR).map(([k,[a,c]])=>'<div><span>'+k+' · '+(c==='base'?'Base Sepolia':'Lasna')+'</span><a href="'+adUrl(c,a)+'">'+a+'</a></div>').join('');
document.querySelectorAll('a[data-a]').forEach(a=>{const [ad_,c]=ADDR[a.dataset.a];a.href=adUrl(c,ad_);a.title=ad_;});

/* run */
let busy=false;
async function cycle(){
  if(busy||document.hidden) return; busy=true;
  try{await readState();renderState()}catch(e){$('#state-note').textContent='RPC busy, retrying: '+e.message}
  try{if(feedLoaded) await feedPoll()}catch(e){}
  busy=false;
}
(async()=>{
  try{await readState();renderState()}catch(e){$('#state-note').textContent='RPC busy, retrying: '+e.message}
  const f=feedInit().catch(e=>{$('#feed-note').textContent='feed retrying: '+e.message});
  verify().catch(e=>{$('#verify-note').textContent='receipt check retrying: '+e.message});
  await f;
  setInterval(cycle,10000);
})();

})();
