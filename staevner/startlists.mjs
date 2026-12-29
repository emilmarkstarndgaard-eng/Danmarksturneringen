const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const dt=v=>new Intl.DateTimeFormat('da-DK',{timeZone:'Europe/Copenhagen',dateStyle:'short',timeStyle:'short'}).format(new Date(v))
export const heatDisciplines=h=>h.disciplines??(h.discipline?[h.discipline]:[])
export const eligibleHeats=(start,heats)=>heats.filter(h=>start.slot?h.slot===start.slot:!h.slot&&heatDisciplines(h).includes(start.discipline_id))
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
  const {heats,starts,disciplines,active,lanes,day}=state
  const unassigned=starts.filter(s=>!s.heat)
  const choices=(selected=[])=>disciplines.filter(d=>!d.slot_required).map(d=>`<label class="booking-choice"><input type="checkbox" name="disciplines" value="${esc(d.id)}" ${selected.includes(d.id)?'checked':''}> ${esc(d.label)}</label>`).join('')
  const names=h=>heatDisciplines(h).map(id=>disciplines.find(d=>d.id===id)?.label).filter(Boolean).map(esc).join(' · ')

  content.innerHTML=`<div class="startlist-stats"><div><strong>${starts.length}</strong><span>Starter</span></div><div><strong>${starts.length-unassigned.length}</strong><span>Fordelt</span></div><div><strong>${unassigned.length}</strong><span>Mangler bane</span></div></div>
  <div class="row"><button type="button" data-sl="import_slots">Hent valgte skydetider</button><button type="button" data-sl="allocate">Fordel automatisk</button><button type="button" data-sl="csv">Eksportér CSV</button><button type="button" data-sl="list">Opdatér</button></div>
  <p class="event-muted">Automatisk fordeling bevarer eksisterende placeringer. Ufuldstændige hold, tidskonflikter og starter uden plads forbliver ufordelte. Fjern banefordelingen før en tilmelding ændres.</p>
  ${disciplines.some(d=>!d.slot_required)?`<details><summary>Tilføj skydehold</summary><form data-sl-create><div class="grid"><label>Navn<input name="label" required maxlength="100" placeholder="Skydehold 1"></label><label>Fra (dansk tid)<input type="datetime-local" name="starts_at" value="${esc(day)}T09:00" required></label><label>Til (dansk tid)<input type="datetime-local" name="ends_at" value="${esc(day)}T10:30" required></label><label>Første bane<input type="number" name="first_lane" min="1" max="${lanes}" value="1" required></label><label>Sidste bane<input type="number" name="last_lane" min="1" max="${lanes}" value="${active}" required></label></div><div class="booking-choices"><strong>Discipliner på skydeholdet</strong>${choices()}</div><button type="submit">Opret skydehold</button></form></details>`:''}
  <h3>Skydehold</h3>${heats.length?heats.map(h=>`<section class="startlist-heat"><div class="event-card-top"><div><strong>${esc(h.label)}</strong><p class="event-muted">${dt(h.starts_at)} – ${dt(h.ends_at)} · bane ${h.first_lane}–${h.last_lane}</p><p class="event-muted">${names(h)}</p></div><button type="button" data-sl="delete" data-id="${h.id}">Slet</button></div>${h.slot?'':`<details><summary>Ændr discipliner</summary><form data-sl-disciplines data-id="${h.id}"><div class="booking-choices">${choices(heatDisciplines(h))}</div><button type="submit">Gem discipliner</button></form></details>`}${starts.filter(s=>s.heat===h.id).length?'<div class="startlist-scroll"><table><thead><tr><th>Bane</th><th>Navn</th><th>Forening</th><th>Disciplin</th><th>Klasse</th></tr></thead><tbody>'+starts.filter(s=>s.heat===h.id).sort((a,b)=>a.lane-b.lane).map(s=>`<tr><td>${s.lane}</td><td>${esc(s.person)}</td><td>${esc(s.club)}</td><td>${esc(s.discipline)}${s.team?' · '+esc(s.team):''}</td><td>${esc(s.category)}</td></tr>`).join('')+'</tbody></table></div>':'<p>Ingen starter fordelt endnu.</p>'}</section>`).join(''):'<p>Hent eksisterende skydetider eller opret et skydehold.</p>'}
  <h3>Manuel banefordeling</h3>${starts.length?starts.map(s=>`<form data-sl-assign data-id="${s.id}" class="startlist-manual"><div><strong>${esc(s.person)}</strong><small>${esc(s.club)} · ${esc(s.discipline)} · ${esc(s.category)}${s.team?' · '+esc(s.team):''}</small></div><label>Skydehold<select name="heat" required><option value="">Vælg</option>${eligibleHeats(s,heats).map(h=>`<option value="${h.id}" ${s.heat===h.id?'selected':''}>${esc(h.label)} · ${dt(h.starts_at)}</option>`).join('')}</select></label><label>Bane<input type="number" min="1" max="${lanes}" name="lane" value="${s.lane??''}" required></label><button type="submit">Gem</button>${s.heat?`<button type="button" data-sl="unassign" data-id="${s.id}">Fjern</button>`:''}</form>`).join(''):'<p>Ingen tilmeldte starter.</p>'}`
 }
 panel.addEventListener('toggle',()=>{if(panel.open)act()})
 panel.addEventListener('submit',e=>{
  if(!e.target.matches('[data-sl-create],[data-sl-assign],[data-sl-disciplines]'))return
  e.preventDefault();e.stopPropagation()
  const p=Object.fromEntries(new FormData(e.target))
  if(e.target.matches('[data-sl-create],[data-sl-disciplines]')){
   const selected=new FormData(e.target).getAll('disciplines')
   if(!selected.length){status.textContent='Vælg mindst én disciplin.';return}
   act(e.target.matches('[data-sl-create]')?'create':'set_disciplines',{...p,disciplines:selected,heat:e.target.dataset.id})
  }else act('assign',{...p,start_id:e.target.dataset.id})
 })
 panel.addEventListener('click',e=>{
  const b=e.target.closest('[data-sl]');if(!b)return
  const a=b.dataset.sl
  if(a==='csv'&&state){const url=URL.createObjectURL(new Blob([startlistCSV(state)],{type:'text/csv;charset=utf-8'}));const link=document.createElement('a');link.href=url;link.download='startliste-kladde.csv';link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);return}
  if(a==='delete'&&!confirm('Slet dette tomme skydehold?'))return
  act(a,a==='delete'?{heat:b.dataset.id}:a==='unassign'?{start_id:b.dataset.id}:{})
 })
}
