import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/screens/patio_screen.dart' show DialogoSolicitudOt;
import 'package:stx_control_patio/taller/ordenes_screen.dart' show FallasOt;
import 'package:stx_control_patio/theme.dart';

Future<void> _montar(WidgetTester t, Widget w, double ancho, {Brightness brillo = Brightness.light}) async {
  await t.binding.setSurfaceSize(Size(ancho, 1000));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(theme: temaStx(brillo), home: w));
  await t.pump(const Duration(milliseconds: 100));
  expect(t.takeException(), isNull);
}

void main() {
  for (final ancho in [340.0, 1100.0]) {
    testWidgets('Solicitud de OT con varias fallas (ancho $ancho)', (t) async {
      Map<String, dynamic>? r;
      await _montar(
        t,
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async => r = await showDialog<Map<String, dynamic>>(
                  context: c,
                  builder: (_) => const DialogoSolicitudOt(numero: '702', tipo: 'tractocamion', falla: 'Fuga de aire'),
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
        ancho,
        brillo: Brightness.dark,
      );
      await t.tap(find.text('Abrir'));
      await t.pumpAndSettle();
      expect(find.text('Fuga de aire'), findsOneWidget); // lo que escribió el guardia
      await t.tap(find.text('Frenos y aire'));
      await t.ensureVisible(find.text('Agregar otra falla'));
      await t.tap(find.text('Agregar otra falla'));
      await t.pump();
      await t.ensureVisible(find.widgetWithText(TextField, '¿Qué tiene?').at(1));
      await t.enterText(find.widgetWithText(TextField, '¿Qué tiene?').at(1), 'No prenden las luces');
      await t.ensureVisible(find.text('Eléctrico y luces').last);
      await t.tap(find.text('Eléctrico y luces').last);
      await t.pump();
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('Enviar solicitud'));
      await t.tap(find.text('Enviar solicitud'));
      await t.pumpAndSettle();
      expect(r!['fallas'], [
        {'sistema': 'Frenos y aire', 'falla': 'Fuga de aire'},
        {'sistema': 'Eléctrico y luces', 'falla': 'No prenden las luces'},
      ]);
    });

    testWidgets('Fallas reportadas en la OT (ancho $ancho)', (t) async {
      String? pasada = 'nada';
      await _montar(
        t,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(12),
            child: FallasOt(
              puedePasar: true,
              alPasar: (f) => pasada = f,
              fallas: const [
                {'id': 'f1', 'sistema': 'Frenos y aire', 'falla': 'Fuga de aire', 'origen': 'operador',
                  'reporto': 'Juan Pérez (tel. 8671112233)', 'creado_en': '2026-12-28T16:00:00Z', 'tarea_id': 't1'},
                {'id': 'f2', 'sistema': null, 'falla': 'Espejo roto', 'origen': 'caseta', 'reporto': null,
                  'creado_en': '2026-12-28T17:00:00Z', 'tarea_id': null},
                {'id': 'f3', 'sistema': 'Llantas', 'falla': 'Ponchada eje 2', 'origen': 'despacho',
                  'reporto': 'Despacho Uno', 'creado_en': '2026-12-28T18:00:00Z', 'tarea_id': null},
              ],
            ),
          ),
        ),
        ancho,
      );
      expect(find.text('Fallas reportadas (3)'), findsOneWidget);
      expect(find.textContaining('Reportó Juan Pérez'), findsOneWidget);
      expect(find.textContaining('Reportó caseta'), findsOneWidget);
      expect(find.byTooltip('Ya es tarea'), findsOneWidget);
      await t.tap(find.byTooltip('Pasar a tarea').first);
      expect(pasada, 'f2');
      await t.tap(find.text('Todas a tareas (2)'));
      expect(pasada, isNull);
      expect(t.takeException(), isNull);
    });
  }
}
