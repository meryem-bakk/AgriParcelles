"""
03b_export_mnt.py — Export du MNT SRTM sur la zone d'étude, pour le krigeage avec dérive externe.

Le krigeage avec l'altitude comme variable auxiliaire (krigeage universel / dérive externe)
a besoin de l'altitude en chaque pixel de la carte, pas seulement aux 100 parcelles.
Ce script télécharge depuis Google Earth Engine le MNT SRTM 1″ (USGS/SRTMGL1_003),
moyenné sur une grille de 250 m en UTM 30N (EPSG:32630), sur l'emprise de la zone d'étude.

Sortie : geostat/data/mnt_srtm_250m_utm30n.tif

Utilisation (depuis la racine du projet, venv activé, GEE_PROJECT défini) :
    python geostat/scripts/03b_export_mnt.py
"""
import json
import os
import sys
import urllib.request

import ee

RACINE = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, RACINE)
from gee_ndvi import initialiser_gee   # noqa: E402  (même connexion GEE que F6)

FICHIER_ZONE = os.path.join(RACINE, "geostat", "data", "zone_basse_moulouya.geojson")
FICHIER_MNT = os.path.join(RACINE, "geostat", "data", "mnt_srtm_250m_utm30n.tif")
RESOLUTION = 250            # mètres, même résolution que les cartes de krigeage
MARGE = 1000                # mètres autour de la zone, pour éviter les bords vides


def main():
    initialiser_gee()
    zone = json.load(open(FICHIER_ZONE, encoding="utf-8"))["features"][0]["geometry"]
    region = ee.Geometry(zone).buffer(MARGE).bounds(1, "EPSG:32630")

    mnt = (ee.Image("USGS/SRTMGL1_003").select("elevation")
           .reduceResolution(reducer=ee.Reducer.mean(), maxPixels=1024)
           .reproject(crs="EPSG:32630", scale=RESOLUTION)
           .toFloat())

    url = mnt.getDownloadURL({
        "region": region,
        "scale": RESOLUTION,
        "crs": "EPSG:32630",
        "format": "GEO_TIFF",
    })
    with urllib.request.urlopen(url, timeout=300) as reponse:
        contenu = reponse.read()
    with open(FICHIER_MNT, "wb") as f:
        f.write(contenu)
    print(f"MNT écrit : {FICHIER_MNT} ({len(contenu) / 1e6:.1f} Mo)")


if __name__ == "__main__":
    main()
