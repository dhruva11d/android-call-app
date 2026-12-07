import 'package:flutter/material.dart';

class ThemeConst {
  static const Color seed = Color(0xFF1F6F5C);
  static const Color hangUp = Color(0xFFD32F2F);
  static const Color accept = Color(0xFF2E7D32);
  static const Color callBackground = Color(0xFF101413);

  static final ThemeData lightThemeData = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: seed),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
  );
}
