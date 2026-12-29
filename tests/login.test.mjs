import test from 'node:test'
import assert from 'node:assert/strict'
import {webcrypto} from 'node:crypto'
if(!globalThis.crypto)globalThis.crypto=webcrypto

test('Guest registration needs no login; edit and administration have separate login flows',async()=>{
 const nodes=new Map(),handlers={}
 const el=()=>({innerHTML:'',textContent:'',value:'',type:'password',focus(){},scrollIntoView(){},setAttribute(){},removeAttribute(){},replaceChildren(){this.innerHTML=''},remove(){}})
 for(const key of ['#account','#content','#error','#auth-panel','#login-email','#login-password','#login-code','#registration-email','#receipt','#entry-section','#people','#total','#people article:last-child input','main'])nodes.set(key,el())
 globalThis.window={DKT_CONFIG:{SUPABASE_KEY:'test-key',SUPABASE_URL:'https://example.invalid'}}
 globalThis.document={querySelector:s=>nodes.get(s),body:{classList:{toggle(){}}},addEventListener:(name,fn)=>handlers[name]=fn}
 globalThis.location={origin:'https://example.invalid',pathname:'/staevner/',search:''}
 const makeStore=()=>{const m=new Map();return {getItem:k=>m.get(k)??null,setItem:(k,v)=>m.set(k,v),removeItem:k=>m.delete(k)}}
 globalThis.sessionStorage=makeStore();globalThis.localStorage=makeStore()
 class Button{constructor(action,id=''){this.dataset={action,id}}setAttribute(){}}
 class Form{constructor(id,mode,fields){this.id=id;this.dataset={mode};this.fields=fields;this.button=el();this.button.textContent='Send engangskode'}querySelector(){return this.button}setAttribute(){}removeAttribute(){}}
 globalThis.HTMLButtonElement=Button;globalThis.HTMLFormElement=Form
 globalThis.FormData=class {constructor(f){this.fields=f.fields}*[Symbol.iterator](){yield* Object.entries(this.fields)}}
 const requests=[]
 const event={id:'event-1',title:'Test stævne',day:'2027-02-07',deadline:'2027-02-05',venue:'Aarhus',discipline:'10 m',individual_fee:100,team_fee:100,published:true,opened:true,accepting:true,manager:false,marking:'SIUS',active:50,lanes:53,mixed_shots:30,payment:'På stævnedagen',description:'<test> Arrangørinfo'}
 globalThis.fetch=async(url,args)=>{
  const body=JSON.parse(args.body);requests.push({url,body})
  if(url.endsWith('/verify')&&body.token==='11111111')return {ok:false,status:403,json:async()=>({error_code:'otp_expired'})}
  const response=url.includes('/otp')?{}:url.endsWith('/verify')||url.includes('grant_type=password')?{access_token:'test-session'}:
  url.includes('pistol_register')?body.payload.rows.map(r=>({...r,person:'Test',club:'Test',category:6,contact:body.payload.email})):
  body.action==='read'?[]:{mail:args.headers.Authorization?'test@example.invalid':null,events:[event],classes:[{id:6,label:'Herre'}],clubs:[]}
  return {ok:true,json:async()=>response}
 }
 const {eventFacts,setup,prices,hasLegacyData}=await import('../staevner/app.mjs')
 assert.equal(hasLegacyData([],[]),false)
 assert.equal(hasLegacyData([{id:'old'}],[]),true)
 assert.equal(hasLegacyData([],[{id:'payment'}]),true)
 const custom={...event,manager:true,payment:'<Betaling>',mixed_shots:0,mixed_description:'Fælles klasse',marking:'Ny markering'}
 assert.match(eventFacts(custom),/&lt;Betaling&gt;/)
 assert.match(eventFacts(custom),/Fælles klasse/)
 assert.doesNotMatch(eventFacts(custom),/0 skud/)
 assert.match(eventFacts(custom),/Ny markering/)
 assert.doesNotMatch(eventFacts({...custom,manager:false}),/aktive baner|reservebaner/)
 assert.doesNotMatch(eventFacts({...custom,manager:false,marking:'',mixed_description:''}),/Mixed team|Baneanlæg/)
 for(const key of ['payment','mixed_shots','mixed_description','marking'])assert.match(setup(custom),new RegExp('name="'+key+'"'))
 const individual={label:'10 m luftpistol',team_only:false,individual_fee:100,team_size:null,classes:[{fee:50},{fee:null},{fee:75}]}
 const mixed={label:'10 m luftpistol – Mixed team',team_only:true,team_label:'Mixed team',team_fee:140,team_size:2,shots:35,description:'<Fælles klasse>',classes:[{fee:null}]}
 const program={...custom,program_mode:true,program_disciplines:[individual,mixed]}
 assert.match(prices(program),/50–100 kr./)
 assert.match(prices(program),/140 kr./)
 assert.doesNotMatch(prices(program),/>0 kr\.<\/strong>/)
 assert.match(eventFacts(program),/35 skud pr. skytte/)
 assert.match(eventFacts(program),/&lt;Fælles klasse&gt;/)
 assert.doesNotMatch(eventFacts({...program,program_disciplines:[individual]}),/Mixed team/)
 assert.doesNotMatch(setup(program),/name="(individual_fee|team_fee|mixed_shots|mixed_description|opened|published)"/)
 assert.match(setup(program),/name="marking"/)
 const officials={...program,event_responsible:'Navn <Test>\nKontakt',event_judges:'Dommer A\nDommer B'}
 assert.match(eventFacts(officials),/<h2>Stævneansvarlig<\/h2><p>Navn &lt;Test&gt;\nKontakt/)
 assert.match(eventFacts(officials),/<h2>Dommer<\/h2><p>Dommer A\nDommer B/)
 assert.doesNotMatch(eventFacts({...officials,event_responsible:' ',event_judges:''}),/<h2>(Stævneansvarlig|Dommer)<\/h2>/)
 assert.match(setup(officials),/name="event_responsible"[^>]*>Navn &lt;Test&gt;/)
 assert.match(setup(officials),/name="event_judges"[^>]*>Dommer A/)
 const waitFor=async(predicate)=>{for(let i=0;i<100&&(!predicate()||nodes.get("main").inert);i++)await new Promise(r=>setTimeout(r,10));assert.ok(predicate(),nodes.get("#error").textContent)}
 await waitFor(()=>nodes.get('#content').innerHTML.includes('Tilmeld skytter'))
 assert.doesNotMatch(nodes.get('#account').innerHTML,/id="login"/)
 handlers.click({target:new Button('register','event-1')})
 await waitFor(()=>nodes.get('#content').innerHTML.includes('Ny tilmelding'))
 assert.match(nodes.get('#content').innerHTML,/name="email"/)
 assert.doesNotMatch(nodes.get('#content').innerHTML,/Klasser og skydetider|aktive baner|reservebaner/)
 assert.match(nodes.get('#content').innerHTML,/&lt;test&gt; Arrangørinfo/)
 assert.match(nodes.get('#people').innerHTML,/Slet skytte/)
 handlers.submit({preventDefault(){},target:new Form('entries','',{email:'test@example.invalid',website:''})})
 await waitFor(()=>nodes.get('#receipt').innerHTML.includes('Tilmeldingen er modtaget'))
 assert.equal(requests.filter(r=>r.url.includes('/auth/')).length,0)
 const registration=requests.find(r=>r.url.includes('pistol_register'))
 assert.equal(registration.body.payload.email,'test@example.invalid')
 assert.equal(registration.body.payload.rows.length,1)
 handlers.click({target:new Button('auth-change','event-1')})
 assert.match(nodes.get('#auth-panel').innerHTML,/data-mode="otp"/)
 assert.doesNotMatch(nodes.get('#auth-panel').innerHTML,/name="password"/)
 handlers.submit({preventDefault(){},target:new Form('login','otp',{email:'test@example.invalid'})})
 await waitFor(()=>nodes.get('#auth-panel').innerHTML.includes('Indtast engangskoden'))
 const otp=requests.find(r=>r.url.includes('/otp'))
 assert.equal(otp.body.email,'test@example.invalid')
 assert.equal(otp.body.create_user,true)
 assert.equal(otp.body.code_challenge_method,undefined)
 assert.match(nodes.get('#auth-panel').innerHTML,/autocomplete="one-time-code"/)
 assert.match(nodes.get('#auth-panel').innerHTML,/maxlength="10"/)
 handlers.submit({preventDefault(){},target:new Form('login','verify',{code:'12345'})})
 await waitFor(()=>nodes.get('#error').textContent.includes('Indtast engangskoden'))
 assert.equal(requests.filter(r=>r.url.endsWith('/verify')).length,0)
 handlers.submit({preventDefault(){},target:new Form('login','verify',{code:'11111111'})})
 await waitFor(()=>nodes.get('#error').textContent.includes('forkert eller udløbet'))
 assert.equal(sessionStorage.getItem('pistol.event.token'),null)
 handlers.submit({preventDefault(){},target:new Form('login','verify',{code:'01234567'})})
 await waitFor(()=>nodes.get('#account').innerHTML.includes('Log ud'))
 const verification=requests.filter(r=>r.url.endsWith('/verify')).at(-1)
 assert.deepEqual(verification.body,{email:'test@example.invalid',token:'01234567',type:'email'})
 assert.equal(sessionStorage.getItem('pistol.event.token'),'test-session')
 assert.match(nodes.get('#content').innerHTML,/Mine skytter/)
 // Reload a signed-out page to exercise the separate administrator login.
 sessionStorage.removeItem('pistol.event.token')
 await import('../staevner/app.mjs?admin')
 await waitFor(()=>nodes.get('#account').innerHTML.includes('Administration'))
 handlers.click({target:new Button('auth-admin')})
 assert.match(nodes.get('#auth-panel').innerHTML,/data-mode="password"/)
 assert.match(nodes.get('#auth-panel').innerHTML,/name="password" required/)
 handlers.click({target:new Button('show-password')})
 assert.equal(nodes.get('#login-password').type,'text')
 handlers.submit({preventDefault(){},target:new Form('login','password',{email:'test@example.invalid',password:'fake-password'})})
 await waitFor(()=>nodes.get('#account').innerHTML.includes('Log ud'))
 const pw=requests.find(r=>r.url.includes('grant_type=password'))
 assert.equal(pw.body.password,'fake-password')
 assert.equal(sessionStorage.getItem('pistol.event.token'),'test-session')
})
