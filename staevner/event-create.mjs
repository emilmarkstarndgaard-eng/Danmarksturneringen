const validDate=value=>/^\d{4}-\d{2}-\d{2}$/.test(value)&&Number.isFinite(Date.parse(value))&&new Date(value).toISOString().slice(0,10)===value
export function creationPayload(values){
 const title=String(values.title??'').trim(),venue=String(values.venue??'').trim()
 const day=String(values.day??''),end_day=String(values.end_day||day),deadline=String(values.deadline??'')
 const lanes=Number(values.lanes),active=Number(values.active)
 if(!title||title.length>150||!venue||venue.length>150)throw Error('Angiv stævnenavn og sted.')
 if(![day,end_day,deadline].every(validDate)||end_day<day||deadline>day)throw Error('Kontrollér stævneperiode og tilmeldingsfrist.')
 if(!Number.isInteger(lanes)||!Number.isInteger(active)||lanes<1||lanes>1000||active<1||active>lanes)throw Error('Kontrollér fysiske og aktive baner.')
 return {title,venue,day,end_day,deadline,lanes,active}
}
export function eventCreateMarkup(){
 return `<section class="event-card"><div class="event-card-top"><div><h2>Stævneadministration</h2></div><button type="button" class="primary" data-action="new-event" aria-expanded="false">+ Opret nyt stævne</button></div>
 <form id="new-event" hidden><div class="grid">
 <label>Stævnenavn<input name="title" required maxlength="150"></label>
 <label>Sted<input name="venue" required maxlength="150"></label>
 <label>Første stævnedag<input type="date" name="day" required></label>
 <label>Sidste stævnedag (valgfri)<input type="date" name="end_day"></label>
 <label>Tilmeldingsfrist<input type="date" name="deadline" required></label>
 <label>Fysiske baner<input type="number" name="lanes" min="1" max="1000" required></label>
 <label>Aktive baner<input type="number" name="active" min="1" max="1000" required></label></div>
 <p class="event-muted">Stævnet oprettes som skjult kladde. Discipliner, gebyrer og skydetider tilføjes i opsætningen.</p>
 <div class="row"><button type="submit">Opret kladde</button><button type="button" data-action="cancel-new-event">Annuller</button></div></form></section>`
}
