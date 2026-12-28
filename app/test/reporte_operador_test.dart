import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/screens/reporte_falla_screen.dart';
import 'package:stx_control_patio/taller/link_operadores_screen.dart';
import 'package:stx_control_patio/theme.dart';

Future<void> _montar(WidgetTester t, Widget w, double ancho, {Brightness brillo = Brightness.light}) async {
  await t.binding.setSurfaceSize(Size(ancho, 1600));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(theme: temaStx(brillo), home: w));
  await t.pump(const Duration(milliseconds: 100));
  expect(t.takeException(), isNull);
}

/// Lleva a la vista un elemento de la lista (que se arma conforme se recorre).
Future<void> _ver(WidgetTester t, Finder f) async {
  final lista = find.byType(Scrollable).first;
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(f, 300, scrollable: lista);
  }
  await t.ensureVisible(f);
  await t.pump();
}

void main() {
  for (final ancho in [340.0, 1100.0]) {
    testWidgets('Operador reporta una falla sin cuenta (ancho $ancho)', (t) async {
      Map<String, dynamic>? enviado;
      await _montar(
          t,
          ReporteFallaScreen(enviar: (p) async {
            enviado = p;
            return {'folio_texto': 'OT-000123', 'nueva': true};
          }),
          ancho,
          brillo: Brightness.dark);
      // Sin llenar: no se envía
      await _ver(t, find.text('Enviar reporte'));
      await t.tap(find.text('Enviar reporte'));
      await t.pump();
      expect(enviado, isNull);
      expect(find.text('Escribe el número'), findsOneWidget);
      await _ver(t, find.text('Caja'));
      await t.tap(find.text('Caja'));
      await t.pump();
      await t.tap(find.text('Caja'));
      await t.enterText(find.widgetWithText(TextFormField, 'Número de caja'), 'c-100');
      await t.enterText(find.widgetWithText(TextFormField, 'Tu nombre'), 'Juan Pérez');
      await t.enterText(find.widgetWithText(TextFormField, 'Tu teléfono (10 dígitos)'), '867 111 2233');
      await _ver(t, find.text('Eléctrico y luces'));
      await t.tap(find.text('Eléctrico y luces'));
      // Caja: no salen motor ni cabina
      expect(find.text('Motor'), findsNothing);
      await t.enterText(find.widgetWithText(TextField, '¿Qué tiene?').first, 'Luces traseras fundidas');
      await _ver(t, find.text('Agregar otra falla'));
      await t.tap(find.text('Agregar otra falla'));
      await t.pump();
      expect(find.text('Falla 2'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, '¿Qué tiene?').at(1), 'Lona rota');
      // Una tercera vacía no se manda
      await _ver(t, find.text('Agregar otra falla'));
      await t.tap(find.text('Agregar otra falla'));
      await t.pump();
      await _ver(t, find.text('Enviar reporte'));
      await t.tap(find.text('Enviar reporte'));
      await t.pump();
      expect(find.text('Dinos si la unidad puede rodar'), findsOneWidget);
      await _ver(t, find.text('Sí puede'));
      await t.tap(find.text('Sí puede'));
      await t.pump();
      await _ver(t, find.text('Enviar reporte'));
      await t.tap(find.text('Enviar reporte'));
      await t.pumpAndSettle();
      expect(enviado, isNotNull);
      expect(enviado!['tipo'], 'caja');
      expect(enviado!['numero'], 'c-100');
      expect(enviado!['fallas'], [
        {'sistema': 'Eléctrico y luces', 'falla': 'Luces traseras fundidas'},
        {'sistema': null, 'falla': 'Lona rota'},
      ]);
      expect(enviado!['puede_rodar'], true);
      expect(find.text('¡Reporte enviado!'), findsOneWidget);
      expect(find.textContaining('OT-000123'), findsOneWidget);
      await t.tap(find.text('Reportar otra falla'));
      await t.pump();
      expect(find.text('Enviar reporte'), findsOneWidget);
      expect(find.text('Falla 2'), findsNothing);
      // nombre y teléfono se quedan para el siguiente reporte
      expect(find.text('Juan Pérez'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Link para operadores con QR y últimos reportes (ancho $ancho)', (t) async {
      await _montar(
          t,
          LinkOperadoresScreen(
            cargar: () async => {
              'activo': true,
              'reportes': [
                {
                  'unidad': '702', 'unidad_tipo': 'tractocamion', 'nombre': 'Operador Uno', 'telefono': '8671234567',
                  'registrado': true, 'sistema': 'Frenos y aire', 'falla': 'Fuga de aire', 'puede_rodar': false,
                  'fotos': 2, 'nueva_ot': true, 'ot': 'OT-000123', 'creado_en': '2026-12-28T16:00:00Z',
                },
              ],
            },
          ),
          ancho);
      await t.pump();
      expect(find.text('Recibir reportes en línea'), findsOneWidget);
      expect(find.text('Tracto 702 · Frenos y aire'), findsOneWidget);
      expect(find.textContaining('operador registrado'), findsOneWidget);
      expect(find.textContaining('Solicitud OT-000123'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
