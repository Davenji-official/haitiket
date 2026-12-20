# HAITIKET V84 — livraison

⚠️ Aucun compilateur Flutter/Dart n'était disponible pendant l'écriture : le code est relu mais **non compilé** et le SQL **non exécuté**.
Le premier build GitHub fera foi : si une étape est rouge, copiez la première ligne « Error: » du log.

## Fichiers à pousser sur GitHub (mêmes chemins)
CRÉER :
- supabase/migrations/0075_v84_transfers_audits_dossier_shop_purge.sql
- lib/ui/admin_dossier.dart
- docs/V84_LIVRAISON.md

REMPLACER :
- .github/workflows/build.yml
- pubspec.yaml            (ajoute pdf + printing)
- lib/mapbox.dart         (secours gratuit OSRM / OpenRouteService / Nominatim / Esri)
- lib/data/repo.dart
- lib/ui/wallet_transfer.dart
- lib/ui/shell.dart
- lib/ui/screens6.dart
- lib/ui/admin2.dart
- lib/ui/admin_pro.dart
- lib/ui/admin_screen.dart
- supabase/functions/plopplop-wallet/index.ts

## À faire côté Supabase (dans cet ordre)
1. SQL Editor : exécuter 0075 (après 0074). Rejouable sans danger.
2. Redéployer la fonction `plopplop-wallet`.

## Secrets GitHub (Settings → Secrets → Actions)
Déjà utilisés : SUPABASE_URL, SUPABASE_ANON_KEY, MAPBOX_TOKEN, ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS.
Nouveau (facultatif) : ORS_KEY (clé gratuite openrouteservice.org, 3e moteur d'itinéraire).
Sans les secrets ANDROID_KEYSTORE_*, l'AAB n'est PAS accepté par Google Play.

## Où récupérer les fichiers
- APK + AAB : onglet Releases (tag apk-latest) et Actions → run → Artifacts « haitiket-android ».
- Web : GitHub Pages (job « web »).

## Ce qui a été corrigé / ajouté
- Solde « Mes soldes » de la barre latérale : affichait les centimes bruts ; utilise maintenant le même format que le portefeuille.
- Envoi d'argent : suggestions pendant la frappe (nom complet, numéro HT-xxxxxx, téléphone, e-mail), minimum 1 HTG / 1 USD, notification ratée n'annule plus un transfert, verrou des comptes dans un ordre fixe. Chaque compte reçoit un numéro HT-100001…
- Audits V21 / V24 / V28 / V29 : chaque contrôle est isolé ; une table ou colonne absente est listée dans « Contrôles non exécutables » au lieu de faire planter l'audit.
- Fiche 360° : bouton « Dossier complet » (profil, KYC avec images, boutiques, commandes, portefeuille, adresses, tickets, avis, signalements, journal), impression PDF, suppression ciblée (fichier KYC, dossier KYC, adresse, ticket, avis, notification) avec motif journalisé.
- Boutiques : « Supprimer définitivement » efface même avec historique (boutiques de test), après saisie du nom exact ; les écritures de portefeuille sont conservées.
- Paiements : dépôts KashPaw, carte (Square, débitée en USD) et « tous les moyens » ajoutés. Les RETRAITS restent MonCash/NatCash : l'API PlopPlop ne documente pas d'autre méthode de retrait.
- Cartes : Mapbox d'abord, puis OSRM public, puis OpenRouteService ; recherche d'adresse Mapbox puis Nominatim ; satellite Esri sans jeton.
- Android : build APK + AAB, signature de l'AAB, minSdk 23, analyse non bloquante, artefacts publiés.

## Limites honnêtes
- MapLibre GL / bâtiments 3D vectoriels : non fait (plugin natif à risque sans compilation). Satellite haute résolution + itinéraires temps réel existent déjà.
- OSRM public = serveur de démonstration sans garantie : hébergez le vôtre avant un fort trafic.
- Le workflow Android était rouge pour une cause que je n'ai pas pu voir (pas de log) : les durcissements ajoutés sont des hypothèses.
- La suppression forcée d'une boutique est destructive : testez d'abord sur une boutique de test.
