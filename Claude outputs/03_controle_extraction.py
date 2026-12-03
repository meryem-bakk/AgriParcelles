"""
03_controle_extraction.py — Phase 3 du projet de géostatistique (extension d'AgriParcelles).

Deux étapes, lancées depuis la racine du projet (C:\\AgriParcelles_Geo) :

  1. Contrôle des 100 parcelles digitalisées (toujours exécuté) :
       - numéros Z8-P01 à Z8-P100, sans doublon ni manque ;
       - centroïde de chaque parcelle dans la zone d'étude (geostat/data/zone_basse_moulouya.geojson) ;
       - distance entre centroïdes >= 1,5 km ;
       - une seule parcelle par pixel MODIS (1 km).
  2. Extraction (sauf avec --controle-seul) :
       - centroïde (X, Y) en WGS 84 / UTM zone 30N (EPSG:32630), en mètres ;
       - altitude moyenne de la parcelle : SRTM 1 seconde d'arc (~30 m), USGS/SRTMGL1_003 ;
       - température de surface MODIS Terra MOD11A2 v061 (MODIS/061/MOD11A2, 1 km, 8 jours),
         compositions couvrant octobre 2026, pixels de qualité filtrés par QC_Day / QC_Night ;
       - export Excel : geostat/data/parcelles_temperature_oct2026.xlsx

Utilisation :
    python geostat/scripts/03_controle_extraction.py --controle-seul
    python geostat/scripts/03_controle_extraction.py

Prérequis : venv du projet + `pip install openpyxl`, variable GEE_PROJECT définie
(comme pour gee_ndvi.py), SpatiaLite installé (db.py).
"""
import argparse
import json
import math
import os
import re
import sys

import ee

RACINE = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, RACINE)
from db import get_connection          # noqa: E402  (connexion SpatiaLite du projet)
from gee_ndvi import initialiser_gee   # noqa: E402  (même connexion GEE que F6)

DOSSIER_DATA = os.path.join(RACINE, "geostat", "data")
FICHIER_ZONE = os.path.join(DOSSIER_DATA, "zone_basse_moulouya.geojson")
FICHIER_EXCEL = os.path.join(DOSSIER_DATA, "parcelles_temperature_oct2026.xlsx")

EPSG_METRIQUE = "EPSG:32630"            # WGS 84 / UTM zone 30N
NB_PARCELLES = 100
DISTANCE_MIN_M = 1500

# Compositions MOD11A2 (8 jours) couvrant octobre 2026 : elles débutent aux jours 273
# (30 sept.), 281 (8 oct.), 289 (16 oct.) et 297 (24 oct., jusqu'au 31 oct.).
# Le filtre [30 sept. ; 1er nov.[ les retient toutes les quatre, sans celle du 1er nov.
DEBUT, FIN = "2026-09-30", "2026-11-01"
COLLECTION_LST = "MODIS/061/MOD11A2"
COLLECTION_MNT = "USGS/SRTMGL1_003"

# Valeur retenue comme « température moyenne » : moyenne des LST de jour (~10 h 30)
# et de nuit (~22 h 30), plus proche d'une moyenne journalière que la LST de jour seule.
# Les deux séries sont aussi exportées (feuille « details ») pour en discuter.
TEMPERATURE_RETENUE = "moyenne_jour_nuit"


# ---------------------------------------------------------------- lecture de la base
def lire_parcelles():
    conn = get_connection()
    try:
        lignes = conn.execute(
            "SELECT num_parcelle, culture, superficie_ha, AsGeoJSON(geom) AS g "
            "FROM parcelles ORDER BY num_parcelle"
        ).fetchall()
    finally:
        conn.close()
    return [{"num": l["num_parcelle"], "culture": l["culture"],
             "superficie_ha": l["superficie_ha"], "geom": json.loads(l["g"])} for l in lignes]


def controler_numeros(parcelles):
    erreurs = []
    vus = {}
    for p in parcelles:
        m = re.fullmatch(r"Z8-P(\d{2,3})", p["num"])
        if not m or not 1 <= int(m.group(1)) <= NB_PARCELLES:
            erreurs.append(f"numéro non conforme : {p['num']}")
            continue
        n = int(m.group(1))
        if n in vus:
            erreurs.append(f"doublon : {p['num']} et {vus[n]}")
        vus[n] = p["num"]
    manquants = [f"Z8-P{n:02d}" for n in range(1, NB_PARCELLES + 1) if n not in vus]
    if manquants:
        erreurs.append(f"{len(manquants)} numéro(s) manquant(s) : {', '.join(manquants)}")
    return erreurs


# ---------------------------------------------------------------- calculs GEE
def masque_qualite(qc):
    """Bits 0-1 : 00 = bonne qualité, 01 = autre qualité (garder si erreur LST <= 2 K,
    bits 6-7 <= 01). 10 et 11 (nuages, pas de produit) sont rejetés."""
    obligatoire = qc.bitwiseAnd(3)
    erreur = qc.rightShift(6).bitwiseAnd(3)
    return obligatoire.eq(0).Or(obligatoire.eq(1).And(erreur.lte(1)))


def preparer_lst(image):
    jour = image.select("LST_Day_1km").multiply(0.02).subtract(273.15) \
        .updateMask(masque_qualite(image.select("QC_Day"))).rename("lst_jour")
    nuit = image.select("LST_Night_1km").multiply(0.02).subtract(273.15) \
        .updateMask(masque_qualite(image.select("QC_Night"))).rename("lst_nuit")
    return jour.addBands(nuit)


def extraire(parcelles):
    zone = json.load(open(FICHIER_ZONE, encoding="utf-8"))["features"][0]["geometry"]
    zone_ee = ee.Geometry(zone)
    proj_utm = ee.Projection(EPSG_METRIQUE)

    polygones = ee.FeatureCollection([
        ee.Feature(ee.Geometry(p["geom"]), {"num": p["num"]}) for p in parcelles])

    def centroide(f):
        c = f.geometry().centroid(maxError=1, proj=proj_utm)
        xy = c.transform(proj_utm, 1).coordinates()
        ll = c.transform("EPSG:4326", 0.0001).coordinates()
        return ee.Feature(c, {"num": f.get("num"),
                              "x": xy.get(0), "y": xy.get(1),
                              "lon": ll.get(0), "lat": ll.get(1),
                              "dans_zone": zone_ee.contains(c, 1)})
    centroides = polygones.map(centroide)

    lst = ee.ImageCollection(COLLECTION_LST).filterDate(DEBUT, FIN)
    nb_compositions = lst.size()
    dates = lst.aggregate_array("system:index")   # avant map : les calculs effacent les propriétés
    proj_modis = lst.first().select("LST_Day_1km").projection()
    lst = lst.map(preparer_lst)
    jour_moy = lst.select("lst_jour").mean()
    nuit_moy = lst.select("lst_nuit").mean()
    image_lst = jour_moy.addBands(nuit_moy) \
        .addBands(jour_moy.add(nuit_moy).divide(2).rename("lst_moyenne")) \
        .addBands(lst.select("lst_jour").count().rename("n_jour")) \
        .addBands(lst.select("lst_nuit").count().rename("n_nuit")) \
        .addBands(ee.Image.pixelCoordinates(proj_modis).floor().int().rename(["pix_x", "pix_y"]))
    # pix_x, pix_y : centre du pixel MODIS en projection sinusoïdale (m), identifiant unique du pixel

    # Valeur du pixel MODIS qui contient le centroïde (parcelles plus petites qu'un pixel)
    pts = image_lst.reduceRegions(collection=centroides, reducer=ee.Reducer.first(),
                                  crs=proj_modis, scale=proj_modis.nominalScale())
    # Altitude moyenne de la parcelle (pixels SRTM de 30 m)
    alt = ee.Image(COLLECTION_MNT).select("elevation").reduceRegions(
        collection=polygones, reducer=ee.Reducer.mean().setOutputs(["altitude"]), scale=30)

    infos_pts = {f["properties"]["num"]: f["properties"] for f in pts.getInfo()["features"]}
    infos_alt = {f["properties"]["num"]: f["properties"].get("altitude")
                 for f in alt.getInfo()["features"]}
    return infos_pts, infos_alt, nb_compositions.getInfo(), dates.getInfo()


# ---------------------------------------------------------------- contrôles géométriques
def controler_geometrie(infos):
    erreurs = []
    hors_zone = [n for n, v in infos.items() if not v["dans_zone"]]
    if hors_zone:
        erreurs.append(f"centroïde hors zone d'étude : {', '.join(sorted(hors_zone))}")
    noms = sorted(infos)
    for i, a in enumerate(noms):
        for b in noms[i + 1:]:
            d = math.hypot(infos[a]["x"] - infos[b]["x"], infos[a]["y"] - infos[b]["y"])
            if d < DISTANCE_MIN_M:
                erreurs.append(f"{a} – {b} : {d:.0f} m (< {DISTANCE_MIN_M} m)")
    pixels = {}
    for n in noms:
        cle = (infos[n].get("pix_x"), infos[n].get("pix_y"))
        pixels.setdefault(cle, []).append(n)
    for cle, liste in pixels.items():
        if len(liste) > 1:
            erreurs.append(f"même pixel MODIS {cle} : {', '.join(liste)}")
    return erreurs


def plus_proches_voisins(infos):
    noms = sorted(infos)
    d_min = []
    for a in noms:
        d_min.append(min(math.hypot(infos[a]["x"] - infos[b]["x"], infos[a]["y"] - infos[b]["y"])
                         for b in noms if b != a))
    return min(d_min), sum(d_min) / len(d_min), max(d_min)


# ---------------------------------------------------------------- export Excel
def exporter_excel(parcelles, infos, altitudes, nb_compo, dates):
    from openpyxl import Workbook
    from openpyxl.styles import Font

    police, gras = Font(name="Times New Roman"), Font(name="Times New Roman", bold=True)
    cultures = {p["num"]: p for p in parcelles}
    classeur = Workbook()

    f1 = classeur.active
    f1.title = "donnees"
    f1.append(["Identifiant", "X (m)", "Y (m)", "Altitude (m)", "Température moyenne (°C)"])
    for n in sorted(infos, key=lambda s: int(s.split("P")[1])):
        v = infos[n]
        t = v.get("lst_moyenne")
        f1.append([n, round(v["x"], 1), round(v["y"], 1),
                   None if altitudes.get(n) is None else round(altitudes[n], 1),
                   None if t is None else round(t, 2)])

    f2 = classeur.create_sheet("details")
    f2.append(["Identifiant", "Culture", "Superficie (ha)", "Longitude", "Latitude",
               "LST jour (°C)", "LST nuit (°C)", "LST moyenne jour/nuit (°C)",
               "Compositions valides jour", "Compositions valides nuit",
               "Pixel MODIS x (m, sinusoïdale)", "Pixel MODIS y (m, sinusoïdale)"])
    for n in sorted(infos, key=lambda s: int(s.split("P")[1])):
        v = infos[n]
        f2.append([n, cultures[n]["culture"], cultures[n]["superficie_ha"],
                   round(v["lon"], 6), round(v["lat"], 6),
                   v.get("lst_jour"), v.get("lst_nuit"), v.get("lst_moyenne"),
                   v.get("n_jour"), v.get("n_nuit"), v.get("pix_x"), v.get("pix_y")])

    f3 = classeur.create_sheet("metadonnees")
    for ligne in [
        ["Système de référence des coordonnées", "WGS 84 / UTM zone 30N (EPSG:32630), mètres"],
        ["X, Y", "Centroïde géométrique de chaque parcelle (polygone saisi dans AgriParcelles)"],
        ["Altitude", f"Moyenne sur la parcelle du MNT SRTM 1″ (~30 m), {COLLECTION_MNT}"],
        ["Température", f"MODIS Terra LST, {COLLECTION_LST} (version 6.1), résolution ~1 km, compositions de 8 jours"],
        ["Période de référence", f"Octobre 2026 : {nb_compo} compositions ({', '.join(dates)}), du 30 sept. au 31 oct. 2026"],
        ["Conversion", "LST (°C) = valeur numérique × 0,02 − 273,15"],
        ["Filtre de qualité", "QC bits 0-1 = 00, ou 01 avec erreur LST ≤ 2 K (bits 6-7 ≤ 01)"],
        ["Méthode", "Moyenne temporelle des compositions valides, par pixel, pour le jour et la nuit ; "
                    "température moyenne = (LST jour + LST nuit) / 2 ; valeur du pixel contenant le centroïde"],
        ["Remarque", "LST = température de surface du sol (et non de l'air sous abri)"],
    ]:
        f3.append(ligne)

    for feuille in classeur.worksheets:
        for rangee in feuille.iter_rows():
            for cellule in rangee:
                cellule.font = police
        for cellule in feuille[1]:
            cellule.font = gras
        for colonne in feuille.columns:
            feuille.column_dimensions[colonne[0].column_letter].width = \
                min(80, max(12, max(len(str(c.value or "")) for c in colonne) + 2))
    classeur.save(FICHIER_EXCEL)


# ---------------------------------------------------------------- programme principal
def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    parser.add_argument("--controle-seul", action="store_true",
                        help="vérifier les parcelles sans exporter le fichier Excel")
    args = parser.parse_args()

    parcelles = lire_parcelles()
    print(f"{len(parcelles)} parcelles lues dans la base.")
    erreurs = controler_numeros(parcelles)

    initialiser_gee()
    infos, altitudes, nb_compo, dates = extraire(parcelles)
    erreurs += controler_geometrie(infos)
    dmin, dmoy, dmax = plus_proches_voisins(infos)
    print(f"Plus proche voisin : min {dmin:.0f} m, moyenne {dmoy:.0f} m, max {dmax:.0f} m")
    print(f"Compositions MOD11A2 retenues : {nb_compo} ({', '.join(dates)})")

    sans_temp = [n for n, v in infos.items() if v.get("lst_moyenne") is None]
    if sans_temp:
        erreurs.append(f"pas de température valide : {', '.join(sorted(sans_temp))}")

    if erreurs:
        print("\nPROBLÈMES À CORRIGER :")
        for e in erreurs:
            print("  -", e)
    else:
        print("\nContrôles OK.")

    if args.controle_seul:
        return
    if erreurs:
        sys.exit("Export annulé : corrigez d'abord les problèmes ci-dessus.")
    exporter_excel(parcelles, infos, altitudes, nb_compo, dates)
    print(f"Fichier écrit : {FICHIER_EXCEL}")


if __name__ == "__main__":
    main()
