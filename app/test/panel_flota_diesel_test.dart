import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/flota_screen.dart';
import 'package:stx_control_patio/taller/ordenes_screen.dart' show PermisosOt;
import 'package:stx_control_patio/taller/panel_taller_screen.dart';
import 'package:stx_control_patio/taller/reportes_diesel_screen.dart';
import 'package:stx_control_patio/theme.dart';
import 'package:stx_control_patio/widgets/resumen_taller.dart';

// Los JSON salen de panel_taller(), flota_taller() y reporte_diesel() de la base de pruebas.
Map<String, dynamic> _json(String n) =>
    Map<String, dynamic>.from(jsonDecode(File('test/datos/$n.json').readAsStringSync()) as Map);
List<Map<String, dynamic>> _lista(String n) => [
      for (final m in jsonDecode(File('test/datos/$n.json').readAsStringSync()) as List) Map<String, dynamic>.from(m as Map)
    ];

const _permisos = PermisosOt(administra: true, autoriza: true);

Widget _app(Widget hijo, {double ancho = 400}) => MaterialApp(
      theme: temaStx(Brightness.light),
      home: MediaQuery(data: MediaQueryData(size: Size(ancho, 900)), child: hijo),
    );

void main() {
  for (final ancho in [320.0, 900.0]) {
    testWidgets('Panel en la pantalla principal de taller (ancho $ancho)', (t) async {
      final d = _json('panel');
      String? abierta;
      await t.binding.setSurfaceSize(Size(ancho, 900));
      await t.pumpWidget(_app(
          Scaffold(body: ListView(children: [ResumenTaller(cargar: () async => d, onAbrir: () {}, onAbrirOt: (id) => abierta = id)])),
          ancho: ancho));
      await t.pump(const Duration(milliseconds: 600));
      expect(t.takeException(), isNull);
      expect(find.text('Panel de taller'), findsOneWidget);
      expect(find.text('Por autorizar'), findsOneWidget);
      final urg = (d['urgentes'] as List);
      if (urg.isNotEmpty) {
        await t.tap(find.textContaining((urg.first as Map)['folio'] as String).first);
        expect(abierta, (urg.first as Map)['id']);
      }
      await t.binding.setSurfaceSize(null);
    });
  }

  for (final ancho in [380.0, 1200.0]) {
    testWidgets('Panel de taller con datos reales (ancho $ancho)', (t) async {
      final d = _json('panel');
      await t.binding.setSurfaceSize(Size(ancho, 900));
      await t.pumpWidget(_app(PanelTallerScreen(permisos: _permisos, cargar: () async => d), ancho: ancho));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('En taller'), findsOneWidget);
      expect(find.textContaining('Lo más urgente'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Tractos sin operador'), 300);
      expect(find.text('Tractos sin operador'), findsOneWidget);
      await t.binding.setSurfaceSize(null);
    });

    testWidgets('Flota: filtros y operador (ancho $ancho)', (t) async {
      final d = _lista('flota');
      await t.binding.setSurfaceSize(Size(ancho, 900));
      await t.pumpWidget(_app(FlotaScreen(permisos: _permisos, cargar: () async => d), ancho: ancho));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      final enTaller = d.where((u) => u['estado'] == 'taller').length;
      expect(find.text('En taller ($enTaller)'), findsOneWidget);
      await t.tap(find.text('En taller ($enTaller)'));
      await t.pump();
      expect(find.text('En taller ($enTaller)'), findsOneWidget);
      final sinOp = d.where((u) => u['tipo'] == 'tractocamion' && u['operador'] == null).length;
      await t.tap(find.text('Tractos sin operador ($sinOp)'));
      await t.pump();
      expect(t.takeException(), isNull);
      await t.binding.setSurfaceSize(null);
    });

    testWidgets('Reportes de diésel: todas las pestañas (ancho $ancho)', (t) async {
      final d = _json('diesel');
      await t.binding.setSurfaceSize(Size(ancho, 900));
      await t.pumpWidget(_app(ReportesDieselScreen(cargar: (_, _) async => d), ancho: ancho));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Litros que entraron (pipas)'), findsOneWidget);
      for (final p in ['Pipas', 'Rellenos', 'Unidades', 'Operadores']) {
        await t.tap(find.widgetWithText(Tab, p));
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 60));
        }
        expect(t.takeException(), isNull, reason: p);
        expect(find.byType(DataTable), findsWidgets, reason: p);
      }
      await t.binding.setSurfaceSize(null);
    });
  }
}
