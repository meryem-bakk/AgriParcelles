# Étape 2a – contour de la zone d'étude (plaine de la Basse Moulouya)
# Dépendances : pip install shapely pyproj global-land-mask numpy
import json, sqlite3, struct, numpy as np
from shapely.geometry import Polygon, Point, mapping, shape
from shapely.ops import transform
from pyproj import Transformer
from global_land_mask import globe
import os
REPO=os.path.abspath(os.path.join(os.path.dirname(__file__),'..','..'))
OUT=os.path.join(REPO,'geostat','data')
# contour approximatif : plaine de Zebra/Zaïo (ouest Moulouya) + plaine des Triffa (est)
# Basse Moulouya complète : Garet + Bou Areg (ouest, lagune de Marchica) + Zebra/Zaïo + Triffa (est)
V=[(-3.42,34.80),(-3.44,34.95),(-3.36,35.05),(-3.20,35.08),(-3.06,35.11),(-2.98,35.15),
   (-2.87,35.17),(-2.78,35.15),(-2.70,35.09),(-2.55,35.05),(-2.42,35.11),(-2.34,35.12),
   (-2.22,35.10),(-2.12,35.09),(-2.07,35.00),(-2.10,34.93),(-2.22,34.89),(-2.31,34.86),
   (-2.38,34.82),(-2.48,34.80),(-2.60,34.79),(-2.75,34.77),(-2.95,34.75),(-3.20,34.74)]
poly=Polygon(V)
reg=shape(json.load(open(os.path.join(REPO,'static','data','region_oriental.geojson'),encoding='utf-8'))['features'][0]['geometry'])
poly=poly.intersection(reg)
# retirer la mer avec un masque terre/mer (~1 km)
xs=np.arange(-3.46,-2.04,0.004); ys=np.arange(34.72,35.20,0.004)
from shapely.geometry import box
from shapely.ops import unary_union
sea=[box(x,y,x+0.004,y+0.004) for x in xs for y in ys if not globe.is_land(y+0.002,x+0.002)]
poly=poly.difference(unary_union(sea)).buffer(0)
if poly.geom_type=='MultiPolygon': poly=max(poly.geoms,key=lambda g:g.area)
poly=poly.simplify(0.002)
t=Transformer.from_crs(4326,32630,always_xy=True).transform
print('surface km2', round(transform(t,poly).area/1e6))
c=sqlite3.connect(os.path.join(REPO,'data','agriparcelles.sqlite'))
pts=[]
for num,cul,g in c.execute("select num_parcelle,culture,geom from parcelles order by num_parcelle"):
    e='<' if g[1]==1 else '>'; a,b,cc,d=struct.unpack(e+'4d',g[6:38]); p=Point((a+cc)/2,(b+d)/2)
    pts.append((num,cul,p)); 
    if not poly.contains(p): print('HORS ZONE',num)
json.dump({"type":"FeatureCollection","name":"zone_basse_moulouya","crs_note":"EPSG:4326",
 "features":[{"type":"Feature","properties":{"nom":"Plaine de la Basse Moulouya (Garet, Bou Areg, Zebra, Triffa)","source":"Contour approximatif tracé à main levée, découpé par la région Oriental et le trait de côte"},"geometry":mapping(poly)}]},open(os.path.join(OUT,'zone_basse_moulouya.geojson'),'w',encoding='utf-8'))
json.dump([{"num":n,"culture":cu,"lat":p.y,"lon":p.x} for n,cu,p in pts],open(os.path.join(OUT,'p15.json'),'w',encoding='utf-8'))
print(poly.bounds)
