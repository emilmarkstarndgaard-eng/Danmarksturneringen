import test from 'node:test'
import assert from 'node:assert/strict'
import {webcrypto} from 'node:crypto'
if(!globalThis.crypto)globalThis.crypto=webcrypto

// Test login mode, submitted data and feedback without a browser or sending email.
test('Login modes select exactly one auth flow and preserve email',async()=>{
 const nodes=new Map()
 const handlers={}
 const el=()=>({innerHTML:'',textContent:'',value:'',type:'password',focus(){},scrollIntoView(){},setAttribute(){},removeAttribute(){}})
 for(const key of ['#account','#content','#error','#login-email','#login-password','main'])nodes.set(key,el())
 globalThis.window={DKT_CONFIG:{SUPABASE_KEY:'test-key',SUPABASE_URL:'https://example.invalid'}}
 globalThis.document={querySelector:s=>nodes.get(s),body:{classList:{toggle(){}}},addEventListener:(name,fn)=>handlers[name]=fn}
 globalThis.location={origin:'https://example.invalid',pathname:'/staevner/',search:''}
 const makeStore=()=>{const m=new Map();return {getItem:k=>m.get(k)??null,setItem:(k,v)=>m.set(k,v),removeItem:k=>m.delete(k)}}
 globalThis.sessionStorage=makeStore();globalThis.localStorage=makeStore()
 class Button{constructor(action){this.dataset={action}}setAttribute(){}}
 class Form{constructor(mode,fields){this.id='login';this.dataset={mode};this.fields=fields;this.button=el();this.button.textContent='Send loginlink'}querySelector(){return this.button}setAttribute(){}removeAttribute(){}}
 globalThis.HTMLButtonElement=Button;globalThis.HTMLFormElement=Form
 globalThis.FormData=class {constructor(f){this.fields=f.fields}*[Symbol.iterator](){yield* Object.entries(this.fields)}}
 const requests=[]
 globalThis.fetch=async(url,args)=>{
  const body=JSON.parse(args.body);requests.push({url,body})
  const response=url.includes('/otp')?{}:url.includes('grant_type=password')?{access_token:'test-session'}:{mail:args.headers.Authorization?'test@example.invalid':null,events:[],classes:[],clubs:[]}
  return {ok:true,json:async()=>response}
 }
 await import('../staevner/app.mjs')
 const waitFor=async(predicate)=>{for(let i=0;i<100&&!predicate();i++)await new Promise(r=>setTimeout(r,10));assert.ok(predicate())}
 await waitFor(()=>nodes.get('#account').innerHTML.includes('data-mode="link"'))
 assert.match(nodes.get('#account').innerHTML,/data-mode="link"/)
 assert.doesNotMatch(nodes.get('#account').innerHTML,/name="password"/)
 nodes.get('#login-email').value='test@example.invalid'
 handlers.click({target:new Button('mode-password')})
 assert.match(nodes.get('#account').innerHTML,/data-mode="password"/)
 assert.match(nodes.get('#account').innerHTML,/value="test@example.invalid"/)
 assert.match(nodes.get('#account').innerHTML,/name="password" required/)
 handlers.click({target:new Button('show-password')})
 assert.equal(nodes.get('#login-password').type,'text')
 handlers.click({target:new Button('mode-link')})
 handlers.submit({preventDefault(){},target:new Form('link',{email:'test@example.invalid'})})
 await waitFor(()=>nodes.get('#account').innerHTML.includes('Se din indbakke'))
 assert.match(nodes.get('#account').innerHTML,/Se din indbakke/)
 const otp=requests.find(r=>r.url.includes('/otp'))
 assert.equal(otp.body.email,'test@example.invalid')
 assert.equal(otp.body.create_user,true)
 assert.equal(otp.body.code_challenge_method,'s256')
 handlers.click({target:new Button('login-edit')})
 handlers.click({target:new Button('mode-password')})
 handlers.submit({preventDefault(){},target:new Form('password',{email:'test@example.invalid',password:'fake-password'})})
 await waitFor(()=>nodes.get('#account').innerHTML.includes('Log ud'))
 const pw=requests.find(r=>r.url.includes('grant_type=password'))
 assert.equal(pw.body.password,'fake-password')
 assert.equal(sessionStorage.getItem('pistol.event.token'),'test-session')
 assert.match(nodes.get('#account').innerHTML,/Log ud/)
 assert.equal(requests.filter(r=>r.url.includes('/otp')).length,1)
})
