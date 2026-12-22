import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/diesel_screen.dart';
import 'package:stx_control_patio/theme.dart';

void main() {
  final datos = <String, dynamic>{
    'capacidad': 20000,
    'minimo': 4000,
    'nivel': 12500,
    'medicion_litros': 10000,
    'medicion_en': '2026-12-20T15:00:00Z',
    'entradas_desde': 6000,
    'salidas_desde': 3500,
    'cargas_desde': 7,
    'ultimo_totalizador': 197264,
    'precio_litro': 24.5,
  };

  for (final (ancho, escala, modo) in [(320.0, 1.3, Brightness.light), (800.0, 1.0, Brightness.dark)]) {
    testWidgets('Tanque sin desbordes: ancho $ancho', (tester) async {
      tester.view.physicalSize = Size(ancho, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: temaStx(modo),
        home: MediaQuery(
          data: MediaQueryData(size: Size(ancho, 1000), textScaler: TextScaler.linear(escala)),
          child: Scaffold(body: SingleChildScrollView(child: TarjetaTanque(t: datos, onMedir: () {}))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('≈ 12,500 L'), findsOneWidget);
      expect(find.text('63% de 20,000 L'), findsOneWidget);
    });
  }

  testWidgets('Tanque sin medición ni capacidad', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: TarjetaTanque(t: const {}, onMedir: () {}))),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Sin medición'), findsOneWidget);
  });
}
