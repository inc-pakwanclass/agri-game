/* อวตารพิกเซล (คัดลอกจาก index.html เพื่อใช้ซ้ำในเกาะ 2) */
const PX = 3;
function shade(hx, k){ const n=parseInt(hx.slice(1),16); let r=n>>16,g=(n>>8)&255,b=n&255; const f=v=>Math.max(0,Math.min(255,Math.round(k<0?v*(1+k):v+(255-v)*k))); return '#'+[f(r),f(g),f(b)].map(v=>v.toString(16).padStart(2,'0')).join(''); }
const AV = {
  skin:['#F6D7B8','#E9BC8F','#D19A6A','#A8714A','#7A4E33','#FBE6D4','#5C3A24'],
  hairC:['#2B2118','#5A3A22','#8A5A2B','#C9A646','#B5543C','#6B6F7A','#E88FB4','#A98BD6','#4FB3A9','#EDE6D6'],
  hairS:['สั้น','ยาว','มวย','หัวเกรียน','หางม้า','ผมเปีย','หยิกฟู','หน้าม้า','จุกสองข้าง'],
  hat:['ไม่ใส่','งอบ','หมวกแก๊ป','ต้นกล้า','หมวกปีกกว้าง','หมวกไหมพรม','ผ้าโพกหัว','มงกุฎดอกไม้','โบว์','ที่คาดหูแมว','👑 มงกุฎทอง','🌻 หมวกทานตะวัน'],
  shirt:['#5E7F2E','#3F6E8C','#B5543C','#C9A646','#7A4E8C','#2F8F7A','#E8E2CC','#2F3A22','#E8892E','#2B3F6B','#E88FB4','#9FD0E8'],
  top:['เสื้อยืด','เอี๊ยม','ม่อฮ่อม','ลายทาง','ฮู้ดดี้','ชุดเดรส'],
  pants:['#2F3A22','#3F5A8C','#6B5A3F','#8C8C8C','#1F1F1F','#7FA7D9','#C9B27A','#8C3A2E'],
  bot:['ขายาว','ขาสั้น','กระโปรง'],
  shoe:['#4A2C14','#1F1F1F','#F4F1EA','#C8452C','#3F7A2A'],
  face:['ยิ้ม','ตาโต','แก้มชมพู','ยิ้มกว้าง'],
  acc:['ไม่มี','แว่นตา','ผ้าขาวม้า','แว่นกันแดด','ผ้าพันคอ','กระเป๋าสะพาย','ดอกไม้ทัดหู'],
  hand:['ไม่มี','ตะกร้าผัก','บัวรดน้ำ','จอบ','กล้อง','แท็บเล็ต','ไมโครโฟน','ช่อดอกไม้','✨ คทารวงข้าว'],
  cape:['ไม่มี','เขียวมรกต','แดงทอง','น้ำเงินคราม'],
};
const CAPE_COL = [null,'#1F7A5C','#B23A2E','#2B4C8C'];
const TEACHER_ONLY = {hat:[10,11], hand:[8], cape:[1,2,3]};
const TEACHER_AV = {v:2, role:'teacher', skin:1, hairC:1, hairS:1, hat:11, shirt:6, top:2, pants:0, bot:2, shoe:0, face:1, acc:0, hand:8, cape:1};
function normAv(av){ av = Object.assign({}, av||{}); if(av.v!==2){ if(av.acc===3){ av.acc=0; av.hand=1; } av.v=2; } return av; }
const CH_BASE = [
"................",
"................",
".....OOOOOO.....",
"....OSSSSSSO....",
"...OSSSSSSSSO...",
"...OSSSSSSSSO...",
"...OSSESSESSO...",
"...OSSSSSSSSO...",
"...OSCSSSSCSO...",
"....OSSMMSSO....",
".....OOSSOO.....",
"....OTTTTTTO....",
"...OTTTTTTTTO...",
"..OTOTTTTTTOTO..",
"..OTOTTTTTTOTO..",
"..OSOttttttOSO..",
"...OPPPPPPPPO...",
"...OPPPOOPPPO...",
"...OPPO..OPPO...",
"...OPPO..OPPO...",
"...OBBO..OBBO...",
"...OOOO..OOOO..."];
const CH_LEGS = {
  1:["...OPPPOOPPPO...","..OPPO....OPPO..","..OPPO....OBBO..","..OBBO....OOOO..","..OOOO.........."],
  3:["...OPPPOOPPPO...","..OPPO....OPPO..","..OBBO....OPPO..","..OOOO....OBBO..","..........OOOO.."] };
const CH_HAIR = [
  {2:".....OOOOOO.....",3:"....OHHHHHHO....",4:"...OHHHHHHHHO...",5:"...OHSSSSSSHO..."},
  {2:".....OOOOOO.....",3:"....OHHHHHHO....",4:"...OHHHHHHHHO...",5:"...OHHSSSSHHO...",6:"..OHHSESSESHHO..",7:"..OHHSSSSSSHHO..",8:"..OHHCSSSSCHHO..",9:"..OHHOSMMSOHHO..",10:"..OOO.OSSO.OOO.."},
  {0:".......OO.......",1:"......OHHO......",2:".....OOHHOO.....",3:"....OHHHHHHO....",4:"...OHHHHHHHHO...",5:"...OHSSSSSSHO..."},
  {3:"....OHHHHHHO....",4:"...OSHSHSHSSO..."},
  {2:".....OOOOOO.....",3:"....OHHHHHHO....",4:"..OOHHHHHHHHO...",5:".OHOHSSSSSSHO...",6:".OHO",7:".OHO",8:".OHO",9:"..OO"},
  {2:".....OOOOOO.....",3:"....OHHHHHHO....",4:"...OHHHHHHHHO...",5:"..OHHSSSSSSHHO..",6:".OH..........HO.",7:".OH..........HO.",8:".OH..........HO.",9:".OHO........OHO.",10:".ORO........ORO.",11:"..O..........O.."},
  {0:".....OOOOOO.....",1:"...OOHHHHHHOO...",2:"..OHHHHHHHHHHO..",3:".OHHHHHHHHHHHHO.",4:".OHHHHHHHHHHHHO.",5:".OHHSSSSSSSSHHO.",6:".OHHSSESSESSHHO.",7:"..OHSSSSSSSSHO..",8:"..OO"},
  {2:".....OOOOOO.....",3:"....OHHHHHHO....",4:"...OHHHHHHHHO...",5:"...OHHHHHHHHO...",6:"..OHHSESSESHHO..",7:"..OHHSSSSSSHHO..",8:"..OOOCSSSSCOOO.."},
  {0:"...OO......OO...",1:"..OHHO....OHHO..",2:"..OHHOOOOOOHHO..",3:"...OOHHHHHHOO...",4:"...OHHHHHHHHO...",5:"...OHSSSSSSHO..."} ];
const CH_HAT = [ null,
  {0:".......OO.......",1:".....OYYYYO.....",2:"...OYYYYYYYYO...",3:".OYYYYYYYYYYYYO.",4:"..OOOOOOOOOOOO.."},
  {1:".....OOOOOO.....",2:"....OKKKKKKO....",3:"...OKKKKKKKKO...",4:"...OOOOOOOOOKKO."},
  {0:".....GG..GG.....",1:"......GGGG......",2:".......gg......."},
  {1:".....OOOOOO.....",2:"....OYYYYYYO....",3:"....OKKKKKKO....",4:"OOYYYYYYYYYYYYOO",5:".OOOOOOOOOOOOOO."},
  {0:".......OO.......",1:"......OWWO......",2:".....OKKKKO.....",3:"....OKKKKKKO....",4:"...OKKKKKKKKO...",5:"...OkkkkkkkkO..."},
  {2:".....OOOOOO.....",3:"....ORRRRRRO....",4:"...ORRWRRWRRO...",5:"...ORRRRRRRRROO.",6:"............ORO."},
  {4:"..OFYFVFYFVFYFO."},
  {1:"..........OO.OO.",2:".........OKKOKKO",3:"..........OkkO.."},
  {0:"...OO......OO...",1:"..OKFO....OFKO..",2:"..OKKOOOOOOKKO.."},
  {0:"....O..O..O.....",1:"....OYOYOOYO....",2:"....OYYYYYYO....",3:"....OYRYYBYO...."},
  {0:"...........OOO..",1:".....OOOOOOYYYO.",2:"....OYYYYYOYBYO.",3:"....OKKKKKKOYO..",4:"OOYYYYYYYYYYYYOO",5:".OOOOOOOOOOOOOO."} ];
const CH_TOP = [ null,
  {11:"....OTPTTPTO....",12:"...OTTPTTPTTO...",13:"..OTOPPPPPPOTO..",14:"..OTOPPYPPPOTO..",15:"..OSOPPPPPPOSO.."},
  {11:"....OTtSStTO....",12:"...OTTtSStTTO...",13:"..OTOTTWTTTOTO..",14:"..OTOTTWTTTOTO.."},
  {12:"...OWWWWWWWWO...",14:"..OTOWWWWWWOTO.."},
  {10:"....OTOSSOTO....",11:"....OTTWTWTO....",15:"..OSOtOOOOtOSO.."},
  {15:"..OSOTTTTTTOSO..",16:"...OTTTTTTTTO...",17:"..OTTTTTTTTTTO.."} ];
const CH_FACE = [ null, {5:"......E..E......"}, {8:".....F....F....."}, {9:"....OSMMMMSO...."} ];
const CH_HAND = [ null,
  {14:"..OTOTTTTTTOTZZZ",15:"..OSOttttttOSZVZ",16:"...OPPPPPPPPOZZZ"},
  {13:"..............UO",14:".............UUU",15:".............UUU"},
  {8:".............QQ.",9:"..............Z.",10:"..............Z.",11:"..............Z.",12:"..............Z.",13:"..............Z.",14:"..............Z.",15:"..............Z.",16:"..............Z.",17:"..............Z."},
  {13:"......OOOO......",14:"......OQWO......"},
  {13:".....OOOOOO.....",14:".....OUUUUO.....",15:".....OOOOOO....."},
  {11:"..............OO",12:".............OQQ",13:"..............Z.",14:"..............Z."},
  {13:"............OFYF",14:"............OVFV",15:".............VV."},
  {0:"..............Y.",1:".............YWY",2:"..............Y.",3:".............GYG",4:".............YGY",5:"..............Z.",6:"..............Z.",7:"..............Z.",8:"..............Z.",9:"..............Z.",10:"..............Z.",11:"..............Z.",12:"..............Z.",13:"..............Z.",14:"..............Z.",15:"..............Z.",16:"..............Z.",17:"..............Z."} ];
const CH_ACC = [ null, {6:"...OSOEOOEOSO..."}, {11:"....OROUROURO...",12:"...OTRTTTTTTO..."}, {6:"....OOOOOOOO...."},
  {10:".....OKKKKO.....",11:"....OKKKKKKO....",12:"........OKO....."},
  {11:"....OTZTTTTO....",12:"...OTTTZTTTTO...",13:"..OTOTTTZTTOTO..",14:"..OTOTTTTZZZTO..",15:"..OSOtttZZZZSO.."},
  {4:"...........OFO..",5:"..........OFYFO.",6:"...........OFO.."} ];
const SPR = {};
function avSprite(av, frame){
  av = normAv(av); const key = JSON.stringify(av)+'|'+frame; if(SPR[key]) return SPR[key];
  const rows = CH_BASE.slice();
  if(frame===1||frame===3) CH_LEGS[frame].forEach((r,i)=> rows[17+i]=r);
  const over = (o)=>{ if(!o) return; Object.keys(o).forEach(k=>{ const r=o[k]; let base=rows[k].split(''); for(let i=0;i<r.length;i++) if(r[i]!=='.') base[i]=r[i]; rows[k]=base.join(''); }); };
  if(av.cape && CAPE_COL[av.cape]) for(let y=11;y<=19;y++){ const b=rows[y].split(''); [1,2,13,14].forEach(x => { if(b[x]==='.') b[x] = (x===1||x===14) ? 'O' : 'X'; }); rows[y]=b.join(''); }
  if(av.bot===2) over({17:"..OPPPPPPPPPPO..",18:"..OOOOOOOOOOOO.."});
  if(av.bot) for(let y=18;y<=20;y++) rows[y] = rows[y].replace(/P/g,'S');
  over(CH_TOP[av.top||0]); if(av.top===5) for(let y=18;y<=20;y++) rows[y] = rows[y].replace(/P/g,'S');
  over(CH_HAIR[av.hairS||0]); over(CH_FACE[av.face||0]); if(av.hat) over(CH_HAT[av.hat]); if(av.acc) over(CH_ACC[av.acc]); if(av.hand) over(CH_HAND[av.hand]);
  const skin=AV.skin[av.skin||0]||AV.skin[0], shirt=AV.shirt[av.shirt||0]||AV.shirt[0], K=AV.shirt[((av.shirt||0)+3)%AV.shirt.length];
  const pal = {O:'#3B220F', S:skin, C:shade(skin,-0.12), E:'#2B1A10', M:'#9A4A3A', H:AV.hairC[av.hairC||0]||AV.hairC[0], T:shirt, t:shade(shirt,-0.25), P:AV.pants[av.pants||0]||AV.pants[0], B:AV.shoe[av.shoe||0]||AV.shoe[0],
    Y:'#E2B85A', K, k:shade(K,-0.25), G:'#6DBF3F', g:'#3F7A2A', R:'#C0392B', U:'#2E6FB0', Z:'#A9783F', V:'#6FBF3F', W:'#F4F1EA', F:'#F28DB2', Q:'#9AA0A6', X:CAPE_COL[av.cape]||'#1F7A5C'};
  const c=document.createElement('canvas'); c.width=16; c.height=22; const g=c.getContext('2d');
  rows.forEach((r,y)=>{ for(let x=0;x<16;x++){ const ch=r[x]; if(ch==='.'||!pal[ch]) continue; g.fillStyle=pal[ch]; g.fillRect(x,y,1,1); } });
  // tiny highlight on shirt & hair
  SPR[key]=c; return c;
}
function isTeacher(av){ return !!(av && av.role==='teacher'); }
function drawAvatar(ctx, x, y, av, t, moving, dir, scale=1, noAura){
  if(isTeacher(av) && !noAura){ scale *= 1.35; const k0 = PX*scale; ctx.save();
    const gl = ctx.createRadialGradient(x, y-11*k0, 2, x, y-11*k0, 16*k0); gl.addColorStop(0,'rgba(255,226,120,.45)'); gl.addColorStop(1,'rgba(255,226,120,0)');
    ctx.fillStyle = gl; ctx.fillRect(x-16*k0, y-27*k0, 32*k0, 32*k0);
    ctx.fillStyle = 'rgba(242,179,61,.55)'; ctx.beginPath(); ctx.ellipse(x, y, 9*k0, 2.6*k0, 0, 0, 7); ctx.fill();
    for(let i=0;i<5;i++){ const a = t*1.6 + i*1.2566, r = 10*k0, sx = Math.round(x + Math.cos(a)*r), sy = Math.round(y - 11*k0 + Math.sin(a)*r*0.55), z = Math.max(2, Math.round(k0*0.7)) * (0.6+0.4*Math.abs(Math.sin(t*3+i)));
      ctx.fillStyle = i%2 ? '#FFF2B0' : '#F7C34A'; ctx.fillRect(sx-z, sy, z*2+1, 1+Math.round(z/2)); ctx.fillRect(sx, sy-z, 1+Math.round(z/2), z*2+1); }
    ctx.restore(); }
  const frame = moving ? [1,0,3,0][Math.floor(t*8)%4] : 0; const sp = avSprite(av, frame); const k = Math.max(1, Math.round(PX*scale));
  const bob = (moving && (frame===1||frame===3)) ? k : 0;
  ctx.save(); ctx.imageSmoothingEnabled=false; ctx.translate(Math.round(x), Math.round(y)); if(dir<0) ctx.scale(-1,1);
  ctx.fillStyle='rgba(30,20,10,.25)'; ctx.fillRect(-5*k,-1*k,10*k,2*k);
  ctx.drawImage(sp, -8*k, -22*k - bob, 16*k, 22*k); ctx.restore();
}
