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
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&current)back()})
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
      if(name) Array.from(document.querySelectorAll('.card')).find(b=>b.getAttribute('aria-label')===name)?.focus({preventScroll:true})
    } else $('count').textContent=visible.length+' 画面'
  }catch{$('count').textContent='接続を確認中'}
}
window.addEventListener('pagehide',()=>{
  if(current) fetch('/release',{method:'POST',headers,keepalive:true})
})
load()
setInterval(load,6000)
