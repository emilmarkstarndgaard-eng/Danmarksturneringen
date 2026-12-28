export function totals(rows,event){
 const singles=rows.filter(r=>r.individual).length
 const waiting=rows.filter(r=>r.mixed&&!r.partner)
 const pairs=rows.filter(r=>r.partner&&r.id<r.partner)
 const external=rows.filter(r=>r.partner&&!rows.some(x=>x.id===r.partner))
 const teams=pairs.filter(r=>!external.includes(r)).length
 return {singles,waiting,teams,external,fee:singles*event.individual_fee+teams*event.team_fee}
}
export function pair(rows,id,partner){
 const find=k=>rows.find(r=>r.id===k)
 const a=find(id),b=find(partner)
 if(partner&&(!b||a===b||b.partner||!b.mixed||!a.mixed))throw Error('Vælg en ledig makker')
 const prev=find(a.partner)
 if(prev)prev.partner=null
 a.partner=partner||null
 if(b)b.partner=id
}
export function csvCell(value){
 const s=String(value??'')
 return '"'+(/^[\s]*[=+@-]|^[\t\r\n]/.test(s)?"'":"")+s.replaceAll('"','""')+'"'
}
