import sqlite3,os,subprocess,sys
CR={'sea':'Contains information licensed under the <a href="https://open.canada.ca/en/open-government-licence-canada">Open Government Licence – Canada</a> (Natural Resources Canada, Canadian Hydrographic Service), <a href="https://www.ncei.noaa.gov/">NOAA NCEI</a>','land':'Mountains: <a href="https://github.com/tilezen/joerd/blob/master/docs/attribution.md">Terrain Tiles</a> (Natural Resources Canada, USGS, NOAA)'}
for k in ('sea','land'):
    o=f'/tmp/out/{k}.mbtiles'
    if os.path.exists(o): os.remove(o)
    c=sqlite3.connect(o); c.executescript('create table metadata(name text,value text);create table tiles(zoom_level int,tile_column int,tile_row int,tile_data blob);create unique index i on tiles(zoom_level,tile_column,tile_row);')
    for a,lo,hi in (('wide',3,6),('bc',7,10)):
        c.execute('attach ? as s',(f'/tmp/out/{a}_{k}.mbtiles',)); c.execute('insert into tiles select * from s.tiles where zoom_level between ? and ?',(lo,hi)); c.commit(); c.execute('detach s')
    c.executemany('insert into metadata values(?,?)',[('name',k),('format','jpg' if k=='sea' else 'webp'),('minzoom','3'),('maxzoom','10'),('type','baselayer'),('attribution',CR[k])]); c.commit(); c.close()
    print(subprocess.run(['/tmp/pm/pmtiles','convert',o,f'/tmp/out/{k}.pmtiles'],capture_output=True,text=True).stderr[-120:]); os.remove(o)
