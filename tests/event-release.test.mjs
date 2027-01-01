import test from 'node:test'
import assert from 'node:assert/strict'
import {releaseStatus,eventReleaseMarkup} from '../staevner/event-release.mjs'
const draft={published:false,opened:false,accepting:false,deadline:'2099-01-01'}
test('publication and registration are independent controls',()=>{
 assert.match(eventReleaseMarkup(draft),/Offentliggør stævne/)
 assert.doesNotMatch(eventReleaseMarkup(draft),/>Åbn tilmelding</)
 const published={...draft,published:true}
 assert.match(eventReleaseMarkup(published),/>Åbn tilmelding</)
 assert.match(eventReleaseMarkup(published),/>Skjul stævne</)
 assert.match(eventReleaseMarkup({...published,opened:true,accepting:true}),/>Luk tilmelding</)
})
test('scheduled and expired registration statuses are not confused',()=>{
 assert.equal(releaseStatus({...draft,published:true,opened:true},'2098-01-01'),'Tilmelding afventer åbning')
 assert.equal(releaseStatus({...draft,published:true,opened:true},'2100-01-01'),'Tilmelding lukket')
 assert.equal(releaseStatus({...draft,published:true,opened:true,accepting:true},'2098-01-01'),'Åben for tilmelding')
})
