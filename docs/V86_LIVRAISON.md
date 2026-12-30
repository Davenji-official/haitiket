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

## V87 — Forfait Bazar
- Exécuter `supabase/migrations/0080_v87_bazar_pass_one_payment.sql` (après 0079).
- 2 USD (`bazar_fee_usd`) = UN forfait par personne, 14 jours, jusqu'à 10 annonces. Forfait actif = publier une nouvelle annonce est gratuit. À l'expiration, un seul paiement réactive toutes les annonces publiées.
- Les personnes qui avaient déjà des annonces payées encore valides sont reprises sans repayer.

## V88
- Exécuter `supabase/migrations/0081_v88_bazar_delivery_search_dashboard.sql` (après 0080).
- Livraison Bazar : RETOUR à la règle d'origine (V86 l'avait exclue par erreur d'interprétation) : l'acheteur choisit retrait chez le particulier ou livraison HAITIKET, les livreurs sont alertés comme pour une boutique.
- Espace vendeur : produits cliquables (voir / modifier), classés par rayon ; bascule « Ma boutique / Mon Bazar » si la personne a les deux ; carte de taux USD aussi pour le Bazar ; carte comparative « Passez à la boutique pro » pour les particuliers.
- Badges : Boutique officielle (vert), Boutique pro (bleu), Bazar · Particulier (violet).
- Accueil : bandeau « À découvrir » défilant (aléatoire, glissable) ; toucher un produit = voir/acheter, ouvrir la boutique ou le Bazar, contacter le vendeur, favori, copier le lien.
- Recherche : suggestions (articles, rayons, boutiques et Bazars) + recherches fréquentes (anonymisées, sans e-mail ni numéro).
- Encarts « Vous êtes commerçant ? » / « Vous êtes particulier ? » masqués quand la personne a déjà son espace ouvert (réapparaissent après fermeture définitive).
- Conditions d'utilisation et politique de confidentialité réécrites (`auth_screens.dart`). À faire relire par un juriste haïtien avant publication.

## V89
- Exécuter `supabase/migrations/0082_v89_fx_two_rates_bazar_pass_banner.sql` (après 0081).
- Accueil : le bandeau défilant n'apparaît que s'il y a au moins 5 produits (sinon un produit unique se répétait).
- Recherche : bouton « effacer », terme conservé dans la barre du Marketplace (plus de résultats « collés »).
- Conversion HTG <-> USD : deux taux séparés `fx_usd_to_htg` et `fx_htg_to_usd` (Admin > Réglages). Si aucun taux n'existait, 130 est utilisé au départ : à vérifier/modifier. La conversion ne plante plus si la notification échoue.
- Forfait Bazar : grande bannière violette avec bouton de paiement (RPC `pay_bazar_pass_from_wallet`) ; bannière verte quand le forfait est actif.
- Verrouillage de l'application : code PIN (4-6 chiffres) ou schéma + biométrie (Android), depuis Profil > « Sécurité ». Nouveaux paquets : `crypto`, `local_auth` ; le workflow patche MainActivity (FlutterFragmentActivity) et la permission USE_BIOMETRIC.
- Network : un livreur approuvé voit directement ses missions + la gestion de ses moyens de transport.
- Profil : libellé « Téléphone d'appel (peut être différent de WhatsApp) » ; les contacts de livraison proposent déjà « Appeler » (téléphone) et « WhatsApp » séparément.

## V92
- Exécuter `supabase/migrations/0085_v91_conversion_min_kyc_admin_edit_ambiance.sql` (après 0084).
- Conversion : minimum = équivalent de 1 USD (USD : 1 USD ; HTG : montant qui donne au moins 1 USD au taux actuel).
- Dossier complet (admin) : modifier le profil, modifier les informations du dossier KYC, remplacer ou ajouter une pièce (appareil photo, galerie ou fichier), y compris pour les dossiers déjà soumis ; chaque action exige un motif et est journalisée.
- Ambiances : Admin > « Ambiances & animations ». 22 thèmes (Indépendance, drapeau, Thanksgiving, Noël, Halloween, nouvel an, réveillon, fêtes des pères / mères / agriculture / travail, Saint-Valentin, petites amies, copains, sida, Black Friday, événement spécial, mauvais temps, cyclone, catastrophe, deuil, personnalisé). Particules animées, bandeau avec code promo, animal qui traverse l'écran, thèmes sobres en gris, programmation début/fin, aperçu en direct, musique (liste de liens MP3, lecture lancée par le visiteur).
- Nouveau paquet : `audioplayers` (musique). En cas de problème de build : supprimer `audioplayers` de pubspec.yaml et le bloc `_MusicButton` de lib/ambiance.dart.

## V93 (migration 0086)
- Messagerie : UNE bulle par paire d'utilisateurs (les nouveaux produits évoqués s'ajoutent comme cartes dans la même bulle) ; répondre à un message (appui long) ; stickers/émojis ; liens cliquables. Les anciennes conversations en double restent telles quelles.
- Diffusion : début/fin programmables, suppression d'un envoi (avec ou sans retrait des notifications), nettoyage d'anciens historiques. Nécessite pg_cron pour les envois programmés.
- Livreur : interrupteurs « appel direct » et « WhatsApp » (Network).
- Bazar : la photo de profil du particulier devient le logo de son Bazar.
- NON fait : statuts de boutique (type WhatsApp) ; chiffrement de bout en bout.

## V94 (migration 0087)
- Correctif de build : import manquant (gestures) dans chat_extras.dart.
- Accueil : flux aléatoire à chaque ouverture (boutiques et Bazars différents, boutique officielle toujours présente), étagères « Les plus vendus » et par rayon ; bandeau défilant réécrit (animation, sans défilement programmé) ; le clavier se ferme au défilement.
- Bazar : les cartes tiennent compte du forfait actif (« Publier (gratuit) ») ; maximum d'annonces affiché d'après le réglage bazar_max_listings ; suppression d'un produit rendue fiable.
- Status de boutique : photo, texte/émojis, lien, produit, repartage ; 24 h ; réservé à la boutique officielle et aux boutiques pro au forfait payé. Vidéo : non incluse.

## V95 (migration 0088)
- Bazar : actions visibles sur chaque annonce (modifier, SUPPRIMER) — le menu à trois points était rogné par la largeur de la carte ; suppression aussi depuis la fenêtre d'appui sur la carte.
- Status : tout vendeur actif (boutique officielle, pro, Bazar) peut publier photo / VIDÉO (30 s, 30 Mo) / texte / lien / produit ; visibles seulement par les abonnés de la boutique et son propriétaire (Marketplace en haut de page + page de la boutique) ; j'aime, réponse au vendeur (notification), repartage par tout abonné qui a une boutique ou un Bazar actif ; le propriétaire voit ses status, leurs likes et réponses depuis l'espace vendeur. Nouveau paquet : video_player.
- Accueil : « Voir plus » sur chaque flux (7 / 30 / 90 jours).
- Livraison Bazar : rappel au vendeur à la commande payée (la mission s'ouvre quand il marque « Prête »). Diagnostic : docs/DIAGNOSTIC_BAZAR_LIVRAISON.sql.
- Réglages de livraison / préparation visibles aussi pour le Bazar.

## V96 (migration 0089)
- Status : réservés à la boutique officielle et aux boutiques professionnelles au forfait payé (le Bazar n'en publie plus ; les utilisateurs ne publient pas : ils réagissent, répondent, partagent). Plusieurs photos/vidéos à la fois, textes et stickers déplaçables, réactions emoji, nombre et liste des personnes qui ont vu.
- Tableau « Bazar vs Boutique pro » complété avec tous les accès.

## V97 (migration 0090)
- Messagerie : retirer une discussion efface aussi son historique pour vous.
- Bazar : fermer ou rouvrir un Bazar annule le forfait payé ; il faut en payer un nouveau. Boutique pro : l'abonnement est lié à la boutique, une nouvelle boutique repart sans abonnement.
- Livreurs : plus de blocage par GPS ni par distance (cause des « missions invisibles ») ; alerte de tous les livreurs approuvés ; un nouveau livreur reçoit les missions déjà ouvertes ; proposer son prix et choisir une offre sans exiger le GPS.
- Livreur : numéro d'appel et numéro WhatsApp distincts.
- Produits : galerie plein écran avec zoom et navigation entre photos/vidéos sans quitter la galerie.
- Status : bouton « Ajouter » dans la rangée du Marketplace pour les boutiques pro ; anneau de status autour du logo de la boutique.

## V98 (migration 0091)
- Missions : un livreur voit et reçoit les missions seulement s'il est disponible, avec une position GPS de moins de 20 minutes et à moins de 30 km (réglages courier_gps_max_minutes et courier_alert_radius_km). Bouton « Trouver les missions dans ma zone ».
- Un livreur qui entre dans une zone ou devient disponible reçoit les missions ouvertes de cette zone.
- Une seule offre en attente par livreur ; mission attribuée = retirée des écrans et notifications des autres ; désistement = offres annulées + livreurs de la zone alertés de nouveau ; rappels au client pour choisir.
- Collecte / remise confirmées : notification, son et vibration des DEUX côtés ; bannière « Ouvrir ».
- Notifications : chaque type mène à la bonne page selon le rôle (acheteur, vendeur, livreur).
- « Collecte » affichée seulement quand le colis est prêt ; code de remise client seulement quand il est utilisable ; code de collecte vendeur seulement à l'étape « Prête ».
