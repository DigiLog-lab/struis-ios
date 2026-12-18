const $ = id => document.getElementById(id)
const all = 'すべて'
const headers = {'X-Struis':'preview', 'X-Struis-Tab':crypto.randomUUID()}
let device = 'phone', group = all, rows = [], visible = [], current = null, scroll = 0, generation = 0
function button(text, action, selected=false) {
  const b=document.createElement('button')
  b.textContent=text
  b.onclick=action
  if(selected) b.className='selected'
  return b
}
function imageURL(item) {
  return '/'+device+'/'+item.key+'?v='+item.images[device]
}
function render() {
  document.body.className=device
  window.dispatchEvent(new Event('struis-render'))
  document.querySelectorAll('[data-device]').forEach(b=>{
    const active=b.dataset.device===device
    b.classList.toggle('selected',active)
    b.setAttribute('aria-pressed',active)
    b.disabled=!!current && current.only && !active
  })
  const available=rows.filter(x=>!x.only||x.only===device)
  const groups=[...new Set(available.map(x=>x.group))]
  const term=$('search').value.trim().normalize('NFKC').toLowerCase()
  visible=available.filter(x=>(group===all||x.group===group)&&(x.group+x.title).normalize('NFKC').toLowerCase().includes(term))
  $('groups').replaceChildren(...[all,...groups].map(name=>button(name,()=>{group=name;render()},name===group)))
  $('count').textContent=visible.length+' 画面'
  $('cards').replaceChildren()
  for(const name of groups) {
    const items=visible.filter(x=>x.group===name)
    if(!items.length) continue
    const h=document.createElement('h2'), grid=document.createElement('div')
    h.textContent=name
    h.append(Object.assign(document.createElement('small'),{textContent:items.length}))
    grid.className='grid'
    for(const item of items) {
      const b=button('',()=>show(item))
      b.className='card'
      b.setAttribute('aria-label',item.title)
      b.innerHTML='<span class="shot"></span><span class="caption"><small></small></span>'
      const version=item.images[device]
      if(version) {
        const image=new Image()
        image.loading='lazy'
        image.alt=''
        image.src=imageURL(item)
        b.firstChild.append(image)
      }else b.firstChild.innerHTML='<span>撮影待ち</span>'
      b.lastChild.firstChild.textContent=String(items.indexOf(item)+1).padStart(2,'0')
      b.lastChild.append(item.title)
      grid.append(b)
    }
    $('cards').append(h,grid)
  }
  if(!visible.length) $('cards').textContent='一致する画面がありません'
}
async function show(item) {
  if(!item) return
  if(!current) scroll=window.scrollY
  current=item
  const req=++generation
  $('gallery').hidden=true
  $('live').hidden=false
  $('title').textContent=item.title
  $('notice').textContent='開いています…'
  $('display').replaceChildren()
  if(item.images[device]){
    const shot=new Image()
    shot.alt=''
    shot.src=imageURL(item)
    $('display').append(shot)
  }
  render()
  $('prev').disabled=visible.indexOf(item)<=0
  $('next').disabled=visible.indexOf(item)>=visible.length-1
  try {
    const res=await fetch('/open/'+device+'/'+item.key,{method:'POST',headers})
    if(req!==generation) return
    if(res.status===204) return back()
    if(!res.ok) throw Error()
    const {url}=await res.json()
    if(req!==generation) return
    const frame=document.createElement('iframe')
    frame.title='Struis · '+(device==='phone'?'iPhone':'iPad')
    frame.onload=()=>{ if(req===generation) $('notice').textContent='' }
    frame.src=url
    $('display').replaceChildren(frame)
  } catch {
    if(req===generation) $('notice').textContent='起動できませんでした。もう一度お試しください。'
  }
}
function back() {
  generation++
  fetch('/release',{method:'POST',headers})
  current=null
  $('display').replaceChildren()
  $('live').hidden=true
  $('gallery').hidden=false
  render()
  window.scrollTo(0,scroll)
  load()
}
$('back').onclick=back
$('prev').onclick=()=>show(visible[visible.indexOf(current)-1])
$('next').onclick=()=>show(visible[visible.indexOf(current)+1])
$('again').onclick=()=>show(current)
$('search').oninput=render
document.querySelectorAll('[data-device]').forEach(b=>b.onclick=()=>{
  if(device===b.dataset.device)return
  device=b.dataset.device
  if(current)show(current)
  else render()
})
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&current&&!$('swiftui').open)back()})
async function load() {
  if(current) return
  try {
    const data=await (await fetch('/screens')).json()
    if(current) return
    if(JSON.stringify(rows)!==JSON.stringify(data)){
      const focus=document.activeElement
      const name=focus?.closest('.card')?.getAttribute('aria-label')
      rows=data
      render()
      window.dispatchEvent(new Event('struis-rows'))
      if(name) Array.from(document.querySelectorAll('.card')).find(b=>b.getAttribute('aria-label')===name)?.focus({preventScroll:true})
    } else $('count').textContent=visible.length+' 画面'
  }catch{$('count').textContent='接続を確認中'}
}
window.addEventListener('pagehide',()=>{
  if(current) fetch('/release',{method:'POST',headers,keepalive:true})
})
load()
setInterval(load,6000)


// SwiftUI snapshots are separate from the installed simulator build.
;(() => {
  const modal=$('swiftui'), grid=$('swiftGrid'), status=$('swiftStatus')
  const slots={base:'現行', A:'A案', B:'B案'}
  let active, timer
  const refresh=$('swiftRefresh')
  const origin='http://127.0.0.1:3327', pick=$('swiftPick')
  let available=[]
  function choices() {
    const items=rows.filter(x=>available.includes(device+'/'+x.key))
    pick.hidden=!items.length
    const grouped=new Map()
    for(const item of items) {
      if(!grouped.has(item.group)) grouped.set(item.group,Object.assign(document.createElement('optgroup'),{label:item.group}))
      grouped.get(item.group).append(new Option(item.title,device+'/'+item.key))
    }
    pick.replaceChildren(new Option('SwiftUI · '+items.length+'画面',''),...grouped.values())
  }
  pick.onchange=()=>{
    if(pick.value) location.hash='swiftui/'+pick.value
    pick.value=''
  }
  async function discover() {
    if(current || active || document.hidden || location.hash.startsWith('#compare/')) return
    try {
      const result=await fetch(origin+'/available',{cache:'no-store',signal:AbortSignal.timeout(1500)})
      if(!result.ok) return
      const list=await result.json()
      if(Array.isArray(list)&&JSON.stringify(available)!==JSON.stringify(list)) {
        available=list
        choices()
      }
    } catch { /* The gallery also works without the local snapshot service. */ }
  }
  window.addEventListener('struis-render',choices)
  window.addEventListener('focus',discover)
  setInterval(discover,6000)
  discover()
  refresh.onclick=async()=>{
    const view=active
    if(!view || view.pending) return
    view.pending=true
    view.note='Xcodeで描画中…'
    status.textContent=view.note
    refresh.disabled=true
    try {
      const response=await fetch(origin+'/render/'+view.scene,{
        method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:'swiftui=refresh',
        signal:AbortSignal.timeout(150000)
      })
      if(response.status===409) view.note='別の画面を描画中です'
      else if(!response.ok) throw Error()
      else view.note=''
    } catch { view.note='描画できませんでした。もう一度お試しください' }
    finally {
      view.pending=false
      if(view===active) refresh.disabled=false
    }
  }
  function close() {
    clearTimeout(timer)
    active=null
    modal.close()
    discover()
    grid.replaceChildren()
    status.textContent=''
  }
  function leave() {
    history.replaceState(null,'',location.pathname+location.search)
    close()
  }
  async function update(view) {
    if(view!==active) return
    if(!document.hidden || !grid.querySelector("img")) {
      try {
        const response=await fetch(origin+'/state/'+view.scene,{cache:'no-store',signal:AbortSignal.timeout(3500)})
        if(!response.ok) throw Error()
        const {versions,native}=await response.json()
        if(view!==active) return
        await Promise.all(Object.entries(slots).map(async ([slot,label])=>{
          const v=versions[slot], button=view.buttons[slot]
          if(!v || v===button.dataset.version) return
          const img=new Image()
          img.crossOrigin='anonymous'
          img.alt=view.title+' '+label
          img.src=view.url+'/'+slot+'?v='+v
          await img.decode()
          if(view!==active) return
          if(slot==='base') img.classList.toggle('simulator',!native)
          button.setAttribute('aria-label',img.alt)
          button.replaceChildren(label,img)
          button.dataset.version=v
          button.hidden=false
        }))
        if(view!==active) return
        const newest=Math.max(...Object.values(versions).map(Number))
        const message=view.note || (Number.isFinite(newest)
          ? (native?(view.scene.startsWith('pad/')?'Xcode · iPadサイズ · 更新 ':'Xcode · 更新 '):'シミュレータ · 撮影 ')+new Date(newest/1e6).toLocaleTimeString('ja-JP',{hour12:false})
          : 'プレビューを待っています')
        if(status.textContent!==message) status.textContent=message
      } catch {
        if(view===active) status.textContent='更新を再試行中…'
      }
    }
    if(view===active) timer=setTimeout(()=>update(view),document.hidden?1500:400)
  }
  function route() {
    const path=location.hash.match(/^#swiftui\/(phone|pad)\/([\w-]+)$/)
    if(!path) { if(active) close(); return }
    if(!rows.length) return
    const [,target,key]=path
    const item=rows.find(x=>x.key===key && (!x.only||x.only===target))
    if(!item || active?.path===path[0]) return
    if(active) close()
    refresh.disabled=false
    const view=active={path:path[0],title:item.title,buttons:{},scene:target+'/'+key,url:origin+'/'+target+'/'+key}
    $('swiftTitle').textContent=item.title+' · '+(target==='phone'?'iPhone':'iPad')
    $('swiftOpen').onclick=()=>{
      leave()
      device=target
      if(!visible.includes(item)) { group=all; $('search').value='' }
      render()
      show(item)
    }
    for(const slot of Object.keys(slots)) {
      const b=button('',()=>{
        const enlarged=b.classList.contains('enlarged')
        for(const other of grid.children) other.classList.toggle('enlarged',!enlarged&&other===b)
      })
      b.hidden=true
      view.buttons[slot]=b
      grid.append(b)
    }
    modal.showModal()
    modal.scrollTop=0
    status.textContent='プレビューを待っています'
    update(view)
  }
  $('swiftBack').onclick=leave
  modal.oncancel=e=>{e.preventDefault();leave()}
  window.addEventListener('hashchange',route)
  window.addEventListener('struis-rows',route)
})()
