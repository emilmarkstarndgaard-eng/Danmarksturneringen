export const adminSections=[
 ['overview','Oversigt'],['setup','Stævneoplysninger'],['program','Program'],
 ['registrations','Tilmeldinger'],['startlists','Startlister'],['results','Resultater'],['payments','Betaling']
]
export function adminNavigationMarkup(){
 return '<nav class="admin-tabs" aria-label="Stævneadministration">'+adminSections.map(([key,label])=>`<button type="button" data-admin-tab="${key}" aria-pressed="false">${label}</button>`).join('')+'</nav>'
}
export function selectAdminPanel(root,key){
 const tabs=[...root.querySelectorAll('[data-admin-tab]')]
 if(!tabs.some(t=>t.dataset.adminTab===key))return false
 for(const tab of tabs)tab.setAttribute('aria-pressed',String(tab.dataset.adminTab===key))
 for(const panel of root.querySelectorAll('[data-admin-panel]')){
  const show=panel.dataset.adminPanel===key
  panel.hidden=!show
  if(panel.tagName==='DETAILS'&&panel.id!=='legacy-registrations')panel.open=show
 }
 // Preview is optional, not part of the registration management view.
 if(key!=='overview'){
  const preview=root.querySelector('#booking-preview')
  if(preview)preview.open=false
 }
 return true
}
