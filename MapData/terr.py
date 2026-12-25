import sys,math,subprocess,concurrent.futures as cf,io,urllib.request,numpy as np,time
from PIL import Image
import rasterio
from rasterio.transform import from_origin
z=int(sys.argv[1]); w,s,e,n=map(float,sys.argv[2:6]); out=sys.argv[6]
N=2**z; X=lambda lon:(lon+180)/360*N; Y=lambda lat:(1-math.asinh(math.tan(math.radians(lat)))/math.pi)/2*N
x0,x1,y0,y1=int(X(w)),int(X(e)),int(Y(n)),int(Y(s)); W,H=(x1-x0+1)*256,(y1-y0+1)*256; print(W,H,(x1-x0+1)*(y1-y0+1),flush=True)
import requests
S=requests.Session(); S.mount('https://',requests.adapters.HTTPAdapter(pool_maxsize=24,max_retries=5))
def get(t):
    x,y=t
    for k in range(6):
        try:
            r=S.get(f'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png',timeout=40)
            if r.status_code==200: a=np.asarray(Image.open(io.BytesIO(r.content)).convert('RGB')).astype(np.float32); return x,y,np.round((a[...,0]*256+a[...,1]+a[...,2]/256-32768)).astype(np.int16)
        except Exception as ex: time.sleep(1+k)
    print('missing',x,y,flush=True); return x,y,np.full((256,256),-32000,np.int16)
A=np.zeros((H,W),np.int16)
with cf.ThreadPoolExecutor(20) as ex:
    for x,y,a in ex.map(get,[(x,y) for y in range(y0,y1+1) for x in range(x0,x1+1)]): A[(y-y0)*256:(y-y0+1)*256,(x-x0)*256:(x-x0+1)*256]=a
R=20037508.342789244; r=2*R/N/256
with rasterio.open(out,'w',driver='GTiff',width=W,height=H,count=1,dtype='int16',crs='EPSG:3857',transform=from_origin(x0*256*r-R,R-y0*256*r,r,r),nodata=-32000,tiled=True,compress='deflate',zlevel=1,predictor=2) as d: d.write(A,1)
print('done',out,A.min(),A.max())
