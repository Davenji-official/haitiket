# HAITIKET — audit de pré-lancement (V91)

Méthode : relecture statique du code et des 84 migrations SQL, scans automatiques. AUCUN test sur votre base ni sur un téléphone n'a été exécuté : cet audit ne remplace pas une recette (test de bout en bout) avant la production.

## Résultats du scan automatique
- Tables SQL créées : toutes ont la sécurité par ligne (RLS) activée.
- Fonctions SECURITY DEFINER : toutes fixent `search_path` (protection contre le détournement de schéma).
- 75 fonctions n'avaient pas de retrait explicite du droit d'exécution pour les visiteurs ; 38 fonctions réservées aux comptes connectés sont maintenant verrouillées (0084). Les fonctions nécessaires aux visiteurs (lecture des produits, recherche, noms disponibles) restent ouvertes volontairement.

## Problèmes trouvés et corrigés
1. « Je ne veux plus être livreur » : déclencheur KYC partagé entre boutiques et livreurs qui lisait `is_official` sur une table qui n'a pas ce champ. Réécrit (0084).
2. « Code oublié » sur l'écran de verrouillage : la fenêtre s'ouvrait hors du navigateur de pages et ne s'affichait pas. Corrigé.
3. « Confirmer la conversion » sans effet : l'erreur s'affichait derrière la fenêtre. Les erreurs sont maintenant écrites dans la fenêtre (conversion et envoi d'argent).
4. Remboursement des retards : il ne partait que si quelqu'un ouvrait l'application. Il est maintenant exécuté côté serveur toutes les 5 minutes (nécessite l'extension pg_cron activée dans Supabase).
5. Réaffectation du livreur : messages précis selon l'état de la mission ; si le colis est déjà collecté, l'administration est alertée.
6. Boutique officielle : son propriétaire n'a plus de forfait Bazar à payer.
7. Codes de collecte / remise : un code déjà utilisé s'affiche grisé « Code déjà utilisé » ; un double code est refusé par le serveur.
8. Chronomètre de commande (écoulé / restant / retard) pour le client et le vendeur.

## Comportements vérifiés dans le code (non testés en réel)
- Retard : remboursement automatique si l'échéance (+ retard de trafic déclaré) est dépassée, sauf litige ouvert, vendeur/livreur déjà crédités, ou commande en livraison depuis moins de 24 h après l'échéance.
- Les fonds du vendeur et du livreur en attente sont annulés lors d'un remboursement ; le stock est restitué.
- Litiges : résolution et exécution du remboursement côté administration existent (admin_resolve_dispute, admin_execute_wallet_refund). À tester avec un vrai litige.

## Ce que je n'ai PAS pu faire ni vérifier
- Compiler l'application, exécuter les migrations, tester les paiements Plop Plop réels, les notifications, la biométrie.
- Le chronomètre côté livreur (les missions n'exposent pas l'échéance) : non fait.
- Son de confirmation : son système court + vibration sur Android ; pas de son sur le web.
- Le cas « livreur indisponible mais mission refusée » : la base n'autorise la réaffectation qu'avant la collecte confirmée par le code du vendeur. Si votre cas est avant ce code, envoyez-moi le statut de la mission (requête dans docs/DIAGNOSTIC_LIVREUR.sql).

## Liste de contrôle avant production
1. Supabase : sauvegardes quotidiennes activées ; extension pg_cron active ; SMTP personnalisé (e-mails de réinitialisation) ; Site URL et Redirect URLs corrects.
2. Plop Plop : « carte » activée sur le compte marchand si vous voulez la carte bancaire ; webhook configuré.
3. Google Play : AAB signé avec votre clé d'upload ; fiche avec politique de confidentialité hébergée en ligne.
4. Juridique : faire relire conditions et confidentialité par un juriste haïtien.
5. Recette : parcours complet à 4 comptes (acheteur, boutique pro, Bazar, livreur) : commande, paiement, collecte par code, remise par code, litige, remboursement, retrait.
6. Surveillance : consulter chaque jour Admin > audits (V24, V28, V29, portefeuilles).
