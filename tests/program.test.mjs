import test from 'node:test'
import assert from 'node:assert/strict'
import {copenhagenTime,localTime,programState,programPayload} from '../staevner/program.mjs'

test('Danish times round-trip in winter and summer regardless of browser timezone',()=>{
 assert.equal(copenhagenTime('2027-02-07T09:00'),'2027-02-07T08:00:00.000Z')
 assert.equal(copenhagenTime('2027-08-28T09:00'),'2027-08-28T07:00:00.000Z')
 assert.equal(localTime('2027-08-28T07:00:00Z'),'2027-08-28T09:00')
 assert.throws(()=>copenhagenTime('2027-03-28T02:30'))
 assert.throws(()=>copenhagenTime('2027-10-31T02:30'))
})
test('Programme retains shared slot, class override, distinct fees and optional team',()=>{
 const snapshot={program:{revision:'rev',end_day:'2027-08-29',opens_at:null},has_bookings:false,
 disciplines:[
 {id:'a',label:'Sport',individual_fee:150,slot_required:true,team_size:3,team_label:'Foreningshold',team_fee:200,shots:35,description:'Fælles info',classes:[{category:6,fee:100},{category:8,fee:null}]},
 {id:'b',label:'Grov',individual_fee:180,slot_required:true,team_size:null,team_label:null,team_fee:null,classes:[{category:8,fee:0}]}
 ],slots:[{id:'slot',label:'Fælles',starts_at:'2027-08-28T07:00:00Z',ends_at:'2027-08-28T09:00:00Z',capacity:10,disciplines:['a','b'],booked:0}]}
 const payload=programPayload(programState(snapshot,{day:'2027-08-28',team_fee:100}))
 assert.equal(payload.revision,'rev')
 assert.deepEqual(payload.disciplines[0].classes,[{category:6,fee:100},{category:8,fee:null}])
 assert.equal(payload.disciplines[1].classes[0].fee,0)
 assert.equal(payload.disciplines[0].team_size,3)
 assert.equal(payload.disciplines[0].shots,35)
 assert.equal(payload.disciplines[0].description,'Fælles info')
 assert.equal(payload.disciplines[1].shots,null)
 assert.equal(payload.disciplines[1].team_size,null)
 assert.equal(payload.slots[0].capacity,10)
 assert.deepEqual(payload.slots[0].disciplines,['a','b'])
 assert.equal(payload.slots[0].starts_at,'2027-08-28T07:00:00.000Z')
})

test('Mixed team is a distinct competition with common class by default and optional split classes',async()=>{
 const {selectDiscipline,setMixedClasses,disciplineOptions}=await import('../staevner/program.mjs')
 const d={id:'mixed',label:'',slot_required:false,individual_fee:100,team_fee:100,classes:[{category:8,fee:10}]}
 assert.ok(disciplineOptions.some(x=>x.label==='10 m luftpistol'))
 selectDiscipline(d,'10 m luftpistol – Mixed team')
 assert.equal(d.team_only,true);assert.equal(d.individual_fee,0);assert.equal(d.team_size,2)
 assert.deepEqual(d.classes,[{category:103,fee:''}])
 const state={end_day:'2027-02-07',disciplines:[d],slots:[]}
 let payload=programPayload(state).disciplines[0]
 assert.equal(payload.team_only,true);assert.equal(payload.team_fee,100)
 assert.deepEqual(payload.classes,[{category:103,fee:null}])
 setMixedClasses(d,'split')
 payload=programPayload(state).disciplines[0]
 assert.deepEqual(payload.classes,[{category:101,fee:null},{category:102,fee:null}])
 selectDiscipline(d,'10 m luftpistol')
 assert.equal(d.team_only,false);assert.equal(d.team_enabled,false);assert.deepEqual(d.classes,[])
})
