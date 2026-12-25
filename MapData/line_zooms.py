import sys,json,math
MZ={5:12,10:11,20:10,30:12,50:9,100:8,150:11,200:7,300:10,400:11,500:5,1000:5,1500:8,2000:5,2500:8,3000:5}
for f in sys.argv[1:]:
    deep='deep' in f
    for l in open(f):
        d=json.loads(l); lev=d['properties']['lev']; c=d['geometry']['coordinates']; z=MZ[lev]
        k=math.cos(math.radians(c[0][1])); L=sum(math.hypot((a[0]-b[0])*k,a[1]-b[1]) for a,b in zip(c,c[1:]))*111.3
        if c[0]==c[-1]: z=max(z, 13 if L<.8 else 12 if L<1.6 else 11 if L<3.5 else 10 if L<8 else 9 if L<16 else 8 if L<150 else 0)
        elif L<.15: z=max(z,11)
        z=min(z,12); d['properties']['mz']=z
        sys.stdout.write(json.dumps(d,separators=(',',':'))+'\n')
