"""Water shallower than 50 m and than 20 m, as areas for the depth shading. Same seabed grid and smoothing as depth_lines.py,
so the edges follow the 20 m and 50 m lines.   python3 -I depth_areas.py /tmp/dem/all.vrt /tmp/lines/areas.geojsonl"""
import sys,json,os,time,numpy as np,rasterio,shapely,multiprocessing as mp
from rasterio.windows import Window
from scipy.ndimage import gaussian_filter
from contourpy import contour_generator,FillType
from pyproj import Transformer
SRC,OUT=sys.argv[1:3]
CORE,M=2048,48
# depth: (smoothing in pixels, simplify in metres, smallest shoal in m2, shortest edge of a deeper hole in metres: the rings depth_lines.py leaves out)
SETS={50:(2.4,1.6,5000,600),20:(1.6,1.0,1500,350)}
T=Transformer.from_crs(3005,4326,always_xy=True)
def block(a):
    r0,c0=a
    with rasterio.open(SRC) as d:
        z=d.read(1,window=Window(c0-M,r0-M,CORE+2*M+1,CORE+2*M+1),boundless=True,fill_value=-9999).astype(np.float32); tf=d.transform
    ok=z>-9000; out={}
    if not ok[M:-M,M:-M].any(): return out
    # Dry land counts as shallow (the map draws the land on top), except where a whole block is land
    if z[ok].min()>0: return out
    z=np.minimum(z,6); x=tf.c+(c0+np.arange(CORE+1)+.5)*tf.a; y=tf.f+(r0+np.arange(CORE+1)+.5)*tf.e
    for lev,(sig,*_) in SETS.items():
        if z[ok].max()<-lev: continue
        w=gaussian_filter(ok.astype(np.float32),sig,truncate=3); s=gaussian_filter(np.where(ok,z,0),sig,truncate=3)/np.maximum(w,1e-3)
        s=np.where(ok,s,np.nan)[M:-M,M:-M]; g=contour_generator(x,y,np.ma.masked_invalid(s),corner_mask=True,fill_type=FillType.OuterOffset)
        P=[]
        for p,o in zip(*g.filled(-lev+1e-4,1e9)):
            r=[p[o[i]:o[i+1]] for i in range(len(o)-1)]; P.append(shapely.Polygon(r[0],[q for q in r[1:] if len(q)>3]))
        if P: out[lev]=shapely.make_valid(shapely.set_precision(np.array(P),.01))
    return out
def join(gs):
    """The blocks share their edges, so join them into whole areas: a see-through colour would show every seam."""
    return shapely.get_parts(shapely.union_all(np.concatenate(gs),grid_size=.01))
def finish(a):
    lev,g=a; sig,tol,small,hole=SETS[lev]; out=[]
    if g.area<small: return out
    g=shapely.Polygon(g.exterior,[h for h in g.interiors if h.length>=hole]).simplify(tol)
    for p in shapely.get_parts(g if g.is_valid else shapely.make_valid(g)):
        if p.geom_type!='Polygon' or p.area<small: continue
        q=shapely.transform(p,lambda c:np.round(np.c_[T.transform(c[:,0],c[:,1])],6))
        out.append(json.dumps({'type':'Feature','properties':{'lev':lev,'km2':round(p.area/1e6,3)},'geometry':shapely.geometry.mapping(q)},separators=(',',':')))
    return out
if __name__=='__main__':
    with rasterio.open(SRC) as d: W,H=d.width,d.height
    jobs=[(i,j) for i in range(0,H,CORE) for j in range(0,W,CORE)]; print(len(jobs),'blocks',flush=True); t=time.time(); got={l:[] for l in SETS}
    with mp.Pool(int(os.environ.get('P','4'))) as p, open(OUT,'w') as f:
        for o in p.imap_unordered(block,jobs):
            for l,g in o.items(): got[l].append(g)
        print('cut',round(time.time()-t),flush=True)
        for lev,u in zip(got,p.imap(join,got.values())):
            n=0
            print(lev,'joined',len(u),round(time.time()-t),flush=True)
            for o in p.imap_unordered(finish,[(lev,g) for g in u if g.geom_type=='Polygon'],chunksize=50):
                for l in o: f.write(l+'\n'); n+=1
            print(lev,n,'areas',round(time.time()-t),flush=True)
