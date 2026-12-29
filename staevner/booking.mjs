// Multi-discipline registration form. Preview has no write or mail capability.
const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'",'&#39;')
const money=v=>new Intl.NumberFormat('da-DK').format(v)+' kr.'
const dayFormat=new Intl.DateTimeFormat('da-DK',{timeZone:'Europe/Copenhagen',weekday:'short',day:'numeric',month:'numeric'})
const timeFormat=new Intl.DateTimeFormat('da-DK',{timeZone:'Europe/Copenhagen',hour:'2-digit',minute:'2-digit',hourCycle:'h23'})
export const slotLabel=s=>[s.label,dayFormat.format(new Date(s.starts_at))+' kl. '+timeFormat.format(new Date(s.starts_at))+'–'+timeFormat.format(new Date(s.ends_at))].filter(Boolean).join(' · ')
const empty=()=>({shooters:[],starts:[],teams:[]})
const find=(values,id)=>values.find(v=>v.id===id)
const discipline=(catalog,id)=>find(catalog.disciplines,id)
const overlaps=(a,b)=>a&&b&&Date.parse(a.starts_at)<Date.parse(b.ends_at)&&Date.parse(b.starts_at)<Date.parse(a.ends_at)
const teamClass=(catalog,d,t,registration)=>t.category??(d.classes.length===1?d.classes[0].category:find(registration.starts,t.members[0])?.category??'')
export function setTeamCategory(catalog,registration,t,category){
 const d=discipline(catalog,t.discipline)
 if(!d?.team_only)return
 t.category=category?Number(category):''
 for(const id of t.members){const r=find(registration.starts,id);if(r)r.category=t.category}
}
const feeFor=(d,r)=>d?.classes.find(c=>c.category===Number(r.category))?.fee??d?.individual_fee
export function slotAvailability(catalog,registration,start,previous=empty()){
 const slots=catalog.slots.filter(s=>s.disciplines.includes(start.discipline))
 return slots.map(s=>{
  const ownPrevious=previous.starts.filter(r=>r.slot===s.id).length
  const otherSelected=registration.starts.filter(r=>r.id!==start.id&&r.slot===s.id).length
  const remaining=Math.max(0,s.capacity-Math.max(0,(s.booked??0)-ownPrevious)-otherSelected)
  const conflict=registration.starts.some(r=>r.id!==start.id&&r.shooter===start.shooter&&overlaps(s,find(catalog.slots,r.slot)))
  return {...s,remaining,conflict,available:remaining>0&&!conflict}
 })
}
export function bookingSummary(catalog,registration){
 const fees=[]
 let individualCount=0,teamCount=0,incomplete=0
 for(const r of registration.starts){
  const d=discipline(catalog,r.discipline),s=find(registration.shooters,r.shooter)
  if(!r.individual||!d||d.team_only||!d.classes.some(c=>c.category===Number(r.category)))continue
  individualCount++;fees.push({id:r.id,label:(s?.person||'Skytte')+' · '+d.label,amount:feeFor(d,r)})
 }
 for(const t of registration.teams){
  const d=discipline(catalog,t.discipline)
  if(!d?.team_size)continue
  if(t.members.length===d.team_size){teamCount++;fees.push({id:t.id,label:(t.label||d.team_label)+' · '+d.label,amount:d.team_fee})}
  else incomplete++
 }
 return {fees,individualCount,teamCount,incomplete,total:fees.reduce((sum,f)=>sum+f.amount,0)}
}
export function removeStart(registration,id){
 registration.starts=registration.starts.filter(r=>r.id!==id)
 for(const t of registration.teams)t.members=t.members.filter(m=>m!==id)
 // A team with no remaining members is removed; partially filled teams remain.
 registration.teams=registration.teams.filter(t=>t.members.length)
}
export function removeShooter(registration,id){
 for(const r of [...registration.starts])if(r.shooter===id)removeStart(registration,r.id)
 registration.shooters=registration.shooters.filter(s=>s.id!==id)
}
export function validateBooking(catalog,registration,{previous=empty(),allowEmpty=false}={}){
 if(!registration.shooters.length&&!allowEmpty)throw Error('Tilføj mindst én skytte.')
 if(registration.shooters.length>100||registration.starts.length>500||registration.teams.length>100)throw Error('Tilmeldingen indeholder for mange skytter, starter eller hold.')
 const identities=new Set(),starts=new Set(),members=new Set()
 for(const s of registration.shooters){
  if(s.person.trim().length<2||s.person.trim().length>100||!s.club.trim()||s.club.trim().length>120)throw Error('Udfyld navn og forening for alle skytter.')
  const identity=JSON.stringify([s.person.toLowerCase().replace(/\s/g,''),s.club.toLowerCase().replace(/\s/g,'')])
  if(identities.has(identity))throw Error('Den samme skytte er tilføjet to gange.')
  identities.add(identity)
  if(!registration.starts.some(r=>r.shooter===s.id))throw Error('Vælg mindst én disciplin for '+s.person+'.')
 }
 for(const t of registration.teams){
  const d=discipline(catalog,t.discipline)
  if(!d?.team_size||!t.label.trim()||t.label.trim().length>120||t.members.length<1||t.members.length>d.team_size)throw Error('Kontrollér holdnavn og antal medlemmer.')
  if(d.team_only){
   const category=Number(teamClass(catalog,d,t,registration))
   if(!d.classes.some(c=>c.category===category)||t.members.some(id=>Number(find(registration.starts,id)?.category)!==category))throw Error('Vælg én fælles holdklasse for Mixed team.')
  }
  for(const id of t.members){
   if(members.has(id)||!registration.starts.some(r=>r.id===id&&r.discipline===t.discipline))throw Error('En start må kun være på ét hold i sin disciplin.')
   members.add(id)
  }
 }
 for(const r of registration.starts){
  const d=discipline(catalog,r.discipline),s=find(registration.shooters,r.shooter)
  if(!s||!d||!d.classes.some(c=>c.category===Number(r.category)))throw Error('Vælg en gyldig klasse for alle starter.')
  const key=JSON.stringify([r.shooter,r.discipline])
  if(starts.has(key))throw Error('En skytte kan kun have én start pr. disciplin.')
  starts.add(key)
  if(d.slot_required&&!r.slot)throw Error('Vælg en skydetid for '+s.person+' · '+d.label+'.')
  if(r.slot&&!slotAvailability(catalog,registration,r,previous).some(t=>t.id===r.slot&&t.available))throw Error('Vælg en ledig skydetid uden overlap for '+s.person+' · '+d.label+'.')
  if(d.team_only&&r.individual)throw Error('Mixed team er kun en holdkonkurrence.')
  if(!r.individual&&!members.has(r.id))throw Error('Vælg individuel start eller et hold for '+s.person+' · '+d.label+'.')
 }
 return bookingSummary(catalog,registration)
}
export function bookingPayload(catalog,registration,{email='',website='',previous=empty()}={}){
 return {revision:catalog.program.revision,email:email.trim(),website,previous:structuredClone(previous),registration:{
  shooters:registration.shooters.map(s=>({id:s.id,person:s.person.trim(),club:s.club.trim()})),
  starts:registration.starts.map(r=>({id:r.id,shooter:r.shooter,discipline:r.discipline,category:Number(r.category),slot:r.slot||null,individual:r.individual})),
  teams:registration.teams.map(t=>({id:t.id,discipline:t.discipline,label:t.label.trim(),members:[...t.members]}))
 }}
}
const btn=(action,label,id='',cls='')=>`<button type="button" class="${cls}" data-booking-action="${action}" data-id="${esc(id)}">${esc(label)}</button>`
const option=(value,label,selected=false,disabled=false)=>`<option value="${esc(value)}" ${selected?'selected':''} ${disabled?'disabled':''}>${esc(label)}</option>`
const field=(scope,id,key,label,value,extra='')=>`<label>${esc(label)}<input data-scope="${scope}" data-ref="${esc(id)}" data-key="${key}" value="${esc(value)}" ${extra}></label>`
function startCard(catalog,registration,r,previous){
 const d=discipline(catalog,r.discipline),available=slotAvailability(catalog,registration,r,previous)
 return `<div class="booking-start"><h4>${esc(d.label)}</h4><div class="grid">
 ${d.team_only?'<p class="booking-muted">Holdklasse vælges under Holdtilmelding.</p>':`<label>Klasse<select data-scope="start" data-ref="${esc(r.id)}" data-key="category" required>
 ${option('','Vælg klasse',!r.category)}${d.classes.map(c=>option(c.category,(find(catalog.classes,c.category)?.label||c.category)+' · '+money(c.fee??d.individual_fee),Number(r.category)===c.category)).join('')}</select></label>`}
 ${available.length||d.slot_required?`<label>Skydetid<select data-scope="start" data-ref="${esc(r.id)}" data-key="slot" ${d.slot_required?'required':''}>
 ${option('',d.slot_required?'Vælg skydetid':'Ingen skydetid',!r.slot)}${available.map(s=>option(s.id,slotLabel(s)+' · '+(s.conflict?'Overlapper':s.remaining?s.remaining+' ledige':'Fuldt booket'),r.slot===s.id,!s.available&&r.slot!==s.id)).join('')}</select></label>`:''}</div>
 ${d.team_size&&!d.team_only?`<label class="booking-check"><input type="checkbox" data-scope="start" data-ref="${esc(r.id)}" data-key="individual" ${r.individual?'checked':''}> Individuel start${r.category?' · '+money(feeFor(d,r)):''}</label><small>Hold tilføjes i afsnittet nedenfor.</small>`:''}</div>`
}
function shooterCard(catalog,registration,s,i,previous){
 return `<article class="booking-shooter"><div class="booking-card-heading"><h3>Skytte ${i+1}</h3>${btn('remove-shooter','Slet skytte',s.id,'danger booking-quiet')}</div>
 <div class="grid">${field('shooter',s.id,'person','Fulde navn',s.person,'required maxlength="100" autocomplete="off"')}${field('shooter',s.id,'club','Forening',s.club,'required maxlength="120" list="booking-clubs"')}</div>
 <div class="booking-choices" role="group" aria-label="Discipliner for skytte ${i+1}"><strong>Vælg discipliner</strong>
 ${catalog.disciplines.map(d=>`<label class="booking-choice"><input type="checkbox" data-scope="discipline" data-ref="${esc(s.id)}" data-key="${esc(d.id)}" ${registration.starts.some(r=>r.shooter===s.id&&r.discipline===d.id)?'checked':''}> ${esc(d.label)}</label>`).join('')}</div>
 ${registration.starts.filter(r=>r.shooter===s.id).map(r=>startCard(catalog,registration,r,previous)).join('')}</article>`
}
function teamCard(catalog,registration,t,i){
 const d=discipline(catalog,t.discipline)
 const candidates=registration.starts.filter(r=>r.discipline===t.discipline)
 return `<article class="booking-team"><div class="booking-card-heading"><h3>${esc(d.team_label)} · ${esc(d.label)}</h3>${btn('remove-team','Slet hold',t.id,'danger booking-quiet')}</div>
 ${field('team',t.id,'label','Holdnavn',t.label,'required maxlength="120"')}
 ${d.team_only?(d.classes.length===1?`<p class="booking-muted">Holdklasse: ${esc(find(catalog.classes,d.classes[0].category)?.label)}</p>`:`<label>Holdklasse<select data-scope="team-category" data-ref="${esc(t.id)}" data-key="category" required>
 ${option('','Vælg holdklasse',!teamClass(catalog,d,t,registration))}${d.classes.map(c=>option(c.category,find(catalog.classes,c.category)?.label||c.category,Number(teamClass(catalog,d,t,registration))===c.category)).join('')}</select></label>`):''}
 <div class="booking-team-members" role="group" aria-label="Medlemmer af hold ${i+1}">${candidates.map(r=>{
 const s=find(registration.shooters,r.shooter),selected=t.members.includes(r.id),taken=registration.teams.some(other=>other.id!==t.id&&other.members.includes(r.id))
 return `<label class="booking-check"><input type="checkbox" data-scope="member" data-ref="${esc(t.id)}" data-key="${esc(r.id)}" ${selected?'checked':''} ${!selected&&(taken||t.members.length>=d.team_size)?'disabled':''}> ${esc(s?.person||'Skytte '+(registration.shooters.indexOf(s)+1))}${s?.club?' · '+esc(s.club):''}${taken?' (på andet hold)':''}</label>`
 }).join('')||'<p>Vælg først disciplinen for mindst én skytte.</p>'}</div>
 <p class="booking-muted">${t.members.length} af ${d.team_size} skytter · ${t.members.length===d.team_size?money(d.team_fee):'Holdgebyr ved komplet hold'}</p></article>`
}
function summaryHtml(catalog,registration){
 const t=bookingSummary(catalog,registration)
 return `<div class="booking-summary-head"><span>Samlet pris</span><strong>${money(t.total)}</strong></div>
 <div class="booking-muted">${t.individualCount} individuelle starter · ${t.teamCount} komplette hold${t.incomplete?' · '+t.incomplete+' ufuldstændige hold':''}</div>
 ${t.fees.length?`<details class="booking-price-details"><summary>Se prisfordeling</summary><dl>${t.fees.map(f=>`<div><dt>${esc(f.label)}</dt><dd>${money(f.amount)}</dd></div>`).join('')}</dl></details>`:''}`
}
export function bookingMarkup(catalog,registration,{email='',clubs=[],previous=empty(),preview=false,fixedEmail=false,admin=false}={}){
 const teamDisciplines=catalog.disciplines.filter(d=>d.team_size)
 return `<form data-booking-form class="booking-layout"><div class="booking-main">
 <section class="booking-section"><h3>Kontaktoplysninger</h3><p class="booking-muted">Kvittering og eventuelle ændringer knyttes til denne e-mail.</p>
 <label>Kontaktmail<input type="email" name="email" maxlength="254" required autocomplete="email" value="${esc(email)}" ${fixedEmail?'readonly':''}></label>
 <label class="registration-trap" aria-hidden="true">Hjemmeside<input name="website" tabindex="-1" autocomplete="off"></label>
 <datalist id="booking-clubs">${clubs.map(c=>option(c,c)).join('')}</datalist></section>
 <section class="booking-section"><div class="booking-card-heading"><h3>Skytter og discipliner</h3><span class="booking-muted">${registration.shooters.length} skytter</span></div>
 <p class="booking-muted">Indtast hver skytte én gang, og vælg derefter klasser og skydetider pr. disciplin.</p>
 ${registration.shooters.map((s,i)=>shooterCard(catalog,registration,s,i,previous)).join('')}
 ${btn('add-shooter','+ Tilføj skytte','','booking-add')}</section>
 ${teamDisciplines.length?`<section class="booking-section"><h3>Holdtilmelding</h3><p class="booking-muted">Sammensæt hold af skytterne i denne tilmelding. Holdgebyret opkræves først for et komplet hold.</p>
 ${registration.teams.map((t,i)=>teamCard(catalog,registration,t,i)).join('')}
 <label>Holdtype<select data-booking-team-type ${teamDisciplines.length===1?'disabled':''}>${teamDisciplines.map(d=>option(d.id,d.label+' · '+d.team_label+' ('+d.team_size+' skytter)')).join('')}</select></label>
 ${btn('add-team','+ Tilføj hold','','booking-add')}</section>`:''}
 </div>
 <aside class="booking-summary" aria-label="Prisoversigt"><div aria-live="polite" data-booking-total>${summaryHtml(catalog,registration)}</div><p class="booking-muted">${esc(catalog.event?.payment||'Betaling på stævnedagen')}</p><div role="alert" data-booking-error></div><button type="submit">${preview?'Kontrollér prøveformular':admin?'Gem tilmelding':'Bekræft tilmelding'}</button></aside></form>`
}
export function mountBooking(container,{catalog,clubs=[],initial=empty(),email='',previous=empty(),preview=false,fixedEmail=false,admin=false,allowEmpty=false,onSubmit}){
 let registration=structuredClone(initial),contact=email,website='',busy=false
 if(!registration.shooters.length)registration.shooters.push({id:crypto.randomUUID(),person:'',club:''})
 function redraw(){
  container.innerHTML=bookingMarkup(catalog,registration,{email:contact,clubs,previous,preview,fixedEmail,admin})
  const trap=container.querySelector('[name=website]');if(trap)trap.value=website
 }
 function feedback(message,error=true){
  const node=container.querySelector('[data-booking-error]')
  node.textContent=message;node.className=message?(error?'notice':'booking-success'):''
 }
 function restoreFocus(scope,ref,key){
  const input=[...container.querySelectorAll('[data-scope]')].find(t=>t.dataset.scope===scope&&t.dataset.ref===ref&&t.dataset.key===key)
  input?.focus()
 }
 redraw()
 container.addEventListener('input',e=>{
  if(busy)return
  const t=e.target,{scope,ref,key}=t.dataset
  if(t.name==='email')contact=t.value
  if(t.name==='website')website=t.value
  if(scope==='shooter'){const s=find(registration.shooters,ref);if(s)s[key]=t.value}
  if(scope==='team'){const team=find(registration.teams,ref);if(team)team[key]=t.value}
  if(scope==='shooter'||scope==='team')container.querySelector('[data-booking-total]').innerHTML=summaryHtml(catalog,registration)
 })
 container.addEventListener('change',e=>{
  if(busy)return
  const t=e.target,{scope,ref,key}=t.dataset
  if(scope==='discipline'){
   if(t.checked){
    const d=discipline(catalog,key)
    registration.starts.push({id:crypto.randomUUID(),shooter:ref,discipline:key,category:d.team_only&&d.classes.length===1?d.classes[0].category:'',slot:null,individual:!d.team_only})
   }
   else{const r=registration.starts.find(r=>r.shooter===ref&&r.discipline===key);if(r)removeStart(registration,r.id)}
  }else if(scope==='start'){
   const r=find(registration.starts,ref);if(!r)return
   if(key==='category')r.category=t.value?Number(t.value):''
   if(key==='slot')r.slot=t.value||null
   if(key==='individual')r.individual=t.checked
  }else if(scope==='team-category'){
   const team=find(registration.teams,ref);if(!team)return
   setTeamCategory(catalog,registration,team,t.value)
  }else if(scope==='member'){
   const team=find(registration.teams,ref);if(!team)return
   const d=discipline(catalog,team.discipline),category=teamClass(catalog,d,team,registration)
   if(t.checked&&!team.members.includes(key)){team.members.push(key);if(d.team_only)setTeamCategory(catalog,registration,team,category)}
   else if(!t.checked){team.members=team.members.filter(m=>m!==key);if(d.team_only){const r=find(registration.starts,key);if(r)r.category=d.classes.length===1?d.classes[0].category:''}}
  }else if(scope==='shooter'||scope==='team'){
   // Update names in hold member lists without replacing the input during typing.
   for(const node of container.querySelectorAll('[data-scope=member]')){
    const r=find(registration.starts,node.dataset.key),s=find(registration.shooters,r?.shooter)
    if(s){const taken=registration.teams.some(other=>other.id!==node.dataset.ref&&other.members.includes(r.id));node.parentElement.lastChild.textContent=' '+(s.person||'Skytte '+(registration.shooters.indexOf(s)+1))+(s.club?' · '+s.club:'')+(taken?' (på andet hold)':'')}
   }
   return
  }else return
  redraw();restoreFocus(scope,ref,key)
 })
 container.addEventListener('click',e=>{
  const t=e.target.closest?.('[data-booking-action]');if(!t||busy)return
  e.stopPropagation()
  const {bookingAction:action,id}=t.dataset
  if(action==='add-shooter'){
   if(registration.shooters.length>=100){feedback('Maks. 100 skytter pr. tilmelding.');return}
   const newId=crypto.randomUUID();registration.shooters.push({id:newId,person:'',club:''});redraw();restoreFocus('shooter',newId,'person');return
  }
  if(action==='remove-shooter')removeShooter(registration,id)
  if(action==='remove-team')registration.teams=registration.teams.filter(t=>t.id!==id)
  if(action==='add-team'){
   if(registration.teams.length>=100){feedback('Maks. 100 hold pr. tilmelding.');return}
   const d=discipline(catalog,container.querySelector('[data-booking-team-type]').value);if(!d)return
   const newId=crypto.randomUUID();registration.teams.push({id:newId,discipline:d.id,label:'',members:[],...(d.team_only?{category:d.classes.length===1?d.classes[0].category:''}:{})});redraw();restoreFocus('team',newId,'label');return
  }
  redraw();container.querySelector('[data-booking-action=add-shooter]')?.focus()
 })
 container.addEventListener('submit',async e=>{
  if(!e.target.matches('[data-booking-form]'))return
  e.preventDefault();e.stopPropagation()
  if(busy)return
  try{
   const total=validateBooking(catalog,registration,{previous,allowEmpty})
   if(website)throw Error('Tilmelding kunne ikke gemmes.')
   if(preview){feedback('Prøveformularen er korrekt udfyldt. Beregnet pris: '+money(total.total)+'. Ingen tilmelding eller mail er oprettet.',false);return}
   if(!onSubmit)throw Error('Tilmeldingen er ikke aktiv.')
   if(allowEmpty&&previous.shooters.length&&!registration.shooters.length&&!confirm('Afmeld alle skytter på denne tilmelding?'))return
   busy=true;container.inert=true
   await onSubmit(bookingPayload(catalog,registration,{email:contact,website,previous}))
  }catch(err){feedback(err.message)}
  finally{busy=false;container.inert=false}
 })
}
export function mountBookingPreview(panel,event,classes,clubs,load){
 const holder=panel.querySelector('[data-booking-preview]')
 let busy=false
 panel.addEventListener('toggle',async()=>{
  if(!panel.open||busy)return
  busy=true
  // Replace the inner container on each opening to reset the previous trial.
  holder.textContent='Henter gemt program …'
  try{
   const catalog=await load()
   if(!catalog.program||!catalog.disciplines.length){holder.textContent='Gem først mindst én disciplin i programkladden. Åbn derefter denne forhåndsvisning igen.';return}
   const child=document.createElement('div')
   holder.replaceChildren(child)
   mountBooking(child,{catalog:{...catalog,classes:catalog.class_catalog??classes,event},clubs,preview:true})
  }catch(err){holder.textContent=err.message}
  finally{busy=false}
 })
}

// Real, persisted manager-only draft registrations. The preview remains write-free.
export function adminRegistrationMarkup(snapshot){
 const {catalog,contacts}=snapshot
 const all=contacts.map(c=>c.registration)
 const totals=[all.reduce((n,r)=>n+r.shooters.length,0),all.reduce((n,r)=>n+r.starts.length,0),all.reduce((n,r)=>n+r.teams.length,0),money(contacts.reduce((n,c)=>n+c.fees.total,0))]
 return `<div class="grid program-admin-metrics">${['Skytter','Starter','Hold','Forventede gebyrer'].map((l,i)=>`<article><b class="metric">${totals[i]}</b>${l}</article>`).join('')}</div>
 <div class="row"><button type="button" data-admin-action="new">+ Ny tilmelding</button><button type="button" data-admin-action="refresh">Opdatér</button></div>
 ${contacts.length?contacts.map((c,i)=>`<article class="program-card"><div class="booking-card-heading"><strong>${esc(c.email)}</strong><strong>${money(c.fees.total)}</strong></div>
 <div class="scroll"><table><thead><tr><th>Skytte</th><th>Forening</th><th>Disciplin</th><th>Klasse</th><th>Skydetid</th></tr></thead><tbody>${c.registration.starts.map(r=>{
  const sh=find(c.registration.shooters,r.shooter),d=find(catalog.disciplines,r.discipline),slot=find(catalog.slots,r.slot)
  return `<tr><td>${esc(sh?.person)}</td><td>${esc(sh?.club)}</td><td>${esc(d?.label)}</td><td>${esc(find(catalog.classes,r.category)?.label)}</td><td>${esc(slot?slotLabel(slot):'Ikke tildelt')}</td></tr>`
 }).join('')}</tbody></table></div>
 ${c.registration.teams.length?`<p>Hold: ${c.registration.teams.map(t=>esc(t.label)+' ('+t.members.length+' skytter)').join(' · ')}</p>`:''}
 <div class="row"><button type="button" data-admin-action="edit" data-index="${i}">Redigér</button><button type="button" data-admin-action="delete" data-index="${i}" class="danger">Slet tilmelding</button></div></article>`).join(''):'<p>Der er endnu ingen tilmeldinger i den nye model.</p>'}`
}
export function mountProgramAdmin(panel,{api,clubs=[],onChanged}){
 if(!panel)return
 const holder=panel.querySelector('[data-program-admin-content]')
 let snapshot,busy=false
 async function refresh(){
  if(busy)return
  busy=true;holder.textContent='Henter tilmeldinger …'
  try{snapshot=await api('list');holder.innerHTML=adminRegistrationMarkup(snapshot)}
  catch(err){holder.textContent=err.message}
  finally{busy=false}
 }
 panel.addEventListener('toggle',()=>{if(panel.open)refresh()})
 holder.addEventListener('click',async e=>{
  const button=e.target.closest?.('[data-admin-action]');if(!button||busy)return
  const action=button.dataset.adminAction
  if(action==='refresh'||action==='cancel'){await refresh();return}
  if(!snapshot)return
  const selected=snapshot.contacts[Number(button.dataset.index)]
  if(action==='delete'&&selected){
   if(!confirm('Slet hele tilmeldingen med '+selected.registration.shooters.length+' skytter? Ingen mail sendes.'))return
   busy=true;holder.inert=true
   try{await api('save',bookingPayload(snapshot.catalog,empty(),{email:selected.email,previous:selected.registration}));await onChanged()}
   catch(err){holder.insertAdjacentHTML('afterbegin','<p class="notice">'+esc(err.message)+'</p>')}
   finally{busy=false;holder.inert=false}
   return
  }
  if(action!=='new'&&action!=='edit')return
  if(action==='edit'&&!selected)return
  const initial=selected?.registration??empty()
  holder.innerHTML='<div class="row"><h3>'+ (selected?'Redigér tilmelding':'Ny tilmelding')+'</h3><button type="button" data-admin-action="cancel">Tilbage til oversigt</button></div><div data-admin-form></div>'
  mountBooking(holder.querySelector('[data-admin-form]'),{catalog:snapshot.catalog,clubs,initial,previous:initial,email:selected?.email??'',fixedEmail:!!selected,admin:true,onSubmit:async payload=>{await api('save',payload);await onChanged()}})
 })
}

// The participant sees only their own verified contact registration.
export function participantRegistrationMarkup(catalog,registration,fees){
 if(!registration.shooters.length)return '<p>Der er ingen tilmeldinger knyttet til din e-mailadresse.</p>'
 return `<div class="scroll"><table><thead><tr><th>Skytte</th><th>Forening</th><th>Disciplin</th><th>Klasse</th><th>Skydetid</th></tr></thead><tbody>${registration.starts.map(r=>{
  const sh=find(registration.shooters,r.shooter),d=find(catalog.disciplines,r.discipline),slot=find(catalog.slots,r.slot)
  return `<tr><td>${esc(sh?.person)}</td><td>${esc(sh?.club)}</td><td>${esc(d?.label)}</td><td>${esc(find(catalog.classes,r.category)?.label)}</td><td>${esc(slot?slotLabel(slot):'Ikke tildelt')}</td></tr>`
 }).join('')}</tbody></table></div>
 ${registration.teams.length?`<p>Hold: ${registration.teams.map(t=>esc(t.label)+' ('+t.members.length+' skytter)').join(' · ')}</p>`:''}
 <p><strong>Samlet pris: ${money(fees.total)}</strong> · ${esc(catalog.event.payment)}</p>`
}
