import test from 'node:test'
import assert from 'node:assert/strict'
import {creationPayload,eventCreateMarkup} from '../staevner/event-create.mjs'
const v={title:'  Nyt stævne  ',venue:'Skyttehus',day:'2027-03-01',end_day:'',deadline:'2027-02-28',lanes:'53',active:'50',published:true}
test('creation accepts only allowed fields and defaults the end day',()=>{
 assert.deepEqual(creationPayload(v),{title:'Nyt stævne',venue:'Skyttehus',day:'2027-03-01',end_day:'2027-03-01',deadline:'2027-02-28',lanes:53,active:50})
})
test('creation rejects invalid dates, fields and lane capacity',()=>{
 for(const patch of [{title:''},{venue:''},{day:'2027-02-30'},{end_day:'2027-02-28'},{deadline:'2027-03-02'},{active:'54'},{lanes:'0'},{active:'1.5'}])assert.throws(()=>creationPayload({...v,...patch}))
})
test('creation form has a visible action and hidden draft form',()=>{
 assert.match(eventCreateMarkup(),/Opret nyt stævne/)
 assert.match(eventCreateMarkup(),/<form id="new-event" hidden>/)
})
