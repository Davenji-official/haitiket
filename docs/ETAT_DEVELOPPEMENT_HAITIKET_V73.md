# HAITIKET V73 — livraison, contacts, centre de contrôle admin

**Aucune compilation Flutter ni exécution SQL n'a été possible dans l'environnement de création** (pas de Flutter/Dart/PostgreSQL).
Tout est à valider : `flutter analyze` (GitHub Actions) puis migration sur un Supabase de test.

## Livré
1. **Livraison HAITIKET** : `create_orders` ne lève plus « aucun tarif configuré ». Le tarif forfaitaire devient optionnel
   (`delivery_flat_minor`, défaut 0). Le livreur propose son prix/délai, le client choisit une offre, l'écart est réglé via le portefeuille (mécanisme V14/0030 existant).
2. **Contacts** : colonne `profiles.whatsapp`, RPC `order_contacts` / `job_contacts` (réservées aux participants d'une commande payée),
   boutons Appeler + WhatsApp dans le suivi client, les missions du livreur et les commandes du vendeur. Champ WhatsApp dans le profil.
3. **Présence** : `touch_presence()` appelé toutes les 60 s ; « en ligne » = vu il y a < 3 min.
4. **Centre de contrôle admin** (`lib/ui/admin_pro.dart`) : Analytique (16 indicateurs + 6 graphiques + statuts), Clients (recherche nom/e-mail/téléphone/WhatsApp/ville/ID,
   filtres en ligne/actifs/inactifs/bloqués/vendeurs/livreurs, fiche 360°, modification, blocage, rôles, appel/WhatsApp, **prise de contrôle**),
   Commandes, Catalogue (produits + catégories CRUD), Diffusion, Réglages libres, et « Modules » = les 18 onglets existants.
5. **Prise de contrôle** : Edge Function `admin-impersonate` (motif obligatoire, journal d'audit, refus sur les admins), bandeau rouge « Quitter ».
6. **Diffusion** : notification à tous / clients / vendeurs / livreurs / actifs / inactifs avec image, lien https, coupon, bandeau global optionnel.
7. **APK** : signature permanente + numéro de version croissant (`docs/APK_INSTALLATION.md`). **Guides** : servis par GitHub Pages (+ repli raw GitHub) et lien ajouté au menu.

## Déploiement
1. SQL : exécuter `supabase/migrations/0064_admin_pro_delivery_contacts_v73.sql`.
2. `supabase functions deploy admin-impersonate`.
3. Secrets GitHub `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`.
4. Push sur `main` → build Web + APK. Activer GitHub Pages (Source : GitHub Actions).

## Audit du cahier des charges (état honnête)
| Section | État |
|---|---|
| 3 Auth/rôles/profil | Présent (limitation des tentatives de connexion : **absente**) |
| 5 Catalogue/variantes/stock | Présent (V58/V59) |
| 6–7 Boutiques, abonnements, Bazar (14 j, purge 30 j) | Présent, cron `purge_expired_bazar` ; rappels d'expiration à vérifier |
| 8–9 Panier, commandes, stock atomique | Présent |
| 10–12 Portefeuilles HTG/USD, commissions | Présent ; revalider en staging (scripts V35/V38) |
| 11 Pay'm Plop Plop / Bazik | Plop Plop présent ; **Bazik à ne pas proposer tant que non testé** |
| 13 Livraison, offres, affectation atomique | Corrigé V73 |
| 14 Centres, partenaires, tournées multi-commandes | **Partiel** (pas d'interface de tournées complète) |
| 15–16 Carte, PIN, QR | Présent |
| 17 Messagerie | Présent ; **mentions** absentes |
| 18 Notifications | Internes OK ; **push système (Firebase) non intégré** |
| 19 Favoris, avis, coupons, parrainage | Présent |
| 20 Administration | Refondu V73 |
| 21–22 Support, litiges, KYC, antifraude | Présent ; antifraude automatique limité |
| 24–25 RLS, intégrité | Présent ; tester SELECT/INSERT/UPDATE/DELETE inter-comptes |
| 29 Tests obligatoires | **Non exécutés** — à faire sur appareils réels |

## Pourquoi « Guides » semblait absent
L'écran existait (Accueil → bouton Guides) mais ouvrait des PDF sur `github.com/.../raw/main/guides/`. Si le dépôt est privé ou si le dossier
`guides/` n'est pas poussé, le lien échoue. V73 : lien dans le menu + PDF publiés sur GitHub Pages via le workflow.

## V74
* Fiche 360° : cause du bug = fonction SQL STABLE qui écrit dans le journal ; corrigée (0064 + 0065). Ajouts : KYC, adresses, tickets, signalements, journal, message individuel, réinitialisation du mot de passe, suppression de compte.
* Boutique officielle sur la carte : position réglable dans Admin → Boutique officielle (coordonnées ou GPS) ; pin vert « vérifié ».
* Alertes de livraison : notifications correctes (prix à proposer), client averti à chaque offre, livreur averti quand son offre est retenue, son + vibration à l'arrivée d'une mission (écran livreur ouvert).
* Anti-force-brute de connexion : blocage progressif après 5 échecs.

## V75
* Push FCM : `lib/push.dart`, fonction Edge `send-push`, table `push_tokens` (voir docs/CONFIGURATION_FIREBASE_PUSH.md).
* QR sécurisé (HKT1:<commande>:<code>) affiché par `showPin`, scanné par le livreur (`confirm_*_qr`), journal `qr_scan_log`. Le code à 6 chiffres reste disponible.
* Centres logistiques, tournées multi-commandes, scans (admin → Logistique ; livreur → « Mes tournées »).
* Antifraude automatique (doubles paiements, coupons, parrainage, remboursements, codes erronés) + écran admin.
* Mentions @prénom / @tous dans la messagerie (notification).
* Alertes de mission filtrées par distance (réglage courier_alert_radius_km, défaut 15 km), repli sur tous les livreurs disponibles.
* Position des boutiques pro : précision ~1 m ; particuliers : ~100 m.
* Carte client rafraîchie toutes les 30 s + GPS continu ; carte LIVE admin (livreurs, missions, livraisons, boutiques, centres) toutes les 10 s.
* Fournisseur de cartes/itinéraires configurable (secrets MAP_TILE_URL, ROUTE_BASE_URL).
* Mode nuit (menu) : filtre d'inversion global, photos préservées.

## V76
* Prise de contrôle : comptes bloqués/supprimés par l'admin (session de support 20 min, rétablissement automatique) — migration 0067 + fonction Edge mise à jour.
* Mode nuit : vrai thème sombre (palette dynamique C.*, reconstruction complète à la bascule) à la place du filtre « négatif ». Fond de carte sombre par filtre de tuiles.
* Carte client : GPS direct au chargement, cap, cercle de précision, suivi caméra, panneau de navigation (distance, durée, heure d'arrivée, vitesse), réacheminement automatique hors itinéraire, durée par mode (marche/moto/voiture).

## V77
* Fiche 360° : explications claires quand prise de contrôle/blocage sont désactivés (son propre compte, compte administrateur) ; blocage/suppression possibles sur un autre admin ; messages d'erreur précis (fonction non déployée, migration manquante, console verrouillée).
* Masquage des soldes : mémorisé sur l'appareil, partagé entre le menu et l'écran Portefeuille (bouton Masquer/Afficher).
* Retrait en boutique : le vendeur peut scanner le QR du client (`confirm_handover_qr`).
* Admin → Commandes : « Débloquer le code » et « Forcer la remise » (motif obligatoire, journalisé) — migration 0068.

## V78
* Commissions par produit / catégorie / boutique (priorité produit > catégorie > boutique > défaut), calculées ligne par ligne dans `create_orders` ; écran Admin → Commissions. Boutique officielle exemptable (règle boutique à 0 %).
* Revenus de HAITIKET en direct (commissions gagnées/à venir, abonnements, Bazar, boutique officielle), actualisés toutes les 10 s ; graphiques interactifs (survol/toucher, animation, point « en direct »).
* Boutique officielle : propriétaire visible et transférable (Admin → Modules → Boutique officielle).
* Livreur : arrêt fiable (`courier_withdraw_self_v78`) et bouton « Redevenir livreur ».
* Messagerie : carte produit (photo, prix, stock, caractéristiques, bouton « Voir le produit »), partage de produit, pièces jointes photo/vidéo/fichier (bucket privé `chat-media`).
* Formats d'image : JPEG/JPG, PNG, WebP, AVIF, GIF acceptés (AVIF : affichage selon l'appareil).
* Carte : directions virage par virage (OSRM), distance au prochain virage, avancement automatique.

## V79
* Recharges Plop Plop : rapprochement administrateur (Admin > Recharges), journal de chaque appel du webhook, vérification automatique toutes les 15 s dans le Portefeuille, notifications « Recharge confirmée / Retrait effectué », config.toml (verify_jwt=false pour les webhooks).
* Notifications : un toucher ouvre l'écran concerné (produit, boutique, commande/suivi, conversation, portefeuille, mission, support, lien) — liste de notifications et notifications push.

## V80
* Missions livreur : créées dès le PAIEMENT (plus seulement à la confirmation du vendeur), position de la boutique facultative, GPS valide 10 min (réglage `courier_gps_max_minutes`), rattrapage des commandes déjà payées, diagnostic « pourquoi aucune mission » dans l'espace livreur.
* Coordonnées obligatoires (appel + WhatsApp) et adresse de livraison obligatoire (garde serveur avant paiement), type de lieu (domicile, adresse précise, point de rencontre, école, travail, autre), repère, destinataire.
* Livraison immédiate (~45 min indicatif) vs standard (délai de préparation du vendeur) ; prix d'immédiat fixé par le vendeur (acceptation par le livreur) ou offres des livreurs.
* Fiche complète de commande pour client, vendeur et livreur affecté (photos/vidéos, adresse, contacts) ; aperçu pour les livreurs non affectés.
* Liens Telegram et chaîne WhatsApp (accueil + menu).
* Paiements : délai de création 40 s (NatCash/MonCash), message du fournisseur affiché en cas de refus.

## V81 — Commande IMMÉDIATE / STANDARD (retrait et livraison)
* Type de commande choisi au panier, pour le retrait COMME pour la livraison. Immédiate : objectif indicatif 45 min, sans garantie, uniquement si la boutique accepte l'immédiat ET si tous les produits sont marqués « immédiat possible ». Standard : délai de préparation annoncé par le vendeur (par produit ou par défaut boutique, de la minute à plusieurs jours).
* Estimation affichée avant de commander = préparation + trajet (distance boutique→destination) + attente éventuelle de livreur (disponibilité réelle) ; dépassement de l'objectif signalé honnêtement.
* Vendeur : réglages boutique (délai standard, accepter l'immédiat, préparation immédiate, prix de livraison immédiate) + options par produit ; alerte prioritaire « Commande IMMÉDIATE » ; badge sur la liste des commandes.
* Livreur : missions immédiates en premier et signalées ; bouton « Ignorer » ; alerte « Aucun livreur pour l'instant » envoyée au client (délai réglable).
* Retards : échéance de remboursement immédiate = 4 h (réglage `late_immediate_hours`) ; standard = préparation annoncée + délai habituel.

## V82
* Migration 0071 corrigée (erreur de parenthèses SQL) ; contrôleur de syntaxe passé sur 0060-0073.
* Prix de livraison = TOUJOURS proposé par les livreurs (client choisit). Le vendeur peut fixer uniquement un SUPPLÉMENT d'immédiat. Standard = prix normal des articles.
* Délai de préparation standard en minutes/heures/jours (jusqu'à 10 jours).
* Réaffectation du livreur (libération par le livreur, demande du client, réouverture admin) avec remboursement tracé du prix de livraison ; refus de mission persistant ; références comptables uniques par offre.
* Codes PIN/QR : génération aléatoire forte + validité (réglage pin_validity_hours, 48 h) avec renouvellement automatique.
* Conversion HTG <-> USD entre portefeuilles au taux de l'administration (usd_htg_convert_rate, frais optionnels) ; taux USD propre à chaque boutique (paiement en gourdes d'une commande en USD, conversion tracée).
* Boutique : rayons par catégorie ; badge « OFFICIELLE » sur la carte.
* Plop Plop : vérification des recharges limitée (45 min, 3 max, toutes les 30 s) pour ne pas saturer le fournisseur.

## V83
* CORRECTIF CRITIQUE : le prix de livraison choisi fait désormais partie du paiement de la commande (écriture ORDER ajustée, historique conservé). Avant, la collecte était bloquée (« paiement vérifié introuvable ») dès qu'un livreur était choisi ; remboursements et litiges comparaient aussi ce montant.
* La mission s'ouvre quand le colis est PRÊT ; pré-alerte « immédiat » dès le paiement.
* Livreur qui abandonne : mission revisible, nouvelle proposition possible. Codes par rôle (vendeur = collecte, client = remise). Diagnostic de collecte pour le livreur.
* Catégories (À payer, Payées/Nouvelles, En préparation, Prêtes, En livraison, Terminées, Annulées) pour clients, vendeurs et missions du livreur ; historique videable ; commandes non payées encore réservées visibles dans « À payer ».
* Notifications : suppression réelle + « Tout effacer ».
* Suivi de progression pour client, vendeur et livreur ; navigation DANS la plateforme (itinéraire, directions, obstacles signalés par les utilisateurs et évités quand une alternative existe).
* Transfert d'argent entre utilisateurs ; livreurs attitrés (boutique et utilisateur) ; poids des colis ; délais standard jusqu'à 12 mois ; estimation du vendeur affichée sur la fiche produit.

## V84 — Mapbox partout
* `lib/mapbox.dart` : fonds de carte (clair, sombre, satellite, navigation), itinéraires avec trafic en temps réel, tracé coloré selon la circulation, obstacles passés en exclusion, géocodage (recherche d'adresses et adresse d'un point), attribution.
* Appliqué à : carte boutiques/Bazar, sélecteur de destination (recherche d'adresse), suivi de commande (livreur → client avec trafic et durée), navigation intégrée, carte live admin (satellite), position de la boutique et de la boutique officielle (choix sur carte).
* Secret GitHub facultatif `MAPBOX_TOKEN` (le jeton public est aussi dans le code) ; voir docs/MAPBOX.md.
