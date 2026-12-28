import test from 'node:test'
import assert from 'node:assert/strict'
import {pair,totals,csvCell,paymentTotals} from '../staevner/model.mjs'
const event={individual_fee:100,team_fee:100}
const people=()=>['a','b','c'].map(id=>({id,individual:id!=='c',mixed:true,partner:null}))
test('Individuelle, makkersøgning og hold',()=>{
 const rows=people()
 assert.equal(totals(rows,event).fee,200)
 pair(rows,'a','c')
 assert.equal(totals(rows,event).fee,300)
 assert.equal(totals(rows,event).waiting.length,1)
 assert.equal(totals(rows.map(r=>({...r,individual:false})),event).fee,100)
 assert.equal(totals(rows,{individual_fee:60,team_fee:80}).fee,200)
 assert.equal(totals([rows[0]],event).external.length,1)
})
test('Makkerskift og opløsning',()=>{
 const rows=people()
 pair(rows,'a','b')
 assert.throws(()=>pair(rows,'c','b'))
 assert.throws(()=>pair(rows,'c','c'))
 pair(rows,'a','c')
 assert.equal(rows[1].partner,null)
 pair(rows,'c',null)
 assert.equal(totals(rows,event).waiting.length,3)
})
test('CSV',()=>{
 assert.equal(csvCell('a"b'),'"a""b"')
 assert.equal(csvCell(' =1+1'),'"\' =1+1"')
})

test('Betalingsoversigt: afmeldinger og gebyrændringer udlignes ikke automatisk',()=>{
 const rows=[{due:100,paid:100},{due:100,paid:null},{due:120,paid:100},{due:null,paid:100}]
 assert.deepEqual(paymentTotals(rows),{due:320,paid:300,remaining:120,exceptions:2})
 assert.deepEqual(paymentTotals([]),{due:0,paid:0,remaining:0,exceptions:0})
})
