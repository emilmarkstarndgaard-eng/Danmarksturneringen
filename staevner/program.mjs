// Programme-draft editor; isolated from existing registration and payment flows.
const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const dtf=new Intl.DateTimeFormat('sv-SE',{timeZone:'Europe/Copenhagen',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'})
export const localTime=value=>value?dtf.format(new Date(value)).replace(' ','T'):''
export function copenhagenTime(value){
 if(!value)return null
 const base=Date.parse(value+':00Z')
 if(!Number.isFinite(base))throw Error('Ugyldig dato eller klokkeslæt')
 const candidates=[1,2].map(hour=>new Date(base-hour*3600000)).filter(d=>localTime(d)===value)
 if(candidates.length!==1)throw Error('Vælg en entydig dansk dato og tid (sommertid).')
 return candidates[0].toISOString()
}
const number=v=>v===''||v===null||v===undefined?null:Number(v)
export function programPayload(state){
 return {revision:state.revision??null,end_day:state.end_day,opens_at:copenhagenTime(state.opens_at),
 disciplines:state.disciplines.map(d=>({id:d.id,label:d.label.trim(),individual_fee:number(d.individual_fee),slot_required:d.slot_required,
 team_label:d.team_enabled?d.team_label.trim():null,team_size:d.team_enabled?number(d.team_size):null,team_fee:d.team_enabled?number(d.team_fee):null,
 classes:d.classes.map(c=>({category:Number(c.category),fee:number(c.fee)}))})),
 slots:state.slots.map(s=>({id:s.id,label:s.label.trim(),starts_at:copenhagenTime(s.starts_at),ends_at:copenhagenTime(s.ends_at),
 capacity:number(s.capacity),disciplines:[...s.disciplines]}))}
}
export function programState(snapshot,event){
 return {revision:snapshot.program?.revision??null,end_day:snapshot.program?.end_day??event.day,
 opens_at:localTime(snapshot.program?.opens_at),locked:snapshot.has_bookings,
 disciplines:snapshot.disciplines.map(d=>({...d,team_enabled:d.team_size!==null,team_label:d.team_label??'',team_size:d.team_size??2,team_fee:d.team_fee??event.team_fee,classes:d.classes.map(c=>({...c,fee:c.fee??''}))})),
 slots:snapshot.slots.map(s=>({...s,starts_at:localTime(s.starts_at),ends_at:localTime(s.ends_at)}))}
}
const input=(scope,id,key,label,value,type='text',extra='')=>`<label>${label}<input data-scope="${scope}" data-key="${key}" data-ref="${id}" type="${type}" value="${esc(value)}" ${extra}></label>`
const check=(scope,id,key,label,value)=>`<label><input type="checkbox" data-scope="${scope}" data-key="${key}" data-ref="${id}" ${value?'checked':''}> ${esc(label)}</label>`
const button=(action,label,id='',cls='')=>`<button type="button" class="${cls}" data-program-action="${action}" data-ref="${id}">${label}</button>`
export function mountProgram(panel,event,classes,api){
 if(!panel)return
 let state,busy=false
 const content=panel.querySelector('[data-program-content]')
 const feedback=panel.querySelector('[data-program-feedback]')
 const setFeedback=(message,error=false)=>{feedback.textContent=message;feedback.className=error?'notice':''}
 function render(){
  content.innerHTML=`<fieldset ${state.locked?'disabled':''}>
  <p>Programkladde. Opsætningen påvirker endnu ikke det eksisterende offentlige tilmeldingsflow.</p>
  ${state.locked?'<p class="notice">Programmet er låst, når der er tilmeldinger.</p>':''}
  <div class="grid">${input('program','','end_day','Sidste stævnedag',state.end_day,'date','required')}
  ${input('program','','opens_at','Tilmeldingen åbner (dansk tid)',state.opens_at,'datetime-local')}</div>
  <h3>Discipliner og gebyrer</h3>
  ${state.disciplines.map((d,i)=>`<article class="program-card"><div class="row"><strong>${esc(d.label||'Disciplin '+(i+1))}</strong>${button('remove-discipline','Fjern disciplin',d.id,'danger')}</div>
  <div class="grid">${input('discipline',d.id,'label','Disciplin',d.label,'text','required maxlength="100"')}${input('discipline',d.id,'individual_fee','Standardpris pr. individuel start',d.individual_fee,'number','required min="0" max="100000"')}</div>
  <div class="row">${check('discipline',d.id,'slot_required','Skydetid skal vælges',d.slot_required)}${check('discipline',d.id,'team_enabled','Tillad hold',d.team_enabled)}</div>
  ${d.team_enabled?`<div class="grid">${input('discipline',d.id,'team_label','Holdtype',d.team_label,'text','required maxlength="100"')}${input('discipline',d.id,'team_size','Antal skytter',d.team_size,'number','required min="2" max="20"')}${input('discipline',d.id,'team_fee','Kr. pr. hold',d.team_fee,'number','required min="0" max="100000"')}</div>`:''}
  <details data-class-details="${d.id}"><summary>Klasser og individuelle særpriser (${d.classes.length} valgt)</summary>
  <div class="row">${button('all-classes','Vælg alle',d.id)}${button('no-classes','Fjern alle',d.id)}</div>
  <div class="program-class-grid">${classes.map(c=>{const selected=d.classes.find(x=>x.category===c.id);return `<div class="program-class-row">${check('class',d.id,String(c.id),c.label,!!selected)}${selected?input('class-fee',d.id,String(c.id),'Særpris (kr.)',selected.fee,'number','min="0" max="100000" placeholder="Standardpris"'):''}</div>`}).join('')}</div>
  <p><small>Blank særpris bruger disciplinens standardpris.</small></p></details></article>`).join('')}
  <div class="row">${button('add-discipline','+ Tilføj disciplin')}</div>
  <h3>Skydetider og kapacitet</h3><p>Et skydehold kan være tilgængeligt for én eller flere discipliner. Alle deler de samme pladser.</p>
  ${state.slots.map((s,i)=>`<article class="program-card"><div class="row"><strong>${esc(s.label||'Skydehold '+(i+1))}</strong>${button('remove-slot','Fjern skydetid',s.id,'danger')}</div>
  <div class="grid">${input('slot',s.id,'label','Navn (valgfrit)',s.label,'text','maxlength="100"')}${input('slot',s.id,'starts_at','Start (dansk tid)',s.starts_at,'datetime-local','required')}${input('slot',s.id,'ends_at','Slut (dansk tid)',s.ends_at,'datetime-local','required')}${input('slot',s.id,'capacity','Pladser i alt',s.capacity,'number','required min="1" max="1000"')}</div>
  <div class="row">${state.disciplines.map(d=>check('slot-disc',s.id,d.id,d.label||'Ikke navngivet',s.disciplines.includes(d.id))).join('')}</div></article>`).join('')}
  <div class="row">${button('add-slot','+ Tilføj skydetid')}${state.locked?'':button('save','Gem programkladde','','primary')}</div>
  </fieldset>`
 }
 function redraw(){
  const open=[...content.querySelectorAll('details[open]')].map(x=>x.dataset.classDetails)
  render()
  for(const d of content.querySelectorAll('details[data-class-details]'))if(open.includes(d.dataset.classDetails))d.open=true
 }
 async function load(){
  if(state||busy)return
  busy=true
  try{state=programState(await api('list'),event);render();setFeedback('')}
  catch(err){setFeedback(err.message,true)}
  finally{busy=false}
 }
 panel.addEventListener('toggle',()=>{if(panel.open)load()})
 content.addEventListener('input',e=>{
  if(busy||!state||state.locked||!(e.target instanceof HTMLInputElement))return
  const t=e.target,{scope,key,ref}=t.dataset
  const d=state.disciplines.find(x=>x.id===ref),s=state.slots.find(x=>x.id===ref)
  if(scope==='program')state[key]=t.value
  if(scope==='discipline'&&d){d[key]=t.type==='checkbox'?t.checked:t.value;if(key==='team_enabled')redraw()}
  if(scope==='class'&&d){const category=Number(key);if(t.checked)d.classes.push({category,fee:''});else d.classes=d.classes.filter(c=>c.category!==category);redraw()}
  if(scope==='class-fee'&&d){const c=d.classes.find(c=>c.category===Number(key));if(c)c.fee=t.value}
  if(scope==='slot'&&s)s[key]=t.value
  if(scope==='slot-disc'&&s){if(t.checked&&!s.disciplines.includes(key))s.disciplines.push(key);else if(!t.checked)s.disciplines=s.disciplines.filter(x=>x!==key)}
 })
 content.addEventListener('click',async e=>{
  if(busy||!state||state.locked||!(e.target instanceof HTMLButtonElement))return
  const {programAction:action,ref}=e.target.dataset
  if(!action)return
  const d=state.disciplines.find(x=>x.id===ref)
  if(action==='add-discipline')state.disciplines.push({id:crypto.randomUUID(),label:'',individual_fee:event.individual_fee,slot_required:true,team_enabled:false,team_label:'',team_size:2,team_fee:event.team_fee,classes:[]})
  if(action==='remove-discipline'&&confirm('Fjern disciplinen fra programkladden?')){state.disciplines=state.disciplines.filter(x=>x.id!==ref);for(const s of state.slots)s.disciplines=s.disciplines.filter(x=>x!==ref)}
  if(action==='all-classes'&&d)d.classes=classes.map(c=>d.classes.find(x=>x.category===c.id)??{category:c.id,fee:''})
  if(action==='no-classes'&&d)d.classes=[]
  if(action==='add-slot')state.slots.push({id:crypto.randomUUID(),label:'',starts_at:event.day+'T09:00',ends_at:event.day+'T11:00',capacity:event.active??10,disciplines:state.disciplines.length===1?[state.disciplines[0].id]:[]})
  if(action==='remove-slot'&&confirm('Fjern skydetiden?'))state.slots=state.slots.filter(s=>s.id!==ref)
  if(action==='save'){
   for(const input of content.querySelectorAll('input'))if(!input.checkValidity()){input.reportValidity();return}
   busy=true;content.inert=true
   try{state=programState(await api('save',programPayload(state)),event);render();setFeedback('Programkladden er gemt. Det offentlige tilmeldingsflow er uændret.')}
   catch(err){setFeedback(err.message,true)}
   finally{busy=false;content.inert=false}
   return
  }
  redraw();setFeedback('')
 })
}
