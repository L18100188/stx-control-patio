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
    expect(pesos(-348), r'-$348.00');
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

    testWidgets('OT con un concepto de factura mandado al almacén (ancho $ancho)', (t) async {
      final d = _json('refacciones_ot_factura');
      await _montar(
          t,
          Scaffold(
            body: ListView(children: [
              RefaccionesOt(otId: 'x', otTexto: 'OT-000017', estado: 'diagnostico', administra: true, cargar: () async => d),
            ]),
          ),
          ancho);
      expect(find.text(r'-$348.00'), findsOneWidget);
      expect(find.textContaining('se mandaron al almacén'), findsOneWidget);
      expect(find.byTooltip('Devolver al almacén'), findsNWidgets(3)); // solo las que salieron del almacén
      expect(find.text(pesos(d['total'] as num)), findsWidgets);
    });

    testWidgets('Factura de OT: mandar al almacén (ancho $ancho)', (t) async {
      final d = _json('almacen_factura_libre');
      await _montar(t, FacturaAlmacenScreen(documentoId: 'x', cargar: () async => d), ancho);
      expect(find.text('Filtro de aceite'), findsOneWidget);
      expect(find.text('Mano de obra'), findsOneWidget);
      expect(find.textContaining('Servicio: se queda en la OT'), findsOneWidget);
      expect(find.byType(Checkbox), findsOneWidget); // la mano de obra no se puede marcar
      expect(find.text('Marca lo que no se usó'), findsOneWidget);
      await t.tap(find.byType(Checkbox).first);
      await t.pump();
      expect(find.text('FL-77 · Filtro de aceite'), findsOneWidget); // ya sugerida por la clave
      expect(find.text(r'La OT baja $1,044.00'), findsOneWidget);
      // misma unidad (pieza): un solo cuadro
      expect(find.widgetWithText(TextField, 'Entran al almacén'), findsNothing);
      await t.enterText(find.widgetWithText(TextField, 'Cuántas van al almacén'), '1');
      await t.pump();
      expect(find.text(r'La OT baja $348.00'), findsOneWidget);
      expect(find.text('1 pza al almacén · 2 se quedan en la OT'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Cuántas van al almacén'), '5');
      await t.pump();
      expect(find.text('La factura trae 3'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Factura de OT: cubetas que entran en litros (ancho $ancho)', (t) async {
      final d = _json('almacen_factura_aceite');
      await _montar(t, FacturaAlmacenScreen(documentoId: 'x', cargar: () async => d), ancho);
      await t.tap(find.byType(Checkbox).first);
      await t.pump();
      // la factura dice cubetas y el almacén cuenta litros: dos cuadros
      await t.enterText(find.widgetWithText(TextField, 'De la factura'), '1');
      await t.enterText(find.widgetWithText(TextField, 'Entran al almacén'), '19');
      await t.pump();
      expect(find.text('1 cub al almacén (19 litro) · 1 se quedan en la OT'), findsOneWidget);
      expect(find.text(r'La OT baja $1,740.00'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Factura de OT con un concepto ya en el almacén (ancho $ancho)', (t) async {
      final d = _json('almacen_factura');
      await _montar(t, FacturaAlmacenScreen(documentoId: 'x', cargar: () async => d), ancho);
      expect(find.textContaining('En el almacén: 1 de FL-77'), findsOneWidget);
      expect(find.textContaining(r'la OT bajó $348.00'), findsOneWidget);
      expect(find.text('Regresar'), findsOneWidget);
      expect(find.text('Mano de obra'), findsOneWidget);
    });

    testWidgets('Reportes de inventario (ancho $ancho)', (t) async {
      final d = _json('reporte_inventario');
      await _montar(t, ReporteInventarioScreen(cargar: (_, _) async => d), ancho);
      expect(find.text('Valor del almacén'), findsOneWidget);
      final resumen = find.byWidget(
          t.widget(find.ancestor(of: find.text('Valor del almacén'), matching: find.byType(Scrollable)).first));
      await t.scrollUntilVisible(find.text('Consumo por categoría'), 300, scrollable: resumen);
      expect(find.text('Consumo por categoría'), findsOneWidget);
      expect(find.text('Valor del almacén por categoría'), findsOneWidget);
      final pestanas = DefaultTabController.of(t.element(find.byType(TabBar)));
      for (var p = 1; p < 8; p++) {
        pestanas.animateTo(p);
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 60));
        }
        expect(t.takeException(), isNull);
        if (p == 1) {
          // Existencias: todas, con búsqueda y filtro por estado
          final n = (d['existencias'] as List).length;
          expect(find.textContaining('$n de $n'), findsOneWidget);
          await t.enterText(find.byType(TextField), 'ACE-01');
          await t.pump();
          expect(find.textContaining('1 de $n'), findsOneWidget);
          await t.enterText(find.byType(TextField), '');
          await t.pump();
          await t.tap(find.widgetWithText(FilterChip, 'Agotada'));
          await t.pump();
          final agotadas = (d['existencias'] as List).where((e) => (e as Map)['estado'] == 'agotada').length;
          expect(find.textContaining('$agotadas de $n'), findsOneWidget);
        }
        if (p == 2) {
          final n = (d['movimientos'] as List).length;
          expect(find.textContaining('$n de $n'), findsOneWidget);
          expect(find.text('Quedó'), findsOneWidget);
        }
      }
      expect(find.text('Nada por comprar'), findsOneWidget);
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

  test('Unidad de factura contra unidad del almacén', () {
    expect(unidadDeFactura('PZA'), 'pieza');
    expect(unidadDeFactura('Pieza', 'H87'), 'pieza');
    expect(unidadDeFactura('CUB', 'XBJ'), 'cubeta');
    expect(unidadDeFactura('LTS'), 'litro');
    expect(unidadDeFactura('JGO'), 'juego');
    expect(unidadDeFactura('SERVICIO', 'E48'), isNull);
    expect(unidadDeFactura(null), isNull);
  });

  test('Cargos que se reparten en el costo', () {
    expect(pareceCargoExtra('Flete PRUEBA'), isTrue);
    expect(pareceCargoExtra('ENVIO PAQUETERIA'), isTrue);
    expect(pareceCargoExtra('Balata delantera'), isFalse);
    expect(pareceCargoExtra(null), isFalse);
  });

  for (final ancho in [340.0, 1100.0]) {
    testWidgets('Compra con XML: flete repartido, en modo oscuro (ancho $ancho)', (t) async {
      final d = _json('compra_xml');
      final refs = [for (final m in d['refacciones'] as List) Map<String, dynamic>.from(m as Map)];
      final sug = [for (final m in d['sug'] as List) Map<String, dynamic>.from(m as Map)];
      await t.binding.setSurfaceSize(Size(ancho, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(MaterialApp(
        theme: temaStx(Brightness.dark),
        home: CompraScreen(cargar: () async => refs, xmlPrueba: ('<xml/>', Map<String, dynamic>.from(d['cfdi'] as Map), sug)),
      ));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Conceptos sin refacción (2)'), findsOneWidget);
      // la balata no se marca sola; el flete sí: $200 sobre $1,360 del filtro
      expect(find.textContaining(r'Se reparten $200.00'), findsOneWidget);
      expect(find.textContaining('+14.7 %'), findsOneWidget);
      await t.scrollUntilVisible(find.text('1. Filtro de aceite PRUEBA'), 300, scrollable: find.byType(Scrollable).first);
      expect(t.widget<TextField>(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Costo c/u', skipOffstage: false)).decoration!.helperText, r'Con lo repartido: $390.00'); // 340 × 1560 / 1360
      expect(find.text(r'Total $1,560.00'), findsOneWidget);
      // quitar el flete del reparto
      await t.tap(find.byType(Checkbox).last);
      await t.pump();
      expect(find.textContaining('Se reparten'), findsNothing);
      expect(find.text(r'Total $1,360.00'), findsOneWidget);
      // el texto de la tarjeta se lee en oscuro: usa el color normal del tema
      final titulo = t.widget<Text>(find.text('Conceptos sin refacción (2)'));
      expect(titulo.style?.color, isNot(const Color(0xFF000000)));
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
