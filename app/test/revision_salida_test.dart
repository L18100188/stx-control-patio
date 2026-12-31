import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/screens/revision_salida_screen.dart';

class _Fuente extends FuenteRevision {
  final List<Map<String, dynamic>> enviados = [];
  @override
  Future<Map<String, dynamic>> revisar(String mov, Map<String, dynamic> p) async {
    enviados.add(p);
    return {'estado': p.values.whereType<bool>().every((v) => v) ? 'ok' : 'detenida'};
  }

  @override
  Future<String> url(String ruta) => Completer<String>().future; // sin red en pruebas
}

Map<String, dynamic> _rev({bool fotos = true}) => {
      'id': 'm1', 'folio': 'M-000010', 'estado': 'pendiente', 'cliente': 'CLIENTE PRUEBA', 'linea': 'LINEA PRUEBA',
      'caja': 'CJ-1', 'tracto': 'T-1', 'placas': 'PL-1', 'operador': 'Operador Prueba',
      'documentos': fotos ? [{'id': 'd1', 'nombre': 'Carta porte', 'ruta': 'mov/m1/1.jpg'}] : [],
    };

Widget _app(Widget w) => MaterialApp(home: Builder(builder: (c) => Scaffold(
    body: Center(child: FilledButton(onPressed: () => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => w)), child: const Text('abrir'))))));

void main() {
  testWidgets('Caseta: todo coincide libera la salida', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = _Fuente();
    await t.pumpWidget(_app(RevisionSalidaScreen(rev: _rev(), fuente: f)));
    await t.tap(find.text('abrir'));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    for (final v in ['CLIENTE PRUEBA', 'LINEA PRUEBA', 'CJ-1', 'PL-1']) {
      expect(find.text(v), findsOneWidget);
    }
    expect(find.text('Detener y avisar a operaciones'), findsOneWidget);
    for (final v in ['CLIENTE PRUEBA', 'LINEA PRUEBA', 'CJ-1', 'PL-1']) {
      await t.tap(find.text(v));
      await t.pump();
    }
    expect(find.text('Todo coincide'), findsOneWidget);
    await t.tap(find.text('Todo coincide'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.enviados.single, {'cliente': true, 'linea': true, 'caja': true, 'placas': true});
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('Caseta: placas que no coinciden detienen la salida (con confirmación)', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = _Fuente();
    await t.pumpWidget(_app(RevisionSalidaScreen(rev: _rev(), fuente: f)));
    await t.tap(find.text('abrir'));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    for (final v in ['CLIENTE PRUEBA', 'LINEA PRUEBA', 'CJ-1']) {
      await t.tap(find.text(v));
      await t.pump();
    }
    await t.enterText(find.widgetWithText(TextField, 'Nota (opcional)'), 'Trae otras placas');
    await t.tap(find.text('Detener y avisar a operaciones'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('No coincide: placas'), findsOneWidget);
    await t.tap(find.text('Detener y avisar'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.enviados.single['placas'], false);
    expect(f.enviados.single['nota'], 'Trae otras placas');
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('Caseta: sin fotos no se puede palomear, solo detener', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = _Fuente();
    await t.pumpWidget(_app(RevisionSalidaScreen(rev: _rev(fotos: false), fuente: f)));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    expect(find.text('Operaciones no ha subido las fotos'), findsOneWidget);
    await t.tap(find.text('CLIENTE PRUEBA'));
    await t.pump();
    expect(t.widget<CheckboxListTile>(find.byType(CheckboxListTile).first).value, false);
    await t.tap(find.text('Detener y avisar a operaciones'));
    await t.pumpAndSettle();
    expect(find.textContaining('no ha subido las fotos'), findsWidgets);
    await t.tap(find.text('Detener y avisar'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.enviados, hasLength(1));
    await t.pump(const Duration(seconds: 5));
  });

  test('Solo sale con revisión ok o autorizada', () {
    expect(revisionLibre('ok'), isTrue);
    expect(revisionLibre('autorizada'), isTrue);
    expect(revisionLibre('pendiente'), isFalse);
    expect(revisionLibre('detenida'), isFalse);
  });
}
