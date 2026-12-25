"""Deep-sea lines (500 m and deeper) from the joined, softened grid, so survey joins far offshore don't show."""
import numpy as np,json,rasterio
from contourpy import contour_generator; from scipy.ndimage import gaussian_filter,distance_transform_edt; from shapely.geometry import LineString; from pyproj import Transformer
from rasterio.enums import Resampling
S=4; out=None
for n in ('base11.tif','ak11.tif','us11.tif','main11.tif'):
    with rasterio.open('/tmp/terr/'+n) as d: tn=d.transform; g=d.read(1,out_shape=(d.height//S,d.width//S),resampling=Resampling.average).astype(np.float32)
    if out is None: out=g; t=tn; continue
    r,c=round((t.f-tn.f)/t.a/S),round((tn.c-t.c)/t.a/S); f=np.full(out.shape,-9999,np.float32); f[r:r+g.shape[0],c:c+g.shape[1]]=g; g=f
    ok=g>-9000; k=np.clip(distance_transform_edt(ok)/25,0,1)*ok; out=(out*(1-k)+np.where(ok,g,0)*k).astype(np.float32)
z=gaussian_filter(np.minimum(out,0),3); print(z.shape,z.min())
T=Transformer.from_crs(3857,4326,always_xy=True); g=contour_generator(t.c+(np.arange(z.shape[1])+.5)*S*t.a,t.f+(np.arange(z.shape[0])+.5)*S*t.e,z); n=0
with open('/tmp/lines/deep.geojsonl','w') as f:
    for lev in (500,1000,1500,2000,2500,3000):
        for l in g.lines(-lev):
            L=LineString(l)
            if L.length<(20000 if L.is_ring else 4000): continue
            c=np.asarray(L.simplify(60).coords); lon,lat=T.transform(c[:,0],c[:,1]); n+=1
            f.write(json.dumps({'type':'Feature','properties':{'lev':lev},'geometry':{'type':'LineString','coordinates':np.round(np.c_[lon,lat],5).tolist()}},separators=(',',':'))+'\n')
print(n)
