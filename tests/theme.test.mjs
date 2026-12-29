import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {runInNewContext} from 'node:vm'
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8')
const pages=['portal/index.html','live/index.html','admin/index.html','rangliste/index.html','forening/index.html','forening/opret-konto/index.html','staevner/index.html']
test('all public, club and admin surfaces use the shared design and navigation',()=>{
 for(const page of pages){
  const html=read(page)
  assert.equal((html.match(/href="\/portal\/theme\.css"/g)||[]).length,1,page)
  assert.equal((html.match(/src="\/portal\/nav\.js"/g)||[]).length,1,page)
 }
 const css=read('portal/theme.css')
 for(const [name,value] of [['navy','#102e42'],['teal','#086c62'],['accent','#21b698'],['background','#f0f4f6']])assert.ok(css.includes('--pk-'+name+':'+value))
 assert.ok(read('.github/workflows/simply-preflight.yml').includes('"portal/theme.css"'))
})
test('Danmarksturneringen remains the selected navigation on admin and club routes',()=>{
 for(const [pathname,hostname,expected] of [
 ['/admin/','dkt.pistolkomiteen.dk','Danmarksturneringen'],
 ['/forening/opret-konto/','dkt.pistolkomiteen.dk','Danmarksturneringen'],
 ['/live/','dkt.pistolkomiteen.dk','Danmarksturneringen'],
 ['/rangliste/','rang.pistolkomiteen.dk','Ranglister'],
 ['/staevner/','staevner.pistolkomiteen.dk','Stævner'],
 ['/portal/','pistolkomiteen.dk','Pistolkomitéen']]){
  let bar
  const document={createElement:()=>({attrs:{},children:[],setAttribute(k,v){this.attrs[k]=v},append(v){this.children.push(v)}}),querySelectorAll:()=>[],body:{prepend(b){bar=b}}}
  runInNewContext(read('portal/nav.js'),{document,location:{pathname,hostname}})
  const active=bar.children.filter(a=>a.attrs['aria-current']==='page')
  assert.equal(active.length,1,pathname)
  assert.equal(active[0].children[0],expected,pathname)
 }
})
