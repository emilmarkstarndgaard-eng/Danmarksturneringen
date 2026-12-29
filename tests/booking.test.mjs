import test from 'node:test'
import assert from 'node:assert/strict'
import {slotAvailability,bookingSummary,validateBooking,bookingPayload,removeStart,removeShooter,bookingMarkup,slotLabel,mountBookingPreview} from '../staevner/booking.mjs'
const catalog={
 program:{revision:'rev'},
 event:{payment:'Kontant eller MobilePay'},
 classes:[{id:6,label:'Junior'},{id:8,label:'Herre'}],
 disciplines:[
 {id:'a',label:'Disciplin A',individual_fee:150,slot_required:true,team_size:2,team_label:'Hold',team_fee:200,classes:[{category:6,fee:100},{category:8,fee:null}]},
 {id:'b',label:'Disciplin B',individual_fee:180,slot_required:true,team_size:null,classes:[{category:8,fee:0}]}
 ],slots:[
 {id:'s1',label:'Fælles',starts_at:'2027-08-28T07:00:00Z',ends_at:'2027-08-28T09:00:00Z',capacity:3,booked:1,disciplines:['a','b']},
 {id:'s2',label:'Senere',starts_at:'2027-08-28T09:00:00Z',ends_at:'2027-08-28T11:00:00Z',capacity:5,booked:0,disciplines:['a','b']},
 {id:'s3',label:'Kun A',starts_at:'2027-08-28T07:30:00Z',ends_at:'2027-08-28T09:30:00Z',capacity:5,booked:0,disciplines:['a']}
 ]}
const registration=()=>({shooters:[{id:'p1',person:'Fiktiv A',club:'Forening A'},{id:'p2',person:'Fiktiv B',club:'Forening B'}],starts:[
 {id:'r1',shooter:'p1',discipline:'a',category:6,slot:'s1',individual:true},
 {id:'r2',shooter:'p1',discipline:'b',category:8,slot:'s2',individual:true},
 {id:'r3',shooter:'p2',discipline:'a',category:8,slot:'s1',individual:true}],
 teams:[{id:'t1',discipline:'a',label:'Et hold',members:['r1','r3']}]})
test('Multiple disciplines, class-specific and zero prices, team fee once',()=>{
 const r=registration()
 const total=validateBooking(catalog,r)
 assert.equal(total.total,450);assert.equal(total.individualCount,3);assert.equal(total.teamCount,1)
 r.starts[2].individual=false
 assert.equal(validateBooking(catalog,r).total,300)
 r.teams[0].members.pop()
 assert.throws(()=>validateBooking(catalog,r),/individuel start eller et hold/)
 r.starts[2].individual=true
 assert.equal(validateBooking(catalog,r).total,250)
 assert.equal(bookingSummary(catalog,r).incomplete,1)
})
test('Shared capacity, overlap, discipline eligibility and Danish time',()=>{
 const r=registration()
 const choices=slotAvailability(catalog,r,r.starts[1])
 assert.equal(choices.length,2)
 assert.equal(choices.find(s=>s.id==='s1').available,false)
 assert.equal(choices.find(s=>s.id==='s2').available,true)
 assert.match(slotLabel(catalog.slots[0]),/09\.00–11\.00/)
 r.starts[1].slot='s1';assert.throws(()=>validateBooking(catalog,r),/ledig skydetid uden overlap/)
 r.starts[1].slot='s3';assert.throws(()=>validateBooking(catalog,r),/ledig skydetid/)
 r.starts[1].slot='s2';r.starts[2].slot='s3';assert.equal(validateBooking(catalog,r).total,450)
})
test('Editing gives back prior owned seats without increasing shared capacity',()=>{
 const r=registration(),c=structuredClone(catalog)
 c.slots[0].booked=3
 assert.throws(()=>validateBooking(c,r),/ledig skydetid/)
 assert.equal(validateBooking(c,r,{previous:registration()}).total,450)
})
test('Delete removes dependent starts and team links; duplicates rejected',()=>{
 const r=registration()
 removeStart(r,'r1')
 assert.deepEqual(r.teams[0].members,['r3'])
 removeShooter(r,'p2')
 assert.deepEqual(r.teams,[]);assert.equal(r.starts.length,1)
 assert.equal(validateBooking(catalog,r).total,0)
 const duplicate=registration();duplicate.shooters[1]={...duplicate.shooters[1],person:' fiktiv  A ',club:'Forening A'}
 assert.throws(()=>validateBooking(catalog,duplicate),/to gange/)
 const team=registration();team.teams.push({...team.teams[0],id:'t2'})
 assert.throws(()=>validateBooking(catalog,team),/ét hold/)
})
test('Payload preserves stable ids, ownership snapshot, class and start ids',()=>{
 const r=registration(),prev=registration()
 r.shooters[0].person='  Fiktiv A  '
 const payload=bookingPayload(catalog,r,{email:' test@example.invalid ',previous:prev})
 assert.equal(payload.revision,'rev');assert.equal(payload.email,'test@example.invalid')
 assert.equal(payload.registration.shooters[0].person,'Fiktiv A')
 assert.equal(payload.registration.starts[1].discipline,'b')
 assert.deepEqual(payload.registration.teams[0].members,['r1','r3'])
 assert.deepEqual(payload.previous,prev)
})
test('Preview shows one contact field, per-start controls and escaped names',()=>{
 const r=registration()
 r.shooters[0].person='<script>bad</script>'
 const markup=bookingMarkup(catalog,r,{preview:true})
 assert.match(markup,/Kontrollér prøveformular/)
 assert.equal((markup.match(/name="email"/g)||[]).length,1)
 assert.equal((markup.match(/data-key="category"/g)||[]).length,3)
 assert.match(markup,/Slet skytte/)
 assert.match(markup,/&lt;script&gt;bad&lt;\/script&gt;/)
 assert.doesNotMatch(markup,/<script>|Bekræft tilmelding/)
 assert.match(markup,/450 kr\./)
})
test('Manager preview with no programme only requests the saved programme',async()=>{
 const holder={textContent:''},listeners={}
 const panel={open:true,querySelector:()=>holder,addEventListener:(event,fn)=>listeners[event]=fn}
 let calls=0
 mountBookingPreview(panel,{},[],[],async()=>{calls++;return {program:null,disciplines:[],slots:[]}})
 await listeners.toggle()
 assert.equal(calls,1);assert.match(holder.textContent,/Gem først mindst én disciplin/)
})

test('Mixed team uses one team category and charges once with no individual class or fee',async()=>{
 const {setTeamCategory}=await import('../staevner/booking.mjs')
 const c=structuredClone(catalog),r=registration()
 c.disciplines=[{id:'a',label:'10 m luftpistol – Mixed team',team_only:true,team_size:2,team_label:'Mixed team',team_fee:100,individual_fee:0,slot_required:false,classes:[{category:103,fee:null}]}]
 c.classes=[{id:103,label:'Junior og senior'},{id:101,label:'Junior'},{id:102,label:'Senior'}]
 r.starts=r.starts.filter(x=>x.discipline==='a').map(x=>({...x,slot:null,individual:false,category:103}))
 assert.equal(validateBooking(c,r).total,100);assert.equal(bookingSummary(c,r).individualCount,0)
 let html=bookingMarkup(c,r)
 assert.doesNotMatch(html,/data-key="category"/)
 assert.match(html,/Holdklasse: Junior og senior/)
 r.starts[0].individual=true;assert.throws(()=>validateBooking(c,r),/kun en holdkonkurrence/);r.starts[0].individual=false
 c.disciplines[0].classes=[{category:101,fee:null},{category:102,fee:null}]
 setTeamCategory(c,r,r.teams[0],101)
 assert.ok(r.starts.every(x=>x.category===101))
 assert.equal(validateBooking(c,r).total,100)
 html=bookingMarkup(c,r)
 assert.match(html,/data-scope="team-category"/);assert.match(html,/Junior/);assert.match(html,/Senior/)
 r.starts[1].category=102
 assert.throws(()=>validateBooking(c,r),/fælles holdklasse/)
})

test('Admin overview counts persisted registrations and escapes participant information',async()=>{
 const {adminRegistrationMarkup}=await import('../staevner/booking.mjs')
 const r=registration();r.shooters[0].person='<Fiktiv>'
 const html=adminRegistrationMarkup({catalog,contacts:[{email:'test@example.invalid',registration:r,fees:{total:450}}]})
 assert.match(html,/450 kr\./)
 assert.match(html,/&lt;Fiktiv&gt;/)
 assert.match(html,/data-admin-action="edit"/)
 assert.match(html,/data-admin-action="delete"/)
 assert.match(adminRegistrationMarkup({catalog,contacts:[]}),/ingen tilmeldinger/)
})

test('Participant overview shows only own registration without admin actions',async()=>{
 const {participantRegistrationMarkup,bookingMarkup}=await import('../staevner/booking.mjs')
 const r=registration();r.shooters[0].person='<Fiktiv>'
 const html=participantRegistrationMarkup(catalog,r,{total:450})
 assert.match(html,/&lt;Fiktiv&gt;/)
 assert.match(html,/Samlet pris: 450 kr\./)
 assert.doesNotMatch(html,/data-admin-action/)
 assert.match(bookingMarkup(catalog,r,{email:'test@example.invalid',fixedEmail:true}),/name="email"[^>]*readonly/)
})
