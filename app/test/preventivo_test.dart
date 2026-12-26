import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/ordenes_screen.dart' show PermisosOt;
import 'package:stx_control_patio/taller/preventivo_screen.dart';
import 'package:stx_control_patio/theme.dart';

// Los JSON salen de las funciones del preventivo en la base de pruebas.
Object _leer(String n) => jsonDecode(File('test/datos/$n.json').readAsStringSync()) as Object;
Map<String, dynamic> _json(String n) => Map<String, dynamic>.from(_leer(n) as Map);
List<Map<String, dynamic>> _lista(String n) => [for (final m in _leer(n) as List) Map<String, dynamic>.from(m as Map)];

const _permisos = PermisosOt(administra: true, autoriza: false);

Future<void> _montar(WidgetTester t, Widget w, double ancho) async {
  await t.binding.setSurfaceSize(Size(ancho, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(theme: temaStx(Brightness.light), home: w));
  await t.pump(const Duration(milliseconds: 100));
  expect(t.takeException(), isNull);
}

void main() {
  for (final ancho in [340.0, 1100.0]) {
    testWidgets('Lista del preventivo con filtros (ancho $ancho)', (t) async {
      final d = _lista('preventivo');
      await _montar(t, PreventivoScreen(permisos: _permisos, cargar: () async => d), ancho);
      final conVencidos = d.where((u) => ((u['vencidos'] as num?) ?? 0) > 0).length;
      expect(find.text('Con vencidos ($conVencidos)'), findsOneWidget);
      await t.tap(find.text('Con vencidos ($conVencidos)'));
      await t.pump();
      expect(t.takeException(), isNull);
      await t.tap(find.textContaining('Sin dato ('));
      await t.pump();
      expect(t.takeException(), isNull);
    });

    testWidgets('Servicios de un tracto: elegir y botón de OT (ancho $ancho)', (t) async {
      final d = _json('prev_702');
      await _montar(t, PreventivoUnidadScreen(unidadId: 'x', permisos: _permisos, cargar: () async => d), ancho);
      await t.scrollUntilVisible(find.text('Filtro de aire'), 300);
      expect(find.text('Filtro de aire'), findsOneWidget);
      expect(find.text('No aplica'), findsWidgets);
      await t.scrollUntilVisible(find.byType(Checkbox).first, -300);
      final casillas = find.byType(Checkbox);
      if (casillas.evaluate().isNotEmpty) {
        await t.tap(casillas.first);
        await t.pump();
        expect(find.textContaining('(1)'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('Tracto con OT preventiva e historial (ancho $ancho)', (t) async {
      final d = _json('prev_701');
      await _montar(t, PreventivoUnidadScreen(unidadId: 'x', permisos: _permisos, cargar: () async => d), ancho);
      await t.scrollUntilVisible(find.text('Servicios hechos'), 300);
      expect(t.takeException(), isNull);
    });

    testWidgets('Plan de servicios (ancho $ancho)', (t) async {
      final plan = _json('prev_plan');
      await _montar(t, PlanServiciosScreen(cargar: () async => plan), ancho);
      expect(find.text('Servicio de motor (aceite y filtros)'), findsOneWidget);
      await t.tap(find.text('Servicio de motor (aceite y filtros)'));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Editar servicio'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Cancelar'));
      await t.pump(const Duration(milliseconds: 400));
    });

    testWidgets('Cumplimiento del preventivo (ancho $ancho)', (t) async {
      final rep = _json('prev_reporte');
      await _montar(t, CumplimientoPreventivoScreen(cargar: (_, _) async => rep), ancho);
      expect(find.text('Servicios hechos'), findsWidgets);
      expect(find.text('Preventivas'), findsOneWidget);
    });
  }
}
