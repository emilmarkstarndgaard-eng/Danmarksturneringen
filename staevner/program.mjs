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
export const disciplineOptions=[
 {label:'10 m luftpistol',team_only:false},
 {label:'10 m luftpistol – Mixed team',team_only:true},
 {label:'15 m standardpistol',team_only:false},
 {label:'25 m sportpistol',team_only:false},
 {label:'25 m grovpistol',team_only:false},
 {label:'25 m standardpistol',team_only:false},
 {label:'25 m hurtigpistol',team_only:false},
 {label:'50 m pistol',team_only:false}
]
export function selectDiscipline(d,label){
 const item=disciplineOptions.find(x=>x.label===label)
 if(!item)throw Error('Vælg en disciplin fra listen.')
 const previous=Boolean(d.team_only)
 d.label=label;d.team_only=item.team_only
 if(item.team_only){
  d.individual_fee=0;d.team_enabled=true;d.team_label='Mixed team';d.team_size=2
  if(!previous)d.classes=[{category:103,fee:''}]
 }else if(previous){
  d.team_enabled=false;d.team_label='';d.classes=[]
 }
 return d
}
export function setMixedClasses(d,mode){
 d.classes=(mode==='split'?[101,102]:[103]).map(category=>({category,fee:''}))
}
const option=(value,label,selected=false)=>`<option value="${esc(value)}" ${selected?'selected':''}>${esc(label)}</option>`
function disciplineSelect(d,locked=false){
 const existing=d.label&&!disciplineOptions.some(x=>x.label===d.label)
 return `<label>Disciplin<select required ${locked?'disabled':''} data-scope="discipline" data-key="label" data-ref="${esc(d.id)}">${option('','Vælg disciplin',!d.label)}${existing?option(d.label,d.label+' (tidligere valg)',true):''}${disciplineOptions.map(x=>option(x.label,x.label,x.label===d.label)).join('')}</select></label>`
}
function mixedClasses(d,locked=false){
 return `<div class="grid">${input('discipline',d.id,'team_fee','Kr. pr. Mixed team',d.team_fee,'number','required min="0" max="100000"')}
 <label>Konkurrenceklasse<select ${locked?'disabled':''} data-scope="mixed-classes" data-ref="${esc(d.id)}" data-key="mode">${option('combined','Junior og senior – én fælles konkurrence',d.classes.some(c=>c.category===103))}${option('split','Junior og senior – separate konkurrencer',d.classes.some(c=>c.category===101))}</select></label></div>
 <p class="booking-muted">Hold med 2 skytter. Der betales kun ét holdgebyr; ingen individuel startpris.</p>`
}
const number=v=>v===''||v===null||v===undefined?null:Number(v)
export function programPayload(state){
 return {revision:state.revision??null,end_day:state.end_day,opens_at:copenhagenTime(state.opens_at),
 disciplines:state.disciplines.map(d=>({id:d.id,label:d.label.trim(),individual_fee:d.team_only?0:number(d.individual_fee),slot_required:d.slot_required,team_only:Boolean(d.team_only),shots:number(d.shots),description:(d.description||'').trim(),
 team_label:d.team_only?(d.team_label||'Mixed team'):d.team_enabled?d.team_label.trim():null,team_size:d.team_only?2:d.team_enabled?number(d.team_size):null,team_fee:d.team_only||d.team_enabled?number(d.team_fee):null,
 classes:d.classes.map(c=>({category:Number(c.category),fee:d.team_only?null:number(c.fee)}))})),
 slots:state.slots.map(s=>({id:s.id,label:s.label.trim(),starts_at:copenhagenTime(s.starts_at),ends_at:copenhagenTime(s.ends_at),
 capacity:number(s.capacity),disciplines:[...s.disciplines]}))}
}
export function programState(snapshot,event){
 return {revision:snapshot.program?.revision??null,end_day:snapshot.program?.end_day??event.day,
 opens_at:localTime(snapshot.program?.opens_at),locked:Boolean(snapshot.append_only??snapshot.has_bookings),
 protectedDisciplineIds:snapshot.protected_disciplines??(snapshot.append_only?snapshot.disciplines.map(d=>d.id):[]),protectedSlotIds:snapshot.protected_slots??(snapshot.append_only?snapshot.slots.map(s=>s.id):[]),usedClasses:snapshot.used_classes??[],
 existingDisciplineIds:snapshot.disciplines.map(d=>d.id),existingSlotIds:snapshot.slots.map(s=>s.id),originalEndDay:snapshot.program?.end_day??event.day,
 disciplines:snapshot.disciplines.map(d=>({...d,team_only:Boolean(d.team_only),shots:d.shots??'',description:d.description??'',team_enabled:d.team_size!==null,team_label:d.team_label??'',team_size:d.team_size??2,team_fee:d.team_fee??event.team_fee,classes:d.classes.map(c=>({...c,fee:c.fee??''}))})),
 slots:snapshot.slots.map(s=>({...s,starts_at:localTime(s.starts_at),ends_at:localTime(s.ends_at)}))}
}
export function extensionPayload(state){
 return programPayload({...state,disciplines:state.disciplines.filter(d=>!state.existingDisciplineIds.includes(d.id)),slots:state.slots.filter(s=>!state.existingSlotIds.includes(s.id))})
}
const input=(scope,id,key,label,value,type='text',extra='')=>`<label>${label}<input data-scope="${scope}" data-key="${key}" data-ref="${id}" type="${type}" value="${esc(value)}" ${extra}></label>`
const check=(scope,id,key,label,value,disabled=false)=>`<label><input type="checkbox" data-scope="${scope}" data-key="${key}" data-ref="${id}" ${value?'checked':''} ${disabled?'disabled':''}> ${esc(label)}</label>`
const button=(action,label,id='',cls='')=>`<button type="button" class="${cls}" data-program-action="${action}" data-ref="${id}">${label}</button>`
export function mountProgram(panel,event,classes,api,onSaved=()=>{}){
 if(!panel)return
 let state,busy=false,dirty=false,originalFees
 const content=panel.querySelector('[data-program-content]')
 const feedback=panel.querySelector('[data-program-feedback]')
 const setFeedback=(message,error=false)=>{feedback.textContent=message;feedback.className=error?'notice':''}
 function render(){
  const protectedD=d=>state.protectedDisciplineIds.includes(d.id)
  const protectedS=s=>state.protectedSlotIds.includes(s.id)
  const usedClass=(d,c)=>state.usedClasses.some(x=>x.discipline===d.id&&x.category===c)
  const disabled=v=>v?' disabled':''
  content.innerHTML=`<fieldset class="program-editor">
  
  ${state.locked?'<p class="notice">Du kan ændre priser og oplysninger. Kun konkurrenceform, brugte klasser og tider i brug er beskyttet. Gebyrændringer gælder også eksisterende tilmeldinger efter din bekræftelse.</p>':''}
  <section class="program-group program-period"><h3>Stævneperiode og tilmeldingsåbning</h3><div class="grid">${input('program','','end_day','Sidste stævnedag',state.end_day,'date','required'+(state.locked?' min='+esc(state.originalEndDay):''))}
  ${input('program','','opens_at','Tilmeldingen åbner (dansk tid)',state.opens_at,'datetime-local','')}</div></section>
  <section class="program-group program-disciplines"><h3>Discipliner og gebyrer</h3>
  ${state.disciplines.map((d,i)=>`<article class="program-card"><fieldset><div class="program-card-head"><strong>${esc(d.label||'Disciplin '+(i+1))}</strong>${protectedD(d)?'<span class="program-in-use">I brug</span>':button('remove-discipline','Fjern disciplin',d.id,'danger')}</div>
  <div class="grid">${disciplineSelect(d,protectedD(d))}${d.team_only?'':input('discipline',d.id,'individual_fee','Standardpris pr. individuel start',d.individual_fee,'number','required min="0" max="100000"')}</div>
  <div class="row">${check('discipline',d.id,'slot_required','Skydetid skal vælges',d.slot_required,protectedD(d))}${d.team_only?'':check('discipline',d.id,'team_enabled','Tillad hold',d.team_enabled,protectedD(d))}</div>
  ${d.team_only?`<div class="grid">${input('discipline',d.id,'shots','Antal skud pr. skytte (valgfrit)',d.shots??'','number','min="0" max="10000"'+disabled(protectedD(d)))}</div>
  <label class="program-description">Oplysninger om disciplinen<textarea data-scope="discipline" data-key="description" data-ref="${esc(d.id)}" maxlength="1000" rows="2">${esc(d.description)}</textarea></label>`:''}
  ${d.team_only?mixedClasses(d,protectedD(d)):d.team_enabled?`<div class="grid">${input('discipline',d.id,'team_label','Holdtype',d.team_label,'text','required maxlength="100"'+disabled(protectedD(d)))}${input('discipline',d.id,'team_size','Antal skytter',d.team_size,'number','required min="2" max="20"'+disabled(protectedD(d)))}${input('discipline',d.id,'team_fee','Kr. pr. hold',d.team_fee,'number','required min="0" max="100000"')}</div>`:''}
  ${d.team_only?'':`<details data-class-details="${d.id}"><summary>Klasser og individuelle særpriser (${d.classes.length} valgt)</summary>
  <div class="row">${button('all-classes','Vælg alle',d.id)}${button('no-classes','Fjern alle',d.id)}</div>
  <div class="program-class-grid">${classes.map(c=>{const selected=d.classes.find(x=>x.category===c.id);return `<div class="program-class-row">${check('class',d.id,String(c.id),c.label,!!selected,usedClass(d,c.id))}${selected?input('class-fee',d.id,String(c.id),'Særpris (kr.)',selected.fee,'number','min="0" max="100000" placeholder="Standardpris"'):''}</div>`}).join('')}</div>
  <p><small>Blank særpris bruger disciplinens standardpris.</small></p></details>`}</fieldset></article>`).join('')}
  <div class="row">${button('add-discipline','+ Tilføj disciplin')}</div></section>
  <section class="program-group program-times"><h3>Skydetider og kapacitet</h3><p>Et skydehold kan være tilgængeligt for én eller flere discipliner. Alle deler de samme pladser.</p>
  ${state.slots.map((s,i)=>`<article class="program-card"><fieldset><div class="program-card-head"><strong>${esc(s.label||'Skydehold '+(i+1))}</strong>${protectedS(s)?'<span class="program-in-use">I brug</span>':button('remove-slot','Fjern skydetid',s.id,'danger')}</div>
  <div class="grid">${input('slot',s.id,'label','Navn (valgfrit)',s.label,'text','maxlength="100"'+disabled(protectedS(s)))}${input('slot',s.id,'starts_at','Start (dansk tid)',s.starts_at,'datetime-local','required'+disabled(protectedS(s)))}${input('slot',s.id,'ends_at','Slut (dansk tid)',s.ends_at,'datetime-local','required'+disabled(protectedS(s)))}${input('slot',s.id,'capacity','Pladser i alt',s.capacity,'number','required min="'+Math.max(1,s.booked??0)+'" max="1000"')}</div>
  <div class="row">${state.disciplines.map(d=>check('slot-disc',s.id,d.id,d.label||'Ikke navngivet',s.disciplines.includes(d.id),protectedS(s))).join('')}</div></fieldset></article>`).join('')}
  <div class="row">${button('add-slot','+ Tilføj skydetid')}</div></section><div class="program-save">${button('save','Gem program','','primary')}</div>
  </fieldset>`
 }
 const feeSignature=st=>JSON.stringify(st.disciplines.filter(d=>st.existingDisciplineIds.includes(d.id)).map(d=>[d.id,number(d.individual_fee),d.team_enabled?number(d.team_fee):null,d.classes.map(c=>[c.category,number(c.fee)]).sort((a,b)=>a[0]-b[0])]).sort((a,b)=>String(a[0]).localeCompare(String(b[0]))))
 function redraw(){
  const open=[...content.querySelectorAll('details[open]')].map(x=>x.dataset.classDetails)
  render()
  for(const d of content.querySelectorAll('details[data-class-details]'))if(open.includes(d.dataset.classDetails))d.open=true
 }
 async function load(){
  if(busy||dirty)return
  busy=true
  try{state=programState(await api('list'),event);originalFees=feeSignature(state);render();setFeedback('')}
  catch(err){setFeedback(err.message,true)}
  finally{busy=false}
 }
 panel.addEventListener('toggle',()=>{if(panel.open)load()})
 content.addEventListener('input',e=>{
  if(busy||!state||e.target.matches(':disabled')||!(e.target instanceof HTMLInputElement||e.target instanceof HTMLSelectElement||e.target instanceof HTMLTextAreaElement))return
  dirty=true
  const t=e.target,{scope,key,ref}=t.dataset
  const d=state.disciplines.find(x=>x.id===ref),s=state.slots.find(x=>x.id===ref)
  if(scope==='program')state[key]=t.value
  if(scope==='discipline'&&d){
   if(key==='label'){
    const wasTeam=Boolean(d.team_only)
    if(!t.value){d.label='';redraw();return}
    selectDiscipline(d,t.value)
    if(wasTeam&&!d.team_only)d.individual_fee=event.individual_fee
    redraw()
   }else{d[key]=t.type==='checkbox'?t.checked:t.value;if(key==='team_enabled')redraw()}
  }
  if(scope==='mixed-classes'&&d){setMixedClasses(d,t.value);redraw()}
  if(scope==='class'&&d){const category=Number(key);if(t.checked)d.classes.push({category,fee:''});else d.classes=d.classes.filter(c=>c.category!==category);redraw()}
  if(scope==='class-fee'&&d){const c=d.classes.find(c=>c.category===Number(key));if(c)c.fee=t.value}
  if(scope==='slot'&&s)s[key]=t.value
  if(scope==='slot-disc'&&s){if(t.checked&&!s.disciplines.includes(key))s.disciplines.push(key);else if(!t.checked)s.disciplines=s.disciplines.filter(x=>x!==key)}
 })
 content.addEventListener('click',async e=>{
  if(busy||!state||e.target.matches(':disabled')||!(e.target instanceof HTMLButtonElement))return
  const {programAction:action,ref}=e.target.dataset
  if(!action)return
  const d=state.disciplines.find(x=>x.id===ref)
  if(action==='add-discipline')state.disciplines.push({id:crypto.randomUUID(),label:'',individual_fee:event.individual_fee,slot_required:true,team_enabled:false,team_label:'',team_size:2,team_fee:event.team_fee,classes:[]})
  if(action==='remove-discipline'&&confirm('Fjern disciplinen fra programkladden?')){state.disciplines=state.disciplines.filter(x=>x.id!==ref);for(const s of state.slots)s.disciplines=s.disciplines.filter(x=>x!==ref)}
  if(action==='all-classes'&&d)d.classes=classes.map(c=>d.classes.find(x=>x.category===c.id)??{category:c.id,fee:''})
  if(action==='no-classes'&&d)d.classes=d.classes.filter(c=>state.usedClasses.some(x=>x.discipline===d.id&&x.category===c.category))
  if(action==='add-slot')state.slots.push({id:crypto.randomUUID(),label:'',starts_at:event.day+'T09:00',ends_at:event.day+'T11:00',capacity:event.active??10,disciplines:state.disciplines.length===1?[state.disciplines[0].id]:[]})
  if(action==='remove-slot'&&confirm('Fjern skydetiden?'))state.slots=state.slots.filter(s=>s.id!==ref)
  if(action==='save'){
   for(const input of content.querySelectorAll('input,select,textarea'))if(!input.checkValidity()){input.reportValidity();return}
   const confirmFees=state.locked&&feeSignature(state)!==originalFees
   if(confirmFees&&!confirm('Ændrede priser kan også ændre gebyrer for allerede tilmeldte. Registrerede betalinger bevares, og der sendes ikke automatisk nye kvitteringer. Gem ændringerne?'))return
   busy=true;content.inert=true
   try{const snapshot=await api(state.locked?'edit':'save',{...programPayload(state),confirm_fee_change:confirmFees});state=programState(snapshot,event);originalFees=feeSignature(state);dirty=false;render();onSaved(snapshot);setFeedback('Stævneprogrammet er gemt.')}
   catch(err){setFeedback(err.message,true)}
   finally{busy=false;content.inert=false}
   return
  }
  dirty=true;redraw();setFeedback('')
 })
}
