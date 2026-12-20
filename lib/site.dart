import 'package:flutter/foundation.dart' show kIsWeb;

const _kSiteEnv = String.fromEnvironment('SITE_URL');
const kTemporarySite = 'https://davenji-official.github.io/haitiket/';

/// Adresse publique de l'application, SANS dépendre d'un nom de domaine choisi :
///  1) --dart-define=SITE_URL=https://votre-domaine/ (quand vous aurez un domaine officiel, un seul secret à changer) ;
///  2) sur le web : l'adresse réellement utilisée par le visiteur (github.io aujourd'hui, votre domaine demain) ;
///  3) sinon (application mobile) : l'adresse temporaire.
String siteBase() {
  if (_kSiteEnv.isNotEmpty) return _kSiteEnv.endsWith('/') ? _kSiteEnv : '$_kSiteEnv/';
  if (kIsWeb) {
    final u = Uri.base;
    if (u.host.endsWith('github.io') && u.pathSegments.isNotEmpty && u.pathSegments.first.isNotEmpty) {
      return '${u.origin}/${u.pathSegments.first}/';
    }
    return '${u.origin}/';
  }
  return kTemporarySite;
}

/// Lien d'invitation : s'ouvre sur l'inscription avec le code déjà rempli.
String referralLink(String code) => '${siteBase()}?ref=${Uri.encodeComponent(code)}';
