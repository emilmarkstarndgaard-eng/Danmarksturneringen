(()=>{
 const domain='pistolkomiteen.dk'
 const domainsReady=false // Enable on DKT after all DNS and TLS checks pass.
 const hosted=domainsReady||[domain,'rang.'+domain,'staevner.'+domain].includes(location.hostname)
 const links=[['Pistolkomitéen','portal',''],['Danmarksturneringen','live','dkt.'],['Ranglister','rangliste','rang.'],['Stævner','staevner','staevner.']]
 const bar=document.createElement('div')
 bar.setAttribute('role','navigation')
 bar.setAttribute('aria-label','Pistolkomitéen')
 bar.id='pistol-nav'
 const style=document.createElement('style')
 style.textContent=`#pistol-nav{display:flex;align-items:center;gap:6px;flex-wrap:wrap;background:white;padding:10px 4%;border-bottom:1px solid #dae1ec}
 #pistol-nav a{display:flex;align-items:center;color:#1f3864;font:600 14px system-ui;text-decoration:none;padding:10px;border-radius:6px}
 #pistol-nav a:first-child{margin-right:auto}#pistol-nav a:hover,#pistol-nav a[aria-current]{background:#eef1f8}
 #pistol-nav span{width:109px;height:25px;overflow:hidden;margin-right:10px}#pistol-nav img{display:block;width:133px;max-width:none;margin:-53px 0 0 -12px}
 @media(max-width:620px){#pistol-nav{gap:0;padding:6px}#pistol-nav a{font-size:13px;padding:8px}#pistol-nav a:first-child{width:100%}}
 @media print{#pistol-nav{display:none}} `
 document.head.append(style)
 for(const [name,path,prefix] of links){
   const a=document.createElement('a')
   a.href=hosted?'https://'+prefix+domain+'/':'/'+path+'/'
   if(!prefix)a.innerHTML='<span><img src="/portal/logo.webp" alt=""></span>'
   a.append(name)
   if(location.pathname.startsWith('/'+path+'/')||location.hostname===prefix+domain&&hosted)a.setAttribute('aria-current','page')
   bar.append(a)
   document.querySelectorAll('[data-page="'+path+'"]').forEach(el=>el.setAttribute('href',a.href))
 }
 document.body.prepend(bar)
})()
