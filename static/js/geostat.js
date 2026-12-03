/*
 * geostat.js — F7 : visualisation des résultats géostatistiques.
 *
 * Les deux cartes produites par geostat/scripts/04_analyse_geostat.R
 * (température estimée et écart-type de krigeage, GeoTIFF en WGS 84) sont
 * servies telles quelles par Flask (route /geostat/rasters/...), lues dans le
 * navigateur par la bibliothèque georaster, puis dessinées par
 * georaster-layer-for-leaflet avec nos propres classes de couleurs.
 * Comme le navigateur dispose des valeurs de chaque pixel, il peut afficher la
 * température et son incertitude au survol et au clic, sans requête au serveur.
 *
 * Utilise map, controleCouches et coucheZoneGeostat (map.js).
 */

const URL_RASTERS = "/geostat/rasters/";
const FICHIER_TEMPERATURE = "temperature_krigeage_wgs84.tif";
const FICHIER_ECART_TYPE = "ecart_type_krigeage_wgs84.tif";
const FICHIER_METADONNEES = "LISEZMOI_rasters.txt";

// ---------- Classes de couleurs (bornes inférieures incluses) ----------
// Températures : pas de 0,5 °C, du bleu (frais) au rouge (chaud)
const CLASSES_TEMPERATURE = {
    titre: "Température estimée (°C)",
    bornes: [17.5, 18, 18.5, 19, 19.5, 20, 20.5, 21, 21.5, 22, 22.5, 23],
    couleurs: ["#313695", "#4575b4", "#74add1", "#abd9e9", "#e0f3f8", "#ffffbf",
               "#fee090", "#fdae61", "#f46d43", "#d73027", "#a50026"]
};
// Écart-type de krigeage : pas de 0,05 °C, du jaune (fiable) au rouge foncé (incertain)
const CLASSES_ECART_TYPE = {
    titre: "Écart-type de krigeage (°C)",
    bornes: [0.50, 0.55, 0.60, 0.65, 0.70, 0.75, 0.80, 0.85],
    couleurs: ["#ffffb2", "#fed976", "#feb24c", "#fd8d3c", "#f03b20", "#bd0026", "#800026"]
};

function couleurDeValeur(valeur, classes) {
    const b = classes.bornes;
    if (valeur < b[0]) return classes.couleurs[0];                       // sous la 1re borne
    for (let i = 0; i < classes.couleurs.length; i++) {
        if (valeur < b[i + 1]) return classes.couleurs[i];
    }
    return classes.couleurs[classes.couleurs.length - 1];                // au-dessus de la dernière
}

const formatFr = (v, d) => v.toFixed(d).replace(".", ",");

// ---------- État ----------
let georasterTemperature = null;
let georasterEcartType = null;
let coucheTemperature = null;
let coucheEcartType = null;
let chargementEnCours = null;    // promesse du chargement, pour ne charger qu'une fois
let opacite = 0.75;

// ---------- Lecture d'un GeoTIFF et valeur en un point ----------
async function lireGeoTiff(fichier) {
    const reponse = await fetch(URL_RASTERS + fichier);
    if (!reponse.ok) {
        throw new Error(fichier + " introuvable (erreur " + reponse.status + ")");
    }
    return parseGeoraster(await reponse.arrayBuffer());
}

// Valeur du pixel qui contient le point (null hors de la zone ou sur NoData)
function valeurAuPoint(georaster, latlng) {
    if (!georaster) return null;
    const col = Math.floor((latlng.lng - georaster.xmin) / georaster.pixelWidth);
    const lig = Math.floor((georaster.ymax - latlng.lat) / georaster.pixelHeight);
    if (col < 0 || lig < 0 || col >= georaster.width || lig >= georaster.height) return null;
    const v = georaster.values[0][lig][col];
    if (v === georaster.noDataValue || v === null || Number.isNaN(v) || v < -9000) return null;
    return v;
}

function creerCouche(georaster, classes) {
    const couche = new GeoRasterLayer({
        georaster: georaster,
        opacity: opacite,
        resolution: 256,                 // qualité du rééchantillonnage à l'écran
        pixelValuesToColorFn: function (valeurs) {
            const v = valeurs[0];
            if (v === georaster.noDataValue || v === null || Number.isNaN(v) || v < -9000) return null;  // transparent
            return couleurDeValeur(v, classes);
        }
    });
    // georaster-layer-for-leaflet range ses tuiles dans un cache commun à toutes ses
    // couches : sans cache propre, l'écart-type réafficherait les tuiles de la température
    couche.cache = {};
    return couche;
}

async function chargerResultats() {
    if (!chargementEnCours) {
        chargementEnCours = (async function () {
            [georasterTemperature, georasterEcartType] = await Promise.all([
                lireGeoTiff(FICHIER_TEMPERATURE), lireGeoTiff(FICHIER_ECART_TYPE)]);
            coucheTemperature = creerCouche(georasterTemperature, CLASSES_TEMPERATURE);
            coucheEcartType = creerCouche(georasterEcartType, CLASSES_ECART_TYPE);
            controleCouches.addOverlay(coucheTemperature, "F7 : température estimée");
            controleCouches.addOverlay(coucheEcartType, "F7 : écart-type de krigeage");
            chargerMetadonnees();
        })();
        chargementEnCours.catch(function () { chargementEnCours = null; });   // permet de réessayer
    }
    return chargementEnCours;
}

// Rappel du modèle (méthode, validation) lu dans le fichier de métadonnées des rasters
async function chargerMetadonnees() {
    try {
        const r = await fetch(URL_RASTERS + FICHIER_METADONNEES);
        if (!r.ok) return;
        const lignes = (await r.text()).split(/\r?\n/);
        const garder = lignes.filter((l) => /^(Méthode|Modèle de variogramme|Validation croisée)/.test(l));
        document.getElementById("geostat-modele").innerHTML =
            garder.map((l) => echapperHtml(l)).join("<br>");
    } catch (e) {
        console.warn("Métadonnées des rasters non lues :", e);
    }
}

function echapperHtml(t) {
    return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

// ---------- Panneau F7 ----------
let panneau = null;

function htmlLegende(classes) {
    let html = '<div class="geostat-legende-titre">' + classes.titre + "</div>";
    for (let i = classes.couleurs.length - 1; i >= 0; i--) {             // valeurs fortes en haut
        const d = classes.bornes[0] < 1 ? 2 : 1;
        html += '<div class="geostat-classe"><span class="geostat-case" style="background:' +
            classes.couleurs[i] + '"></span>' + formatFr(classes.bornes[i], d) + " – " +
            formatFr(classes.bornes[i + 1], d) + "</div>";
    }
    return html;
}

const controleGeostat = L.control({ position: "topleft" });
controleGeostat.onAdd = function () {
    const div = L.DomUtil.create("div", "geostat-conteneur");
    div.innerHTML =
        '<button type="button" id="bouton-geostat" class="bouton-carte" ' +
        'title="F7 : charger et afficher les cartes de krigeage des températures">Géostatistique</button>' +
        '<div id="panneau-geostat" class="panneau-carte geostat-panneau" hidden>' +
        '  <div class="panneau-titre">F7 — Températures de surface, oct. 2026</div>' +
        '  <div id="geostat-message" class="geostat-message"></div>' +
        '  <label><input type="checkbox" id="geostat-voir-t"> Température estimée</label>' +
        '  <label><input type="checkbox" id="geostat-voir-s"> Écart-type (incertitude)</label>' +
        '  <button type="button" id="geostat-basculer" class="bouton-carte geostat-basculer">Basculer d\'une carte à l\'autre</button>' +
        '  <label class="geostat-opacite">Opacité <input type="range" id="geostat-opacite" min="0.2" max="1" step="0.05" value="0.75"></label>' +
        '  <div id="geostat-valeur" class="geostat-valeur">Survolez la zone pour lire les valeurs ; cliquez pour les épingler.</div>' +
        '  <div id="geostat-legende-t" class="geostat-legende" hidden></div>' +
        '  <div id="geostat-legende-s" class="geostat-legende" hidden></div>' +
        '  <div id="geostat-modele" class="geostat-modele"></div>' +
        "</div>";
    // Les clics et la molette dans le panneau ne doivent pas agir sur la carte
    L.DomEvent.disableClickPropagation(div);
    L.DomEvent.disableScrollPropagation(div);
    return div;
};
controleGeostat.addTo(map);

const el = (id) => document.getElementById(id);

function afficherCouche(couche, visible) {
    if (!couche) return;
    if (visible && !map.hasLayer(couche)) couche.addTo(map);
    if (!visible && map.hasLayer(couche)) map.removeLayer(couche);
}

// Cases à cocher, légendes et couches restent synchronisées, que l'on passe
// par le panneau F7 ou par le contrôle de couches de Leaflet
function synchroniser() {
    const t = !!coucheTemperature && map.hasLayer(coucheTemperature);
    const s = !!coucheEcartType && map.hasLayer(coucheEcartType);
    el("geostat-voir-t").checked = t;
    el("geostat-voir-s").checked = s;
    el("geostat-legende-t").hidden = !t;
    el("geostat-legende-s").hidden = !s;
}

el("geostat-legende-t").innerHTML = htmlLegende(CLASSES_TEMPERATURE);
el("geostat-legende-s").innerHTML = htmlLegende(CLASSES_ECART_TYPE);

el("bouton-geostat").addEventListener("click", async function () {
    const p = el("panneau-geostat");
    p.hidden = !p.hidden;
    if (p.hidden) return;
    if (coucheTemperature) return;           // déjà chargé : on ne fait que rouvrir le panneau

    el("geostat-message").textContent = "Chargement des cartes…";
    this.disabled = true;
    try {
        await chargerResultats();
        el("geostat-message").textContent = "";
        afficherCouche(coucheTemperature, true);           // première carte affichée
        if (typeof coucheZoneGeostat !== "undefined") {    // limite de la zone d'étude (map.js)
            coucheZoneGeostat.addTo(map);
            coucheZoneGeostat.bringToFront();
        }
        map.fitBounds(coucheTemperature.getBounds());
        synchroniser();
    } catch (erreur) {
        console.error(erreur);
        el("geostat-message").textContent = "Impossible de charger les cartes : " + erreur.message +
            ". Lancez d'abord geostat/scripts/04_analyse_geostat.R.";
    } finally {
        this.disabled = false;
    }
});

el("geostat-voir-t").addEventListener("change", function () { afficherCouche(coucheTemperature, this.checked); });
el("geostat-voir-s").addEventListener("change", function () { afficherCouche(coucheEcartType, this.checked); });

el("geostat-basculer").addEventListener("click", function () {
    if (!coucheTemperature) return;
    const montrerT = !map.hasLayer(coucheTemperature) || map.hasLayer(coucheEcartType);
    afficherCouche(coucheTemperature, montrerT);
    afficherCouche(coucheEcartType, !montrerT);
});

el("geostat-opacite").addEventListener("input", function () {
    opacite = parseFloat(this.value);
    if (coucheTemperature) coucheTemperature.setOpacity(opacite);
    if (coucheEcartType) coucheEcartType.setOpacity(opacite);
});

map.on("layeradd layerremove", function (e) {
    if (e.layer === coucheTemperature || e.layer === coucheEcartType) {
        synchroniser();
        if (coucheZoneGeostat && map.hasLayer(coucheZoneGeostat)) coucheZoneGeostat.bringToFront();
    }
});

// ---------- Valeurs au survol et au clic ----------
function texteValeurs(latlng) {
    const t = valeurAuPoint(georasterTemperature, latlng);
    const s = valeurAuPoint(georasterEcartType, latlng);
    if (t === null) return null;
    let html = "<b>T estimée : " + formatFr(t, 2) + " °C</b>";
    if (s !== null) {
        html += "<br>Écart-type : " + formatFr(s, 2) + " °C" +
            "<br>IC 95 % : " + formatFr(t - 1.96 * s, 1) + " à " + formatFr(t + 1.96 * s, 1) + " °C";
    }
    return html;
}

function resultatsVisibles() {
    return (coucheTemperature && map.hasLayer(coucheTemperature)) ||
           (coucheEcartType && map.hasLayer(coucheEcartType));
}

let survolPrevu = false;
map.on("mousemove", function (e) {
    if (!resultatsVisibles() || survolPrevu) return;
    survolPrevu = true;                                     // au plus une mise à jour par image
    requestAnimationFrame(function () {
        survolPrevu = false;
        const html = texteValeurs(e.latlng);
        el("geostat-valeur").innerHTML = html || "Hors de la zone d'étude";
    });
});

map.on("click", function (e) {
    if (!resultatsVisibles()) return;
    // Ne pas gêner les autres fonctionnalités : clic sur une parcelle (popup F2),
    // sélection de parcelle pour le NDVI (F6) ou dessin en cours (F5)
    const cible = e.originalEvent && e.originalEvent.target;
    if (cible && cible.classList && cible.classList.contains("leaflet-interactive")) return;
    if (L.DomUtil.hasClass(map.getContainer(), "mode-selection")) return;
    if (map.pm && map.pm.globalDrawModeEnabled && map.pm.globalDrawModeEnabled()) return;

    const html = texteValeurs(e.latlng);
    if (!html) return;
    L.popup({ className: "geostat-popup" })
        .setLatLng(e.latlng)
        .setContent('<div class="panneau-titre">Krigeage — oct. 2026</div>' + html +
            "<br><small>Lat " + e.latlng.lat.toFixed(4) + " | Lon " + e.latlng.lng.toFixed(4) + "</small>")
        .openOn(map);
});
