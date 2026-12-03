# AgriParcelles

Application web de gestion de parcelles agricoles et de suivi de la végétation, étendue par une analyse géostatistique des températures.

Projet réalisé à l'**IAV Hassan II** (filière Data Science Agricole, DSIA), année 2026-2027, par **EL BAKKOURI Meryem** et **CHOUKRI Meriem** — Groupe 5, zone **Z8 : Basse Moulouya** (Berkane, Oriental).

- **Projet Web-Mapping** : digitalisation des parcelles, suivi NDVI Sentinel-2 (branche `main`).
- **Projet de géostatistique** (extension, Pr. Ajerame) : krigeage des températures de surface MODIS d'octobre 2026 sur 100 parcelles et visualisation des cartes dans l'application (branche `geostat`).

## Fonctionnalités

| | Fonctionnalité |
|---|---|
| F1 | Carte plein écran, fonds Terrain (OpenTopoMap, Esri) et Satellite, échelle, coordonnées du curseur |
| F2 | Affichage des parcelles enregistrées et de leurs attributs |
| F3 | Navigation, boutons « Vue Maroc » et « Vue région » |
| F4 | Positionnement par coordonnées WGS 84 |
| F5 | Digitalisation d'une parcelle (Leaflet-Geoman), calcul de la superficie par le serveur, modification et suppression |
| F6 | NDVI moyen Sentinel-2 d'une parcelle sur une période (Google Earth Engine), carte NDVI et cycle de la campagne |
| Bonus | Couche WMS des parcelles par culture servie par MapServer (MS4W) |
| **F7** | **Visualisation des résultats géostatistiques** : carte des températures estimées et carte de l'écart-type de krigeage, visibilité indépendante ou bascule, opacité, légendes, valeur estimée et incertitude au survol et au clic |

## Technologies

- **Serveur** : Python, Flask, SQLite + SpatiaLite, Google Earth Engine (`earthengine-api`)
- **Client** : Leaflet 1.9, Leaflet-Geoman, georaster et georaster-layer-for-leaflet (F7, copies locales dans `static/lib/`)
- **Géostatistique** : R 4.5 (gstat, sf, terra, ggplot2, nortest), Python (Shapely, PyProj)
- **Option** : MapServer (MS4W) pour la couche WMS

## Installation

Prérequis : Python 3, SpatiaLite (`mod_spatialite`) et un projet Google Cloud enregistré pour Earth Engine.

```bash
python -m venv venv
venv\Scripts\activate                 # Windows
python -m pip install -r requirements.txt
earthengine authenticate              # une seule fois
```

- **SpatiaLite** : par défaut, `db.py` cherche les DLL dans `C:\spatialite\mod_spatialite-5.1.0-win-amd64` ; sinon, définir la variable d'environnement `SPATIALITE_DIR`.
- **Google Earth Engine** : l'identifiant du projet n'est jamais écrit dans le code ; il est lu dans la variable d'environnement `GEE_PROJECT`.
- **Base de données** : `data/agriparcelles.sqlite` est fournie (100 parcelles). Pour repartir d'une base vide : `python init_db.py`.

## Lancement

```powershell
$env:GEE_PROJECT = "identifiant-du-projet"
python app.py
```

Puis ouvrir http://127.0.0.1:5000.

## Structure du dépôt

```
app.py                  serveur Flask : page, API REST des parcelles, NDVI, rasters de F7
db.py, init_db.py       connexion SpatiaLite, création de la base
gee_ndvi.py             calcul du NDVI sur Google Earth Engine (F6)
sql/schema.sql          schéma de la table parcelles (polygones WGS 84)
data/                   base SQLite, séries et graphes NDVI
static/                 index.html, css/, js/ (map, parcelles, ndvi, mapserver, geostat), data/, lib/
templates/              pages NDVI (ndvi.html, cycle.html)
mapserver/              fichier .map de la couche WMS
geostat/                projet de géostatistique (voir ci-dessous)
```

## Projet de géostatistique (dossier `geostat/`)

### Démarche

1. **Zone d'étude** : plaine de la Basse Moulouya (Garet, Bou Areg, Zebra, Triffa), environ 3 940 km².
2. **Échantillon** : 100 parcelles digitalisées dans AgriParcelles, régulièrement réparties (au moins 1,5 km entre centroïdes, une parcelle par pixel MODIS, à plus de 1 km de la mer et de la lagune).
3. **Données** : température de surface moyenne d'octobre 2026, (LST jour + LST nuit) / 2, MODIS Terra MOD11A2 v6.1 (1 km, 4 compositions de 8 jours, filtre de qualité) ; altitude SRTM 30 m ; coordonnées en WGS 84 / UTM 30N (EPSG:32630).
4. **Analyse** : analyse exploratoire, variogrammes, ajustement de 4 modèles, krigeage universel avec l'altitude en dérive externe, validation croisée.
5. **Résultats** : modèle exponentiel, RMSE de validation croisée de 0,63 °C ; cartes à 250 m en GeoTIFF, affichées dans l'application (F7).

### Scripts (à lancer depuis la racine du projet, dans l'ordre)

| Script | Rôle | Sortie |
|---|---|---|
| `geostat/scripts/01_zone.py` | Contour de la zone d'étude | `geostat/data/zone_basse_moulouya.geojson` |
| `geostat/scripts/02_points_guides.py` | Grille de points-guides pour la digitalisation | `geostat/data/points_guides_85.*` |
| `geostat/scripts/03_controle_extraction.py` | Contrôle des 100 parcelles ; centroïdes, altitude SRTM et LST MOD11A2 via GEE | `geostat/data/parcelles_temperature_oct2026.xlsx` |
| `geostat/scripts/03b_export_mnt.py` | MNT SRTM agrégé à 250 m (variable auxiliaire du krigeage) | `geostat/data/mnt_srtm_250m_utm30n.tif` |
| `geostat/scripts/04_analyse_geostat.R` | Analyse complète, validation croisée, cartes | `geostat/resultats/`, `geostat/rasters/` |

```powershell
python geostat/scripts/03_controle_extraction.py --controle-seul   # contrôles seulement
python geostat/scripts/03_controle_extraction.py                    # contrôles + export Excel
python geostat/scripts/03b_export_mnt.py
```

```r
# dans R ou RStudio
install.packages(c("readxl", "sf", "terra", "gstat", "sp", "ggplot2", "nortest", "writexl"))
source("C:/AgriParcelles_Geo/geostat/scripts/04_analyse_geostat.R", encoding = "UTF-8")
```

Le script R lit le dossier du projet dans la variable `AGRIPARCELLES_RACINE` (par défaut `C:/AgriParcelles_Geo`, sinon le dossier de travail).

### Résultats produits

```
geostat/
  data/          zone d'étude, points-guides, Excel des 100 parcelles, MNT 250 m
  resultats/     resultats_geostat.xlsx (tableaux) et figures/ (17 graphiques)
  rasters/       temperature_krigeage_*.tif, ecart_type_krigeage_*.tif (UTM 30N et WGS 84),
                 LISEZMOI_rasters.txt (métadonnées)
  cartes_controle/  carte de contrôle de la zone et des points-guides
```

### F7 dans l'application

Le bouton **Géostatistique** charge les deux GeoTIFF en WGS 84, servis tels quels par Flask (`/geostat/rasters/<fichier>`). Le navigateur les décode avec georaster et les dessine avec georaster-layer-for-leaflet, selon des classes de 0,5 °C (température) et de 0,05 °C (écart-type). Comme le navigateur dispose de la valeur de chaque pixel, la température estimée, l'écart-type et l'intervalle de confiance à 95 % s'affichent au survol et au clic, sans requête supplémentaire au serveur. Si les cartes sont régénérées par le script R, l'application affiche automatiquement les nouvelles.

## Licences des bibliothèques incluses

`static/lib/` contient des copies de [georaster](https://github.com/GeoTIFF/georaster) et [georaster-layer-for-leaflet](https://github.com/GeoTIFF/georaster-layer-for-leaflet) (licence Apache 2.0), avec leurs fichiers de licence.
