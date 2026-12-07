import 'package:flutter/material.dart';

/// Palette Léo IPTV — dérivée du logo lion :
/// indigo profond + violet royal, rehaussés d'or ambré.
class LeoColors {
  LeoColors._();

  /// Indigo profond du lion — fonds principaux.
  static const background = Color(0xFF0C0A1A);

  /// Surface des cartes et panneaux.
  static const surface = Color(0xFF181430);

  /// Surface surélevée (dialogs, menus).
  static const surfaceHigh = Color(0xFF221C42);

  /// Violet royal — couleur primaire de la marque.
  static const violet = Color(0xFF6C2BD9);

  /// Violet clair — focus, états actifs (visible à distance).
  static const violetBright = Color(0xFF9D6CFF);

  /// Or ambré du lion — accents, favoris, sélections.
  static const amber = Color(0xFFF5A524);

  /// Or clair — petits highlights.
  static const gold = Color(0xFFFFD60A);

  /// Texte principal.
  static const textPrimary = Color(0xFFF2EFFA);

  /// Texte secondaire.
  static const textSecondary = Color(0xFFA9A3C7);
}
