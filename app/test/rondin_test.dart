import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/screens/conteo_screen.dart';
import 'package:stx_control_patio/theme.dart';

/// El área del rondín no debe desbordarse en teléfonos chicos con letra grande,
/// y con algo "Mal" debe pedir el comentario antes de guardar.
void main() {
  for (final (ancho, escala) in [(320.0, 1.25), (412.0, 1.0)]) {
    testWidgets('Área del rondín sin desbordes: ancho $ancho, letra x$escala', (tester) async {
      tester.view.physicalSize = Size(ancho, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final guardados = <(List<bool>, String)>[];
      await tester.pumpWidget(MaterialApp(
        theme: temaStx(Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(size: Size(ancho, 900), textScaler: TextScaler.linear(escala)),
          child: Scaffold(
            body: ListView(children: [
              TarjetaAreaRondin(
                area: const {'id': 10, 'orden': 10, 'nombre': 'Área de descanso de operadores'},
                guardado: null,
                onGuardar: (m, c) async {
                  guardados.add((m, c));
                  return true;
                },
              ),
            ]),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);

      // Marca "Mal" en buen estado y "Bien" en las demás: no se guarda sin comentario
      await tester.tap(find.text('Mal').first);
      for (var i = 1; i < 4; i++) {
        await tester.tap(find.text('Bien').at(i));
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(guardados, isEmpty);
      expect(find.text('¿Qué está mal? *'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Baches en subida');
      await tester.pump();
      await tester.tap(find.text('Guardar área'));
      await tester.pumpAndSettle();
      expect(guardados.single.$1, [false, true, true, true]);
      expect(guardados.single.$2, 'Baches en subida');
      expect(tester.takeException(), isNull);
    });
  }
}
