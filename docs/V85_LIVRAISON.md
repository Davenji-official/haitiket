# HAITIKET V85 — livraison (à appliquer après V84)
⚠️ Code non compilé ni exécuté ici (pas de Flutter/Supabase). Le build GitHub fera foi.

## Ordre d'application
1. Supabase SQL Editor : exécuter `supabase/migrations/0076_v85_publish_requires_payment_kyc_names_fees.sql` (après 0075).
2. Redéployer les fonctions `plopplop-wallet` et `bazik-pay`.
3. Pousser les fichiers du zip, laisser GitHub construire APK + AAB + web.

## Corrigé
- Carte refusée : Plop Plop n'autorise pas `carte` ni `all` pour votre marchand. Autorisés : kashpaw, moncash, moncash_ussd, natcash, natcash_ussd, paye_pou_mwen, autre_paieme. L'application propose maintenant exactement ces moyens. Pour la carte Visa/Mastercard : demandez à Plop Plop d'activer `carte` sur votre compte marchand, puis on la remet (1 ligne).
- Publication sans abonnement : le contrôle est maintenant dans la base (trigger). Boutique pro : abonnement payé obligatoire pour publier. Bazar : paiement de l'annonce obligatoire. Un compte Bazar ne peut plus publier en Marketplace. `enforce_shop_plan` est forcé à `true`. Les produits d'une boutique dont l'abonnement a expiré sont masqués.
- KYC : CIN/NINU et permis = recto + verso obligatoires ; passeport = page photo seule. Contrôlé côté serveur. L'admin voit le verso (liste KYC, dossier complet, PDF).
- Mot de passe admin : « Mot de passe incorrect. Réessayez. » ; messages clairs pour trop de tentatives / compte non admin / erreur serveur.
- Noms uniques : boutiques (déjà garanti, + suggestions) et utilisateurs (nouveau : index unique insensible à la casse et aux espaces). Nom pris → message + 4 suggestions disponibles, à l'inscription, au changement de profil et à la création de boutique. Les doublons EXISTANTS : le compte le plus ancien garde son nom, les autres reçoivent leur numéro HT en suffixe.
- Liens : l'application n'impose plus davenji-official.github.io. `lib/site.dart` utilise l'adresse réellement ouverte (web) ou le secret `SITE_URL` (quand vous aurez un domaine, changez seulement ce secret). Lien de parrainage `?ref=CODE` (bouton lien dans Parrainage) qui ouvre l'inscription avec le code rempli.
- Boutique de test non supprimable : vous n'avez pas collé le message affiché ; la suppression forcée de V84 (bouton « Supprimer définitivement », nom exact à retaper) règle le cas « fermée mais avec historique ». Si l'erreur persiste, envoyez le texte exact.

## Frais d'envoi d'argent (nouveau, réglable)
Admin → Réglages : `p2p_fee_bps` (100 = 1 %), `p2p_fee_min_htg_minor`, `p2p_fee_min_usd_minor`. Défaut : 0 (gratuit). Le frais s'ajoute au montant, est débité à l'expéditeur et affiché avant confirmation. Revenus : voir la requête SQL en bas de 0076.

## Tarifs actuellement fixés dans le code / la base (valeurs par défaut)
| Poste | Valeur | Où la changer |
|---|---|---|
| Commission sur chaque vente (Marketplace et Bazar) | 2 % (`commission_bps`=200), surchargeable par produit, catégorie ou boutique (`commission_rules`) | Admin → Réglages / règles |
| Abonnement boutique pro | 20 USD / mois ou 200 USD / an | `shop_fee_usd`, `shop_fee_yearly_usd` |
| Annonce Bazar | 2 USD par période de 14 jours | `bazar_fee_usd` |
| Livraison | prix proposé par le livreur et choisi par le client ; part plateforme 0 % (`delivery_flat_minor`=0) | — |
| Envoi d'argent entre utilisateurs | 0 (modifiable, voir ci-dessus) ; plafond quotidien `p2p_daily_limit_*` | Réglages |
| Conversion HTG/USD | 0 (`wallet_conversion_fee_bps`) ; taux via `usd_htg_rate` | Réglages |
| Dépôt (recharge) | aucun frais côté Haitiket ; frais éventuels = ceux de Plop Plop | contrat Plop Plop |
| Retrait | frais renvoyés par Plop Plop et répercutés à l'utilisateur (ex. 12,50 sur 500 = 2,5 %) | contrat Plop Plop |

Revenus réels de la plateforme : je ne les connais pas (pas d'accès à votre base). Ils se calculent ainsi : commissions (2 % des ventes livrées) + abonnements boutiques + annonces Bazar + éventuels frais d'envoi. La marge brute = ces revenus − frais Plop Plop sur dépôts/retraits − coûts d'hébergement/SMS/notifications ; le tableau « Revenus » de l'administration (V78) donne les trois premiers.

## V85b (correctifs)
- Exécuter aussi `supabase/migrations/0077_v85b_admin_unlock_bazar_fix.sql` (après 0076).
- Mot de passe admin faux : erreur « multiple assignments to same column "failed" » = bug de la fonction SQL d'origine, corrigé dans 0077.
- Publication Bazar : règles produits réécrites (0077). Si l'erreur « row-level security » persiste : exécuter `docs/DIAGNOSTIC_BAZAR.sql` et envoyer le résultat.
- Android : erreur `compileSdk 36` (file_picker compilé en android-34) corrigée dans le workflow par un script d'initialisation Gradle.
- Plop Plop : la seule modification de V85 est la liste des moyens de dépôt (celle que le serveur Plop Plop autorise). La carte nécessite l'activation de « carte » par Plop Plop sur votre compte marchand.

## V85c
- Exécuter `0078_v85c_bazar_personal_shop_reactivate.sql` (après 0077) et redéployer `plopplop-wallet`.
- Bazar « row-level security … products » : la boutique personnelle Bazar n'était plus « active » ; elle est réactivée automatiquement (0078).
- Plop Plop : « Paye pou mwen » / « Autre moyen » sont refusés par l'API (valeurs valides : moncash, moncash_ussd, natcash, natcash_ussd, kashpaw, carte, all). Retirés. La carte reste cachée tant que Plop Plop ne l'autorise pas ; une fois activée, ajouter `--dart-define=ENABLE_CARD=true` au build.
