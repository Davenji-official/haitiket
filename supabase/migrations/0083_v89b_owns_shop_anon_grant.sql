-- HAITIKET V89b — correctif urgent : les visiteurs NON connectés ne voyaient plus aucun produit
-- (« permission denied for function _owns_shop_v85 »). La règle de sécurité des produits appelle cette fonction
-- pour tout le monde, y compris les visiteurs ; elle renvoie simplement « faux » quand personne n'est connecté.
grant execute on function public._owns_shop_v85(uuid, boolean) to anon;
grant execute on function public._owns_shop_v85(uuid, boolean) to authenticated;
