const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const dt=v=>new Intl.DateTimeFormat('da-DK',{timeZone:'Europe/Copenhagen',dateStyle:'short',timeStyle:'short'}).format(new Date(v))
export const heatDisciplines=h=>h.disciplines??(h.discipline?[h.discipline]:[])
export const eligibleHeats=(start,heats)=>heats.filter(h=>start.slot?h.slot===start.slot:!h.slot&&heatDisciplines(h).includes(start.discipline_id))
export function parseLaneList(value,max){
 const result=new Set()
 for(const part of String(value??'').trim().split(/[,;\s]+/).filter(Boolean)){
  const m=/^(\d+)(?:[-–](\d+))?$/.exec(part)
  if(!m)throw Error('Angiv baner som fx 4, 12, 18-20.')
  const start=Number(m[1]),end=Number(m[2]??m[1])
  if(!Number.isSafeInteger(start)||!Number.isSafeInteger(end)||start<1||end<start||end>max)throw Error('Banenumre skal ligge mellem 1 og '+max+'.')
  for(let n=start;n<=end;n++)result.add(n)
 }
 return [...result].sort((a,b)=>a-b)
}
export const csvValue=v=>'"'+String(v??'').replace(/^[\s\uFEFF]*[=+@-]/,"'$&").replaceAll('"','""')+'"'
export function startlistCSV(data){
 const rows=[['Skydehold','Tidspunkt','Bane','Navn','Forening','Disciplin','Klasse','Hold']]
 for(const h of data.heats)for(const s of data.starts.filter(s=>s.heat===h.id).sort((a,b)=>a.lane-b.lane))
  rows.push([h.label,dt(h.starts_at),s.lane,s.person,s.club,s.discipline,s.category,s.team])
 return '\uFEFF'+rows.map(r=>r.map(csvValue).join(';')).join('\r\n')
}
export function mountStartlists(panel,api,onChanged=()=>{}){
 let state, working=false
 const content=panel.querySelector('[data-startlist-content]'),status=panel.querySelector('[role=status]')
 const act=async(action='list',payload={})=>{
  if(working)return
  working=true;status.textContent='Henter …'
  try{state=await api(action,payload);draw();if(action!=='list')onChanged();status.textContent=action==='list'?'':'Ændringer gemt.'}
  catch(e){status.textContent=e.message}
  finally{working=false}
 }
 function draw(){
  const expanded=new Set([...content.querySelectorAll('details[data-sl-section][open]')].map(d=>d.dataset.slSection))
  const {heats,starts,disciplines,active,lanes,day}=state
  const unassigned=starts.filter(s=>!s.heat)
  const laneSettings=state.lane_settings??{defective:[],reserve:Array.from({length:Math.max(0,lanes-active)},(_,i)=>active+i+1)}
  const blocked=new Set([...laneSettings.defective,...laneSettings.reserve])
  const blockedIn=h=>[...blocked].filter(n=>n>=h.first_lane&&n<=h.last_lane).length
  const choices=(selected=[])=>disciplines.filter(d=>!d.slot_required).map(d=>`<label class="booking-choice"><input type="checkbox" name="disciplines" value="${esc(d.id)}" ${selected.includes(d.id)?'checked':''}> ${esc(d.label)}</label>`).join('')
  const names=h=>heatDisciplines(h).map(id=>disciplines.find(d=>d.id===id)?.label).filter(Boolean).map(esc).join(' · ')

  content.innerHTML=`<div class="startlist-stats"><div><strong>${starts.length}</strong><span>Starter</span></div><div><strong>${starts.length-unassigned.length}</strong><span>Fordelt</span></div><div><strong>${unassigned.length}</strong><span>Mangler bane</span></div></div>
  <div class="row"><button type="button" data-sl="import_slots">Hent valgte skydetider</button><button type="button" data-sl="allocate">Fordel ikke-placerede</button><button type="button" data-sl="reallocate">Fordel alle på ny</button><button type="button" data-sl="csv">Eksportér CSV</button><button type="button" data-sl="list">Opdatér</button></div>
  <p class="event-muted">Automatisk fordeling samler klasser og forsøger at adskille skytter fra samme forening. Mixed teams får nabobaner. Defekte baner og reservebaner bruges ikke. Fordel ikke-placerede bevarer tidligere placeringer.</p>
  <details class="startlist-lane-settings"><summary>Banestatus · ${laneSettings.defective.length} defekte · ${laneSettings.reserve.length} reserve</summary><form data-sl-lanes><div class="grid"><label>Defekte baner<input name="defective" value="${esc(laneSettings.defective.join(', '))}" placeholder="Fx 4, 12, 18-20"></label><label>Reservebaner<input name="reserve" value="${esc(laneSettings.reserve.join(', '))}" placeholder="Fx 51-53"></label></div><p class="event-muted">Baner angives med komma eller intervaller. Fjern en bane fra listen for at aktivere den igen.</p><button type="submit">Gem banestatus</button></form></details>
  ${disciplines.some(d=>!d.slot_required)?`<details><summary>Tilføj skydehold</summary><form data-sl-create><div class="grid"><label>Navn<input name="label" required maxlength="100" placeholder="Skydehold 1"></label><label>Fra (dansk tid)<input type="datetime-local" name="starts_at" value="${esc(day)}T09:00" required></label><label>Til (dansk tid)<input type="datetime-local" name="ends_at" value="${esc(day)}T10:30" required></label><label>Første bane<input type="number" name="first_lane" min="1" max="${lanes}" value="1" required></label><label>Sidste bane<input type="number" name="last_lane" min="1" max="${lanes}" value="${lanes}" required></label></div><div class="booking-choices"><strong>Discipliner på skydeholdet</strong>${choices()}</div><button type="submit">Opret skydehold</button></form></details>`:''}
  <details data-sl-section="heats" ${expanded.has('heats')?'open':''}><summary>Skydehold og tildelte baner · ${heats.length} skydehold</summary>${heats.length?heats.map(h=>`<section class="startlist-heat"><div class="event-card-top"><div><strong>${esc(h.label)}</strong><p class="event-muted">${dt(h.starts_at)} – ${dt(h.ends_at)} · bane ${h.first_lane}–${h.last_lane} · ${h.last_lane-h.first_lane+1-blockedIn(h)} brugbare baner</p><p class="event-muted">${names(h)}</p></div><button type="button" data-sl="delete" data-id="${h.id}">Slet</button></div><details><summary>Ændr baneinterval</summary><form data-sl-heat-lanes data-id="${h.id}"><div class="grid"><label>Første bane<input type="number" name="first_lane" min="1" max="${lanes}" value="${h.first_lane}" required></label><label>Sidste bane<input type="number" name="last_lane" min="1" max="${lanes}" value="${h.last_lane}" required></label></div><button type="submit">Gem baneinterval</button></form></details>${h.slot?'':`<details><summary>Ændr discipliner</summary><form data-sl-disciplines data-id="${h.id}"><div class="booking-choices">${choices(heatDisciplines(h))}</div><button type="submit">Gem discipliner</button></form></details>`}${starts.filter(s=>s.heat===h.id).length?'<div class="startlist-scroll"><table><thead><tr><th>Bane</th><th>Navn</th><th>Forening</th><th>Disciplin</th><th>Klasse</th></tr></thead><tbody>'+starts.filter(s=>s.heat===h.id).sort((a,b)=>a.lane-b.lane).map(s=>`<tr><td>${s.lane}</td><td>${esc(s.person)}</td><td>${esc(s.club)}</td><td>${esc(s.discipline)}${s.team?' · '+esc(s.team):''}</td><td>${esc(s.category)}</td></tr>`).join('')+'</tbody></table></div>':'<p>Ingen starter fordelt endnu.</p>'}</section>`).join(''):'<p>Hent eksisterende skydetider eller opret et skydehold.</p>'}</details>
  <details data-sl-section="manual" ${expanded.has('manual')?'open':''}><summary>Manuel banefordeling · ${starts.length} starter</summary>${starts.length?starts.map(s=>`<form data-sl-assign data-id="${s.id}" class="startlist-manual"><div><strong>${esc(s.person)}</strong><small>${esc(s.club)} · ${esc(s.discipline)} · ${esc(s.category)}${s.team?' · '+esc(s.team):''}${s.team_only?' · holdet flyttes samlet':''}</small></div><label>Skydehold<select name="heat" required><option value="">Vælg</option>${eligibleHeats(s,heats).map(h=>`<option value="${h.id}" ${s.heat===h.id?'selected':''}>${esc(h.label)} · ${dt(h.starts_at)}</option>`).join('')}</select></label><label>Bane<input type="number" min="1" max="${lanes}" name="lane" value="${s.lane??''}" required></label><button type="submit">Gem</button>${s.heat?`<button type="button" data-sl="unassign" data-id="${s.id}">Fjern</button>`:''}</form>`).join(''):'<p>Ingen tilmeldte starter.</p>'}</details>`
 }
 panel.addEventListener('toggle',()=>{if(panel.open)act()})
 panel.addEventListener('submit',e=>{
  if(!e.target.matches('[data-sl-create],[data-sl-assign],[data-sl-disciplines],[data-sl-lanes],[data-sl-heat-lanes]'))return
  e.preventDefault();e.stopPropagation()
  const p=Object.fromEntries(new FormData(e.target))
  if(e.target.matches('[data-sl-lanes]')){
   try{
    const defective=parseLaneList(p.defective,state.lanes),reserve=parseLaneList(p.reserve,state.lanes)
    if(defective.some(n=>reserve.includes(n)))throw Error('En bane kan ikke være både defekt og reserve.')
    const affected=state.starts.filter(s=>s.heat&&(defective.includes(s.lane)||reserve.includes(s.lane)))
    if(affected.length&&!confirm('Der er allerede starter på de valgte baner. Frigiv berørte placeringer, inklusive eventuelle mixed-makkere? Tilmeldingerne bevares.'))return
    act('set_lane_blocks',{defective,reserve,release:affected.length>0})
   }catch(err){status.textContent=err.message}
  }else if(e.target.matches('[data-sl-heat-lanes]'))act('set_heat_lanes',{...p,heat:e.target.dataset.id})
  else if(e.target.matches('[data-sl-create],[data-sl-disciplines]')){
   const selected=new FormData(e.target).getAll('disciplines')
   if(!selected.length){status.textContent='Vælg mindst én disciplin.';return}
   act(e.target.matches('[data-sl-create]')?'create':'set_disciplines',{...p,disciplines:selected,heat:e.target.dataset.id})
  }else act('assign',{...p,start_id:e.target.dataset.id})
 })
 panel.addEventListener('click',e=>{
  const b=e.target.closest('[data-sl]');if(!b)return
  const a=b.dataset.sl
  if(a==='csv'&&state){const url=URL.createObjectURL(new Blob([startlistCSV(state)],{type:'text/csv;charset=utf-8'}));const link=document.createElement('a');link.href=url;link.download='startliste-kladde.csv';link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);return}
  if(a==='reallocate'){if(confirm('Fordel alle starter på ny efter de nye regler? Tidligere manuelle placeringer erstattes.'))act('reallocate',{confirm:true});return}
  if(a==='delete'&&!confirm('Slet dette tomme skydehold?'))return
  act(a,a==='delete'?{heat:b.dataset.id}:a==='unassign'?{start_id:b.dataset.id}:{})
 })
}
