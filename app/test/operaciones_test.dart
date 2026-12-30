import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/operaciones/datos_ops.dart';
import 'package:stx_control_patio/operaciones/detalle_ops_screen.dart';
import 'package:stx_control_patio/operaciones/lista_pegada.dart';
import 'package:stx_control_patio/operaciones/mensajes_ops.dart';
import 'package:stx_control_patio/operaciones/movimiento_ops_screen.dart';
import 'package:stx_control_patio/operaciones/pegar_lista_screen.dart';
import 'package:stx_control_patio/operaciones/reportes_ops_screen.dart';
import 'package:stx_control_patio/operaciones/tablero_cruces_screen.dart';
import 'package:stx_control_patio/theme.dart';

// Los JSON salen de ops_tablero/ops_recursos/ops_movimiento/ops_reporte() de la base de pruebas.
dynamic _json(String n) => jsonDecode(File('test/datos/$n.json').readAsStringSync());
List<Map<String, dynamic>> _lista(String n) => [for (final m in _json(n) as List) Map<String, dynamic>.from(m as Map)];
Map<String, dynamic> _fila(String n) => Map<String, dynamic>.from(_json(n) as Map);

/// Fuente con datos fijos; guarda lo que se le pide.
class FuenteFija extends FuenteOps {
  final pedidos = <String>[];
  final guardados = <Map<String, dynamic>>[];
  final estados = <String>[];

  @override
  Future<List<Map<String, dynamic>>> tablero(DateTime desde, DateTime hasta, {String? area}) async {
    pedidos.add('tablero');
    return _lista('ops_tablero');
  }

  @override
  Future<Map<String, dynamic>> movimiento(String id) async => _fila('ops_movimiento');

  @override
  Future<Map<String, dynamic>> recursos(DateTime fecha, String? area) async => _fila('ops_recursos');

  @override
  Future<Map<String, dynamic>> disponibilidad(Map<String, dynamic> p) async =>
      {'bloqueos': <String>[], 'avisos': <String>[], 'puede': true};

  @override
  Future<Map<String, dynamic>> guardar(Map<String, dynamic> p) async {
    guardados.add(p);
    return {'id': 'nuevo-${guardados.length}', 'folio': 'M-00009${guardados.length}', 'avisos': <String>[]};
  }

  @override
  Future<void> cambiarEstado(String id, String campo, String estado, {String? nota}) async => estados.add('$campo:$estado');

  @override
  Future<Map<String, dynamic>> reporte(DateTime desde, DateTime hasta, {String? area}) async => _fila('ops_reporte');
}

Widget _app(Widget w) => MaterialApp(theme: temaStx(Brightness.light), home: w);

void main() {
  group('Lista pegada', () {
    test('Con encabezado separado por tabuladores', () {
      final l = leerLista('UNIDAD\tTEAM\tCAJA\tPLACAS\tVIN\tGUÍA\tLÍNEA\tDESTINO\tCLIENTE\tFECHA\n'
          'OPS-T1\tOps Cruce Uno / Ops Cruce Dos\tCJ-100\tABC123\t1XYZ\tG-1\tMILLENNIAL\tGREER\tCliente X\t30/12/2026\n'
          'OPS-T2\tOps Cruce Uno\tCJ-200\t\t\tG-2\tMILLENNIAL\tGREER\tCliente X\t31/12/2026\n');
      expect(l.conEncabezado, isTrue);
      expect(l.filas.length, 2);
      expect(l.columnas.take(10), [
        CampoLista.unidad,
        CampoLista.team,
        CampoLista.caja,
        CampoLista.placas,
        CampoLista.vin,
        CampoLista.guia,
        CampoLista.linea,
        CampoLista.destino,
        CampoLista.cliente,
        CampoLista.fecha,
      ]);
    });

    test('Sin encabezado usa el orden de la lista de B1', () {
      final l = leerLista('OPS-T1\tUno / Dos\tCJ-1\n');
      expect(l.conEncabezado, isFalse);
      expect(l.columnas.first, CampoLista.unidad);
      expect(l.filas.single[2], 'CJ-1');
    });

    test('Team, nombres, fechas y horas', () {
      expect(partirTeam('JUAN PEREZ / PEDRO LOPEZ'), ['JUAN PEREZ', 'PEDRO LOPEZ']);
      expect(partirTeam('Juan & Pedro'), ['Juan', 'Pedro']);
      expect(partirTeam('Juan y Pedro'), ['Juan', 'Pedro']);
      final ops = ['Ops Cruce Uno', 'Ops Cruce Dos', 'José Ñañez Ríos'];
      expect(buscarPorNombre('ops cruce uno', ops, (x) => x), 'Ops Cruce Uno');
      expect(buscarPorNombre('JOSE NANEZ', ops, (x) => x), 'José Ñañez Ríos');
      expect(buscarPorNombre('Ops Cruce', ops, (x) => x), isNull, reason: 'Dos parecidos: no adivina');
      final hoy = DateTime(2026, 12, 30);
      expect(leerFecha('30/12/2026', hoy), DateTime(2026, 12, 30));
      expect(leerFecha('12/30/2026', hoy), DateTime(2026, 12, 30));
      expect(leerFecha('2027-01-02', hoy), DateTime(2027, 1, 2));
      expect(leerFecha('5-ene', hoy), DateTime(2026, 1, 5));
      expect(leerFecha('31 Dec 26', hoy), DateTime(2026, 12, 31));
      expect(leerHora('7:30 pm'), '19:30');
      expect(leerHora('0815'), '08:15');
      expect(leerHora('25:00'), isNull);
    });
  });

  test('Mensajes para WhatsApp con caja, tracto y operador', () {
    final movs = _lista('ops_tablero');
    for (final t in TipoMensaje.values) {
      final m = armarMensaje(t, movs);
      expect(m.split('\n').first, startsWith('*STX'));
      expect(m.split('\n').length, greaterThan(movs.length));
      if (t != TipoMensaje.estatus) expect(m, contains('OPS-T'));
    }
    final cruce = movs.firstWhere((m) => m['tipo'] == 'cruce_transfer');
    expect(armarMensaje(TipoMensaje.asignacion, [cruce]), contains('${cruce['folio']}'));
    expect(armarMensaje(TipoMensaje.docsListos, [cruce]), contains('CAJA ${cruce['caja']}'));
  });

  test('Cada columna del Excel de movimientos se calcula con los datos del servidor', () {
    for (final m in _lista('ops_tablero')) {
      for (final c in columnasMovimientosOps) {
        expect(() => c.$2(m), returnsNormally, reason: c.$1);
      }
    }
  });

  for (final ancho in [380.0, 1200.0]) {
    testWidgets('Tablero de cruces (ancho $ancho)', (t) async {
      await t.binding.setSurfaceSize(Size(ancho, 1000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(TableroCrucesScreen(fuente: f, tiempoReal: false)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      final todos = _lista('ops_tablero');
      final activos = todos.where((m) => m['estado_op'] != 'entregado' && m['estado_op'] != 'cancelado').toList();
      expect(find.text('${activos.length} de ${todos.length}'), findsOneWidget);
      expect(find.text('Nuevo'), findsOneWidget);

      await t.ensureVisible(find.text('Todos'));
      await t.pumpAndSettle();
      await t.tap(find.text('Todos'));
      await t.pump();
      expect(find.text('${todos.length} de ${todos.length}'), findsOneWidget);

      await t.enterText(find.byType(TextField), 'OPS-T1');
      await t.pump();
      final conT1 = todos.where((m) => m['unidad'] == 'OPS-T1').length;
      expect(find.text('$conT1 de ${todos.length}'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('Tablero en consulta: sin botones para operar', (t) async {
    await t.pumpWidget(_app(TableroCrucesScreen(fuente: FuenteFija(), tiempoReal: false, opera: false)));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Nuevo'), findsNothing);
    expect(find.byTooltip('Pegar lista de asignaciones'), findsNothing);
    expect(find.byTooltip('Siguiente estatus de documentos'), findsNothing);
  });

  testWidgets('Detalle: pasos de documentos, horas e historial', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 2600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final m = _fila('ops_movimiento');
    await t.pumpWidget(_app(DetalleOpsScreen(id: '${m['id']}', fuente: FuenteFija())));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('${m['folio']}'), findsOneWidget);
    for (final e in estadosDocs.values) {
      expect(find.text(e), findsOneWidget);
    }
    expect(find.text('Historial'), findsOneWidget);
    expect(find.text('Alta del movimiento'), findsOneWidget);
  });

  testWidgets('Nuevo movimiento: trompo no pide caja ni AVC; guarda lo capturado', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = FuenteFija();
    await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f)));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('Caja *'), findsOneWidget);
    expect(find.text('AVC'), findsOneWidget);

    await t.tap(find.text('Trompo'));
    await t.pump();
    expect(find.text('Caja *'), findsNothing);
    expect(find.text('AVC'), findsNothing);

    await t.tap(find.text('Cruce B1'));
    await t.pump();
    expect(find.text('Operador 2 (team)'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Caja *'), 'cj-77');
    await t.tap(find.text('Guardar'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados.single['tipo'], 'cruce_b1');
    expect(f.guardados.single['caja'], 'cj-77');
    expect(f.guardados.single['area'], 'americano');
  });

  testWidgets('Pegar lista: reconoce columnas, busca tracto y operadores y crea', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = FuenteFija();
    await t.pumpWidget(_app(PegarListaScreen(
      fuente: f,
      textoInicial: 'UNIDAD\tTEAM\tCAJA\tGUIA\tDESTINO\n'
          'OPS-T1\tOps Cruce Uno / Ops Cruce Dos\tCJ-100\tG-1\tGREER\n'
          'NO-EXISTE\tNadie Conocido\tCJ-200\tG-2\tGREER\n',
    )));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('2 renglones'), findsOneWidget);
    expect(find.textContaining('Tracto OPS-T1 · Ops Cruce Uno / Ops Cruce Dos'), findsOneWidget);
    expect(find.textContaining('No encontrado: Tracto NO-EXISTE, Operador Nadie Conocido'), findsOneWidget);
    await t.tap(find.text('Crear 2 movimientos'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados.length, 2);
    expect(f.guardados.first['tipo'], 'cruce_b1');
    expect(f.guardados.first['operador2_id'], isNotNull);
    expect(f.guardados.first['autorizo_medio'], 'Correo');
    expect(f.guardados.last.containsKey('unidad_id'), isFalse);
    expect(f.guardados.last['notas'], contains('No encontrados'));
  });

  testWidgets('Reportes de operaciones: movimientos, bitácora, operadores y tiempos', (t) async {
    await t.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(_app(ReportesOpsScreen(fuente: FuenteFija())));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    final r = _fila('ops_reporte');
    expect(find.text('${(r['movimientos'] as List).where((m) => (m as Map)['estado_op'] != 'cancelado').length}'), findsWidgets);
    await t.tap(find.text('Bitácora por tracto'));
    await t.pumpAndSettle();
    expect(find.textContaining('Tracto OPS-T'), findsWidgets);
    await t.tap(find.text('Operadores'));
    await t.pumpAndSettle();
    expect(find.text('Ops Cruce Uno'), findsOneWidget);
    expect(find.text('V'), findsWidgets, reason: 'Vacaciones en la asistencia');
    await t.tap(find.text('Tiempos'));
    await t.pumpAndSettle();
    expect(find.text('Por cliente'), findsOneWidget);
    expect(find.text('Cliente Prueba'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Servicio a cliente: solicitud de STX sin asignación ni autorización', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = FuenteFija();
    final stx = (_fila('ops_recursos')['lineas'] as List).cast<Map>().firstWhere((l) => l['nombre'] == 'STX')['id'];
    await t.pumpWidget(_app(_ConLineaStx(stx: '$stx', fuente: f)));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('Nueva solicitud'), findsOneWidget);
    expect(find.text('Cruce B1'), findsNothing);
    expect(find.text('Asignación'), findsNothing);
    expect(find.text('Autorización'), findsNothing);
    expect(find.textContaining('Despacho asigna'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Caja *'), 'SC-1');
    await t.tap(find.text('Guardar'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados.single['linea_id'], stx);
    expect(f.guardados.single['unidad_id'], isNull);
    expect(f.guardados.single['operador_id'], isNull);
  });

  testWidgets('Tablero de servicio a cliente: nueva solicitud, sin operar', (t) async {
    await t.pumpWidget(_app(TableroCrucesScreen(fuente: FuenteFija(), tiempoReal: false, opera: false, servicio: true)));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Nueva solicitud'), findsOneWidget);
    expect(find.byTooltip('Siguiente estatus de documentos'), findsNothing);
    expect(find.byTooltip('Pegar lista de asignaciones'), findsNothing);
  });
}

/// Fuente cuyos recursos traen la línea STX (como para servicio a cliente).
class _ConLineaStx extends StatelessWidget {
  final String stx;
  final FuenteFija fuente;
  const _ConLineaStx({required this.stx, required this.fuente});

  @override
  Widget build(BuildContext context) => MovimientoOpsScreen(fuente: _FuenteStx(fuente, stx), servicio: true);
}

class _FuenteStx extends FuenteOps {
  final FuenteFija base;
  final String stx;
  const _FuenteStx(this.base, this.stx);

  @override
  Future<Map<String, dynamic>> recursos(DateTime fecha, String? area) async =>
      {...await base.recursos(fecha, area), 'servicio': true, 'linea_stx': stx};

  @override
  Future<Map<String, dynamic>> guardar(Map<String, dynamic> p) => base.guardar(p);
}
