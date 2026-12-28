import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/costo_unidades_screen.dart';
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
  test('Totales y semanas de los rellenos', () {
    final fs = <Map<String, dynamic>>[
      {'unidad': 'T-1', 'semana': 10, 'anio_semana': 2026, 'recorridos': 400, 'litros': 160.0, 'rendimiento': 2.5, 'costo': 4000},
      {'unidad': 'T-1', 'semana': 10, 'anio_semana': 2026, 'recorridos': 300, 'litros': 120.0, 'rendimiento': 2.5, 'costo': 3000},
      {'unidad': 'T-2', 'semana': 11, 'anio_semana': 2026, 'recorridos': null, 'litros': 300.0, 'rendimiento': null, 'costo': 7500},
    ];
    final t = totalesRellenos(fs.take(2).toList());
    expect(t['recorridos'], 700);
    expect(t['litros'], 280.0);
    expect(t['rendimiento'], 2.5);
    expect(t['millas'], 434.96);
    expect(t['costo'], 7000);
    final w = rellenosPorSemana(fs);
    expect([for (final x in w) x['semana']], [11, 10]);
    expect(w.last['camiones'], 1);
    expect(w.first['rendimiento'], isNull);
  });


  test('Periodos del costo por unidad', () {
    final hoy = DateTime(2026, 3, 15);
    expect(rangoPeriodo('mes', hoy), (DateTime(2026, 3, 1), DateTime(2026, 3, 15)));
    expect(rangoPeriodo('mes_pasado', hoy), (DateTime(2026, 2, 1), DateTime(2026, 2, 28)));
    expect(rangoPeriodo('mes_pasado', DateTime(2026, 1, 10)), (DateTime(2025, 12, 1), DateTime(2025, 12, 31)));
    expect(rangoPeriodo('3m', hoy).$1, DateTime(2026, 1, 1));
    expect(rangoPeriodo('anio', hoy).$1, DateTime(2026, 1, 1));
  });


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

    testWidgets('Panel con reportes de operadores y costo del mes (ancho $ancho)', (t) async {
      final d = _json('panel_costos');
      await t.binding.setSurfaceSize(Size(ancho, 900));
      await t.pumpWidget(_app(PanelTallerScreen(permisos: _permisos, cargar: () async => d), ancho: ancho));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Reportes de operadores (24 h)'), findsOneWidget);
      final lista = find.byType(Scrollable).first;
      await t.scrollUntilVisible(find.textContaining('Últimos reportes de operadores'), 300, scrollable: lista);
      await t.scrollUntilVisible(find.text('Fallas reportadas sin pasar a tarea'), 300, scrollable: lista);
      await t.scrollUntilVisible(find.text('Revisiones de llantas pendientes'), 300, scrollable: lista);
      await t.scrollUntilVisible(find.text('Ver costo por unidad'), 300, scrollable: lista);
      expect(find.text(r'$180,441.85'), findsOneWidget);
      expect(find.text('Tracto 702'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.binding.setSurfaceSize(null);
    });

    testWidgets('Costo por unidad: tractos, cajas y orden (ancho $ancho)', (t) async {
      final d = _json('costo_unidades');
      DateTime? desde;
      await t.binding.setSurfaceSize(Size(ancho, 900));
      await t.pumpWidget(_app(CostoUnidadesScreen(cargar: (a, b) async {
        desde = a;
        return d;
      }), ancho: ancho));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text(r'Costo variable: $180,441.85'), findsOneWidget);
      expect(desde!.day, 1);
      await t.scrollUntilVisible(find.textContaining('Tracto 702'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Tracto 702'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Mes pasado'), -300, scrollable: find.byType(Scrollable).first);
      await t.ensureVisible(find.text('Mes pasado'));
      await t.pump();
      await t.tap(find.text('Mes pasado'));
      await t.pump(const Duration(milliseconds: 100));
      await t.scrollUntilVisible(find.text('Cajas'), 300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('Cajas'));
      await t.pump();
      await t.scrollUntilVisible(find.textContaining('Caja ').first, 300, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Caja '), findsWidgets);
      expect(find.textContaining('Tracto 702'), findsNothing);
      expect(t.takeException(), isNull);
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

    testWidgets('Rellenos con el formato de la hoja, filtro por camión y por semana (ancho $ancho)', (t) async {
      final d = _json('diesel');
      final cargas = [for (final c in d['cargas'] as List) Map<String, dynamic>.from(c as Map)];
      await t.binding.setSurfaceSize(Size(ancho, 900));
      await t.pumpWidget(_app(Scaffold(body: RellenosHoja(cargas: cargas, minimo: 2.8)), ancho: ancho));
      await t.pump();
      expect(t.takeException(), isNull);
      for (final c in ['Km inicial', 'Km final', 'Distancia', 'Litros', 'Rendimiento', 'Semana', 'Camión', 'Millas',
          'Total del diésel', 'Fecha de relleno']) {
        expect(find.text(c), findsWidgets, reason: c);
      }
      expect(find.text('TOTAL'), findsOneWidget);
      final t702 = cargas.where((c) => c['unidad'] == '702').length;
      await t.tap(find.text('Todos los camiones').first);
      await t.pumpAndSettle();
      await t.tap(find.text('Camión 702').last);
      await t.pumpAndSettle();
      expect(find.textContaining('$t702 rellenos'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Por semana'), 300, scrollable: find.byType(Scrollable).first);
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
