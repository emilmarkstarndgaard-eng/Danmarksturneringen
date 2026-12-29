(()=>{
 const domain='pistolkomiteen.dk'
 const domainsReady=false // Enable on DKT after all DNS and TLS checks pass.
 const hosted=domainsReady||[domain,'rang.'+domain,'staevner.'+domain].includes(location.hostname)
 const links=[['Pistolkomitéen','portal',''],['Danmarksturneringen','live','dkt.'],['Ranglister','rangliste','rang.'],['Stævner','staevner','staevner.']]
 const bar=document.createElement('div')
 bar.setAttribute('role','navigation')
 bar.setAttribute('aria-label','Pistolkomitéen')
 bar.id='pistol-nav'
 for(const [name,path,prefix] of links){
   const a=document.createElement('a')
   a.href=hosted?'https://'+prefix+domain+'/':'/'+path+'/'
   if(!prefix)a.innerHTML='<span><img src="/portal/logo.webp" alt=""></span>'
   a.append(name)
   const pathname=location.pathname
   const active=pathname.startsWith('/'+path+'/')||(path==='live'&&/^\/(forening|admin)(\/|$)/.test(pathname))||(pathname==='/'&&location.hostname===prefix+domain&&hosted)
   if(active)a.setAttribute('aria-current','page')
   bar.append(a)
   document.querySelectorAll('[data-page="'+path+'"]').forEach(el=>el.setAttribute('href',a.href))
 }
 document.body.prepend(bar)
})()
