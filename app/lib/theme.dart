import 'package:flutter/material.dart';

const _azulStx = Color(0xFF1B3550);

ThemeData temaStx(Brightness brillo) {
  final esquema = ColorScheme.fromSeed(seedColor: _azulStx, brightness: brillo);
  return ThemeData(
    colorScheme: esquema,
    useMaterial3: true,
    appBarTheme: AppBarTheme(
      backgroundColor: brillo == Brightness.light ? _azulStx : esquema.surface,
      foregroundColor: Colors.white,
    ),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
    ),
  );
}
