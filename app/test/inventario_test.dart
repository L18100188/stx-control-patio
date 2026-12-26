import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/inventario_ops.dart';
import 'package:stx_control_patio/taller/inventario_screen.dart';
import 'package:stx_control_patio/taller/reportes_inventario_screen.dart';
import 'package:stx_control_patio/widgets/resumen_inventario.dart';
import 'package:stx_control_patio/theme.dart';

// Los JSON salen de las funciones del inventario en la base de pruebas.
Object _leer(String n) => jsonDecode(File('test/datos/$n.json').readAsStringSync()) as Object;
Map<String, dynamic> _json(String n) => Map<String, dynamic>.from(_leer(n) as Map);
List<Map<String, dynamic>> _lista(String n) => [for (final m in _leer(n) as List) Map<String, dynamic>.from(m as Map)];

Future<void> _montar(WidgetTester t, Widget w, double ancho) async {
  await t.binding.setSurfaceSize(Size(ancho, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MaterialApp(theme: temaStx(Brightness.light), home: w));
  await t.pump(const Duration(milliseconds: 100));
  expect(t.takeException(), isNull);
}

void main() {
  test('Formato de cantidades y pesos', () {
    expect(cant(208), '208');
    expect(cant(1.5), '1.5');
    expect(cant(12.25), '12.25');
    expect(cant(1250), '1,250');
    expect(pesos(330), r'$330.00');
    expect(pesos(19864.5), r'$19,864.50');
  });

  for (final ancho in [340.0, 1100.0]) {
    testWidgets('Lista del almacén con filtros (ancho $ancho)', (t) async {
      final d = _lista('inventario');
      await _montar(t, InventarioScreen(puedeEditar: true, cargar: () async => d), ancho);
      expect(find.text('Filtro de aceite Fleetguard'), findsOneWidget);
      expect(find.text('Nueva refacción'), findsOneWidget);
      await t.tap(find.textContaining('Agotadas ('));
      await t.pump();
      expect(find.text('Balata de freno 4515Q'), findsOneWidget);
      expect(find.text('Filtro de aceite Fleetguard'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('Ficha de refacción con kárdex (ancho $ancho)', (t) async {
      final r = _lista('inventario').firstWhere((x) => x['codigo'] == 'FL-2016');
      final k = _lista('kardex');
      await _montar(t, RefaccionScreen(refaccion: r, puedeEditar: true, cargarKardex: () async => k), ancho);
      expect(find.text('Entrada (compra)'), findsOneWidget);
      await t.scrollUntilVisible(find.textContaining('Existencia inicial'), 300);
      expect(t.takeException(), isNull);
    });

    testWidgets('Refacciones dentro de la OT (ancho $ancho)', (t) async {
      final d = _json('refacciones_ot');
      await _montar(
          t,
          Scaffold(
            body: ListView(children: [
              RefaccionesOt(otId: 'x', otTexto: 'OT-000017', estado: 'diagnostico', administra: true, cargar: () async => d),
            ]),
          ),
          ancho);
      expect(find.text('Filtro de aceite Fleetguard'), findsOneWidget);
      expect(find.text(pesos(d['total'] as num)), findsWidgets);
      expect(find.text('Sacar'), findsOneWidget);
    });

    testWidgets('Reportes de inventario (ancho $ancho)', (t) async {
      final d = _json('reporte_inventario');
      await _montar(t, ReporteInventarioScreen(cargar: (_, _) async => d), ancho);
      expect(find.text('Valor del almacén'), findsOneWidget);
      await t.drag(find.text('Valor del almacén'), const Offset(0, -600));
      await t.pump();
      expect(find.text('Consumo por categoría'), findsOneWidget);
      final pestanas = DefaultTabController.of(t.element(find.byType(TabBar)));
      for (var p = 1; p < 6; p++) {
        pestanas.animateTo(p);
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 60));
        }
        expect(t.takeException(), isNull);
      }
      expect(find.text('BRK-4515'), findsWidgets);
    });
  }

  for (final ancho in [340.0, 1100.0]) {
    testWidgets('Panel del almacén en la pantalla principal (ancho $ancho)', (t) async {
      final d = _json('panel_inventario');
      final abiertos = <String>[];
      await _montar(
          t, Scaffold(body: SingleChildScrollView(child: ResumenInventario(cargar: () async => d, onAbrir: abiertos.add))), ancho);
      expect(find.text('Valor del almacén'), findsOneWidget);
      expect(find.text('Últimos movimientos'), findsOneWidget);
      await t.tap(find.text('Agotadas'));
      expect(abiertos, ['por_comprar']);
      expect(t.takeException(), isNull);
    });

    testWidgets('Movimientos con filtros (ancho $ancho)', (t) async {
      final d = _lista('movimientos_inventario');
      await _montar(t, MovimientosInventarioScreen(cargar: (_, _) async => d), ancho);
      await t.tap(find.textContaining('Salida ('));
      await t.pump();
      expect(find.textContaining('Recibió Juan Mecánico'), findsWidgets);
      expect(t.takeException(), isNull);
    });

    testWidgets('Conteo físico y por comprar (ancho $ancho)', (t) async {
      final d = _lista('inventario');
      await _montar(t, ConteoInventarioScreen(cargar: () async => d), ancho);
      await t.pump(const Duration(milliseconds: 100));
      await t.enterText(find.byType(TextField).first, '0');
      await t.pump();
      expect(find.textContaining('Faltan'), findsOneWidget);
      expect(t.takeException(), isNull);

      await _montar(t, PorComprarScreen(cargar: () async => d), ancho);
      await t.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('por surtir'), findsOneWidget);
      expect(find.text('Balata de freno 4515Q'), findsOneWidget);
    });
  }

  testWidgets('Alta de refacción: el formulario cabe en teléfono', (t) async {
    await _montar(
        t,
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showDialog<bool>(context: c, builder: (_) => const DialogoRefaccion()),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
        360);
    await t.tap(find.text('abrir'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Número de parte o clave *'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
