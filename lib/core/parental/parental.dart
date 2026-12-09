import 'package:shared_preferences/shared_preferences.dart';

/// Contrôle parental — masquage du contenu adulte.
///
/// Usage familial (exigence n°1 de James) : les catalogues IPTV grand
/// public contiennent systématiquement des catégories adultes visibles par
/// défaut — inacceptable avec des enfants. Le verrou se pilote par un PIN
/// à 4 chiffres ; une fois activé, les catégories adultes et tout leur
/// contenu disparaissent des listes, grilles et recherches.
class ParentalControl {
  static const _pinKey = 'parental_pin';
  static const _enabledKey = 'parental_enabled';

  /// Mots-caractéristiques des catégories adultes, en minuscules.
  /// Volontairement restrictifs pour éviter les faux positifs
  /// ("adulthood" dans un titre de documentaire ne doit rien masquer —
  /// on cible les marqueurs typiques des panels IPTV).
  static final _adultPattern = RegExp(
    r'(^|[\s|\-_\[\(])(adult[es]?\d*|xxx|18\+|21\+|porn|erotic|hentai|adulte|sex|sexy|x\-rated|pour adultes)([\s\]|\)\-_]|$)',
    caseSensitive: false,
  );

  static bool isAdultCategoryName(String name) =>
      _adultPattern.hasMatch(name.toLowerCase());

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  static Future<bool> hasPin() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_pinKey) ?? '').isNotEmpty;
  }

  /// Active le verrou avec un PIN. Le PIN n'est pas un secret militaire —
  /// c'est un obstacle domestique contre une manipulation enfant — mais on
  /// évite quand même de le stocker en clair lisible : empreinte simple.
  static Future<void> enable(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pinKey, _hashPin(pin));
    await prefs.setBool(_enabledKey, true);
  }

  /// Désactive si le PIN est correct. Retourne vrai si désactivé.
  static Future<bool> disable(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_pinKey) ?? '';
    if (stored.isEmpty || stored != _hashPin(pin)) return false;
    await prefs.setBool(_enabledKey, false);
    return true;
  }

  /// Vérifie un PIN sans rien changer (pour déverrouiller ponctuellement).
  static Future<bool> checkPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_pinKey) ?? '';
    return stored.isNotEmpty && stored == _hashPin(pin);
  }

  /// Change le PIN — exige l'ancien.
  static Future<bool> changePin(String oldPin, String newPin) async {
    if (!await checkPin(oldPin)) return false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pinKey, _hashPin(newPin));
    return true;
  }

  static String _hashPin(String pin) {
    // FNV-1a 64 bits + sel fixe applicatif : pas de crypto forte requise
    // pour un PIN domestique, juste pas de clair lisible dans les prefs.
    var hash = 0xcbf29ce484222325;
    const prime = 0x100000001b3;
    final input = 'leo-parental:$pin';
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * prime) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16);
  }
}
