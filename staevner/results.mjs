const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const labels={pending:'Ikke registreret',ok:'Resultat registreret',dns:'DNS',dnf:'DNF',dsq:'DSQ'}
const fmt=(n,mode)=>n==null?'–':Number(n).toLocaleString('da-DK',{minimumFractionDigits:mode==='decimal'?1:0,maximumFractionDigits:1})
const ticks=n=>Math.round(Number(n)*10)
const points=(v,mode)=>{
 const raw=String(v??'').trim().replace(',','.')
 if(!/^\d{1,6}(?:\.\d)?$/.test(raw))throw Error('Angiv point med højst én decimal.')
 const n=Number(raw)
 if(mode==='integer'&&!Number.isInteger(n))throw Error('Heltal må ikke indeholde decimaler.')
 return n
}
export function resultPayload(values,start){
 const status=values.status
 if(!Object.hasOwn(labels,status))throw Error('Vælg en status.')
 const base={start_id:start.id,revision:start.revision??null,status}
 if(status!=='ok')return base
 const mode=values.score_mode
 if(!['integer','decimal'].includes(mode))throw Error('Vælg pointformat.')
 const shots=Number(values.shots)
 if(!Number.isInteger(shots)||shots<1||shots>10000)throw Error('Angiv antal skud.')
 const series=String(values.series??'').trim().split(/[;\s]+/).filter(Boolean).map(v=>points(v,mode))
 if(series.length>100)throw Error('Højst 100 serier.')
 const total=series.length?series.reduce((a,b)=>a+ticks(b),0)/10:points(values.total,mode)
 if(total>shots*(mode==='integer'?10:10.9)+1e-8)throw Error('Totalen er højere end det mulige antal point.')
 const raw=String(values.inner_tens??'').trim()
 const inner_tens=raw===''?null:Number(raw)
 if(inner_tens!==null&&(!Number.isInteger(inner_tens)||inner_tens<0||inner_tens>shots))throw Error('Kontrollér indre tiere.')
 return {...base,score_mode:mode,shots,series,total,inner_tens}
}
export function rankRows(rows){
 const sorted=[...rows].sort((a,b)=>(a.status==='ok'?0:1)-(b.status==='ok'?0:1)||(a.status==='ok'&&b.status==='ok'?ticks(b.total)-ticks(a.total):0)||a.person.localeCompare(b.person,'da'))
 let last=null,rank=0,seen=0
 return sorted.map(r=>{
  if(r.status!=='ok')return {...r,rank:null}
  seen++;if(ticks(r.total)!==last){rank=seen;last=ticks(r.total)}
  return {...r,rank}
 })
}
export function resultGroups(starts){
 const groups=new Map(),teams=new Map()
 const add=(key,label,row)=>{if(!groups.has(key))groups.set(key,{label,rows:[]});groups.get(key).rows.push(row)}
 for(const s of starts){
  if(!s.team_only&&s.individual)add('i:'+s.discipline_id+':'+s.category_id+':'+(s.shots??s.default_shots??'?'),s.discipline+' · '+s.category+' · '+(s.shots??s.default_shots??'?')+' skud',s)
  if(s.team_id){if(!teams.has(s.team_id))teams.set(s.team_id,[]);teams.get(s.team_id).push(s)}
 }
 for(const members of teams.values()){
  const a=members[0],complete=members.length===a.team_size,ok=complete&&members.every(s=>s.status==='ok')
  const shots=members.reduce((n,s)=>n+Number(s.shots??s.default_shots??0),0)
  const status=ok?'ok':members.some(s=>s.status==='dsq')?'dsq':members.some(s=>s.status==='dnf')?'dnf':members.some(s=>s.status==='dns')?'dns':'pending'
  const row={...a,person:a.team,club:members.map(s=>s.person+' ('+s.club+')').join(' · '),status,total:ok?members.reduce((n,s)=>n+ticks(s.total),0)/10:null,
   inner_tens:ok&&members.every(s=>s.inner_tens!=null)?members.reduce((n,s)=>n+s.inner_tens,0):null,series:[],score_mode:ok?a.score_mode:null}
  const category=a.team_only?' · '+a.category:' · Hold'
  add('t:'+a.discipline_id+':'+(a.team_only?a.category_id:'hold')+':'+shots,a.discipline+category+' · '+shots+' skud i alt',row)
 }
 return [...groups.values()].map(g=>({...g,rows:rankRows(g.rows)}))
}
export function resultDraftMarkup(starts){
 return resultGroups(starts).map(g=>`<section class="startlist-heat"><h3>${esc(g.label)}</h3><div class="startlist-scroll"><table><thead><tr><th>Pl.</th><th>Navn / hold</th><th>Forening / medlemmer</th><th>Serier</th><th>Total</th><th>Indre tiere</th><th>Status</th></tr></thead><tbody>${g.rows.map(r=>`<tr><td>${r.rank??'–'}</td><td>${esc(r.person)}</td><td>${esc(r.club)}</td><td>${(r.series??[]).map(n=>fmt(n,r.score_mode)).join(' · ')||'–'}</td><td><strong>${fmt(r.total,r.score_mode)}</strong></td><td>${r.inner_tens??'–'}</td><td>${esc(labels[r.status])}</td></tr>`).join('')}</tbody></table></div></section>`).join('')||'<p>Ingen starter endnu.</p>'
}
export function mountResults(panel,api){
 const root=panel.querySelector('[data-results-content]'),feedback=panel.querySelector('[data-results-status]')
 let state={starts:[]},busy=false,editing=null,search='',heat='',discipline='',status='',draft=false
 const message=s=>{feedback.textContent=s}
 const options=(key,label,rows,value)=>[...new Map(rows.filter(r=>r[key]).map(r=>[r[key],r[label]])).entries()].map(([id,l])=>`<option value="${esc(id)}" ${id===value?'selected':''}>${esc(l)}</option>`).join('')
 const render=()=>{
  const starts=state.starts
  const registered=starts.filter(s=>s.status!=='pending').length
  const filtered=starts.filter(s=>(!heat||(heat==='none'?!s.heat_id:s.heat_id===heat))&&(!discipline||s.discipline_id===discipline)&&(!status||s.status===status)&&(!search||[s.person,s.club,s.team,s.lane].some(v=>String(v??'').toLocaleLowerCase('da').includes(search.toLocaleLowerCase('da')))))
  const e=starts.find(s=>s.id===editing)
  const mode=e?.score_mode??starts.find(s=>s.discipline_id===e?.discipline_id&&s.status==='ok')?.score_mode??'integer'
  root.innerHTML=`<div class="startlist-stats"><div><strong>${starts.length}</strong><span>Starter</span></div><div><strong>${registered}</strong><span>Registreret</span></div><div><strong>${starts.length-registered}</strong><span>Mangler</span></div></div>
  <div class="row"><button type="button" data-results-action="refresh">Opdatér</button><button type="button" data-results-action="draft">${draft?'Vis indtastning':'Vis resultatliste · kladde'}</button></div>
  ${draft?'<p class="event-muted">Foreløbig rækkefølge efter totalpoint. Lige totaler deler placering; officielle tie-break-regler er endnu ikke aktiveret. Listen er ikke offentlig.</p>'+resultDraftMarkup(starts):`
  <div class="grid"><label>Søg<input data-results-filter="search" type="search" placeholder="Navn, forening eller bane" value="${esc(search)}"></label><label>Skydehold<select data-results-filter="heat"><option value="">Alle</option>${options('heat_id','heat',starts,heat)}<option value="none" ${heat==='none'?'selected':''}>Ufordelte</option></select></label><label>Disciplin<select data-results-filter="discipline"><option value="">Alle</option>${options('discipline_id','discipline',starts,discipline)}</select></label><label>Status<select data-results-filter="status"><option value="">Alle</option>${Object.entries(labels).map(([v,l])=>`<option value="${v}" ${v===status?'selected':''}>${l}</option>`).join('')}</select></label></div>
  ${e?`<form data-result-form class="startlist-heat"><div class="event-card-top"><div><h3>${esc(e.person)}</h3><p class="event-muted">${esc(e.club)} · ${esc(e.discipline)} · ${esc(e.category)}${e.team?' · '+esc(e.team):''}</p></div><button type="button" data-results-action="close">Luk</button></div><label>Status<select name="status">${Object.entries(labels).filter(([v])=>v!=='pending').map(([v,l])=>`<option value="${v}" ${v===(e.status==='pending'?'ok':e.status)?'selected':''}>${l}</option>`).join('')}</select></label>
  <div data-score-fields ${e.status!=='pending'&&e.status!=='ok'?'hidden':''}><div class="grid"><label>Pointformat<select name="score_mode"><option value="integer" ${mode==='integer'?'selected':''}>Heltal</option><option value="decimal" ${mode==='decimal'?'selected':''}>Decimal</option></select></label><label>Antal skud<input name="shots" type="number" min="1" max="10000" value="${esc(e.shots??e.default_shots??'')}"></label><label>Total<input name="total" type="text" inputmode="decimal" value="${e.total==null?'':fmt(e.total,mode).replace(/\./g,'')}" placeholder="Fx 560"></label><label>Indre tiere (valgfri)<input name="inner_tens" type="number" min="0" value="${e.inner_tens??''}"></label></div><label>Seriepoint (valgfri)<input name="series" value="${(e.series??[]).map(n=>fmt(n,mode).replace(/\./g,'')).join('; ')}" placeholder="Fx 92; 95; 94; 93; 96; 94"></label><p class="event-muted">Angiv serier adskilt af semikolon eller mellemrum. Totalen beregnes automatisk ved serieindtastning.</p></div><div class="row"><button type="submit">Gem resultat</button>${e.status!=='pending'?'<button type="button" data-results-action="reset">Nulstil resultat</button>':''}</div></form>`:''}
  <div class="startlist-scroll"><table><thead><tr><th>Skydehold</th><th>Bane</th><th>Navn</th><th>Forening</th><th>Disciplin / klasse</th><th>Total</th><th>Status</th><th></th></tr></thead><tbody>${filtered.map(s=>`<tr><td>${esc(s.heat||'–')}</td><td>${s.lane??'–'}</td><td>${esc(s.person)}</td><td>${esc(s.club)}</td><td>${esc(s.discipline)} · ${esc(s.category)}${s.team?' · '+esc(s.team):''}</td><td>${fmt(s.total,s.score_mode)}</td><td>${esc(labels[s.status])}</td><td><button type="button" data-results-action="edit" data-id="${esc(s.id)}">${s.status==='pending'?'Indtast':'Redigér'}</button></td></tr>`).join('')}</tbody></table></div>${filtered.length?'':'<p>Ingen starter matcher filtrene.</p>'}`}`
 }
 const act=async(action='list',payload={})=>{
  if(busy)return
  busy=true;root.inert=true;message('Henter …')
  try{state=await api(action,payload);if(action==='save')editing=null;render();message(action==='save'?'Resultat gemt.':'')}
  catch(e){message(e.message)}
  finally{busy=false;root.inert=false}
 }
 panel.addEventListener('toggle',()=>{if(panel.open)act()})
 root.addEventListener('change',e=>{
  if(e.target.name==='status'&&e.target.closest('[data-result-form]'))e.target.closest('form').querySelector('[data-score-fields]').hidden=e.target.value!=='ok'
  const key=e.target.dataset.resultsFilter
  if(!key)return
  if(key==='search')search=e.target.value;else if(key==='heat')heat=e.target.value;else if(key==='discipline')discipline=e.target.value;else if(key==='status')status=e.target.value
  editing=null;render()
 })
 root.addEventListener('submit',e=>{
  if(!e.target.matches('[data-result-form]'))return
  e.preventDefault();e.stopPropagation()
  try{act('save',resultPayload(Object.fromEntries(new FormData(e.target)),state.starts.find(s=>s.id===editing)))}catch(err){message(err.message)}
 })
 root.addEventListener('click',e=>{
  const b=e.target.closest('[data-results-action]');if(!b||busy)return
  const a=b.dataset.resultsAction
  if(a==='refresh'){editing=null;act()}
  else if(a==='draft'){editing=null;draft=!draft;render()}
  else if(a==='close'){editing=null;render()}
  else if(a==='edit'){editing=b.dataset.id;render();root.querySelector('[data-result-form]')?.scrollIntoView({block:'nearest'})}
  else if(a==='reset'&&confirm('Nulstil dette resultat? Tilmeldingen bevares.')){const s=state.starts.find(r=>r.id===editing);act('save',{start_id:s.id,revision:s.revision,status:'pending'})}
 })
 render()
}
