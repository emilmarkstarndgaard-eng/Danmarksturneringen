import test from 'node:test'
import assert from 'node:assert/strict'
import {resultPayload,rankRows,resultGroups,resultDraftMarkup} from '../staevner/results.mjs'
const start={id:'a',revision:'r'}
test('manual result derives exact decimal total and preserves zero inner tens',()=>{
 assert.deepEqual(resultPayload({status:'ok',score_mode:'decimal',shots:'30',series:'98,1; 101,2; 99,3',inner_tens:'0'},start),
 {start_id:'a',revision:'r',status:'ok',score_mode:'decimal',shots:30,total:298.6,series:[98.1,101.2,99.3],inner_tens:0})
})
test('scores reject invalid bounds, precision and integer decimals; status clears score',()=>{
 const v={status:'ok',score_mode:'integer',shots:'30',total:'300',series:'',inner_tens:'30'}
 assert.equal(resultPayload(v,start).total,300)
 for(const patch of [{total:'301'},{total:'299,5'},{inner_tens:'31'},{shots:'0'},{series:'2.33'},{total:'NaN'}])assert.throws(()=>resultPayload({...v,...patch},start))
 assert.deepEqual(resultPayload({...v,status:'dns'},start),{start_id:'a',revision:'r',status:'dns'})
})
test('draft ranks ties equally, non-finishers have no rank',()=>{
 const rows=rankRows([{person:'A',status:'ok',total:100},{person:'B',status:'ok',total:100},{person:'C',status:'ok',total:99},{person:'D',status:'dns',total:null}])
 assert.deepEqual(rows.map(r=>r.rank),[1,1,3,null])
})
test('mixed team is counted once, only complete team is ranked, class and shots kept separate',()=>{
 const base={discipline:'Mix',discipline_id:'m',category:'Junior og senior',category_id:103,team_only:true,individual:false,team_size:2,default_shots:30,score_mode:'integer',shots:30,club:'A',inner_tens:3}
 const rows=[{...base,id:'a',person:'A',team:'Team X',team_id:'x',status:'ok',total:280},{...base,id:'b',person:'B',team:'Team X',team_id:'x',status:'ok',total:290},{...base,id:'c',person:'<C>',team:'Team Y',team_id:'y',status:'ok',total:290}]
 const groups=resultGroups(rows),flat=groups.flatMap(g=>g.rows)
 assert.equal(flat.length,2)
 assert.equal(flat.find(r=>r.team_id==='x').total,570)
 assert.equal(flat.find(r=>r.team_id==='y').rank,null)
 assert.ok(resultDraftMarkup(rows).includes('&lt;C&gt;'))
 assert.equal(resultGroups([{...base,team_only:false,individual:true,team_id:null,shots:30},{...base,team_only:false,individual:true,team_id:null,shots:40}]).length,2)
})
