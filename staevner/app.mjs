import {adminNavigationMarkup,selectAdminPanel} from './admin-navigation.mjs'
import {releaseStatus,eventReleaseMarkup,releaseConfirm} from './event-release.mjs'
import {creationPayload,eventCreateMarkup} from './event-create.mjs'
import {mountResults} from './results.mjs'
import {mountPublication,showPublicStartlist} from './startlist-publication.mjs'
import {mountStartlists} from './startlists.mjs'
import {totals,pair,csvCell,paymentTotals} from './model.mjs'
import {mountProgram} from './program.mjs'
import {mountBookingPreview,mountProgramAdmin,mountBooking,participantRegistrationMarkup} from './booking.mjs'
const {SUPABASE_KEY:key,SUPABASE_URL:url}=window['DKT_CONFIG']
const $=s=>document.querySelector(s)
const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const date=d=>d.split('-').reverse().join('.')
const tokenKey='pistol.event.token'
let data,event,settings,rows=[],previous=[],paymentRows=[],busy=false
let loginMode='otp',loginEmail='',loginEvent=null,guestMode=false
const token=()=>sessionStorage.getItem(tokenKey)
async function request(path,body,auth=false){
 const res=await fetch(url+path,{method:'POST',headers:{apikey:key,'Content-Type':'application/json',...(auth&&token()?{Authorization:'Bearer '+token()}:{})},body:JSON.stringify(body)})
 const value=await res.json()
 if(!res.ok){
  if(auth&&token()&&res.status===401){sessionStorage.removeItem(tokenKey);throw Error('Din session er udløbet. Log ind igen.')}
  if(path.startsWith('/auth/')){
   const code=value.error_code||value.code
   if(res.status===429||code==='over_email_send_rate_limit')throw Error('Vent lidt, før du beder om en ny kode.')
   if(path==='/auth/v1/verify'&&(res.status===400||res.status===401||res.status===403||res.status===422))throw Error('Koden er forkert eller udløbet. Prøv igen, eller bed om en ny kode.')
   if(path.includes('grant_type=password')&&(res.status===400||res.status===401))throw Error('E-mail eller adgangskode er forkert. Prøv igen, eller brug engangskode.')
  }
  throw Error(value.code==='P0001'?value.message:'Anmodningen mislykkedes. Kontrollér login og felter, og prøv igen.')
 }
 return value
}
const rpc=(action,payload)=>request('/rest/v1/rpc/pistol_portal',{action,eid:event?.id,payload},true)
const eventAdminRpc=(action,payload={})=>request('/rest/v1/rpc/pistol_event_admin',{action,payload},true)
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
 if(!result.access_token)throw Error('Login kunne ikke gennemføres. Bed om en ny kode.')
 sessionStorage.setItem(tokenKey,result.access_token)
}
function accountView(){
 $('#account').innerHTML=data.mail?`<div class="portal-actions"><span class="account-email">${esc(data.mail)}</span>${btn('logout','Log ud','','text-action')}</div>`:
 `<div class="portal-actions">${btn('auth-change','Ændr tilmelding','','text-action')}${btn('auth-admin','Administration','','text-action')}</div><div id="auth-panel"></div>`
}
function loginView(sent=false){
 const password=loginMode==='password'
 const title=password?'Administratorlogin':'Ændr din tilmelding'
 const content=sent?`<h2>Indtast engangskoden</h2><p>Hvis e-mailen kan modtage en kode, sender vi den til <strong>${esc(loginEmail)}</strong>. Indtast koden her uden at klikke på et loginlink.</p>
 <form id="login" data-mode="verify">
 <label for="login-code">Engangskode</label><input id="login-code" name="code" type="text" inputmode="numeric" pattern="[0-9]{6,10}" maxlength="10" required autocomplete="one-time-code" placeholder="Indtast koden fra mailen">
 <button class="auth-submit" type="submit">Bekræft kode</button>
 </form><p class="booking-muted">Kontrollér også spam, hvis du ikke modtager mailen.</p><button type="button" class="auth-text-button" data-action="login-edit">Send ny kode eller skift mailadresse</button>`:
 `<h2>${title}</h2><p>${password?'Log ind med din administratorkonto.':'Indtast kontaktmailen fra din tilmelding. Du får en engangskode til at ændre den.'}</p>
 <form id="login" data-mode="${loginMode}">
 <label for="login-email">E-mailadresse</label><input id="login-email" type="email" name="email" required autocomplete="email" placeholder="din@email.dk" value="${esc(loginEmail)}">
 ${password?`<label for="login-password">Adgangskode</label><div class="auth-password"><input id="login-password" type="password" name="password" required autocomplete="current-password"><button type="button" class="auth-password-toggle" data-action="show-password" aria-pressed="false" aria-label="Vis adgangskode">Vis</button></div>`:''}
 <button class="auth-submit" type="submit">${password?'Log ind':'Send engangskode'}</button>
 </form>`
 $('#auth-panel').innerHTML=`<section class="auth-compact" aria-label="${title}"><button type="button" class="auth-close" data-action="auth-close" aria-label="Luk login">×</button>${content}</section>`
}
async function login(form){
 const {email,password,code}=Object.fromEntries(new FormData(form))
 const mode=form.dataset.mode
 if(mode!=='verify')loginEmail=String(email||'').trim()
 const submit=form.querySelector('button[type=submit]')
 const label=submit.textContent
 submit.textContent=mode==='password'||mode==='verify'?'Logger ind …':'Sender engangskode …'
 form.setAttribute('aria-busy','true')
 try{
  if(mode==='password'){
   session(await request('/auth/v1/token?grant_type=password',{email:loginEmail,password}))
   return await load(loginEvent)
  }
  if(mode==='verify'){
   const otp=String(code||'').trim()
   if(!/^[0-9]{6,10}$/.test(otp))throw Error('Indtast engangskoden fra din mail.')
   session(await request('/auth/v1/verify',{email:loginEmail,token:otp,type:'email'}))
   return await load(loginEvent)
  }
  // Direct email OTP verification does not depend on a redirect or PKCE verifier.
  await request('/auth/v1/otp?redirect_to='+encodeURIComponent(location.origin+'/staevner/'),{email:loginEmail,create_user:true})
  loginView(true)
  $('#login-code')?.focus()
 }finally{
  submit.textContent=label
  form.removeAttribute('aria-busy')
 }
}
const status=releaseStatus
const btn=(action,label,id='',cls='')=>`<button type="button" class="${cls}" data-action="${action}" data-id="${id}">${label}</button>`
const category=id=>data.classes.find(c=>c.id===Number(id))?.label
const mate=r=>rows.find(x=>x.id===r.partner)?.person||(r.partner?'Makker på anden tilmelding':r.mixed?'Søger makker':'–')
const statusBadge=e=>`<span class="event-status ${e.accepting?'is-open':''}">${status(e)}</span>`
const disciplineList=e=>e.program_disciplines||[]
const disciplineLabel=e=>e.program_mode?disciplineList(e).map(d=>d.label).join(' · '):e.discipline
export function prices(e){
 const box=(label,fee,unit)=>`<div><span>${esc(label)}</span><strong>${esc(fee)} kr.</strong><small>pr. ${unit}</small></div>`
 let boxes=[]
 if(e.program_mode){
  for(const d of disciplineList(e)){
   if(!d.team_only){
    const fees=d.classes.map(c=>c.fee??d.individual_fee)
    if(!fees.length)fees.push(d.individual_fee)
    const min=Math.min(...fees),max=Math.max(...fees)
    boxes.push(box(d.label,min===max?min:min+'–'+max,'start'))
   }
   if(d.team_size!=null)boxes.push(box(d.team_only?d.label:d.label+' · '+d.team_label,d.team_fee,'hold'))
  }
 }else boxes=[box('Individuel',e.individual_fee,'skytte'),box('Mixed team',e.team_fee,'hold')]
 return boxes.length?`<div class="event-prices">${boxes.join('')}</div>`:''
}
const eventMeta=e=>`<dl class="event-meta"><div><dt>Dato</dt><dd>${date(e.day)}</dd></div><div><dt>Sted</dt><dd>${esc(e.venue)}</dd></div><div><dt>Tilmeldingsfrist</dt><dd>${date(e.deadline)} kl. 23.59</dd></div></dl>`
const card=e=>`<section class="event-card"><div class="event-card-top"><div><h2>${esc(e.title)}</h2><p class="event-muted">${esc(disciplineLabel(e))}</p></div>${statusBadge(e)}</div>${eventMeta(e)}${prices(e)}<div class="event-card-actions">${btn('open',e.manager?'Administrér stævne':'Se stævne',e.id,e.manager||!e.accepting?'primary':'')}${!e.manager&&e.accepting?btn('register','Tilmeld skytter',e.id,'primary'):''}</div></section>`
async function load(id){
 const hadToken=Boolean(token())
 try{data=await rpc('list')}
 catch(err){
  if(!hadToken||token())throw err
  data=await rpc('list')
  $('#error').textContent='Din session er udløbet. Log ind igen.'
 }
 accountView()
 if(id&&data.events.some(e=>e.id===id))return openEvent(id)
 event=undefined;guestMode=false
 const canCreate=data.mail?Boolean((await eventAdminRpc('capabilities')).can_create):false
 $('#content').innerHTML=`<div class="event-list">${canCreate?eventCreateMarkup():''}${data.events.map(card).join('')||'<div class="events-empty">Der er ingen offentliggjorte stævner i øjeblikket.</div>'}</div>`
}
function table(headers,lines){
 return `<div class="scroll"><table><thead><tr>${headers.map(h=>'<th>'+esc(h)+'</th>').join('')}</tr></thead><tbody>${lines.map(line=>'<tr>'+line.map(v=>'<td>'+esc(v)+'</td>').join('')+'</tr>').join('')}</tbody></table></div>`
}
function field(key,label,value,type='text',extra=''){
 return `<label>${label}<input required name="${key}" type="${type}" value="${esc(value)}" ${extra}></label>`
}
const check=(key,label,value)=>`<label><input type="checkbox" name="${key}" ${value?'checked':''}> ${label}</label>`
export function eventFacts(e){
 const mixed=[e.mixed_shots>0?e.mixed_shots+' skud pr. skytte.':'',e.mixed_description??'Hold kan kombineres på tværs af foreninger og aldersklasser.'].filter(Boolean).join(' ')
 const mixedBoxes=e.program_mode?disciplineList(e).filter(d=>d.team_only).map(d=>{
  const details=[d.shots>0?d.shots+' skud pr. skytte.':'',d.description||'',d.team_size+' skytter pr. hold.'].filter(Boolean).join(' ')
  return `<section><h2>${esc(d.team_label||'Mixed team')}</h2><p>${esc(details)}</p></section>`
 }).join(''):mixed.trim()?`<section><h2>Mixed team</h2><p>${esc(mixed)}</p></section>`:''
 const infoBox=(title,value)=>value?.trim()?`<section><h2>${title}</h2><p>${esc(value)}</p></section>`:''
 const venue=[e.marking,e.manager?e.active+' aktive baner · '+(e.lanes-e.active)+' reservebaner':''].filter(Boolean).join(' · ')
 return `<div class="event-facts"><section><h2>Betaling</h2><p>${esc(e.payment)}</p></section>
 ${mixedBoxes}
 ${venue.trim()?`<section><h2>Baneanlæg</h2><p>${esc(venue)}</p></section>`:''}
 ${infoBox('Stævneansvarlig',e.event_responsible)}
 ${infoBox('Dommer',e.event_judges)}</div>`
}
export function setup(e){
 return `<details class="event-setup"><summary>Stævneopsætning</summary><form id="settings">
 <div class="setup-group"><h3>Stævneoplysninger</h3><div class="grid">${[
 ['title','Stævnenavn'],['venue','Sted'],['day','Dato','date'],['deadline','Tilmeldingsfrist','date']
 ].map(([k,l,t])=>field(k,l,e[k],t)).join('')}</div>
 <label for="event-description">Uddybende information til deltagerne</label><textarea id="event-description" name="description" rows="5" maxlength="6000" placeholder="Skriv f.eks. program, praktiske forhold, regler eller kontaktoplysninger.">${esc(e.description||'')}</textarea></div>
 ${e.program_mode?'':`<div class="setup-group"><h3>Gebyrer · ${esc(e.discipline)}</h3><div class="grid">${[
 ['individual_fee','Kr. pr. individuel start'],['team_fee','Kr. pr. hold']
 ].map(([k,l])=>field(k,l,e[k],'number','min="0" max="100000"')).join('')}</div></div>`}
 <div class="setup-group" id="event-facts-settings"><h3>Betaling og skivesystem</h3>
 <label for="event-payment">Betalingsoplysninger</label><textarea id="event-payment" name="payment" rows="2" required maxlength="1000">${esc(e.payment)}</textarea>
 <label>Skivesystem (vises til deltagere)<input name="marking" value="${esc(e.marking)}" maxlength="150" placeholder="F.eks. SIUS, Megalink eller papirskiver"></label>
 ${e.program_mode?'':`<div class="grid">${field('mixed_shots','Antal skud pr. skytte (0 = vis ikke)',e.mixed_shots,'number','min="0" max="10000"')}</div>
 <label for="event-mixed-description">Oplysninger om Mixed team</label><textarea id="event-mixed-description" name="mixed_description" rows="3" maxlength="1000">${esc(e.mixed_description??'Hold kan kombineres på tværs af foreninger og aldersklasser.')}</textarea>
 <p class="event-muted">Sæt antal skud til 0 og lad teksten være tom, hvis Mixed team ikke skal vises.</p>`}</div>
 <div class="setup-group"><h3>Stævneansvarlig og dommere</h3>
 <p class="event-muted">Oplysningerne vises offentligt, når stævnet offentliggøres. Angiv kun kontaktoplysninger, der må vises.</p>
 <div class="grid event-official-fields">
 <label>Stævneansvarlig<textarea name="event_responsible" rows="3" maxlength="1000" placeholder="Navn og evt. kontaktoplysninger">${esc(e.event_responsible||'')}</textarea></label>
 <label>Dommer(e)<textarea name="event_judges" rows="3" maxlength="1000" placeholder="Navn på dommer(e)">${esc(e.event_judges||'')}</textarea></label>
 </div></div>
 <div class="setup-group">
 <h4>Kapacitet (kun arrangør)</h4><div class="grid">${[
 ['lanes','Fysiske baner'],['active','Aktive baner']
 ].map(([k,l])=>field(k,l,e[k],'number','min="1"')).join('')}</div></div>
 <div class="row">${e.program_mode?'':check('published','Offentliggør stævne',e.published)+check('opened','Åbn tilmelding',e.opened)}<button type="submit">Gem opsætning</button></div></form></details>`
}
export const hasLegacyData=(entries,payments)=>entries.length>0||payments.length>0
let activeAdminTab='overview'
function chooseAdminTab(key){
 if(selectAdminPanel($('#content'),key))activeAdminTab=key
}
async function openEvent(id,register=false){
 paymentRows=[]
 if(event?.id!==id)activeAdminTab='overview'
 event=data.events.find(e=>e.id===id)
 if(!event)return load()
 const {manager,accepting,program_disciplines,...rest}=event
 const managedProgram=Boolean(manager&&event.program_mode)
 const programPublic=event.program_mode&&event.program_live&&event.published&&!manager
 const programGuest=programPublic&&!data.mail&&register&&accepting
 const programParticipant=programPublic&&Boolean(data.mail)
 guestMode=!event.program_mode&&!data.mail&&register&&accepting
 settings=rest
 previous=data.mail&&(!event.program_mode||manager)?await rpc('read'):[]
 if(manager&&event.program_mode)paymentRows=await paymentRpc('list')
 const showEntries=event.program_mode?Boolean(manager)&&hasLegacyData(previous,paymentRows.filter(r=>!r.item_key.startsWith('pi:')&&!r.item_key.startsWith('pt:'))):Boolean(data.mail)||guestMode
 rows=structuredClone(previous)
 $('#content').innerHTML=`<div class="event-back">${btn('back','← Alle stævner','','text-action')}</div>
 ${managedProgram?`<div class="admin-event-heading"><div><h2>${esc(event.title)}</h2><p class="event-muted">${date(event.day)} · ${esc(event.venue)}</p></div>${statusBadge(event)}</div>${adminNavigationMarkup()}<div data-admin-panel="overview" id="admin-overview" hidden>${eventReleaseMarkup(event)}<section class="event-hero admin-event-info"><div class="event-card-top"><div><h2>Stævneoplysninger</h2><p class="event-muted" id="event-discipline">${esc(disciplineLabel(event))}</p></div>${btn('edit-facts','Redigér oplysninger','','text-action')}</div>`:`<section class="event-hero"><div class="event-card-top"><div><h2 class="event-title">${esc(event.title)}</h2><p class="event-muted" id="event-discipline">${esc(disciplineLabel(event))}</p></div>${statusBadge(event)}</div>`}
 ${eventMeta(event)}<div id="event-price-summary">${prices(event)}</div>
 <div class="event-card-actions">
 ${!manager&&!showEntries&&!programGuest&&!programParticipant&&accepting?btn('register','Tilmeld skytter',event.id,'primary'):''}
 ${!data.mail?btn('auth-change','Ændr tilmelding',event.id,'text-action'):''}
 </div></section>
 <div id="event-fact-summary">${eventFacts(event)}</div>
 ${manager&&!managedProgram?`<div class="event-facts-edit">${btn('edit-facts','Redigér oplysninger','','text-action')}</div>`:''}
 ${event.description?.trim()?`<section class="event-description"><h2>Yderligere information</h2><p>${esc(event.description)}</p></section>`:''}
 ${manager?'<details id="booking-preview"><summary>Forhåndsvis deltagerformular</summary><p class="booking-preview-note">Kun prøvevisning. Ingen tilmeldinger gemmes, og ingen mails sendes.</p><div data-booking-preview></div></details>':''}
 ${managedProgram?'</div>':''}
 ${manager?setup(event)+'<details id="program-panel"><summary>Discipliner, priser og skydetider</summary><div data-program-feedback role="status"></div><div data-program-content>Henter program …</div></details>':''}
 ${manager&&event.program_mode?'<details id="program-admin"><summary>Tilmeldinger</summary><p class="booking-preview-note">Arrangørens gemte tilmeldinger i den nye model. Kvitteringsmail sendes kun for offentliggjorte stævner.</p><div data-program-admin-content>Åbn for at hente tilmeldinger.</div></details>':''}
 ${manager&&event.program_mode?'<details id="startlist-panel"><summary>Startlister · kladde</summary><div role="status" aria-live="polite"></div><div data-startlist-publication></div><div data-startlist-content>Henter startlister …</div></details>':''}
 ${manager&&event.program_mode?'<details id="results-panel"><summary>Resultater · kladde</summary><div data-results-status role="status" aria-live="polite"></div><div data-results-content></div></details>':''}
 ${manager?'<details id="payment-panel"><summary>Betalingsregistrering</summary><p>Registrér kun modtaget betaling. Der er ét gebyr pr. individuel start og ét pr. komplet hold. Oversigten anvender gemte tilmeldinger.</p><div class="row"><label>Søg<input type="search" id="payment-search" placeholder="Navn eller forening"></label>'+btn('payment-refresh','Opdatér')+'</div><div id="payments">Henter betalinger …</div></details>':''}
 ${manager&&showEntries?(event.program_mode?'<details class="registration-card" id="legacy-registrations"><summary>Tidligere testdata (gammel model)</summary>':'')+'<section id="overview"></section>':''}
 <div id="receipt" role="status"></div>
 ${programPublic?'<section id="public-startlist" class="registration-card" hidden></section>':''}
 ${programGuest||programParticipant?'<section id="program-participant" class="registration-card"><h2>'+(programGuest?'Ny tilmelding':'Mine tilmeldinger')+'</h2><div data-participant-registration>Henter tilmelding …</div></section>':''}

 ${showEntries?`<section id="entry-section" class="registration-card"><h2>${manager?(event.program_mode?'Tidligere testtilmeldinger (gammel model)':'Tilmeldinger'):guestMode?'Ny tilmelding':'Mine skytter'}</h2>
 ${guestMode?'<p>Ingen konto nødvendig. Du modtager en kvittering på din kontaktmail.</p>':''}
 <p>${event.program_mode?'Disse tilmeldinger er fra den tidligere model og indgår ikke i den nye programkladde.':'Tilføj begge skytter for et komplet hold, og vælg derefter makker. En skytte uden makker betaler først holdgebyr, når holdet er samlet.'}</p>
 ${manager?`<div class="grid"><label>Søg<input type="search" id="search" placeholder="Navn, forening eller mail"></label>
 <label>Vis<select id="filter"><option value="">Alle</option><option value="individual">Individuelle</option><option value="paired">Komplette hold</option><option value="waiting">Uden makker</option></select></label></div><div class="row">${btn('csv','Eksportér CSV')}</div>`:''}
 <datalist id="clubs">${(data.clubs||[]).map(n=>'<option value="'+esc(n)+'"></option>').join('')}</datalist>
 <form id="entries"><fieldset ${manager||accepting?'':'disabled'}>
 ${guestMode?`<label class="registration-contact">Kontaktmail<input id="registration-email" name="email" type="email" required autocomplete="email" maxlength="254" value="${esc(loginEmail)}"></label><label class="registration-trap" aria-hidden="true">Hjemmeside<input name="website" tabindex="-1" autocomplete="off"></label>`:''}
 <div id="people"></div>${event.program_mode?'':`<div class="row">${btn('add','+ Tilføj skytte')}</div>`}
 <div id="total" class="total"></div><div class="row"><button type="submit">${guestMode?'Bekræft tilmelding':'Gem tilmelding'}</button></div></fieldset></form></section>`:''}
 ${manager&&event.program_mode&&showEntries?'</details>':''}
`
 if(showEntries){
  if(!manager&&accepting&&!rows.length)add()
  else draw()
 }
 if(manager){
  mountProgram($('#program-panel'),event,data.classes,(action,payload={})=>request('/rest/v1/rpc/pistol_event_program',{action,eid:id,payload},true),snapshot=>{
   if(event?.id!==id)return
   if(!event.program_mode){
    if(!event.published&&!event.opened&&!previous.length)run(async()=>{await load(id);chooseAdminTab('program');$('#program-panel').open=true})
    return
   }
   event.program_disciplines=snapshot.disciplines
   $('#event-discipline').textContent=disciplineLabel(event)
   $('#event-price-summary').innerHTML=prices(event)
   $('#event-fact-summary').innerHTML=eventFacts(event)
  })
  mountBookingPreview($('#booking-preview'),event,data.classes,data.clubs||[],()=>request('/rest/v1/rpc/pistol_event_program',{action:'list',eid:id,payload:{}},true))
  if(event.program_mode)mountProgramAdmin($('#program-admin'),{clubs:data.clubs||[],api:(action,payload={})=>request('/rest/v1/rpc/pistol_program_admin',{action,eid:id,payload},true),onChanged:async()=>{activeAdminTab='registrations';await load(id);$('#program-admin').open=true}})
  if(event.program_mode){
   const invalidatePublication=mountPublication($('#startlist-panel'),(action,payload={})=>request('/rest/v1/rpc/pistol_startlist_publication',{action,eid:id,payload},true))
   mountStartlists($('#startlist-panel'),(action,payload={})=>request('/rest/v1/rpc/pistol_startlists',{action,eid:id,payload},true),invalidatePublication)
   mountResults($('#results-panel'),(action,payload={})=>request('/rest/v1/rpc/pistol_event_results',{action,eid:id,payload},true))
   for(const [selector,tab] of [['.event-setup','setup'],['#program-panel','program'],['#program-admin','registrations'],['#startlist-panel','startlists'],['#results-panel','results'],['#payment-panel','payments'],['#legacy-registrations','registrations']]){
    const panel=$(selector);if(!panel)continue
    panel.dataset.adminPanel=tab
    if(selector!=='#legacy-registrations'){
     panel.classList.add('admin-workspace-panel')
     const summary=panel.querySelector('summary'),heading=document.createElement('h2')
     heading.className='admin-panel-title';heading.textContent=summary.textContent
     summary.hidden=true;summary.after(heading)
    }
   }
   document.querySelectorAll('[data-admin-tab]').forEach(b=>b.addEventListener('click',()=>{chooseAdminTab(b.dataset.adminTab);$('.admin-tabs').scrollIntoView({block:'nearest'});if(b.dataset.adminTab==='payments')run(refreshPayments)}))
   chooseAdminTab(activeAdminTab)
  }
  if(event.program_mode)drawPayments();else await refreshPayments()
 }
 if(programPublic)showPublicStartlist($('#public-startlist'),(action,payload={})=>request('/rest/v1/rpc/pistol_startlist_publication',{action,eid:id,payload},false))
 if(programGuest||programParticipant){
  const api=(action,payload={})=>request('/rest/v1/rpc/pistol_program_registration',{action,eid:id,payload},true)
  const holder=$('[data-participant-registration]')
  const catalog=await api('catalog')
  const own=programParticipant?await api('read'):null
  if(!catalog.accepting){
   holder.innerHTML=(own?participantRegistrationMarkup(catalog,own.registration,own.fees):'')+'<p>Tilmelding og ændringer er lukket.</p>'
  }else{
   mountBooking(holder,{catalog,clubs:data.clubs||[],initial:own?.registration,previous:own?.registration,
    email:programParticipant?data.mail:loginEmail,fixedEmail:programParticipant,admin:programParticipant,allowEmpty:programParticipant,
    onSubmit:async payload=>{
     const result=await api(programParticipant?'save':'register',payload)
     if(programGuest){
      loginEmail=payload.email
      const summary=participantRegistrationMarkup(catalog,result.registration,result.fees)
      holder.innerHTML='<section class="receipt-success"><h2>Tilmeldingen er modtaget</h2><p>En kvittering sendes til '+esc(payload.email)+'.</p>'+summary+btn('auth-change','Ændr tilmelding',id,'text-action')+'</section>'
     }else{
      await load(id)
      $('#receipt').innerHTML='<section class="receipt-success"><h2>Ændringer er gemt</h2><p>En kvittering sendes, hvis din tilmelding er ændret.</p></section>'
      $('#receipt').scrollIntoView()
     }
    }})
  }
  if(programGuest)$('#program-participant').scrollIntoView({block:'start'})
 }
 if(guestMode)$('#entry-section').scrollIntoView({block:'start'})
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
  const label=r.item_key.startsWith('m:')?'Mixed team':r.item_key.startsWith('pt:')?'Hold':'Individuel'
  const state=r.due===null?'Afmeldt – afklar betaling':r.paid===null?'Ikke betalt':r.paid!==r.due?'Gebyr ændret – afklar':'Betalt'
  const action=r.paid===null?btn('payment-cash','Kontant',r.item_key)+btn('payment-mobilepay','MobilePay',r.item_key):btn('payment-void','Fortryd registrering',r.payment_id,'danger')
  return `<tr><td>${esc(r.label)}<br><small>${esc(r.club)} · ${label}</small></td><td>${r.due??'–'}</td><td>${r.paid??'–'}${r.method?' · '+(r.method==='cash'?'Kontant':'MobilePay'):''}</td><td>${state}</td><td><div class="row">${action}</div></td></tr>`
 }).join('')
 $('#payments').innerHTML=`<div class="grid">${[[t.due,'Forventet gebyr'],[t.paid,'Registreret betalt'],[t.remaining,'Mangler']].map(([n,l])=>`<article><b class="metric">${n} kr.</b>${l}</article>`).join('')}</div>
 ${t.exceptions?`<p class="notice">${t.exceptions} betalinger kræver afklaring pga. ændringer eller afmelding.</p>`:''}
 <div class="scroll"><table><thead><tr><th>Skytte / hold</th><th>Gebyr (kr.)</th><th>Betalt (kr.)</th><th>Status</th><th>Handling</th></tr></thead><tbody>${body}</tbody></table></div>${items.length?'':'<p>Ingen betalingsposter.</p>'}`
}
function add(){
 rows.push({id:crypto.randomUUID(),person:'',club:rows.at(-1)?.club||'',category:'',contact:event.manager?'':data.mail||'',individual:true,mixed:false,partner:null})
 draw()
 $('#people article:last-child input').focus()
}
function draw(){
 $('#people').innerHTML=rows.map((r,i)=>`<article data-person="${r.id}"><h3>Skytte ${i+1}</h3><div class="grid">
 ${field('person','Fulde navn',r.person,'text','maxlength="100" minlength="2"')}${field('club','Forening',r.club,'text','list="clubs" maxlength="120" placeholder="Vælg eller skriv selv"')}
 <label>Klasse<select required name="category"><option value="">Vælg klasse</option>${data.classes.map(c=>`<option value="${c.id}" ${c.id===+r.category?'selected':''}>${esc(c.label)}</option>`).join('')}</select></label>
 ${event.manager?field('contact','Kontaktmail',r.contact,'email'):''}</div>
 <div class="row">${check('individual','Individuel',r.individual)}${check('mixed','Mixed team',r.mixed)}${btn('remove','Slet skytte',r.id,'danger')}</div>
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
 $('#overview').innerHTML=`<h2>${event.program_mode?'Tidligere testtilmeldinger · overblik':'Overblik'}</h2><div class="grid">${[[singles,'Individuelle'],[teams,'Mixed teams'],[waiting.length,'Uden makker'],[fee+' kr.','Forventet gebyr']].map(([n,l])=>`<article><b class="metric">${n}</b>${l}</article>`).join('')}</div>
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
 if(action==='auth-change'||action==='auth-admin'||action==='login-edit'){
  loginEmail=$('#login-email')?.value??$('#registration-email')?.value??loginEmail
  if(action!=='login-edit'){
   loginMode=action==='auth-admin'?'password':'otp'
   loginEvent=id||event?.id||null
  }
  $('#error').textContent=''
  loginView()
  $('#auth-panel').scrollIntoView({block:'nearest'})
  $('#login-email').focus()
  return
 }
 if(action==='new-event'||action==='cancel-new-event'){
  const form=$('#new-event'),button=$('[data-action=new-event]');if(!form||!button)return
  const show=action==='new-event'&&form.hidden;form.hidden=!show;button.setAttribute('aria-expanded',String(show));if(show)form.querySelector('[name="title"]').focus();return
 }
 if(action==='edit-facts'){
  if(!event?.manager)return
  chooseAdminTab('setup');const details=$('.event-setup');details.open=true
  if(event.program_mode){details.scrollIntoView({block:'start'});details.querySelector('[name=title]').focus({preventScroll:true});return}
  $('#event-facts-settings').scrollIntoView({block:'start'})
  $('#event-payment').focus({preventScroll:true})
  return
 }
 if(action==='auth-close'){$('#auth-panel').replaceChildren();return}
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
 if(action==='register')await openEvent(id,true)
 if(action==='back')await load()
 if(action==='event-release'){
  if(!event?.manager||!event.program_mode||!Object.hasOwn(releaseConfirm,id))return
  if(!confirm(releaseConfirm[id]))return
  await request('/rest/v1/rpc/pistol_event_release',{action:id,eid:event.id,payload:{previous:settings}},true)
  await load(event.id)
  return
 }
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
 if(action==='remove'&&confirm('Slet skytten? Ændringen træder i kraft, når du gemmer.')){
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
 if(form.id==='new-event'){
  const created=await eventAdminRpc('create',creationPayload(Object.fromEntries(new FormData(form))))
  await load(created.id);chooseAdminTab('setup');return
 }
 if(form.id==='settings'){
 /** @type {Record<string,FormDataEntryValue|boolean>} */
 const next=Object.fromEntries(new FormData(form))
 for(const k of ['opened','published'])next[k]=event.program_mode?event[k]:new FormData(form).has(k)
 if(!event.program_mode&&next.opened&&next.published&&!event.accepting&&!confirm('Åbn offentlig tilmelding nu?'))return
 await rpc('settings',{previous:settings,next})
 return load(event.id)
 }
 if(rows.some(r=>!r.individual&&!r.mixed))throw Error('Vælg deltagelse for hver skytte.')
 if(!rows.length&&!previous.length)throw Error('Tilføj mindst én skytte.')
 if(form.id!=='entries')return
 if(guestMode){
  const values=Object.fromEntries(new FormData(form))
  const email=String(values.email).trim()
  rows=await request('/rest/v1/rpc/pistol_register',{eid:event.id,payload:{event:settings,email,website:values.website||'',rows}},true)
  loginEmail=email
  guestMode=false
  $('#entry-section').remove()
  const t=totals(rows,event)
  $('#receipt').innerHTML=`<section class="receipt-success"><h2>Tilmeldingen er modtaget</h2><p>En kvittering sendes til <strong>${esc(email)}</strong>.</p><p><strong>I alt ${t.fee} kr.</strong> · ${esc(event.payment)}</p>${table(['Navn','Forening','Klasse','Individuel','Mixed team'],rows.map(r=>[r.person,r.club,category(r.category),r.individual?'Ja':'Nej',mate(r)]))}${btn('auth-change','Ændr tilmelding',event.id,'text-action')}</section>`
  $('#receipt').scrollIntoView()
  return
 }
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
 let selected=null
 if(code){
 history.replaceState(null,'',location.pathname)
 const code_verifier=localStorage.getItem('pistol.verifier')
 selected=localStorage.getItem('pistol.loginEvent')
 if(!code_verifier)throw Error('Loginlinket er ikke længere aktivt. Bed om en engangskode.')
 session(await request('/auth/v1/token?grant_type=pkce',{auth_code:code,code_verifier}))
 localStorage.removeItem('pistol.verifier')
 localStorage.removeItem('pistol.loginEvent')
 }
 await load(selected)
})
