"""Turns ../index.html into a page that draws the app's sign-in video one frame at a time.

    python3 make-export-page.py light out-folder
"""
import pathlib, sys
look, out = sys.argv[1], pathlib.Path(sys.argv[2])
paper, line = {'light': ('#f5f3f0', '#3f5a4f'), 'dark': ('#1a1714', '#c6d8ce')}[look]
page = (pathlib.Path(__file__).parent.parent / 'index.html').read_text()
def swap(old, new, count=None):
    global page
    found = page.count(old)
    assert found and (count is None or found == count), (old, found)
    page = page.replace(old, new)
# Taller than the mockup, so the sea carries on behind the words on any phone.
swap('H=474', 'H=640', 1)
swap('width:780,height:958', 'width:1206,height:1868', 1)
swap('958/780', '1868/1206')
swap("drawImage(live,0,0,raw", "drawImage(live.img,0,0,raw", 1)
swap('reach>620', 'reach>1000', 1)
swap("days?'days-lines.png':'lines.png'", "'lines.png'", 1)
swap("days?'days.jpg':'end.jpg'", "'first.jpg'", 1)
# The night sky's hours, for the version that ends at dusk.
if look == 'dark':
    swap('if(o<16.6)return 24.1+(o-4.6)*10;const q=Math.min(o-16.6,2.8);return 144.1+', 'if(o<17.1)return 24.1+(o-4.6)*10;const q=Math.min(o-17.1,2.8);return 149.1+', 1)
swap("'#f5f3f0'", f"'{paper}'"); swap("'#3f5a4f'", f"'{line}'")
head, rest = page.split('/* ---- playing ---- */')
page = head + '''
const RATE=30,LAST=33.4,QUICK=7.9/1.5; // the drawing runs one and a half times as fast as in the mockup
window.run=async()=>{
 const cv=Object.assign(document.createElement('canvas'),{width:1206,height:1980}),live={readyState:4,seeking:false,img:null},draw=painter(cv,'days',live);
 document.body.prepend(cv);cv.style.width='300px';await new Promise(r=>setTimeout(r,800));
 const total=Math.round((QUICK+LAST-7.9)*RATE),load=n=>new Promise((y,x)=>{const i=new Image;i.onload=()=>y(i);i.onerror=x;i.src='clip/'+String(n+1).padStart(4,'0')+'.jpg'});
 const save=async(n,blob)=>{for(let tries=0;;tries++)try{return await fetch('frame/'+String(n).padStart(4,'0')+'.jpg',{method:'POST',body:blob})}catch(e){if(tries>5)throw e;await new Promise(r=>setTimeout(r,200))}};
 let sent=[];
 for(let i=0;i<total;i++){const v=i/RATE,t=v<QUICK?v*1.5:7.9+v-QUICK;live.img=await load(Math.max(0,Math.round((t-6.8)*RATE)));draw(t);
  const c=cv.getContext('2d');c.save();c.setTransform(1,0,0,1,0,0);c.globalAlpha=1;c.globalCompositeOperation='destination-over';c.fillStyle='PAPER';c.fillRect(0,0,cv.width,cv.height);c.restore();
  const blob=await new Promise(r=>cv.toBlob(r,'image/jpeg',.96));sent.push(save(i+1,blob));if(sent.length>8)await sent.shift();window.at=i+1+'/'+total}
 await Promise.all(sent);window.at='done '+total};
}</script></body></html>'''
(out / 'export.html').write_text(page.replace('PAPER', paper))
