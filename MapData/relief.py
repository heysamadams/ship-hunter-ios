"""Sea and land shading in today's look, cut into 512 px tiles.
Input grids share one web-mercator grid at zoom 11 (terrarium everywhere, better surveys on top)."""
import numpy as np,rasterio,sys,os,io,sqlite3,math,multiprocessing as mp,time
from rasterio.windows import Window
from scipy.ndimage import gaussian_filter,distance_transform_edt
from PIL import Image
D='/tmp/terr/'; R=20037508.342789244
SEA=np.array([[-4000,146,184,231],[-2500,154,191,235],[-1500,157,193,233],[-700,167,200,231],[-400,176,204,234],[-200,183,210,237],[-100,191,216,240],[-50,199,220,240],[-20,204,223,240],[0,206,225,241]],float)
LAND=np.array([[0,241,237,225],[60,237,236,224],[250,232,234,222],[800,228,231,219],[1800,232,234,226],[2500,240,241,238]],float)
def ramp(t,z): return np.stack([np.interp(z,t[:,0],t[:,i]) for i in (1,2,3)],-1).astype(np.float32)
def shade(z,res,ex,s=0.7):
    """Soft light from the north-west plus a bit from west and north. 0 = flat."""
    z=gaussian_filter(z,s); gy,gx=np.gradient(z,res); gx*=ex; gy*=ex; n=np.sqrt(1+gx*gx+gy*gy); out=0
    for az,wt in ((315,.6),(270,.2),(360,.2)):
        a=math.radians(az); lx,ly=math.sin(a),math.cos(a); sl,cl=math.sin(math.radians(45)),math.cos(math.radians(45))
        out=out+wt*((-gx*lx+gy*ly)*cl+sl)/n
    return out-math.sin(math.radians(45))
def grid(name,w):
    """w is counted from the top left of the world; every grid has the same pixels, only another corner."""
    x,y,sx,sy=w
    with rasterio.open(D+name) as d: t=d.transform; return d.read(1,window=Window(x-round((t.c+R)/t.a),y-round((R-t.f)/t.a),sx,sy),boundless=True,fill_value=-9999).astype(np.float32)
def blend(w,names):
    out=grid(names[0],w); out[out<-9000]=0
    for nm in names[1:]:
        g=grid(nm,w); ok=g>-9000
        if not ok.any(): continue
        if ok.all(): out=g; continue
        d=distance_transform_edt(ok[::4,::4]).astype(np.float32)*4; d=np.kron(d,np.ones((4,4),np.float32))[:g.shape[0],:g.shape[1]]
        k=np.clip(gaussian_filter(d,4)/60,0,1); k=np.where((out>0)|(g>-150),1,k)*ok
        out=out*(1-k)+np.where(ok,g,0)*k
    return out
def paint(z,res):
    """-> sea RGB, land RGBA"""
    land=z>0
    sz=np.where(land,0,z); sh=shade(sz,res,3.0,1.0); f=np.clip(sh*np.where(sh>0,.20,.26)+1,.86,1.05)
    sea=np.clip(ramp(SEA,sz)*f[...,None],0,255).astype(np.uint8)
    lz=np.where(land,z,0); sh=shade(lz,res,1.0,.6); f=np.clip(sh*np.where(sh>0,.13,.17)+1,.84,1.06)
    col=ramp(LAND,lz)*f[...,None]
    # Tidal flats and low shores (up to about 5 m above chart datum) belong to the sea or to the plain land colour
    a=np.clip((gaussian_filter(lz,.8)-5)/9,0,1)*255
    return sea,np.dstack([np.clip(col,0,255),a]).astype(np.uint8)
TILES={'bc':(['base11.tif','ak11.tif','us11.tif','main11.tif'],11,7),'wide':(['wide7.tif'],7,3)}
def job(a):
    kind,tx,ty=a; names,z0,zmin=TILES[kind]; S=512*(2 if kind=='wide' else 4); M=128
    # tx,ty: block index at the finest level; S must hold a whole tile of a coarser level so blocks can be shrunk on their own
    with rasterio.open(D+names[0]) as d: W,H,t=d.width,d.height,d.transform; ox,oy=round((t.c+R)/t.a),round((R-t.f)/t.a)
    c0,r0=tx*S,ty*S
    z=blend((c0-M,r0-M,S+2*M,S+2*M),names); lat=math.degrees(math.atan(math.sinh(math.pi*(1-2*(ty*S+S/2)/(256*2**z0)))))
    sea,land=paint(z,t.a*math.cos(math.radians(lat))); sea=Image.fromarray(sea[M:-M,M:-M]); land=Image.fromarray(land[M:-M,M:-M],'RGBA')
    return kind,tx,ty,S,sea,land
def enc(im,sea):
    b=io.BytesIO()
    if sea: im.save(b,'JPEG',quality=82,subsampling=0)
    else:
        if im.getchannel('A').getextrema()[1]==0: return None
        im.save(b,'WEBP',quality=62,alpha_quality=80,method=4)
    return b.getvalue()
def cut(a):
    kind,tx,ty,S,sea,land=job(a); z0=TILES[kind][1]-1; out=[]; z=z0; s=S; x,y=tx*(S//512),ty*(S//512); n=S//512
    while n>=1:
        for j in range(n):
            for i in range(n):
                box=(i*512,j*512,i*512+512,j*512+512); out.append((z,x+i,y+j,enc(sea.crop(box),True),enc(land.crop(box),False)))
        n//=2; z-=1; x//=2; y//=2
        if n>=1: sea=sea.resize((n*512,n*512),Image.LANCZOS); land=land.resize((n*512,n*512),Image.BOX)
    return kind,tx,ty,out,np.asarray(sea),np.asarray(land)
def main():
    """python relief.py <kind> <out-prefix>: writes <prefix>_sea.mbtiles and <prefix>_land.mbtiles"""
    kind,pre=sys.argv[1:3]; names,z0,zmin=TILES[kind]; S=512*(2 if kind=='wide' else 4)
    with rasterio.open(D+names[0]) as d: W,H,t=d.width,d.height,d.transform; ox,oy=round((t.c+R)/t.a),round((R-t.f)/t.a)
    jobs=[(kind,x,y) for y in range(oy//S,(oy+H-1)//S+1) for x in range(ox//S,(ox+W-1)//S+1)]; print(len(jobs),'blocks',flush=True)
    dbs={}
    for n,fmt in (('sea','jpg'),('land','webp')):
        f=f'{pre}_{n}.mbtiles'
        if os.path.exists(f): os.remove(f)
        c=dbs[n]=sqlite3.connect(f); c.executescript('create table metadata(name text,value text);create table tiles(zoom_level int,tile_column int,tile_row int,tile_data blob);create unique index i on tiles(zoom_level,tile_column,tile_row);')
        c.executemany('insert into metadata values(?,?)',[('name',n),('format',fmt),('minzoom',str(zmin)),('maxzoom',str(z0-1)),('type','baselayer')])
    def put(z,x,y,s,l):
        for n,b in (('sea',s),('land',l)):
            if b: dbs[n].execute('insert or replace into tiles values(?,?,?,?)',(z,x,2**z-1-y,b))
    last={}; k=0
    with mp.Pool(int(os.environ.get('P','4'))) as p:
        for kd,tx,ty,out,sea,land in p.imap_unordered(cut,jobs):
            for o in out:
                if o[0]>=zmin: put(*o)
            last[tx,ty]=(sea,land); k+=1
            if k%10==0: print(k,flush=True)
    # coarser levels: each block is now one 512 tile; keep halving in groups of four
    z=z0-1-int(math.log2(S//512)); cur=last
    while z>zmin:
        nxt={}
        for (x,y) in {(x//2,y//2) for x,y in cur}:
            s=np.full((1024,1024,3),SEA[-1][1:],np.uint8); l=np.zeros((1024,1024,4),np.uint8)
            for j in (0,1):
                for i in (0,1):
                    q=cur.get((2*x+i,2*y+j))
                    if q: s[j*512:j*512+512,i*512:i*512+512]=q[0]; l[j*512:j*512+512,i*512:i*512+512]=q[1]
            si=Image.fromarray(s).resize((512,512),Image.LANCZOS); li=Image.fromarray(l,'RGBA').resize((512,512),Image.BOX); nxt[x,y]=(np.asarray(si),np.asarray(li)); put(z-1,x,y,enc(si,True),enc(li,False))
        cur=nxt; z-=1
    for n,c in dbs.items(): c.commit(); print(n,c.execute('select zoom_level,count(*),sum(length(tile_data)) from tiles group by 1').fetchall()); c.close()
if __name__=='__main__': main()
