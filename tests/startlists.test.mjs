import test from 'node:test'
import assert from 'node:assert/strict'
import {eligibleHeats,startlistCSV,csvValue,parseLaneList} from '../staevner/startlists.mjs'
test('chosen slots are kept separate from organizer scheduling',()=>{
 const heats=[{id:'a',slot:'s'},{id:'b',slot:null,discipline:'d'},{id:'c',slot:'x'}]
 assert.deepEqual(eligibleHeats({slot:'s',discipline_id:'d'},heats),[heats[0]])
 assert.deepEqual(eligibleHeats({slot:null,discipline_id:'d'},heats),[heats[1]])
})
test('CSV ordered by lane and excludes unassigned starts; escapes spreadsheet formulas',()=>{
 const data={heats:[{id:'a',label:'A',starts_at:'2027-02-07T08:00:00Z'}],starts:[{heat:'a',lane:3,person:'B'},{heat:'a',lane:1,person:'A'},{person:'Not allocated'}]}
 const csv=startlistCSV(data)
 assert.ok(csv.indexOf('"1";"A"')<csv.indexOf('"3";"B"'))
 assert.ok(!csv.includes('Not allocated'))
 assert.equal(csvValue('=1+1'),'"\'=1+1"')
})
test('manual skydehold can serve several disciplines, chosen slots remain exact',()=>{
 const h={id:'multi',slot:null,disciplines:['d','m']}
 assert.deepEqual(eligibleHeats({slot:null,discipline_id:'d'},[h]),[h])
 assert.deepEqual(eligibleHeats({slot:null,discipline_id:'m'},[h]),[h])
 assert.deepEqual(eligibleHeats({slot:null,discipline_id:'x'},[h]),[])
 assert.deepEqual(eligibleHeats({slot:'s',discipline_id:'m'},[h]),[])
})

test('lane ranges are normalized, deduplicated and validated',()=>{
 assert.deepEqual(parseLaneList('4, 12; 18-20 19',53),[4,12,18,19,20])
 assert.deepEqual(parseLaneList('',53),[])
 for(const value of ['0','53-54','12-4','1.5','x'])assert.throws(()=>parseLaneList(value,53))
})
