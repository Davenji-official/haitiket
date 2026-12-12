# Mapbox dans HAITIKET

Toutes les cartes (boutiques, Bazar, livraison, suivi de commande, navigation, panneau d'administration) passent par `lib/mapbox.dart`.

| Fonction | API Mapbox |
|---|---|
| Fonds de carte clair / sombre (mode nuit) / satellite / « navigation » avec trafic | Raster Tiles API (styles streets-v12, dark-v11, satellite-streets-v12, navigation-day/night-v1) |
| Itinéraires et durée avec le trafic en temps réel, directions en français, obstacles à éviter (`exclude=point()`) | Directions API, profil `driving-traffic` |
| Tracé coloré selon la circulation (fluide / modéré / dense / bloqué) | Directions API, annotation `congestion` |
| Recherche d'adresses en Haïti (autocomplétion) et adresse d'un point GPS | Geocoding API v6 |

## Jeton
* Le jeton `pk.…` est PUBLIC : il est fait pour être dans l'application. Il est inscrit par défaut dans `lib/mapbox.dart` ; vous pouvez le remplacer sans modifier le code avec le secret GitHub `MAPBOX_TOKEN`.
* **Protégez-le** (compte Mapbox > Tokens > votre jeton > « URL restrictions ») : autorisez `https://davenji-official.github.io/*` (puis votre futur domaine). Sans restriction, quelqu'un peut copier le jeton et consommer votre quota.
* N'utilisez JAMAIS un jeton secret `sk.…` dans l'application.
* Quotas et prix : voir mapbox.com/pricing (les offres gratuites changent : vérifiez avant le lancement et surveillez la consommation dans votre compte).
* Si le jeton est absent ou invalide, les cartes retombent sur OpenStreetMap et les itinéraires affichent « indisponible » sans rien inventer.
