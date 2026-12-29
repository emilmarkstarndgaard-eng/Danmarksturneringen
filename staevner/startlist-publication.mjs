import {downloadStartlistPDF} from './startlist-pdf.mjs'
const esc=v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const dt=v=>new Intl.DateTimeFormat('da-DK',{timeZone:'Europe/Copenhagen',dateStyle:'short',timeStyle:'short'}).format(new Date(v))
export function approvedListMarkup(snapshot){
 return snapshot.heats.map(h=>`<section class="startlist-heat"><h3>${esc(h.label)}</h3><p class="event-muted">${dt(h.starts_at)} – ${dt(h.ends_at)}</p><div class="startlist-scroll"><table><thead><tr><th>Bane</th><th>Navn</th><th>Forening</th><th>Disciplin</th><th>Klasse</th><th>Hold</th></tr></thead><tbody>${h.rows.map(r=>`<tr><td>${esc(r.lane)}</td><td>${esc(r.person)}</td><td>${esc(r.club)}</td><td>${esc(r.discipline)}</td><td>${esc(r.category)}</td><td>${esc(r.team)}</td></tr>`).join('')}</tbody></table></div></section>`).join('')||'<p>Ingen fordelte starter.</p>'
}
export function mountPublication(panel,api){
 const root=panel.querySelector('[data-startlist-publication]')
 let state=null,review=false,busy=false,dirty=true
 const render=()=>{
  const p=state?.publication
  root.innerHTML=`<div class="publication-head"><div><h3>Offentlig startliste</h3><p class="event-muted">${p?(state.event_public?'Offentliggjort '+dt(p.published_at):'Godkendt liste · stævnet er skjult'):'Ikke offentliggjort'}</p></div><div class="row"><button type="button" data-publication="review">Forhåndsvis og godkend</button><button type="button" data-publication="draft-pdf">PDF · kladde</button>${p?'<button type="button" data-publication="public-pdf">PDF · godkendt</button><button type="button" data-publication="withdraw">Træk tilbage</button>':''}</div></div><div data-publication-status role="status" aria-live="polite"></div>
  ${review&&state&&!dirty?`<div class="publication-review"><h4>Forhåndsvisning · ${state.total-state.missing} af ${state.total} starter fordelt</h4>${!state.event_public?'<p>Stævnet skal være offentliggjort, før startlisten kan offentliggøres.</p>':''}${state.missing||state.invalid?'<p>Alle starter skal have en gyldig banefordeling før godkendelse.</p>':''}${p?'<p>Den nuværende offentlige liste forbliver uændret, indtil denne kladde godkendes.</p>':''}${approvedListMarkup(state.draft)}<div class="row"><button type="button" data-publication="publish" ${state.can_publish?'':'disabled'}>${p?'Godkend og erstat offentlig startliste':'Godkend og offentliggør'}</button><button type="button" data-publication="close">Luk forhåndsvisning</button></div></div>`:''}`
 }
 const refresh=async()=>{state=await api('preview');dirty=false}
 const message=t=>{root.querySelector('[data-publication-status]').textContent=t}
 panel.addEventListener('toggle',async()=>{
  if(!panel.open||busy)return
  busy=true;try{review=false;await refresh();render()}catch(e){message(e.message)}finally{busy=false}
 })
 root.addEventListener('click',async e=>{
  const button=e.target.closest('[data-publication]');if(!button||busy)return
  const action=button.dataset.publication
  busy=true;button.disabled=true
  try{
   if(action==='review'){await refresh();review=true;render()}
   else if(action==='close'){review=false;render()}
   else if(action==='draft-pdf'){await refresh();await downloadStartlistPDF(state.draft);render()}
   else if(action==='public-pdf'){await refresh();if(!state.publication)throw Error('Startlisten er trukket tilbage');await downloadStartlistPDF(state.publication.snapshot,state.publication.published_at);render()}
   else if(action==='publish'){
    if(dirty||!review||!state?.can_publish)throw Error('Hent en ny forhåndsvisning')
    if(!confirm('Offentliggør denne startliste med navne, foreninger, klasser, skydetider og baner?'))return
    state=await api('publish',{fingerprint:state.fingerprint,previous_version:state.publication?.version??null});review=false;render();message('Startlisten er offentliggjort.')
   }else if(action==='withdraw'){
    if(!state?.publication||!confirm('Træk startlisten tilbage fra offentlig visning?'))return
    state=await api('withdraw',{previous_version:state.publication.version});review=false;render();message('Startlisten er trukket tilbage.')
   }
  }catch(e){review=false;dirty=true;render();message(e.message)}
  finally{busy=false;if(button.isConnected)button.disabled=false}
 })
 render()
 return ()=>{dirty=true;review=false;render()}
}
export async function showPublicStartlist(root,api){
 try{
  const p=await api('read')
  if(!p||!root.isConnected)return
  root.hidden=false
  root.innerHTML=`<details class="public-startlist-details"><summary>Startliste <span class="event-muted">· offentliggjort ${dt(p.published_at)}</span></summary><div class="row"><button type="button" data-public-pdf>Hent PDF</button></div><div role="status" aria-live="polite"></div>${approvedListMarkup(p.snapshot)}</details>`
  root.querySelector('[data-public-pdf]').addEventListener('click',async e=>{
   const button=e.currentTarget;button.disabled=true
   try{
    // Do not export a withdrawn or superseded list from a stale opened page.
    const current=await api('read')
    if(!current||current.version!==p.version){root.querySelector('[role=status]').textContent='Startlisten er ændret. Genindlæs siden.';return}
    await downloadStartlistPDF(current.snapshot,current.published_at)
   }catch(err){root.querySelector('[role=status]').textContent=err.message}finally{button.disabled=false}
  })
 }catch(e){if(root.isConnected){root.hidden=false;root.textContent='Startlisten kunne ikke hentes. Prøv at genindlæse siden.'}}
}
