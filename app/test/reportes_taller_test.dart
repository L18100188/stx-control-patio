import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/ordenes_screen.dart' show PermisosOt;
import 'package:stx_control_patio/taller/reportes_screen.dart';
import 'package:stx_control_patio/theme.dart';

// Los JSON salen de reporte_taller_ordenes/unidades/mecanicos() de la base de pruebas.
List<Map<String, dynamic>> _lista(String n) => [
      for (final m in jsonDecode(File('test/datos/$n.json').readAsStringSync()) as List) Map<String, dynamic>.from(m as Map)
    ];

void main() {
  test('Cada columna del Excel se puede calcular con los datos del servidor', () {
    for (final (vista, archivo) in [('ordenes', 'rt_ordenes'), ('unidades', 'rt_unidades'), ('mecanicos', 'rt_mecanicos')]) {
      for (final f in _lista(archivo)) {
        for (final c in columnasReporteTaller[vista]!) {
          expect(() => c.$2(f), returnsNormally, reason: '$vista · ${c.$1}');
        }
      }
    }
    expect(columnasReporteTaller['ordenes']!.length, greaterThanOrEqualTo(25));
  });

  for (final ancho in [380.0, 1200.0]) {
    testWidgets('Reportes de taller: por OT, unidades y mecánicos (ancho $ancho)', (t) async {
      await t.binding.setSurfaceSize(Size(ancho, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final pedidos = <String>[];
      await t.pumpWidget(MaterialApp(
        theme: temaStx(Brightness.light),
        home: ReportesTallerScreen(
          permisos: const PermisosOt(administra: true, autoriza: true),
          cargar: (vista, _, _) async {
            pedidos.add(vista);
            return _lista('rt_$vista');
          },
        ),
      ));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(pedidos, ['ordenes']);
      final ots = _lista('rt_ordenes');
      expect(find.text('${ots.length}'), findsWidgets);
      expect(find.text('Refacciones'), findsOneWidget);
      expect(find.textContaining(ots.first['folio_texto'] as String), findsOneWidget);

      // Solo cajas
      await t.tap(find.text('Tractos y cajas'));
      await t.pumpAndSettle();
      await t.tap(find.text('Solo cajas').last);
      await t.pumpAndSettle();
      final cajas = ots.where((o) => o['unidad_tipo'] == 'caja').length;
      expect(find.text('$cajas'), findsWidgets);

      // Buscar
      await t.enterText(find.byType(TextField), 'zzzz-no-existe');
      await t.pump();
      expect(find.text('Sin datos en el periodo'), findsOneWidget);
      await t.enterText(find.byType(TextField), '');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Unidades'));
      await t.pumpAndSettle();

      await t.tap(find.text('Unidades'));
      await t.pump(const Duration(milliseconds: 100));
      expect(pedidos.last, 'unidades');
      expect(find.text('Externo y otros'), findsOneWidget);
      expect(find.textContaining('correctivas'), findsWidgets);

      await t.ensureVisible(find.text('Mecánicos'));
      await t.pumpAndSettle();
      await t.tap(find.text('Mecánicos'));
      await t.pump(const Duration(milliseconds: 100));
      expect(pedidos.last, 'mecanicos');
      expect(find.textContaining('OT atendidas'), findsWidgets);
      expect(t.takeException(), isNull);
    });
  }
}
