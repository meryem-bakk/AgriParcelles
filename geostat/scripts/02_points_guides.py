# Étape 2b – 85 points-guides sur une grille régulière (UTM 30N, EPSG:32630)
import json, numpy as np
import os
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','data')
from shapely.geometry import shape, Point, mapping
from shapely import transform as stf
from pyproj import Transformer
f=Transformer.from_crs(4326,32630,always_xy=True); b=Transformer.from_crs(32630,4326,always_xy=True)
z=shape(json.load(open(os.path.join(OUT,'zone_basse_moulouya.geojson'),encoding='utf-8'))['features'][0]['geometry'])
zu=stf(z,lambda c:np.column_stack(f.transform(c[:,0],c[:,1])))
inner=zu.buffer(-700)   # marge de 700 m au bord (côte, piémont)
P=json.load(open(os.path.join(OUT,'p15.json'),encoding='utf-8'))
E15=np.array([f.transform(q['lon'],q['lat']) for q in P])
minx,miny,maxx,maxy=inner.bounds
best=None
for s in np.arange(3000,4200,10):
  for ox in (0,s/4,s/2,3*s/4):
    for oy in (0,s/4,s/2,3*s/4):
      G=[(x,y) for x in np.arange(minx+ox,maxx,s) for y in np.arange(miny+oy,maxy,s) if inner.contains(Point(x,y))]
      G=[g for g in G if np.min(np.hypot(E15[:,0]-g[0],E15[:,1]-g[1]))>0.6*s]
      if len(G)==85 and (best is None or s>best[0]): best=(s,G)
s,G=best; G=np.array(G)
A=np.vstack([E15,G]); D=np.hypot(A[:,None,0]-A[None,:,0],A[:,None,1]-A[None,:,1]); np.fill_diagonal(D,np.inf)
print(f'espacement {s:.0f} m ; 100 points ; plus proche voisin min {D.min(1).min():.0f} m, moyen {D.min(1).mean():.0f} m, max {D.min(1).max():.0f} m')
feats=[]
for i,(x,y) in enumerate(sorted(G.tolist(),key=lambda g:(-round(g[1]/s),g[0])),start=16):
  lon,lat=b.transform(x,y)
  feats.append({"type":"Feature","properties":{"guide":f"Z8-P{i:02d}","x_utm30n":round(x,1),"y_utm30n":round(y,1)},"geometry":{"type":"Point","coordinates":[round(lon,6),round(lat,6)]}})
json.dump({"type":"FeatureCollection","name":"points_guides_85","note":"Coordonnées en EPSG:4326 ; x/y en UTM 30N (EPSG:32630)","features":feats},open(os.path.join(OUT,'points_guides_85.geojson'),'w',encoding='utf-8'),ensure_ascii=False)
import csv
with open(os.path.join(OUT,'points_guides_85.csv'),'w',newline='',encoding='utf-8') as fh:
  w=csv.writer(fh); w.writerow(['guide','lat','lon','x_utm30n','y_utm30n'])
  for ft in feats: w.writerow([ft['properties']['guide'],ft['geometry']['coordinates'][1],ft['geometry']['coordinates'][0],ft['properties']['x_utm30n'],ft['properties']['y_utm30n']])
