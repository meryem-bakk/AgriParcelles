# =============================================================================
# 04_analyse_geostat.R — Analyse géostatistique des températures (MODIS LST, oct. 2026)
# Projet de géostatistique — extension d'AgriParcelles (IAV/DSIA, 2026-2027)
#
# Entrées (dossier geostat/data/) :
#   - parcelles_temperature_oct2026.xlsx   (feuille « donnees » : 100 parcelles)
#   - zone_basse_moulouya.geojson          (limite de la zone d'étude, EPSG:4326)
#   - mnt_srtm_250m_utm30n.tif             (facultatif : MNT pour la dérive externe,
#                                           produit par 03b_export_mnt.py)
# Sorties :
#   - geostat/resultats/figures/*.png      (graphiques du rapport)
#   - geostat/resultats/resultats_geostat.xlsx  (tous les tableaux)
#   - geostat/rasters/*.tif                (cartes du modèle retenu : estimation + écart-type)
#
# Plan (suit le sujet) :
#   A. Analyse exploratoire : histogramme, densité, fonction de répartition, normalité,
#      stationnarité / tendance, observations suspectes.
#   B. Modélisation : distances, variogrammes omnidirectionnel et directionnels,
#      ajustement de plusieurs modèles théoriques, choix du krigeage.
#   C. Interpolation, validation croisée, choix du modèle, cartes raster.
#
# Utilisation : ouvrir dans RStudio et exécuter tout (Ctrl+Maj+Entrée),
# ou en ligne de commande : Rscript geostat/scripts/04_analyse_geostat.R
# Paquets : install.packages(c("readxl","sf","terra","gstat","sp","ggplot2","nortest","writexl"))
# =============================================================================

suppressPackageStartupMessages({
  library(readxl); library(sf); library(terra); library(gstat); library(sp)
  library(ggplot2); library(nortest); library(writexl)
})
set.seed(2026)
invisible(Sys.setlocale("LC_CTYPE", if (.Platform$OS.type == "windows") "French_France.utf8" else "C.UTF-8"))

# ---------------------------------------------------------------- 0. Chemins
RACINE <- Sys.getenv("AGRIPARCELLES_RACINE", "C:/AgriParcelles_Geo")
if (!dir.exists(RACINE)) RACINE <- getwd()
DATA    <- file.path(RACINE, "geostat", "data")
FIG     <- file.path(RACINE, "geostat", "resultats", "figures")
RASTERS <- file.path(RACINE, "geostat", "rasters")
dir.create(FIG, recursive = TRUE, showWarnings = FALSE)
dir.create(RASTERS, recursive = TRUE, showWarnings = FALSE)

EPSG       <- 32630      # WGS 84 / UTM zone 30N
RESOLUTION <- 250        # m, résolution des cartes
tableaux   <- list()     # tous les tableaux, exportés à la fin dans un seul classeur

theme_set(theme_bw(base_family = "serif", base_size = 12))
enregistrer <- function(g, nom, l = 7, h = 5) {
  ggsave(file.path(FIG, paste0(nom, ".png")), g, width = l, height = h, dpi = 200)
}
titre <- function(txt) cat("\n", strrep("=", 70), "\n", txt, "\n", strrep("=", 70), "\n", sep = "")

# ---------------------------------------------------------------- 1. Données
d <- read_excel(file.path(DATA, "parcelles_temperature_oct2026.xlsx"), sheet = "donnees")
names(d) <- c("id", "X", "Y", "Alt", "T")
d <- as.data.frame(d)
pts  <- st_as_sf(d, coords = c("X", "Y"), crs = EPSG, remove = FALSE)
zone <- st_transform(st_read(file.path(DATA, "zone_basse_moulouya.geojson"), quiet = TRUE), EPSG)
n <- nrow(d)
cat("Parcelles lues :", n, "\n")
# Contour de la zone en tableau de coordonnées : les cartes sont dessinées avec
# geom_path / geom_point (compatibles avec toutes les versions de ggplot2)
zone_df <- as.data.frame(st_coordinates(zone))
zone_df$groupe <- interaction(zone_df$L1, zone_df$L2, if ("L3" %in% names(zone_df)) zone_df$L3 else 1)
couche_zone <- function(col = "grey40") geom_path(data = zone_df, aes(X, Y, group = groupe), colour = col, inherit.aes = FALSE)
axes_km <- list(coord_equal(), scale_x_continuous(labels = function(v) v / 1000),
                scale_y_continuous(labels = function(v) v / 1000), labs(x = "X UTM 30N (km)", y = "Y UTM 30N (km)"))

# =============================================================================
titre("A. ANALYSE EXPLORATOIRE")
# =============================================================================

# ---- A.0 Statistiques descriptives
asym  <- function(x) mean((x - mean(x))^3) / sd(x)^3
aplat <- function(x) mean((x - mean(x))^4) / sd(x)^4 - 3     # aplatissement (excès)
stats_desc <- data.frame(
  n = n, minimum = min(d$T), Q1 = quantile(d$T, 0.25), mediane = median(d$T),
  moyenne = mean(d$T), Q3 = quantile(d$T, 0.75), maximum = max(d$T),
  ecart_type = sd(d$T), variance = var(d$T), CV_pourcent = 100 * sd(d$T) / mean(d$T),
  asymetrie = asym(d$T), aplatissement = aplat(d$T), row.names = NULL)
tableaux$A0_statistiques <- round(stats_desc, 3)
print(round(stats_desc, 3))

# ---- A.a Histogramme et densité
g <- ggplot(d, aes(T)) +
  geom_histogram(aes(y = after_stat(density)), bins = 12, fill = "grey80", colour = "grey30") +
  geom_density(colour = "firebrick", linewidth = 1) +
  stat_function(fun = dnorm, args = list(mean(d$T), sd(d$T)), linetype = "dashed", colour = "navy") +
  labs(x = "Température moyenne (°C)", y = "Densité",
       title = "Histogramme et densité de probabilité",
       subtitle = "rouge : densité empirique (noyau) ; bleu pointillé : loi normale ajustée")
enregistrer(g, "A1_histogramme_densite")

# ---- A.b Fonction de répartition empirique
g <- ggplot(d, aes(T)) +
  stat_ecdf(geom = "step", linewidth = 0.8) +
  stat_function(fun = pnorm, args = list(mean(d$T), sd(d$T)), linetype = "dashed", colour = "navy") +
  labs(x = "Température moyenne (°C)", y = "F(x)", title = "Fonction de répartition empirique",
       subtitle = "bleu pointillé : fonction de répartition de la loi normale ajustée")
enregistrer(g, "A2_fonction_repartition")

# ---- A.c Normalité
g <- ggplot(d, aes(sample = T)) + stat_qq() + stat_qq_line(colour = "firebrick") +
  labs(x = "Quantiles théoriques (loi normale)", y = "Quantiles observés (°C)",
       title = "Diagramme quantile-quantile (QQ-plot)")
enregistrer(g, "A3_qqplot", 6, 5)

tests <- list(sw = shapiro.test(d$T), li = lillie.test(d$T), ad = ad.test(d$T))
normalite <- data.frame(
  test = c("Shapiro-Wilk", "Lilliefors (Kolmogorov-Smirnov)", "Anderson-Darling"),
  statistique = sapply(tests, function(t) unname(t$statistic)),
  p_value = sapply(tests, function(t) t$p.value), row.names = NULL)
normalite$conclusion_5pc <- ifelse(normalite$p_value > 0.05, "normalité non rejetée", "normalité rejetée")
tableaux$A1_normalite <- normalite
print(normalite)
NORMAL <- sum(normalite$p_value > 0.05) >= 2
cat(if (NORMAL) "=> Normalité acceptée : pas de transformation nécessaire.\n"
    else "=> Normalité rejetée : envisager une transformation (log, Box-Cox) ou un krigeage robuste.\n")

# ---- A.d Stationnarité : recherche de tendances
d_long <- rbind(data.frame(var = "X (m)", val = d$X, T = d$T),
                data.frame(var = "Y (m)", val = d$Y, T = d$T),
                data.frame(var = "Altitude (m)", val = d$Alt, T = d$T))
g <- ggplot(d_long, aes(val, T)) + geom_point() + geom_smooth(method = "lm", formula = y ~ x, colour = "firebrick") +
  facet_wrap(~var, scales = "free_x") +
  labs(x = NULL, y = "Température (°C)", title = "Température en fonction de X, Y et de l'altitude")
enregistrer(g, "A4_tendances", 10, 4)

g <- ggplot(d, aes(X, Y)) + couche_zone() +
  geom_point(aes(colour = T), size = 2.6) +
  scale_colour_distiller(palette = "RdYlBu", name = "T (°C)") + axes_km +
  labs(title = "Températures observées (100 parcelles)")
enregistrer(g, "A5_carte_observations", 9, 4.5)

modeles_tendance <- list(
  "T ~ 1"             = lm(T ~ 1, d),
  "T ~ Alt"           = lm(T ~ Alt, d),
  "T ~ X + Y"         = lm(T ~ X + Y, d),
  "T ~ X + Y + Alt"   = lm(T ~ X + Y + Alt, d))
tendance <- do.call(rbind, lapply(names(modeles_tendance), function(nm) {
  m <- modeles_tendance[[nm]]; s <- summary(m)
  p <- if (nm == "T ~ 1") NA else pf(s$fstatistic[1], s$fstatistic[2], s$fstatistic[3], lower.tail = FALSE)
  data.frame(modele = nm, R2 = s$r.squared, R2_ajuste = s$adj.r.squared, AIC = AIC(m),
             p_value_F = unname(p), sigma_residus = s$sigma)
}))
tableaux$A2_tendance <- tendance
print(tendance, digits = 4)
coefs_complet <- summary(modeles_tendance[["T ~ X + Y + Alt"]])$coefficients
tableaux$A3_coefficients_tendance <- data.frame(terme = rownames(coefs_complet), coefs_complet, row.names = NULL)
print(coefs_complet)

# MNT disponible ? (nécessaire pour utiliser l'altitude comme dérive sur toute la carte)
FICHIER_MNT <- file.path(DATA, "mnt_srtm_250m_utm30n.tif")
MNT_DISPO <- file.exists(FICHIER_MNT)
meilleur_aic <- tendance$modele[which.min(tendance$AIC)]
STATIONNAIRE <- meilleur_aic == "T ~ 1"
if (STATIONNAIRE) {
  FORMULE <- T ~ 1
} else if (grepl("Alt", meilleur_aic) && MNT_DISPO) {
  FORMULE <- as.formula(meilleur_aic)
} else {
  FORMULE <- T ~ X + Y
  if (grepl("Alt", meilleur_aic))
    cat("ATTENTION : la meilleure tendance utilise l'altitude, mais le MNT est absent.\n",
        "          Lancer 03b_export_mnt.py ; en attendant, dérive sur X + Y seulement.\n")
}
cat("=> Tendance retenue pour la modélisation :", deparse(FORMULE),
    if (STATIONNAIRE) "(stationnarité d'ordre 2 acceptée)\n" else "(non-stationnarité : on modélise les résidus)\n")
d$residu <- residuals(lm(FORMULE, d))

# ---- A.e Observations suspectes
voisins <- function(i, k = 5) {
  di <- sqrt((d$X - d$X[i])^2 + (d$Y - d$Y[i])^2); di[i] <- Inf; order(di)[1:k]
}
d$z_T      <- (d$T - mean(d$T)) / sd(d$T)
d$z_residu <- (d$residu - mean(d$residu)) / sd(d$residu)
d$ecart_voisins <- sapply(seq_len(n), function(i) d$T[i] - mean(d$T[voisins(i)]))
d$z_voisins <- (d$ecart_voisins - mean(d$ecart_voisins)) / sd(d$ecart_voisins)
Q <- quantile(d$T, c(.25, .75)); IQR_T <- diff(Q)
d$hors_moustaches <- d$T < Q[1] - 1.5 * IQR_T | d$T > Q[2] + 1.5 * IQR_T
d$dans_zone <- lengths(st_within(pts, zone)) > 0
SEUIL_Z <- 2.5
d$suspect <- d$hors_moustaches | abs(d$z_T) > SEUIL_Z | abs(d$z_residu) > SEUIL_Z |
             abs(d$z_voisins) > SEUIL_Z | !d$dans_zone
suspects <- d[d$suspect, c("id", "X", "Y", "Alt", "T", "z_T", "z_residu", "ecart_voisins",
                           "z_voisins", "hors_moustaches", "dans_zone")]
suspects$motif <- if (nrow(suspects)) apply(suspects, 1, function(r) paste(c(
  if (as.logical(r["hors_moustaches"])) "hors des moustaches",
  if (abs(as.numeric(r["z_T"])) > SEUIL_Z) "valeur extrême",
  if (abs(as.numeric(r["z_residu"])) > SEUIL_Z) "résidu de tendance extrême",
  if (abs(as.numeric(r["z_voisins"])) > SEUIL_Z) "écart fort aux 5 voisines",
  if (!as.logical(r["dans_zone"])) "hors zone"), collapse = " ; ")) else character(0)
tableaux$A4_observations_suspectes <- suspects
tableaux$A5_indicateurs_par_parcelle <- d[, c("id", "X", "Y", "Alt", "T", "residu", "z_T", "z_residu",
                                              "ecart_voisins", "z_voisins", "hors_moustaches", "suspect")]
cat("Observations suspectes (|z| >", SEUIL_Z, "ou hors moustaches) :", nrow(suspects), "\n")
if (nrow(suspects)) print(suspects[, c("id", "Alt", "T", "motif")])
cat("Altitudes > 500 m (particularités locales à discuter) :",
    paste(d$id[d$Alt > 500], collapse = ", "), "\n")

g <- ggplot(d, aes(x = "", y = T)) + geom_boxplot(width = 0.4, outlier.colour = "firebrick") +
  geom_jitter(width = 0.08, alpha = 0.5) + labs(x = NULL, y = "Température (°C)", title = "Boîte à moustaches")
enregistrer(g, "A6_boite_moustaches", 4, 5)

# =============================================================================
titre("B. MODÉLISATION GÉOSTATISTIQUE")
# =============================================================================

# ---- B.a Configuration spatiale
D <- as.matrix(dist(d[, c("X", "Y")]))
dist_paires <- D[upper.tri(D)]
diag(D) <- Inf
DMAX <- max(dist_paires)
config <- data.frame(n_points = n, n_couples = length(dist_paires),
                     distance_min = min(dist_paires), distance_max = DMAX,
                     ppv_moyen = mean(apply(D, 1, min)),
                     emprise_X = diff(range(d$X)), emprise_Y = diff(range(d$Y)))
CUTOFF <- round(DMAX / 2, -3)                    # règle usuelle : moitié de la distance max
# Pas : le plus petit (par 500 m, de 3 à 8 km) donnant au moins 30 couples dans la 1re classe
LARGEUR <- 8000
for (w in seq(3000, 8000, 500)) if (sum(dist_paires < w) >= 30) { LARGEUR <- w; break }
config$cutoff_modelisation <- CUTOFF
config$largeur_classe <- LARGEUR
tableaux$B1_configuration <- round(config)
print(round(config))
g <- ggplot(data.frame(h = dist_paires / 1000), aes(h)) +
  geom_histogram(binwidth = LARGEUR / 1000, boundary = 0, fill = "grey80", colour = "grey30") +
  geom_vline(xintercept = CUTOFF / 1000, colour = "firebrick", linetype = "dashed") +
  labs(x = "Distance entre parcelles (km)", y = "Nombre de couples",
       title = "Distribution des distances entre parcelles",
       subtitle = sprintf("trait rouge : distance maximale de modélisation (%d km = Dmax / 2)", CUTOFF / 1000))
enregistrer(g, "B1_distances")

# ---- B.b Variogrammes expérimentaux
sp_d <- d; coordinates(sp_d) <- ~X + Y; proj4string(sp_d) <- CRS(SRS_string = paste0("EPSG:", EPSG))
v_brut <- variogram(T ~ 1, sp_d, cutoff = CUTOFF, width = LARGEUR)
v_res  <- variogram(FORMULE, sp_d, cutoff = CUTOFF, width = LARGEUR)
tableaux$B2_variogramme_brut <- as.data.frame(v_brut)[, c("np", "dist", "gamma")]
tableaux$B3_variogramme_residus <- as.data.frame(v_res)[, c("np", "dist", "gamma")]
vv <- rbind(data.frame(v_brut[, c("np", "dist", "gamma")], type = "Températures brutes (T ~ 1)"),
            data.frame(v_res[, c("np", "dist", "gamma")], type = paste("Résidus de", deparse(FORMULE))))
g <- ggplot(vv, aes(dist / 1000, gamma, colour = type)) + geom_point(aes(size = np)) + geom_line() +
  geom_hline(yintercept = var(d$T), linetype = "dotted") +
  labs(x = "Distance h (km)", y = expression(gamma(h) ~ "(°C²)"), colour = NULL, size = "Couples",
       title = "Variogrammes expérimentaux omnidirectionnels",
       subtitle = "pointillé : variance des températures") + theme(legend.position = "bottom", legend.box = "vertical")
enregistrer(g, "B2_variogrammes_omni", 8, 5.5)

# Variogrammes directionnels (tolérance ±22,5°), sur la variable modélisée
v_dir <- variogram(FORMULE, sp_d, cutoff = CUTOFF, width = LARGEUR, alpha = c(0, 45, 90, 135), tol.hor = 22.5)
v_dir$direction <- factor(paste0(v_dir$dir.hor, "°"), levels = c("0°", "45°", "90°", "135°"))
tableaux$B4_variogrammes_directionnels <- as.data.frame(v_dir)[, c("direction", "np", "dist", "gamma")]
g <- ggplot(v_dir, aes(dist / 1000, gamma, colour = direction)) + geom_point(aes(size = np)) + geom_line() +
  labs(x = "Distance h (km)", y = expression(gamma(h)), colour = "Direction\n(0° = nord)", size = "Couples",
       title = "Variogrammes directionnels (tolérance ±22,5°)")
enregistrer(g, "B3_variogrammes_directionnels", 8, 5)

v_carte <- variogram(FORMULE, sp_d, cutoff = CUTOFF, width = LARGEUR * 1.5, map = TRUE)
vc <- as.data.frame(v_carte$map)
g <- ggplot(vc[vc$np.var1 >= 5, ], aes(dx / 1000, dy / 1000, fill = var1)) + geom_raster() +
  scale_fill_distiller(palette = "Spectral", name = expression(gamma)) + coord_equal() +
  labs(x = "dx (km)", y = "dy (km)", title = "Carte variographique", subtitle = "classes d'au moins 5 couples")
enregistrer(g, "B4_carte_variographique", 6, 5.5)

# ---- B.c Ajustement des modèles théoriques
palier0 <- max(v_res$gamma); pepite0 <- min(v_res$gamma); portee0 <- CUTOFF / 3
noms_modeles <- c(Sph = "Sphérique", Exp = "Exponentiel", Gau = "Gaussien", Lin = "Linéaire avec palier")
ajuster <- function(v, type) {
  m0 <- vgm(psill = palier0 - pepite0, model = type, range = portee0, nugget = pepite0)
  m <- tryCatch(suppressWarnings(fit.variogram(v, m0, fit.method = 7)), error = function(e) NULL)
  if (is.null(m) || any(m$psill < 0) || m$range[2] <= 0) {        # repli : portée fixée
    m <- tryCatch(suppressWarnings(fit.variogram(v, m0, fit.method = 7, fit.ranges = FALSE)),
                  error = function(e) m0)
  }
  m
}
modeles <- lapply(names(noms_modeles), function(t) ajuster(v_res, t)); names(modeles) <- names(noms_modeles)

portee_pratique <- function(m) {
  a <- m$range[2]
  switch(as.character(m$model[2]), Exp = 3 * a, Gau = sqrt(3) * a, a)
}
expression_modele <- function(m) {
  C0 <- m$psill[1]; C <- m$psill[2]; a <- m$range[2]
  base <- switch(as.character(m$model[2]),
    Sph = sprintf("%.3f + %.3f * [1.5 (h/%.0f) - 0.5 (h/%.0f)^3] si h <= %.0f ; %.3f sinon", C0, C, a, a, a, C0 + C),
    Exp = sprintf("%.3f + %.3f * [1 - exp(-h/%.0f)]", C0, C, a),
    Gau = sprintf("%.3f + %.3f * [1 - exp(-(h/%.0f)^2)]", C0, C, a),
    Lin = sprintf("%.3f + %.3f * h/%.0f si h <= %.0f ; %.3f sinon", C0, C, a, a, C0 + C))
  an <- if (m$anis1[2] < 1) sprintf(" ; anisotropie géométrique : direction %g°, rapport %.2f", m$ang1[2], m$anis1[2]) else ""
  paste0("gamma(h) = ", base, "  (h > 0 ; gamma(0) = 0)", an)
}
param <- do.call(rbind, lapply(names(modeles), function(k) {
  m <- modeles[[k]]
  data.frame(modele = noms_modeles[[k]], pepite_C0 = m$psill[1], palier_partiel_C = m$psill[2],
             palier_total = sum(m$psill), parametre_a_m = m$range[2], portee_pratique_m = portee_pratique(m),
             pepite_sur_palier_pc = 100 * m$psill[1] / sum(m$psill),
             SCE_ajustement = attr(m, "SSErr"), expression = expression_modele(m))
}))
tableaux$B5_parametres_modeles <- param
print(param[, 1:8], digits = 4)

courbes <- do.call(rbind, lapply(names(modeles), function(k) {
  l <- variogramLine(modeles[[k]], maxdist = CUTOFF, n = 200); l$modele <- noms_modeles[[k]]; l
}))
g <- ggplot() + geom_point(data = as.data.frame(v_res), aes(dist / 1000, gamma, size = np)) +
  geom_line(data = courbes, aes(dist / 1000, gamma, colour = modele), linewidth = 0.9) +
  labs(x = "Distance h (km)", y = expression(gamma(h)), colour = "Modèle", size = "Couples",
       title = paste("Ajustement des modèles théoriques —", deparse(FORMULE)))
enregistrer(g, "B5_ajustement_modeles", 8, 5)

# Anisotropie : modèle sphérique ajusté séparément dans chaque direction
aniso <- do.call(rbind, lapply(c(0, 45, 90, 135), function(a) {
  vd <- v_dir[v_dir$dir.hor == a, ]
  m <- tryCatch(suppressWarnings(fit.variogram(vd, vgm(palier0 - pepite0, "Sph", portee0, pepite0))),
                error = function(e) NULL)
  data.frame(direction = a, portee_m = if (is.null(m)) NA else m$range[2],
             palier = if (is.null(m)) NA else sum(m$psill))
}))
rapport_aniso <- min(aniso$portee_m, na.rm = TRUE) / max(aniso$portee_m, na.rm = TRUE)
tableaux$B6_anisotropie <- cbind(aniso, rapport_min_max = rapport_aniso)
print(aniso)
ANISO <- is.finite(rapport_aniso) && rapport_aniso < 0.6
cat(sprintf("Rapport d'anisotropie (portée min / max) = %.2f => %s\n", rapport_aniso,
            if (ANISO) "anisotropie apparente, testée en validation croisée (attention : zone allongée E-O, peu de couples N-S à grande distance)"
            else "pas d'anisotropie nette : modèle isotrope retenu"))
DIR_MAX <- aniso$direction[which.max(aniso$portee_m)]   # direction de plus grande continuité

METHODE <- if (STATIONNAIRE) {
  "Krigeage ordinaire"
} else if (any(grepl("Alt", all.vars(FORMULE)))) {
  "Krigeage universel avec dérive externe (altitude) et dérive en X, Y"
} else {
  "Krigeage universel (dérive linéaire en X, Y)"
}
cat("=> Méthode de krigeage :", METHODE, "\n")

# =============================================================================
titre("C. INTERPOLATION ET VALIDATION")
# =============================================================================

# ---- C.b Validation croisée (leave-one-out) de chaque modèle
indicateurs <- function(cv) {
  e <- cv$residual; z <- cv$zscore
  c(ME = mean(e), MAE = mean(abs(e)), RMSE = sqrt(mean(e^2)), MSE_standardisee = mean(z),
    RMSSE = sqrt(mean(z^2)))
}
cv_modele <- function(m, form = FORMULE, donnees = sp_d) krige.cv(form, donnees, model = m, verbose = FALSE)
validation <- do.call(rbind, lapply(names(modeles), function(k) {
  data.frame(modele = noms_modeles[[k]], t(indicateurs(cv_modele(modeles[[k]]))))
}))
# Référence : krigeage ordinaire sur les températures brutes (ignore la tendance)
m_ok <- ajuster(v_brut, "Sph")
validation <- rbind(validation, data.frame(modele = "Réf. : krigeage ordinaire, sphérique, T brutes",
                                           t(indicateurs(krige.cv(T ~ 1, sp_d, model = m_ok, verbose = FALSE)))))
tableaux$C1_validation_croisee <- validation
print(validation, digits = 3)

# Choix : RMSE minimale parmi les modèles dont la RMSSE est raisonnable (0,7–1,3)
cand <- validation[seq_along(modeles), ]
cand$ok <- cand$RMSSE > 0.7 & cand$RMSSE < 1.3
k_best <- names(modeles)[if (any(cand$ok)) which(cand$ok)[which.min(cand$RMSE[cand$ok])] else which.min(cand$RMSE)]
MODELE <- modeles[[k_best]]

# Test d'un modèle anisotrope (même type, anisotropie géométrique) : retenu seulement s'il
# améliore la RMSE de validation croisée d'au moins 5 %
if (ANISO) {
  m_an <- MODELE
  m_an$ang1[2] <- DIR_MAX; m_an$anis1[2] <- max(0.2, rapport_aniso)
  m_an <- tryCatch(suppressWarnings(fit.variogram(v_res, m_an, fit.method = 7)), error = function(e) m_an)
  m_an$ang1[2] <- DIR_MAX; m_an$anis1[2] <- max(0.2, rapport_aniso)
  ind_an <- indicateurs(cv_modele(m_an))
  validation <- rbind(validation, data.frame(
    modele = sprintf("%s anisotrope (direction %d°, rapport %.2f)", noms_modeles[[k_best]], DIR_MAX, max(0.2, rapport_aniso)),
    t(ind_an)))
  tableaux$C1_validation_croisee <- validation
  if (ind_an["RMSE"] < 0.95 * validation$RMSE[validation$modele == noms_modeles[[k_best]]]) {
    MODELE <- m_an
    noms_modeles[[k_best]] <- paste(noms_modeles[[k_best]], "anisotrope")
    cat("=> Le modèle anisotrope améliore nettement la validation : il est retenu.\n")
  } else {
    cat("=> Le modèle anisotrope n'améliore pas nettement la validation : modèle isotrope conservé.\n")
  }
  print(validation, digits = 3)
}
cat("=> Modèle retenu :", noms_modeles[[k_best]], "\n   ", expression_modele(MODELE), "\n")

# Résidus du modèle retenu
cv_best <- cv_modele(MODELE)
r <- data.frame(id = d$id, X = d$X, Y = d$Y, observe = cv_best$observed, estime = cv_best$var1.pred,
                residu = cv_best$residual, zscore = cv_best$zscore)
tableaux$C2_residus_modele_retenu <- r
g <- ggplot(r, aes(observe, estime)) + geom_abline(linetype = "dashed") + geom_point() +
  geom_smooth(method = "lm", formula = y ~ x, se = FALSE, colour = "firebrick") + coord_equal() +
  labs(x = "Température observée (°C)", y = "Température estimée (°C)",
       title = "Validation croisée : estimé vs observé", subtitle = noms_modeles[[k_best]])
enregistrer(g, "C1_estime_vs_observe", 6, 6)
g <- ggplot(r, aes(residu)) + geom_histogram(bins = 15, fill = "grey80", colour = "grey30") +
  labs(x = "Erreur de validation croisée (°C)", y = "Effectif", title = "Distribution des erreurs")
enregistrer(g, "C2_histogramme_residus", 6, 4.5)
g <- ggplot(r, aes(X, Y)) + couche_zone() +
  geom_point(aes(colour = residu), size = 2.6) +
  scale_colour_gradient2(low = "navy", mid = "grey90", high = "firebrick", name = "Erreur (°C)") +
  axes_km + labs(title = "Carte des erreurs de validation croisée")
enregistrer(g, "C3_carte_residus", 9, 4.5)

# Influence des observations suspectes (et des parcelles > 500 m)
a_tester <- unique(c(suspects$id, d$id[d$Alt > 500]))
if (length(a_tester)) {
  garder <- !(d$id %in% a_tester)
  sp_sans <- sp_d[garder, ]
  v_sans <- variogram(FORMULE, sp_sans, cutoff = CUTOFF, width = LARGEUR)
  m_sans <- ajuster(v_sans, k_best)
  influence <- rbind(
    data.frame(jeu = "Toutes les parcelles", n = n, t(indicateurs(cv_best)),
               pepite = MODELE$psill[1], palier = sum(MODELE$psill), portee = MODELE$range[2]),
    data.frame(jeu = paste("Sans", paste(a_tester, collapse = ", ")), n = sum(garder),
               t(indicateurs(cv_modele(m_sans, donnees = sp_sans))),
               pepite = m_sans$psill[1], palier = sum(m_sans$psill), portee = m_sans$range[2]))
  tableaux$C3_influence_suspects <- influence
  print(influence, digits = 3)
}

# ---- C.a / C.d Grille de krigeage et cartes
zone_v <- vect(zone)
gabarit <- rast(ext(zone_v), resolution = RESOLUTION, crs = paste0("EPSG:", EPSG))
if (MNT_DISPO) {
  mnt <- project(rast(FICHIER_MNT), gabarit, method = "bilinear")
} else {
  mnt <- gabarit; values(mnt) <- NA
}
masque <- rasterize(zone_v, gabarit)
cellules <- which(!is.na(values(masque)))
xy <- xyFromCell(gabarit, cellules)
grille <- data.frame(X = xy[, 1], Y = xy[, 2], Alt = values(mnt)[cellules])
if (any(grepl("Alt", all.vars(FORMULE)))) grille <- grille[!is.na(grille$Alt), ]
coordinates(grille) <- ~X + Y; proj4string(grille) <- proj4string(sp_d)

cat("Krigeage sur", length(grille), "cellules de", RESOLUTION, "m...\n")
vers_raster <- function(valeurs, nom) {
  rr <- gabarit; values(rr) <- NA
  rr[cellFromXY(gabarit, coordinates(grille))] <- valeurs; names(rr) <- nom; rr
}
# Interpolation pour chaque modèle étudié (comparaison visuelle)
estimations <- lapply(names(modeles), function(k) {
  kr <- krige(FORMULE, sp_d, grille, model = modeles[[k]], debug.level = 0)
  vers_raster(kr$var1.pred, noms_modeles[[k]])
})
estimations <- rast(estimations)
df_est <- as.data.frame(estimations, xy = TRUE, na.rm = TRUE)
df_est <- reshape(df_est, direction = "long", varying = names(estimations), v.names = "T",
                  timevar = "modele", times = names(estimations), idvar = c("x", "y"))
g <- ggplot(df_est, aes(x / 1000, y / 1000, fill = T)) + geom_raster() + coord_equal() +
  facet_wrap(~modele, ncol = 2) + scale_fill_distiller(palette = "RdYlBu", name = "T (°C)") +
  labs(x = "X (km)", y = "Y (km)", title = "Krigeage avec chaque modèle théorique")
enregistrer(g, "C4_krigeage_par_modele", 10, 6)

# Modèle retenu : estimation + écart-type de krigeage
kr <- krige(FORMULE, sp_d, grille, model = MODELE, debug.level = 0)
r_est <- vers_raster(kr$var1.pred, "temperature_estimee")
r_sd  <- vers_raster(sqrt(pmax(kr$var1.var, 0)), "ecart_type_krigeage")

dessiner <- function(rr, titre_c, pal, nom_leg, nom_fic) {
  df <- as.data.frame(rr, xy = TRUE, na.rm = TRUE); names(df)[3] <- "v"
  g <- ggplot() + geom_raster(data = df, aes(x, y, fill = v)) +
    couche_zone("grey20") + geom_point(data = d, aes(X, Y), size = 0.8) + axes_km +
    scale_fill_distiller(palette = pal, name = nom_leg, direction = if (pal == "RdYlBu") -1 else 1) +
    labs(title = titre_c, subtitle = paste(METHODE, "—", noms_modeles[[k_best]]))
  enregistrer(g, nom_fic, 10, 5)
}
dessiner(r_est, "Températures de surface estimées — octobre 2026", "RdYlBu", "T (°C)", "C5_carte_temperature")
dessiner(r_sd, "Écart-type de krigeage (incertitude)", "YlOrRd", "σ (°C)", "C6_carte_incertitude")

# ---- Export des rasters (GeoTIFF, Float32, NoData = -9999)
fichiers <- c(
  file.path(RASTERS, "temperature_krigeage_utm30n.tif"),
  file.path(RASTERS, "ecart_type_krigeage_utm30n.tif"),
  file.path(RASTERS, "temperature_krigeage_wgs84.tif"),
  file.path(RASTERS, "ecart_type_krigeage_wgs84.tif"))
writeRaster(r_est, fichiers[1], overwrite = TRUE, datatype = "FLT4S", NAflag = -9999)
writeRaster(r_sd,  fichiers[2], overwrite = TRUE, datatype = "FLT4S", NAflag = -9999)
# Versions WGS 84 (EPSG:4326) pour l'affichage web dans AgriParcelles (F7)
writeRaster(project(r_est, "EPSG:4326", method = "bilinear"), fichiers[3], overwrite = TRUE,
            datatype = "FLT4S", NAflag = -9999)
writeRaster(project(r_sd, "EPSG:4326", method = "bilinear"), fichiers[4], overwrite = TRUE,
            datatype = "FLT4S", NAflag = -9999)

metadonnees <- c(
  "Cartes de krigeage des températures de surface (LST) — octobre 2026",
  "Zone : plaine de la Basse Moulouya (Garet, Bou Areg, Zebra, Triffa), Oriental, Maroc",
  sprintf("Données : 100 parcelles AgriParcelles, MODIS MOD11A2 v061 (moyenne jour/nuit), SRTM %s",
          if (MNT_DISPO) "(dérive externe)" else "(non utilisé sur la grille)"),
  paste("Méthode :", METHODE),
  paste("Tendance :", deparse(FORMULE)),
  paste("Modèle de variogramme :", noms_modeles[[k_best]]),
  paste(" ", expression_modele(MODELE)),
  sprintf("Validation croisée : ME = %.3f ; MAE = %.3f ; RMSE = %.3f ; RMSSE = %.3f °C",
          indicateurs(cv_best)["ME"], indicateurs(cv_best)["MAE"], indicateurs(cv_best)["RMSE"],
          indicateurs(cv_best)["RMSSE"]),
  sprintf("Résolution : %d m ; NoData : -9999 ; type : Float32", RESOLUTION),
  "Systèmes : *_utm30n.tif = WGS 84 / UTM zone 30N (EPSG:32630) ; *_wgs84.tif = WGS 84 (EPSG:4326)",
  "temperature_krigeage : température estimée (°C) ; ecart_type_krigeage : écart-type de krigeage (°C)",
  paste("Produit le", format(Sys.time(), "%d/%m/%Y %H:%M"), "par geostat/scripts/04_analyse_geostat.R"))
writeLines(metadonnees, file.path(RASTERS, "LISEZMOI_rasters.txt"), useBytes = TRUE)

tableaux$C4_modele_retenu <- data.frame(element = c("methode", "tendance", "modele", "expression",
                                                    "pepite", "palier", "portee_pratique_m"),
  valeur = c(METHODE, deparse(FORMULE), noms_modeles[[k_best]], expression_modele(MODELE),
             MODELE$psill[1], sum(MODELE$psill), portee_pratique(MODELE)))
write_xlsx(tableaux, file.path(RACINE, "geostat", "resultats", "resultats_geostat.xlsx"))

titre("SYNTHÈSE")
cat("Normalité :", if (NORMAL) "acceptée" else "rejetée", "\n")
cat("Tendance  :", deparse(FORMULE), "\n")
cat("Anisotropie :", if (ANISO) "à discuter" else "non retenue", sprintf("(rapport %.2f)", rapport_aniso), "\n")
cat("Méthode   :", METHODE, "\n")
cat("Modèle    :", noms_modeles[[k_best]], "\n")
print(round(indicateurs(cv_best), 3))
cat("\nFigures   :", FIG, "\nTableaux  :", file.path(RACINE, "geostat", "resultats", "resultats_geostat.xlsx"),
    "\nRasters   :", RASTERS, "\n")
