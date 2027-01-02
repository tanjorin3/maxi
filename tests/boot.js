// Opens Maxi with saved planners that use every feature, on every page, iPhone and iPad sizes, as website and as app,
// and fails if anything throws while it starts. Run before every publish: node tests/boot.js index.html [folder for screenshots]
// When a feature saves something new in S, add an example of it to `rich` below.
const {chromium,devices}=require('playwright');const fs=require('fs');const file=process.argv[2],shots=process.argv[3];
const d=new Date(),p=n=>String(n).padStart(2,'0'),k=`${d.getFullYear()}-${p(d.getMonth()+1)}-${p(d.getDate())}`;
const L=[{id:'work',name:'Work',color:'#2443c9',rate:20,track:true},{id:'ex',name:'Bio',color:'#7c4dff',rate:0}];
const ev=(o)=>({title:'X',label:'work',start:k+'T10:00',end:k+'T12:00',...o});
const base={v:1,saved:1,labels:L,events:[],days:{},goals:[],dismissed:[],hidden:[],settings:{},pomo:{log:[]}};
const gd=ev({id:'gd_1',gd:'1',gg:'g',gn:'hype sesh',label:'gd:#7c4dff',title:'Dinner',tz:'America/New_York'});
const rich={...base,events:[gd,ev({id:'a',tz:'America/Chicago',by:'u1',pl:'s1'}),ev({id:'b',due:true,allday:true,start:k+'T00:00',end:k+'T00:00',title:'Bio exam',label:'ex'}),ev({id:'c',repeat:{every:'week',n:1},tasks:[{i:'1',t:'q'}]}),ev({id:'r',sub:'z',label:'bills',due:true,allday:true,repeat:{every:'month',dom:31}}),ev({id:'pj',proj:'p1',label:'focus'}),ev({id:'missing',label:'nolabel'})],
 days:{[k]:{todo:[{i:'1',t:'pin',d:false,p:true},{t:'x',d:true}],note:'hello'}},goals:[{id:'g1',title:'Bio exam',due:k+'T23:00',hours:3,ev:'b',time:1}],projects:[{id:'p1',title:'P',goal:3,due:k,color:'#123456',made:k}],habits:[{id:'h',name:'gym',when:'all',made:k,done:[k]}],subs:[{id:'z',name:'N',price:9,every:'month',start:k,made:1}],sets:[{id:'s1',name:'Trip',color:'#ff5a3c',sp:true}],cals:[],
 pomo:{log:[{d:k,min:25,s:'x',t:Date.now()}],len:{focus:30}},settings:{clock:'24',dates:'dm',skin:'clay',theme:'dark',fonts:{hand:'kalam',date:'fraunces',text:'lora'},ftbg:'sky',tabs:'study,money,timer',lay:{study:[['pomoCard'],['studyCard']]},penC:{p0:'#ff0000'},wid:{cd:'b'},rzW:k+'|x',goalOn:true,goal:100}};
rich.labels=[{...L[0],pay:{every:'2week',end:k,day:k,early:1,cal:1,tax:18}},L[1],{id:'j2',name:'Tutoring',color:'#12a08a',rate:25,track:true,pay:{every:'semi',e1:15,p1:20,e2:31,p2:5,early:1,cal:1}}];
const states={empty:base,start:{...base,settings:{start:k,goalOn:false}},groupDate:{...base,events:[gd]},rich};
(async()=>{const b=await chromium.launch();let bad=0,ran=0;const jobs=[];
for(const [dn,dv] of Object.entries({iphone:devices['iPhone 15 Pro'],se:devices['iPhone SE'],land:devices['iPhone 15 Pro landscape'],duo:{viewport:{width:466,height:678},hasTouch:true,isMobile:true},duoOpen:{viewport:{width:951,height:669},hasTouch:true,isMobile:true},duoUp:{viewport:{width:669,height:951},hasTouch:true,isMobile:true},ipadL:{viewport:{width:1366,height:1024}},ipadL2:{viewport:{width:1180,height:820}},ipadP:{viewport:{width:820,height:1180}}}))
for(const native of [false,true])for(const [sn,st] of Object.entries(states))for(const hash of ['','#week','#month','#study','#money','#import','#prefs','#style','#notifs','#circles','#timer','#more']){
 if(hash&&sn!=='rich')continue;
 jobs.push(async()=>{ran++;
 const {defaultBrowserType,...o}=dv;const c=await b.newContext({...o,serviceWorkers:'block'});const errs=[];
 await c.route('**/*',r=>{const u=r.request().url();if(u.startsWith('http://maxi.test/')){const f=u.slice(17).split(/[?#]/)[0];return f===''?r.fulfill({contentType:'text/html',body:fs.readFileSync(file)}):r.fulfill({status:404,body:''})}return r.abort()});
 await c.addInitScript(([s,n])=>{if(!localStorage.getItem('rounds.v1'))localStorage.setItem('rounds.v1',s);localStorage.setItem('maxi.owner','u1');localStorage.setItem('maxi.noStats','1');
  if(n){const px=new Proxy({},{get:(t,m)=>m==='then'?undefined:m==='addListener'?()=>({remove(){}}):async()=>({pending:[],notifications:[],display:'granted',taps:[],value:null})});
   window.Capacitor={isNativePlatform:()=>true,getPlatform:()=>'ios',Plugins:new Proxy({},{get:()=>px})}}},[JSON.stringify(st),native]);
 const g=await c.newPage();g.on('pageerror',e=>errs.push(e.message));g.on('console',m=>{if(m.type()==='error'&&!/Failed to load resource|ERR_/.test(m.text()))errs.push('console: '+m.text().slice(0,200))});await g.goto('http://maxi.test/'+hash);await g.waitForTimeout(700);
 const r=await g.evaluate(()=>{const v=document.querySelector('.view.on');return{v:v&&v.id,n:v?v.innerText.trim().length:0}});
 const ok=!errs.length&&r.n>20;if(!ok)bad++;if(!ok||process.env.V)console.log(ok?'ok  ':'FAIL',dn,native?'app':'web',sn,hash||'#',JSON.stringify(r),[...new Set(errs)].slice(0,4));
 if(shots&&native&&hash===''&&sn==='groupDate'){await g.evaluate(()=>{for(const i of['home','auth','splash']){const e=document.getElementById(i);if(e)e.style.display='none'}document.querySelectorAll('.scrim.on').forEach(x=>x.classList.remove('on'))});await g.waitForTimeout(400);await g.screenshot({path:`${shots}/${dn}.png`})}
 await c.close()})}
await Promise.all([...Array(6)].map(async()=>{let j;while(j=jobs.shift())await j()}));await b.close();console.log('ran',ran,'failures',bad);process.exit(bad?1:0)})();
