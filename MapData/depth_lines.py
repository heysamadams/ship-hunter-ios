"""Depth lines from the 10 m seabed grid. One block at a time; blocks share an edge pixel, so lines meet exactly."""
import sys,json,os,numpy as np,rasterio,multiprocessing as mp
from rasterio.windows import Window
from scipy.ndimage import gaussian_filter
from contourpy import contour_generator
from shapely.geometry import LineString
from pyproj import Transformer
SRC=sys.argv[1]; OUT=sys.argv[2]; BOX=[float(v) for v in sys.argv[3:7]] if len(sys.argv)>6 else None
CORE,M=2048,48
# (levels, smoothing in pixels, simplify in metres, shortest closed ring in metres)
SETS=[((5,10,20,30),1.6,1.0,350),((50,100),2.4,1.6,600),((150,200,300,400),4,3,1200)]
T=Transformer.from_crs(3005,4326,always_xy=True)
def block(a):
    r0,c0=a
    with rasterio.open(SRC) as d:
        z=d.read(1,window=Window(c0-M,r0-M,CORE+2*M+1,CORE+2*M+1),boundless=True,fill_value=-9999).astype(np.float32); tf=d.transform
    ok=z>-9000
    if not ok[M:-M,M:-M].any(): return a,[]
    if z[ok].min()>-5: return a,[]
    z=np.minimum(z,6); out=[]
    allok=ok.all()
    x=tf.c+(c0+np.arange(CORE+1)+.5)*tf.a; y=tf.f+(r0+np.arange(CORE+1)+.5)*tf.e
    for levels,sig,tol,ring in SETS:
        if z[ok].min()>-levels[0]: continue
        if allok: s=gaussian_filter(z,sig,truncate=3)
        else:
            w=gaussian_filter(ok.astype(np.float32),sig,truncate=3); s=gaussian_filter(np.where(ok,z,0),sig,truncate=3)/np.maximum(w,1e-3); s=np.where(ok,s,np.nan)
        s=s[M:-M,M:-M]; g=contour_generator(x,y,np.ma.masked_invalid(s),corner_mask=True)
        for lev in levels:
            for l in g.lines(-lev+1e-4):
                L=LineString(l) if len(l)>1 else None
                if L is None: continue
                if L.is_ring and L.length<ring: continue
                if not L.is_ring and L.length<60: 
                    pass
                L=L.simplify(tol,preserve_topology=False); c=np.asarray(L.coords)
                if len(c)<2: continue
                lon,lat=T.transform(c[:,0],c[:,1]); out.append((lev,np.round(np.c_[lon,lat],6).tolist()))
    return a,out
if __name__=='__main__':
    with rasterio.open(SRC) as d:
        W,H=d.width,d.height
        if BOX:
            t=Transformer.from_crs(4326,3005,always_xy=True); xs,ys=t.transform([BOX[0],BOX[2],BOX[0],BOX[2]],[BOX[1],BOX[1],BOX[3],BOX[3]])
            r,c=rasterio.transform.rowcol(d.transform,[min(xs),max(xs)],[max(ys),min(ys)]); r=[int(v) for v in r]; c=[int(v) for v in c]
        else: r,c=[0,H],[0,W]
    jobs=[(i,j) for i in range(max(0,r[0])//CORE*CORE,min(H,r[1]),CORE) for j in range(max(0,c[0])//CORE*CORE,min(W,c[1]),CORE)]
    print(len(jobs),'blocks',flush=True); n=k=0
    with mp.Pool(int(os.environ.get('P','4'))) as p, open(OUT,'w') as f:
        for a,o in p.imap_unordered(block,jobs,chunksize=1):
            k+=1
            for lev,c in o: f.write(json.dumps({'type':'Feature','properties':{'lev':lev},'geometry':{'type':'LineString','coordinates':c}},separators=(',',':'))+'\n'); n+=1
            if k%100==0: print(k,n,flush=True)
    print('done',n,flush=True)
