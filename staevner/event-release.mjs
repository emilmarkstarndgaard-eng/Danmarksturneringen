const todayDK=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Europe/Copenhagen',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date())
export function releaseStatus(e,today=todayDK()){
 if(!e.published)return 'Kladde · skjult'
 if(e.accepting)return 'Åben for tilmelding'
 if(e.opened&&e.deadline>=today)return 'Tilmelding afventer åbning'
 return 'Tilmelding lukket'
}
export const releaseActionLabels={publish:'Offentliggør stævne',open:'Åbn tilmelding',close:'Luk tilmelding',hide:'Skjul stævne'}
export const releaseConfirm={
 publish:'Offentliggør stævnet? Stævnet bliver synligt på portalen, men tilmeldingen forbliver lukket.',
 open:'Åbn tilmeldingen? Deltagerne kan tilmelde sig fra den valgte åbningstid og frem til fristen.',
 close:'Luk tilmeldingen? Stævnet forbliver synligt, men deltagerne kan ikke længere tilmelde eller ændre deres tilmelding.',
 hide:'Skjul stævnet og luk tilmeldingen? Offentlige startlister skjules også. Tilmeldinger og resultater bevares.'
}
export function eventReleaseMarkup(e){
 const button=(a,primary=false)=>`<button type="button" class="${primary?'primary':''}" data-action="event-release" data-id="${a}">${releaseActionLabels[a]}</button>`
 const deadlinePassed=e.deadline<todayDK()
 return `<section class="event-card" id="event-release"><div class="event-card-top"><div><h3>Offentliggørelse og tilmelding</h3><p class="event-muted">${releaseStatus(e)}</p></div><div class="row">${!e.published?button('publish',true):((e.opened?button('close'):deadlinePassed?'':button('open',true))+button('hide'))}</div></div><p class="event-muted">${!e.published?'Offentliggør først stævnet, når de gemte oplysninger og programmet er klar. Tilmeldingen åbnes separat.':deadlinePassed?'Tilmeldingsfristen er overskredet.':e.opened?'Åbningstid og tilmeldingsfrist i programmet respekteres.':'Stævnet er offentligt. Tilmeldingen er lukket.'}</p></section>`
}
