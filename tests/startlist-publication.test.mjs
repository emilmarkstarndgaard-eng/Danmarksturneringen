import test from 'node:test'
import assert from 'node:assert/strict'
import {approvedListMarkup} from '../staevner/startlist-publication.mjs'
import {drawStartlistPDF,columns} from '../staevner/startlist-pdf.mjs'
const heat={label:'Skydehold A',starts_at:'2027-02-07T08:00:00Z',ends_at:'2027-02-07T09:30:00Z'}
const snapshot={title:'Open Air',day:'2027-02-07',venue:'Aarhus',heats:[{...heat,rows:Array.from({length:75},(_,i)=>({lane:i+1,person:i===0?'Langt navn '.repeat(9):'Fiktiv '+i,club:'Forening',discipline:'10 m luft',category:'Herre',team:''}))}]}
test('public startlist markup escapes participant-provided text',()=>{
 const html=approvedListMarkup({heats:[{...heat,label:'<script>',rows:[{lane:1,person:'<img src=x>',club:'A&B'}]}]})
 assert.ok(!html.includes('<script>')&&!html.includes('<img src=x>'))
 assert.ok(html.includes('&lt;img src=x&gt;')&&html.includes('A&amp;B'))
})
test('PDF pages repeat headings, keep rows inside page and label draft',()=>{
 const writes=[];let page=1,pages=1
 const pdf={addPage(){page=++pages;return this},setPage(n){page=n;return this},getNumberOfPages(){return pages},text(v,x,y){writes.push({v,x,y,page});return this},splitTextToSize(v,w){const n=Math.max(1,Math.floor(w/1.8));return String(v).match(new RegExp('.{1,'+n+'}','g'))||['']}}
 for(const f of ['setFont','setFontSize','setTextColor','setDrawColor','setLineWidth','setFillColor','line','roundedRect','rect','addImage'])pdf[f]=()=>pdf
 drawStartlistPDF(pdf,snapshot)
 assert.equal(columns.reduce((sum,c)=>sum+c[1],0),190)
 assert.ok(pages>1&&writes.every(x=>x.y<=290))
 for(let i=1;i<=pages;i++){assert.ok(writes.some(x=>x.page===i&&x.v==='Bane'));assert.ok(writes.some(x=>x.page===i&&x.v==='Startliste · KLADDE'))}
 assert.ok(writes.some(x=>Array.isArray(x.v)&&x.v.join('').includes('Fiktiv 74')))
})
