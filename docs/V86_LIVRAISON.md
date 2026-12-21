# HAITIKET V86 — Bazar / boutiques / livreurs
⚠️ Non compilé ni exécuté ici. Ordre : 0079 dans Supabase (après 0078) → pousser les fichiers → laisser GitHub construire.

## Fait
- Espace vendeur : produits et annonces en GRILLE avec photos (badge Publié / Masqué / Non payé, stock +/- , interrupteur, menu : modifier, gros, variantes, supprimer).
- Bazar ≠ boutique : plus de badge « Boutique vérifiée » (supprimé aussi en base pour les espaces Bazar), plus de page boutique (fiche produit, recherche, carte), plus de coupons / gros / marque / livreurs rattachés / tarif USD vendeur. Libellé « Espace Bazar actif · particulier ». Bouton « Fermer mon Bazar ».
- Bazar invisible côté livreurs (liste des missions + alertes) — côté base.
- Plafond de 10 annonces Bazar par personne (réglage `bazar_max_listings`), message : supprimer une annonce ou ouvrir une boutique pro.
- Création du Bazar : le NOM est demandé (nom unique), y compris après fermeture d'un ancien Bazar (le Bazar fermé est recréé avec le nouveau nom).
- Séparation : le Marketplace n'affiche que les produits de boutiques pro, le Bazar que les annonces de particuliers ; seule la boutique officielle HAITIKET apparaît dans les deux.
- Abonnement impayé : grand encadré rouge « Abonnement requis pour publier » + cartes de paiement mensuel / annuel remontées en haut de l'espace boutique.
- Network : livreur déjà approuvé → plus de candidature ni de KYC ; seulement modifier / ajouter ses moyens de transport (plusieurs possibles). KYC déjà envoyé ou approuvé → plus de formulaire.

## À savoir
- Une commande Bazar n'est plus proposée aux livreurs : remise en main propre ou livraison organisée par le vendeur.
- Cartes : déjà en place = Mapbox → OSRM → OpenRouteService, satellite Esri sans clé, itinéraires temps réel. NON fait : MapLibre GL / bâtiments 3D vectoriels (plugin natif trop risqué sans compilateur).
