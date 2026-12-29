const fmt=v=>new Intl.DateTimeFormat('da-DK',{timeZone:'Europe/Copenhagen',dateStyle:'short',timeStyle:'short'}).format(new Date(v))
export const columns=[['Bane',12,'lane'],['Navn',44,'person'],['Forening',41,'club'],['Disciplin',36,'discipline'],['Klasse',27,'category'],['Hold',30,'team']]
let tools
async function pdfTools(){
 tools??=Promise.all([
  new Promise((resolve,reject)=>{
   if(window.jspdf?.jsPDF)return resolve(window.jspdf.jsPDF)
   const script=document.createElement('script')
   script.src='https://cdn.jsdelivr.net/npm/jspdf@3.0.4/dist/jspdf.umd.min.js'
   script.integrity='sha384-5D+9rOA7QhIVVlbglgjfeZ3vcuDz3a+TTrJbV3qiZqHpkTOTowdlTqQXF8E8pw/j'
   script.crossOrigin='anonymous'
   script.onload=()=>resolve(window.jspdf.jsPDF)
   script.onerror=()=>{script.remove();reject(Error('PDF-værktøjet kunne ikke indlæses. Prøv igen.'))}
   document.head.append(script)
  }),
  fetch('/pdf-fonts.json').then(r=>{if(!r.ok)throw Error('PDF-skrifttypen kunne ikke hentes');return r.json()}).then(f=>Promise.all(['regular','bold'].map(async weight=>{
   const packed=Uint8Array.from(atob(f[weight]),c=>c.charCodeAt(0))
   const bytes=new Uint8Array(await new Response(new Blob([packed]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer())
   let binary='';for(let i=0;i<bytes.length;i+=8192)binary+=String.fromCharCode(...bytes.subarray(i,i+8192))
   return [weight,btoa(binary)]
  }))),
  (async()=>{
   const img=new Image();img.src='/portal/logo.webp';await img.decode()
   // Same original logo and crop as the Denmark tournament PDFs.
   const canvas=document.createElement('canvas');canvas.width=720;canvas.height=164
   canvas.getContext('2d').drawImage(img,img.width*3.88/43.77,img.height*17.36/43.77,img.width*36/43.77,img.height*8.2/43.77,0,0,720,164)
   return canvas.toDataURL('image/png')
  })()
 ]).catch(e=>{tools=undefined;throw e})
 return tools
}
export function drawStartlistPDF(pdf,snapshot,{logo,publication}={}){
 const navy=[20,46,81],blue=[36,75,117],light=[227,237,248],line=[223,230,238]
 let y=0,first=true
 const text=(s,x,y,options)=>pdf.text(String(s??''),x,y,options)
 const font=(size,bold=false)=>pdf.setFont('TournamentPDF',bold?'bold':'normal').setFontSize(size)
 const wrap=(s,w)=>pdf.splitTextToSize(String(s??''),w)
 const header=()=>{
  if(!first)pdf.addPage();first=false
  pdf.setTextColor(...navy);font(9)
  if(logo)pdf.addImage(logo,'PNG',10,10,36,8.2)
  text('ISSF Pistol Komité',200,14,{align:'right'})
  font(15,true);const title=wrap(snapshot.title,184);pdf.text(title,105,24,{align:'center',lineHeightFactor:1.15})
  y=24+title.length*6
  font(11,true);text(publication?'Startliste':'Startliste · KLADDE',105,y,{align:'center'});y+=5
  font(9);const meta=wrap([snapshot.day?.split('-').reverse().join('.'),snapshot.venue].filter(Boolean).join(' · '),184)
  pdf.text(meta,105,y,{align:'center'});y+=meta.length*4
  if(publication){text('Offentliggjort '+fmt(publication),200,y,{align:'right'});y+=5}
  pdf.setDrawColor(185,28,40).setLineWidth(.6).line(10,y,200,y);y+=4
 }
 const heatHeading=(h,continued=false)=>{font(10,true);return wrap(h.label+' · '+fmt(h.starts_at)+' – '+fmt(h.ends_at)+(continued?' (fortsat)':''),184)}
 const rowCells=row=>{font(9);return columns.map(([,w,key])=>wrap(row[key],w-3))}
 const rowHeight=cells=>Math.max(6,Math.max(...cells.map(c=>c.length))*3.9+2.6)
 const heatHeader=(h,continued=false)=>{
  const heading=heatHeading(h,continued)
  const height=heading.length*4.4+3
  pdf.setFillColor(...blue).roundedRect(10,y,190,height,1.6,1.6,'F')
  pdf.setTextColor(255,255,255);pdf.text(heading,12,y+4.4);y+=height
  pdf.setFillColor(...light).rect(10,y,190,6,'F');pdf.setTextColor(...navy);font(9,true)
  let x=10;for(const [label,w] of columns){text(label,x+1.5,y+4);x+=w}y+=6
 }
 header()
 for(const h of snapshot.heats){
  // Keep the header with at least one row. Repeat table headings on every continuation page.
  const headingHeight=heatHeading(h).length*4.4+9
  const firstRowHeight=h.rows.length?rowHeight(rowCells(h.rows[0])):0
  if(y+headingHeight+firstRowHeight>281)header()
  heatHeader(h)
  for(const row of h.rows){
   const cells=rowCells(row)
   const height=rowHeight(cells)
   if(y+height>281){header();heatHeader(h,true);font(9)}
   let x=10;pdf.setTextColor(21,36,53)
   for(let i=0;i<columns.length;i++){pdf.text(cells[i],x+1.5,y+4,{lineHeightFactor:1.15});x+=columns[i][1]}
   pdf.setDrawColor(...line).setLineWidth(.2).line(10,y+height,200,y+height);y+=height
  }
  y+=4
 }
 if(!snapshot.heats.length){font(10);text('Ingen fordelte starter.',10,y+5)}
 const pages=pdf.getNumberOfPages()
 for(let n=1;n<=pages;n++){pdf.setPage(n);font(8);pdf.setTextColor(85,100,118);text('Pistolkomitéen',10,290);text(n+' / '+pages,200,290,{align:'right'})}
 return pdf
}
export async function downloadStartlistPDF(snapshot,publication){
 const [Pdf,fonts,logo]=await pdfTools()
 const pdf=new Pdf({orientation:'portrait',format:'a4',unit:'mm',compress:true,putOnlyUsedFonts:true})
 for(const [weight,base64] of fonts){const name=weight+'.ttf';pdf.addFileToVFS(name,base64);pdf.addFont(name,'TournamentPDF',weight==='bold'?'bold':'normal')}
 drawStartlistPDF(pdf,snapshot,{logo,publication})
 const filename='Startliste-'+(snapshot.title||'staevne').replace(/[^\p{L}\p{N}-]+/gu,'-').replace(/-+$/,'')+(publication?'':'-kladde')+'.pdf'
 pdf.save(filename)
}
