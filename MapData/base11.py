"""Terrain tiles leave holes far offshore at zoom 11 and stop at the edge of the box: fill both from the coarse grid."""
import rasterio,numpy as np
from rasterio.windows import Window
from rasterio.transform import from_origin
from scipy.ndimage import map_coordinates
D='/tmp/terr/'; R=20037508.342789244; B=2048
a=rasterio.open(D+'z11.tif'); w=rasterio.open(D+'wide7.tif'); wide=w.read(1).astype(np.float32); p=a.transform.a
gx,gy=round((a.transform.c+R)/p),round((R-a.transform.f)/p); wx,wy=round((w.transform.c+R)/p),round((R-w.transform.f)/p)
x0,y0=gx//B*B,gy//B*B; W=-(-(gx+a.width)//B)*B-x0; H=-(-(gy+a.height)//B)*B-y0; print(W,H)
with rasterio.open(D+'base11.tif','w',driver='GTiff',width=W,height=H,count=1,dtype='int16',crs='EPSG:3857',transform=from_origin(x0*p-R,R-y0*p,p,p),tiled=True,compress='deflate',zlevel=1,predictor=2) as o:
    n=0
    for r in range(0,H,1024):
        yy=((y0+r+np.arange(1024)+.5)-wy)/16-.5; xx=((x0+np.arange(W)+.5)-wx)/16-.5
        i=np.floor(yy).astype(int); fy=(yy-i)[:,None]; j=np.floor(xx).astype(int); fx=(xx-j)[None]
        c=(wide[i][:,j]*(1-fx)+wide[i][:,j+1]*fx)*(1-fy)+(wide[i+1][:,j]*(1-fx)+wide[i+1][:,j+1]*fx)*fy
        z=a.read(1,window=Window(x0-gx,y0+r-gy,W,1024),boundless=True,fill_value=-32000).astype(np.float32)
        bad=(z<-30000)|((z==0)&(c<-15)); n+=int(((z==0)&(c<-15)).sum()); o.write(np.round(np.where(bad,c,z)).astype(np.int16),1,window=Window(0,r,W,1024))
    print('holes filled',n)
