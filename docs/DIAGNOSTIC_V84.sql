-- Lecture seule : à coller dans Supabase > SQL Editor pour vérifier que la V84 est bien installée.
select 'fonctions V84' as controle, count(*) filter (where proname in
 ('search_wallet_recipients','wallet_transfer','admin_user_dossier_v84','admin_dossier_delete_v84','admin_force_purge_shop_v84',
  'run_wallet_integrity_audit_v21','run_financial_reconciliation_v24','run_commercial_flow_audit_v28','run_launch_readiness_audit_v29','_audit_cnt')) || ' / 10 attendues' as resultat
from pg_proc where pronamespace = 'public'::regnamespace;
select 'colonne user_number' as controle, exists(select 1 from information_schema.columns where table_name='profiles' and column_name='user_number')::text as resultat;
select 'profils sans numéro' as controle, count(*)::text as resultat from public.profiles where user_number is null;
select 'bucket kyc-private' as controle, exists(select 1 from storage.buckets where id='kyc-private')::text as resultat;
