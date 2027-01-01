import test from 'node:test'
import assert from 'node:assert/strict'
import {adminSections,adminNavigationMarkup,selectAdminPanel} from '../staevner/admin-navigation.mjs'
const makeRoot=()=>{
 const tabs=adminSections.map(([key])=>({dataset:{adminTab:key},setAttribute(k,v){this[k]=v}}))
 const panels=adminSections.map(([key])=>({dataset:{adminPanel:key},tagName:key==='overview'?'DIV':'DETAILS',id:key,hidden:true,open:false}))
 const legacy={dataset:{adminPanel:'registrations'},tagName:'DETAILS',id:'legacy-registrations',hidden:true,open:false}
 panels.push(legacy)
 const preview={open:false}
 const root={querySelectorAll:s=>s==='[data-admin-tab]'?tabs:panels,querySelector:()=>preview}
 return {root,tabs,panels,preview,legacy}
}
test('admin has distinct overview, program and operational sections',()=>{
 assert.deepEqual(adminSections.map(([key])=>key),['overview','setup','program','registrations','startlists','results','payments'])
 for(const [key] of adminSections)assert.match(adminNavigationMarkup(),new RegExp('data-admin-tab="'+key+'"'))
})
test('only the selected workspace is visible and data loaders open only for its panel',()=>{
 const {root,panels,tabs,legacy,preview}=makeRoot()
 for(const [key] of adminSections){
  assert.ok(selectAdminPanel(root,key))
  assert.deepEqual(panels.filter(p=>!p.hidden).map(p=>p.dataset.adminPanel),key==='registrations'?[key,key]:[key])
  assert.equal(tabs.filter(t=>t['aria-pressed']==='true').length,1)
  assert.equal(legacy.open,false)
  assert.equal(panels.filter(p=>p.tagName==='DETAILS'&&p.open).length,key==='overview'?0:1)
 }
 preview.open=true
 selectAdminPanel(root,'overview')
 assert.equal(preview.open,true)
 selectAdminPanel(root,'registrations')
 assert.equal(preview.open,false)
 assert.equal(selectAdminPanel(root,'invalid'),false)
})
