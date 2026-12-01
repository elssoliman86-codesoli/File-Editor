import 'package:flutter/material.dart';

abstract final class AppPalette {
  static const deepNavy = Color(0xFF0A1020);
  static const navy2 = Color(0xFF101A33);
  static const charcoal = Color(0xFF161B28);
  static const charcoalHi = Color(0xFF1E2535);
  static const electricBlue = Color(0xFF2F7BFF);
  static const cyan = Color(0xFF31D4FF);
  static const textPrimary = Color(0xFFF2F5FF);
  static const textSecondary = Color(0xFFA8B3CF);
  static const success = Color(0xFF2ECC8F);
  static const warning = Color(0xFFFFB020);
  static const error = Color(0xFFFF5C6C);
  static const paper = Color(0xFFF5F6FA);

  /// Selectable accent colours (Settings → appearance).
  static const accents = <Color>[
    electricBlue,
    Color(0xFF14B8A6), // teal
    Color(0xFF8B5CF6), // violet
    Color(0xFFF43F5E), // rose
    Color(0xFFF59E0B), // amber
    Color(0xFF22C55E), // green
  ];
}
