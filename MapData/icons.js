// Buoys, lights, marinas and anchors, drawn by us in the style of today's symbols. One sheet at 1x and one at 2x.
const sharp=require('sharp'),fs=require('fs');
const C={red:'#D8232A',green:'#12A150',yellow:'#F2B200',white:'#FFFFFF',black:'#222222',orange:'#F07A1A',grey:'#9AA3AB'};
const S=30, ink='#2A2F36', purple='#A03CB8';
const wrap=b=>`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${S} ${S}" width="${S}" height="${S}">${b}</svg>`;
const foot='<circle cx="15" cy="24" r="2" fill="#fff" stroke="#2A2F36" stroke-width="1.3"/><path d="M8.5 24H13M17 24h4.5" stroke="#2A2F36" stroke-width="1.3"/>';
const bands=(shape,cols)=>{ // horizontal bands clipped to the shape
  const id='c'+Math.random().toString(36).slice(2,8), n=cols.length, h=18/n;
  return `<clipPath id="${id}"><path d="${shape}"/></clipPath><g clip-path="url(#${id})">${cols.map((c,i)=>`<rect x="0" y="${5+i*h}" width="30" height="${h+.2}" fill="${C[c]||C.grey}"/>`).join('')}</g><path d="${shape}" fill="none" stroke="${ink}" stroke-width="1.3" stroke-linejoin="round"/>`; };
const SH={pillar:'M10 22.5L13.6 11V6h2.8v5L20 22.5Z',can:'M9.5 22.5V11h11v11.5Z',conical:'M8.5 22.5C9 16 12 11 15 8.5C18 11 21 16 21.5 22.5Z',spherical:'M8.6 22.5A7 7 0 1 1 21.4 22.5Z',spar:'M13.2 22.5V6h3.6v16.5Z',super:'M6.5 22.5L8.5 17H13l1-8h2l1 8h4.5l2 5.5Z'};
const icons={}; const combos=JSON.parse(fs.readFileSync(process.argv[2]));   // [["pillar","red"],["pillar","red;white"],...]
for(const [s,c] of combos) icons['buoy-'+s+'-'+c.replace(/;/g,'_')]=wrap(bands(SH[s]||SH.pillar,c.split(';'))+foot);
icons['beacon']=wrap(`<path d="M11.5 23L13.3 9.5h3.4L18.5 23Z" fill="#fff" fill-opacity=".9" stroke="${ink}" stroke-width="1.3" stroke-linejoin="round"/><path d="M12.8 9.5V6h4.4v3.5Z" fill="#fff" stroke="${ink}" stroke-width="1.3"/>`+foot);
for(const c of ['red','green']) icons['beacon-'+c]=wrap(`<path d="M11.5 23L13.3 9.5h3.4L18.5 23Z" fill="${C[c]}" stroke="${ink}" stroke-width="1.3" stroke-linejoin="round"/><path d="M12.8 9.5V6h4.4v3.5Z" fill="${C[c]}" stroke="${ink}" stroke-width="1.3"/>`+foot);
const star=(R,r)=>Array.from({length:10},(_,i)=>{const a=-Math.PI/2+i*Math.PI/5,q=i%2?r:R;return (15+q*Math.cos(a)).toFixed(2)+' '+(15+q*Math.sin(a)).toFixed(2)}).join('L');
icons['light']=wrap(`<path d="M${star(5,2)}Z" fill="${ink}"/><circle cx="15" cy="15" r="1" fill="#fff"/>`);
icons['light-major']=wrap(`<path d="M${star(8,3.2)}Z" fill="${ink}"/><circle cx="15" cy="15" r="1.7" fill="#fff"/>`);
for(const [n,c] of [['red','#F0262B'],['green','#10B45A'],['white','#FFC400'],['yellow','#FFC400']]) icons['flare-'+n]=wrap(`<path d="M15 15C18 15.4 22.6 17.6 25.4 20.6A2.7 2.7 0 0 1 21.6 24.6C18.6 22 15.6 17.6 15 15Z" fill="${c}"/>`);
icons['marina']=wrap(`<circle cx="15" cy="15" r="8.2" fill="#fff" fill-opacity=".85" stroke="${purple}" stroke-width="1.8"/><path d="M14.4 9.2V18H9.8C11.9 15.8 13.6 12.8 14.4 9.2ZM15.8 9.8C18 12 19.6 15 20 18H15.8ZM9.6 19.2H20.6C20 20.6 18.6 21.2 17 21.2H12.6C11 21.2 10 20.4 9.6 19.2Z" fill="${purple}"/>`);
icons['anchor']=wrap(`<g fill="none" stroke="${purple}" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><circle cx="15" cy="7.8" r="2"/><path d="M15 9.8V22.6M11.2 12.6h7.6M7.6 16.6C8.2 20.6 11 22.6 15 22.6S21.8 20.6 22.4 16.6M6.4 18.6L7.6 16.4l2 1.6M23.6 18.6L22.4 16.4l-2 1.6"/></g>`);
icons['lane-arrow']=wrap(`<path d="M15 3L20 9.5H17.2V26H12.8V9.5H10Z" fill="none" stroke="#B45CFF" stroke-width="1.6" stroke-linejoin="round"/>`);
icons['wreck']=wrap(`<path d="M8 15h14M11 12v6M15 10.5v9M19 12v6" stroke="${ink}" stroke-width="1.5" stroke-linecap="round"/>`);
icons['rock']=wrap(`<path d="M15 10.5v9M10.5 15h9" stroke="${ink}" stroke-width="1.6" stroke-linecap="round"/>`);
// Six dashes around the spot: 2π·8 / 6 = 8.38 each with its gap.
icons['waypoint']=wrap(`<circle cx="15" cy="15" r="8" fill="none" stroke="${C.green}" stroke-width="2.4" stroke-dasharray="5.2 3.18"/>`);
// The dark ones again in a light ink, for the night map (the layers lightsNight and hazardsNight).
for(const n of ['light','light-major','wreck','rock']) icons[n+'-night']=icons[n].replaceAll('#fff','#1B2836').replaceAll(ink,'#D5DCE4');
// The yellow buoys of the shipping lanes are drawn larger than their size here (chart-style.json), so they get twice the pixels to stay sharp.
const fine=n=>/^buoy-[a-z]+-yellow$/.test(n)?2:1;
(async()=>{ const names=Object.keys(icons),out=process.argv[3],wide=8;
 for(const r of [1,2]){ const comp=[],j={}; let x=0,y=0,row=0;
  for(const f of [1,2]) { const T=S*r*f+2; for(const n of names.filter(n=>fine(n)===f)){ if(x+T>wide*(S*r+2)){ x=0; y+=row; row=0; }
    comp.push({input:await sharp(Buffer.from(icons[n]),{density:72*r*f}).resize(S*r*f,S*r*f).png().toBuffer(),left:x,top:y}); j[n]={x,y,width:S*r*f,height:S*r*f,pixelRatio:r*f}; x+=T; row=Math.max(row,T); }
   x=0; y+=row; row=0; }
  await sharp({create:{width:wide*(S*r+2),height:y,channels:4,background:{r:0,g:0,b:0,alpha:0}}}).composite(comp).png().toFile(out+(r>1?`@${r}x`:'')+'.png'); fs.writeFileSync(out+(r>1?`@${r}x`:'')+'.json',JSON.stringify(j)); }
 console.log(names.length,'icons'); })();
