import {totals,pair,csvCell,paymentTotals} from './model.mjs'
const {SUPABASE_KEY:key,SUPABASE_URL:url}=window['DKT_CONFIG']
const $=s=>document.querySelector(s)
const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const date=d=>d.split('-').reverse().join('.')
const tokenKey='pistol.event.token'
let data,event,settings,rows=[],previous=[],paymentRows=[],busy=false
let loginMode='link',loginEmail=''
const token=()=>sessionStorage.getItem(tokenKey)
async function request(path,body,auth=false){
 const res=await fetch(url+path,{method:'POST',headers:{apikey:key,'Content-Type':'application/json',...(auth&&token()?{Authorization:'Bearer '+token()}:{})},body:JSON.stringify(body)})
 const value=await res.json()
 if(!res.ok){
  if(auth&&token()&&res.status===401){sessionStorage.removeItem(tokenKey);throw Error('Din session er udløbet. Log ind igen.')}
  if(path.startsWith('/auth/')){
   const code=value.error_code||value.code
   if(res.status===429||code==='over_email_send_rate_limit')throw Error('Vent lidt, før du beder om et nyt link.')
   if(path.includes('grant_type=password')&&(res.status===400||res.status===401))throw Error('E-mail eller adgangskode er forkert. Prøv igen, eller brug engangslink.')
  }
  throw Error(value.code==='P0001'?value.message:'Anmodningen mislykkedes. Kontrollér login og felter, og prøv igen.')
 }
 return value
}
const rpc=(action,payload)=>request('/rest/v1/rpc/pistol_portal',{action,eid:event?.id,payload},true)
const paymentRpc=(action,payload={})=>request('/rest/v1/rpc/pistol_payments',{action,eid:event.id,payload},true)
async function run(fn){
 if(busy)return
 busy=true
 $('#error').textContent=''
 document.querySelector('main').inert=true
 try{await fn()}catch(err){$('#error').textContent=err.message;$('#error').scrollIntoView()}
 finally{busy=false;document.querySelector('main').inert=false}
}
function session(result){
 if(!result.access_token)throw Error('Linket er udløbet. Bed om et nyt.')
 sessionStorage.setItem(tokenKey,result.access_token)
}
function loginView(sent=false){
 const password=loginMode==='password'
 const intro=`<div class="auth-intro">
 <span class="auth-intro-label">Pistolkomitéen</span>
 <h1>Stævneportalen</h1>
 <p>Tilmeld individuelt og mixed teams, og få overblik over dine tilmeldinger.</p>
 <div class="auth-intro-note"><strong>Første gang her?</strong><span>Du behøver ikke oprette en konto på forhånd. Brug din e-mail til at få et engangslink.</span></div>
 </div>`
 const content=sent?`<div class="auth-sent" role="status">
 <span class="auth-mail-icon" aria-hidden="true">✉</span>
 <h2>Se din indbakke</h2><p>Hvis e-mailen kan modtage et loginlink, sender vi det til <strong>${esc(loginEmail)}</strong>.</p>
 <p>Åbn linket i den samme browser for at fortsætte. Kontrollér også spam, hvis mailen ikke kommer.</p>
 <button type="button" class="auth-text-button" data-action="login-edit">Tilbage til login</button>
 </div>`:`<h2>Log ind</h2><p class="auth-subtitle">Brug din kontaktmail for at tilmelde skytter eller se dine tilmeldinger.</p>
 <div class="auth-modes" role="group" aria-label="Loginmetode">
 <button type="button" data-action="mode-link" aria-pressed="${!password}">Engangslink</button>
 <button type="button" data-action="mode-password" aria-pressed="${password}">Adgangskode</button>
 </div>
 <form id="login" data-mode="${loginMode}">
 <label for="login-email">E-mailadresse</label><input id="login-email" type="email" name="email" required autocomplete="email" placeholder="din@email.dk" value="${esc(loginEmail)}">
 ${password?`<label for="login-password">Adgangskode</label><div class="auth-password"><input id="login-password" type="password" name="password" required autocomplete="current-password"><button type="button" class="auth-password-toggle" data-action="show-password" aria-pressed="false" aria-label="Vis adgangskode">Vis</button></div>`:''}
 <button class="auth-submit" type="submit">${password?'Log ind':'Send loginlink'}</button>
 <p class="auth-help">${password?'Har du glemt din adgangskode? <button type="button" class="auth-text-button" data-action="mode-link">Brug engangslink i stedet.</button>':'Du får et sikkert link på mail. Ingen adgangskode er nødvendig.'}</p>
 </form>`
 $('#account').innerHTML=`<section class="auth-shell" aria-label="Login til stævneportalen">${intro}<div class="auth-form-card">${content}</div></section>`
}
async function login(form){
 const {email,password}=Object.fromEntries(new FormData(form))
 const mode=form.dataset.mode
 loginEmail=String(email).trim()
 const submit=form.querySelector('button[type=submit]')
 const label=submit.textContent
 submit.textContent=mode==='password'?'Logger ind …':'Sender loginlink …'
 form.setAttribute('aria-busy','true')
 try{
  if(mode==='password'){
   session(await request('/auth/v1/token?grant_type=password',{email:loginEmail,password}))
   return await load()
  }
  const encode=b=>btoa(String.fromCharCode(...new Uint8Array(b))).replaceAll('+','-').replaceAll('/','_').replaceAll('=','')
  const verifier=encode(crypto.getRandomValues(new Uint8Array(48)))
  const challenge=encode(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(verifier)))
  localStorage.setItem('pistol.verifier',verifier)
  const redirect=encodeURIComponent(location.origin+'/staevner/')
  await request('/auth/v1/otp?redirect_to='+redirect,{email:loginEmail,create_user:true,code_challenge:challenge,code_challenge_method:'s256'})
  loginView(true)
 }finally{
  submit.textContent=label
  form.removeAttribute('aria-busy')
 }
}
const status=e=>!e.published?'Kladde · skjult':e.accepting?'Åben for tilmelding':'Tilmelding lukket'
const btn=(action,label,id='',cls='')=>`<button type="button" class="${cls}" data-action="${action}" data-id="${id}">${label}</button>`
const category=id=>data.classes.find(c=>c.id===Number(id))?.label
const mate=r=>rows.find(x=>x.id===r.partner)?.person||(r.partner?'Makker på anden tilmelding':r.mixed?'Søger makker':'–')
const info=e=>`<h2>${esc(e.title)}</h2><p>${date(e.day)} · ${esc(e.venue)}</p><p><strong>${status(e)}</strong> · Frist ${date(e.deadline)} kl. 23.59 dansk tid</p>
<p>${esc(e.discipline)} · Individuelt ${e.individual_fee} kr. pr. skytte · Mixed team ${e.team_fee} kr. pr. hold</p><p>${esc(e.payment)}</p>`
async function load(id){
 const hadToken=Boolean(token())
 try{data=await rpc('list')}
 catch(err){
  if(!hadToken||token())throw err
  data=await rpc('list')
  $('#error').textContent='Din session er udløbet. Log ind igen.'
 }
 document.body.classList.toggle('auth-view',!data.mail)
 if(data.mail)$('#account').innerHTML=`<div class="row"> ${esc(data.mail)} ${btn('logout','Log ud')}</div>`
 else loginView()
 if(id&&data.events.some(e=>e.id===id))return openEvent(id)
 $('#content').innerHTML=data.events.map(e=>`<section>${info(e)}${btn('open',e.manager?'Administrér stævne':'Se stævne og tilmelding',e.id,'primary')}</section>`).join('')||'<div class="events-empty">Der er ingen åbne, offentliggjorte stævner at vise lige nu.</div>'
}
function table(headers,lines){
 return `<div class="scroll"><table><thead><tr>${headers.map(h=>'<th>'+esc(h)+'</th>').join('')}</tr></thead><tbody>${lines.map(line=>'<tr>'+line.map(v=>'<td>'+esc(v)+'</td>').join('')+'</tr>').join('')}</tbody></table></div>`
}
function field(key,label,value,type='text',extra=''){
 return `<label>${label}<input required name="${key}" type="${type}" value="${esc(value)}" ${extra}></label>`
}
const check=(key,label,value)=>`<label><input type="checkbox" name="${key}" ${value?'checked':''}> ${label}</label>`
function setup(e){
 return `<details><summary>Stævneopsætning</summary><form id="settings"><div class="grid">${[
 ['title','Navn'],['venue','Sted'],['day','Dato','date'],['deadline','Frist','date'],['individual_fee','Kr. pr. skytte','number'],['team_fee','Kr. pr. hold','number'],['lanes','Fysiske baner','number'],['active','Aktive baner','number']
 ].map(([k,l,t])=>field(k,l,e[k],t,t==='number'?'min="0"':'')).join('')}</div>
 <div class="row">${check('published','Offentliggør stævne',e.published)}${check('opened','Åbn tilmelding',e.opened)}<button type="submit">Gem opsætning</button></div></form></details>`
}
async function openEvent(id){
 paymentRows=[]
 event=data.events.find(e=>e.id===id)
 const {manager,accepting,...rest}=event
 settings=rest
 previous=data.mail?await rpc('read'):[]
 rows=structuredClone(previous)
 $('#content').innerHTML=`<div class="row">${btn('back','← Alle stævner')}</div><section>${info(event)}
 <p>${esc(event.marking)} · ${event.active} aktive baner · ${event.lanes-event.active} reservebaner</p>
 <p>Mixed team · ${event.mixed_shots} skud pr. skytte, ${event.mixed_shots*2} i alt. I kan kombinere foreninger og aldersklasser.</p></section>
 <details><summary>Klasser og skydetider</summary><p>Du vælger selv klasse. Seniorer kan også vælge Herre eller Dame.</p>
 ${table(['Klasse','Skud','Minutter','Fatning og stilling'],data.classes.map(c=>[c.label,c.shots,c.minutes,c.stance]))}</details>
 ${manager?setup(event)+'<section id="overview"></section><details id="payment-panel"><summary>Betalingsregistrering</summary><p>Registrér kun modtaget betaling. Der er ét gebyr pr. individuel start og ét pr. samlet mixed team. Oversigten anvender gemte tilmeldinger.</p><div class="row"><label>Søg<input type="search" id="payment-search" placeholder="Navn eller forening"></label>'+btn('payment-refresh','Opdatér')+'</div><div id="payments">Henter betalinger …</div></details>':''}
 <div id="receipt" role="status"></div>
 ${data.mail?`<section><h2>${manager?'Tilmeldinger':'Mine skytter'}</h2>
 <p>Tilføj begge skytter for et komplet hold, og vælg derefter makker. En skytte uden makker betaler først holdgebyr, når holdet er samlet.</p>
 ${manager?`<div class="grid"><label>Søg<input type="search" id="search" placeholder="Navn, forening eller mail"></label>
 <label>Vis<select id="filter"><option value="">Alle</option><option value="individual">Individuelle</option><option value="paired">Komplette hold</option><option value="waiting">Uden makker</option></select></label></div><div class="row">${btn('csv','Eksportér CSV')}</div>`:''}
 <datalist id="clubs">${(data.clubs||[]).map(n=>'<option value="'+esc(n)+'"></option>').join('')}</datalist>
 <form id="entries"><fieldset ${manager||accepting?'':'disabled'}><div id="people"></div><div class="row">${btn('add','+ Tilføj skytte')}</div>
 <div id="total" class="total"></div><div class="row"><button type="submit">Bekræft og gem tilmelding</button></div></fieldset></form></section>`:'<section>Log ind med kontaktmailen ovenfor for at se eller ændre din tilmelding.</section>'}`
 if(data.mail){
  if(!manager&&accepting&&!rows.length)add()
  else draw()
 }
 if(manager)await refreshPayments()
}
async function refreshPayments(){
 paymentRows=await paymentRpc('list')
 drawPayments()
}
function drawPayments(){
 const q=($('#payment-search')?.value||'').trim().toLowerCase()
 const t=paymentTotals(paymentRows)
 const items=paymentRows.filter(r=>[r.label,r.club].join(' ').toLowerCase().includes(q))
 const body=items.map(r=>{
  const label=r.item_key.startsWith('m:')?'Mixed team':'Individuel'
  const state=r.due===null?'Afmeldt – afklar betaling':r.paid===null?'Ikke betalt':r.paid!==r.due?'Gebyr ændret – afklar':'Betalt'
  const action=r.paid===null?btn('payment-cash','Kontant',r.item_key)+btn('payment-mobilepay','MobilePay',r.item_key):btn('payment-void','Fortryd registrering',r.payment_id,'danger')
  return `<tr><td>${esc(r.label)}<br><small>${esc(r.club)} · ${label}</small></td><td>${r.due??'–'}</td><td>${r.paid??'–'}${r.method?' · '+(r.method==='cash'?'Kontant':'MobilePay'):''}</td><td>${state}</td><td><div class="row">${action}</div></td></tr>`
 }).join('')
 $('#payments').innerHTML=`<div class="grid">${[[t.due,'Forventet gebyr'],[t.paid,'Registreret betalt'],[t.remaining,'Mangler']].map(([n,l])=>`<article><b class="metric">${n} kr.</b>${l}</article>`).join('')}</div>
 ${t.exceptions?`<p class="notice">${t.exceptions} betalinger kræver afklaring pga. ændringer eller afmelding.</p>`:''}
 <div class="scroll"><table><thead><tr><th>Skytte / hold</th><th>Gebyr (kr.)</th><th>Betalt (kr.)</th><th>Status</th><th>Handling</th></tr></thead><tbody>${body}</tbody></table></div>${items.length?'':'<p>Ingen betalingsposter.</p>'}`
}
function add(){
 rows.push({id:crypto.randomUUID(),person:'',club:rows.at(-1)?.club||'',category:'',contact:event.manager?'':data.mail,individual:true,mixed:false,partner:null})
 draw()
 $('#people article:last-child input').focus()
}
function draw(){
 $('#people').innerHTML=rows.map((r,i)=>`<article data-person="${r.id}"><h3>Skytte ${i+1}</h3><div class="grid">
 ${field('person','Fulde navn',r.person,'text','maxlength="100" minlength="2"')}${field('club','Forening',r.club,'text','list="clubs" maxlength="120" placeholder="Vælg eller skriv selv"')}
 <label>Klasse<select required name="category"><option value="">Vælg klasse</option>${data.classes.map(c=>`<option value="${c.id}" ${c.id===+r.category?'selected':''}>${esc(c.label)}</option>`).join('')}</select></label>
 ${event.manager?field('contact','Kontaktmail',r.contact,'email'):''}</div>
 <div class="row">${check('individual','Individuel',r.individual)}${check('mixed','Mixed team',r.mixed)}${btn('remove','Afmeld',r.id,'danger')}</div>
 ${r.mixed?`<label>Makker<select name="partner"><option value="">Søger makker</option>
 ${r.partner?'<option selected value="'+r.partner+'">'+esc(mate(r))+'</option>':''}
 ${rows.filter(x=>x.id!==r.id&&x.mixed&&!x.partner).map(x=>`<option value="${x.id}">${esc(x.person)} · ${esc(x.club)}</option>`).join('')}</select></label>`:''}</article>`).join('')
 filter()
 summary()
}
function summary(){
 const {singles,waiting,teams,fee,external}=totals(rows,event)
 $('#total').innerHTML=`${singles} individuelle × ${event.individual_fee} kr. + ${teams} hold × ${event.team_fee} kr. · <strong>I alt ${fee} kr.</strong><br>${waiting.length} søger makker${external.length?` · Derudover ${external.length} hold på tværs af tilmeldinger à ${event.team_fee} kr. pr. hold, betales én gang.`:''}`
 if(!event.manager)return
 const counts=fn=>Object.entries(rows.reduce((acc,r)=>{const k=fn(r)||'Ikke valgt';acc[k]=(acc[k]||0)+1;return acc},Object.create(null)))
 $('#overview').innerHTML=`<h2>Overblik</h2><div class="grid">${[[singles,'Individuelle'],[teams,'Mixed teams'],[waiting.length,'Uden makker'],[fee+' kr.','Forventet gebyr']].map(([n,l])=>`<article><b class="metric">${n}</b>${l}</article>`).join('')}</div>
 <div class="grid">${table(['Klasse','Antal'],counts(r=>category(r.category)))}${table(['Forening','Antal'],counts(r=>r.club))}</div>
 <h3>Komplette hold</h3>${table(['Skytte','Makker'],rows.filter(r=>r.partner&&r.id<r.partner).map(r=>[r.person,mate(r)]))}
 <h3>Søger makker</h3>${table(['Skytte','Forening'],waiting.map(r=>[r.person,r.club]))}<p>Vælg eller fjern makker under Tilmeldinger. Gem ændringerne nederst.</p>`
}
function filter(){
 if(!event.manager)return
 const q=$('#search').value.toLowerCase(),f=$('#filter').value
 document.querySelectorAll('[data-person]').forEach((el,i)=>{
 if(!(el instanceof HTMLElement))return
 const r=rows[i]
 el.hidden=![r.person,r.club,r.contact,category(r.category)].join(' ').toLowerCase().includes(q)||!!f&&!(f==='waiting'?r.mixed&&!r.partner:f==='paired'?r.partner:r.individual)
 })
}
function csv(){
 const lines=[['Navn','Forening','Klasse','Mail','Individuel','Mixed team'],...rows.map(r=>[r.person,r.club,category(r.category),r.contact,r.individual?'Ja':'Nej',mate(r)])]
 const a=document.createElement('a')
 a.href=URL.createObjectURL(new Blob(['\ufeff'+lines.map(l=>l.map(csvCell).join(';')).join('\r\n')],{type:'text/csv;charset=utf-8'}))
 a.download='tilmeldinger.csv'
 a.click()
 setTimeout(()=>URL.revokeObjectURL(a.href),1000)
}
document.addEventListener('input',({target:t})=>{
 if(!(t instanceof HTMLInputElement||t instanceof HTMLSelectElement))return
 if(t.matches('#search,#filter'))return filter()
 if(t.matches('#payment-search'))return drawPayments()
 const el=t.closest('[data-person]')
 if(!el)return
 $('#receipt').replaceChildren()
 const r=rows.find(x=>x.id===el.getAttribute('data-person'))
 if(t.name==='partner')pair(rows,r.id,t.value)
 else r[t.name]=t instanceof HTMLInputElement&&t.type==='checkbox'?t.checked:t.value
 if(!r.mixed&&r.partner)pair(rows,r.id,null)
 if(t.type==='checkbox'||t.name==='partner')draw()
 else summary()
})
document.addEventListener('change',({target:t})=>{
 if(!(t instanceof HTMLInputElement))return
 if(t.closest('[data-person]')&&['person','club'].includes(t.name)){
 document.querySelectorAll('select[name=partner] option[value]:not([value=""])').forEach(o=>{
 if(!(o instanceof HTMLOptionElement))return
 const r=rows.find(x=>x.id===o.value)
 if(r)o.textContent=r.person+' · '+r.club
 })
 }
})
function resetFilter(){
 if(event.manager){$('#search').value='';$('#filter').value='';filter()}
}
document.addEventListener('click',({target:t})=>{
 if(!(t instanceof HTMLButtonElement))return
 const {action,id}=t.dataset
 if(!action)return
 if(action==='mode-link'||action==='mode-password'||action==='login-edit'){
  loginEmail=$('#login-email')?.value??loginEmail
  loginMode=action==='mode-password'?'password':'link'
  $('#error').textContent=''
  loginView()
  $('#login-email').focus()
  return
 }
 if(action==='show-password'){
  const input=$('#login-password')
  const show=input.type==='password'
  input.type=show?'text':'password'
  t.textContent=show?'Skjul':'Vis'
  t.setAttribute('aria-pressed',String(show))
  t.setAttribute('aria-label',show?'Skjul adgangskode':'Vis adgangskode')
  return
 }
 run(async()=>{
 if(action==='logout'){sessionStorage.removeItem(tokenKey);location.replace(location.pathname)}
 if(action==='open')await openEvent(id)
 if(action==='back')await load()
 if(action==='csv')csv()
 if(action==='payment-refresh')await refreshPayments()
 if(action==='payment-cash'||action==='payment-mobilepay'){
  const r=paymentRows.find(x=>x.item_key===id)
  if(!r||r.paid!==null||r.due===null)return
  const method=action==='payment-cash'?'cash':'mobilepay'
  if(!confirm('Er '+r.due+' kr. modtaget for '+r.label+' via '+(method==='cash'?'kontant':'MobilePay')+'?'))return
  paymentRows=await paymentRpc('record',{item_key:id,amount:r.due,method})
  drawPayments()
 }
 if(action==='payment-void'&&confirm('Fortryd betalingsregistreringen? Dette tilbagebetaler ikke penge. Afklar selv en eventuel tilbagebetaling.')){
  paymentRows=await paymentRpc('void',{id})
  drawPayments()
 }
 if(action==='add'){resetFilter();add();$('#receipt').replaceChildren()}
 if(action==='remove'&&confirm('Fjern skytten? Ændringen træder i kraft, når du gemmer.')){
 pair(rows,id,null);rows=rows.filter(r=>r.id!==id);draw();$('#receipt').replaceChildren()
 }
 })
})
document.addEventListener('invalid',()=>{if($('#filter'))resetFilter()},true)
document.addEventListener('submit',e=>{
 e.preventDefault()
 const form=e.target
 if(!(form instanceof HTMLFormElement))return
 run(async()=>{
 if(form.id==='login')return login(form)
 if(form.id==='settings'){
 /** @type {Record<string,FormDataEntryValue|boolean>} */
 const next=Object.fromEntries(new FormData(form))
 for(const k of ['opened','published'])next[k]=new FormData(form).has(k)
 if(next.opened&&next.published&&!event.accepting&&!confirm('Åbn offentlig tilmelding nu?'))return
 await rpc('settings',{previous:settings,next})
 return load(event.id)
 }
 if(rows.some(r=>!r.individual&&!r.mixed))throw Error('Vælg deltagelse for hver skytte.')
 if(!rows.length&&!previous.length)throw Error('Tilføj mindst én skytte.')
 previous=await rpc('save',{event:settings,previous,rows})||[]
 rows=structuredClone(previous)
 draw()
 if(event.manager)await refreshPayments()
 $('#receipt').innerHTML='<section><h2>Gemt · '+esc(event.title)+'</h2>'+$('#total').outerHTML.replace('id="total"','')+
 table(['Navn','Forening','Klasse','Individuel','Mixed team'],rows.map(r=>[r.person,r.club,category(r.category),r.individual?'Ja':'Nej',mate(r)]))+'<p>'+esc(event.payment)+'</p></section>'
 $('#receipt').scrollIntoView()
 })
})
run(async()=>{
 const code=new URLSearchParams(location.search).get('code')
 if(code){
 history.replaceState(null,'',location.pathname)
 const code_verifier=localStorage.getItem('pistol.verifier')
 session(await request('/auth/v1/token?grant_type=pkce',{auth_code:code,code_verifier}))
 localStorage.removeItem('pistol.verifier')
 }
 await load()
})
