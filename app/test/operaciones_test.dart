import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/operaciones/datos_ops.dart';
import 'package:stx_control_patio/operaciones/detalle_ops_screen.dart';
import 'package:stx_control_patio/operaciones/lista_pegada.dart';
import 'package:stx_control_patio/operaciones/mensajes_ops.dart';
import 'package:stx_control_patio/operaciones/movimiento_ops_screen.dart';
import 'package:stx_control_patio/operaciones/jornada_screen.dart';
import 'package:stx_control_patio/operaciones/operadores_stx_screen.dart';
import 'package:stx_control_patio/operaciones/ordenes_screen.dart';
import 'package:stx_control_patio/operaciones/pegar_lista_screen.dart';
import 'package:stx_control_patio/operaciones/reportes_ops_screen.dart';
import 'package:stx_control_patio/operaciones/tabla_ops.dart';
import 'package:stx_control_patio/taller/comun.dart' show Etiqueta;
import 'package:stx_control_patio/operaciones/tablero_comun.dart';
import 'package:stx_control_patio/operaciones/tablero_cruces_screen.dart';
import 'package:stx_control_patio/operaciones/turno_ops_screen.dart';
import 'package:stx_control_patio/theme.dart';

// Los JSON salen de ops_tablero/ops_recursos/ops_movimiento/ops_reporte() de la base de pruebas.
dynamic _json(String n) => jsonDecode(File('test/datos/$n.json').readAsStringSync());
List<Map<String, dynamic>> _lista(String n) => [for (final m in _json(n) as List) Map<String, dynamic>.from(m as Map)];
Map<String, dynamic> _fila(String n) => Map<String, dynamic>.from(_json(n) as Map);

/// Fuente con datos fijos; guarda lo que se le pide.
/// Elige un lugar del catálogo en el campo indicado (Origen, Destino, Stop 1…).
Future<void> _lugar(WidgetTester t, String campo, String lugar, {bool ultimo = false}) async {
  final f = ultimo ? find.widgetWithText(InputDecorator, '$campo *').last : find.widgetWithText(InputDecorator, '$campo *').first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
  await t.tap(find.widgetWithText(ListTile, lugar).last);
  await t.pumpAndSettle();
}

/// Servicio a cliente y supervisor: la referencia del cliente es obligatoria al crear.
Future<void> _ref(WidgetTester t, [String ref = 'REF-1']) async {
  final f = find.widgetWithText(TextField, 'Guía / referencia *');
  if (f.evaluate().isEmpty) return;
  await t.ensureVisible(f);
  await t.enterText(f, ref);
  await t.pump();
  // También el cliente (obligatorio en las solicitudes); está en el catálogo de FuenteFija
  final c = find.widgetWithText(TextField, 'Cliente *');
  if (c.evaluate().isNotEmpty && t.widget<TextField>(c).controller!.text.isEmpty) {
    await t.ensureVisible(c);
    await t.enterText(c, 'Cliente Prueba');
    await t.pump();
  }
}

class FuenteFija extends FuenteOps {
  final pedidos = <String>[];
  final guardados = <Map<String, dynamic>>[];
  final estados = <String>[];
  final String archivoMovimiento;
  FuenteFija({this.archivoMovimiento = 'ops_movimiento'});

  @override
  Future<List<Map<String, dynamic>>> tablero(DateTime desde, DateTime hasta, {String? area}) async {
    pedidos.add('tablero');
    return _lista(area == 'nacional' ? 'ops_tablero_nacional' : 'ops_tablero');
  }

  @override
  Future<Map<String, dynamic>> movimiento(String id) async => _fila(archivoMovimiento);

  @override
  Future<void> seguimiento(String id, String tipo, {String? nota}) async => estados.add('seguimiento:$tipo');

  @override
  Future<void> hito(String id, String hito, {String? parada}) async => estados.add('hito:$hito');

  @override
  Future<List<Map<String, dynamic>>> ordenes(DateTime desde, DateTime hasta) async => _lista('ops_ordenes');

  @override
  Future<Map<String, dynamic>> orden(String id) async => _fila('ops_orden');

  final lugaresNuevos = <Map<String, dynamic>>[];
  final alias = <String>[];

  @override
  Future<void> guardarAlias(String tipo, String texto, String id) async => alias.add('$tipo:$texto:$id');

  @override
  Future<String> guardarLugar(Map<String, dynamic> p) async {
    lugaresNuevos.add(p);
    return 'nuevo';
  }

  @override
  Future<Map<String, dynamic>> guardarOrden(Map<String, dynamic> p) async {
    guardados.add(p);
    return {'id': 'orden-nueva', 'folio': 'OS-000099'};
  }

  @override
  Future<Map<String, dynamic>> resumenTurno(String area) async => _fila('ops_turno');

  @override
  Future<List<Map<String, dynamic>>> clientes() async => [
        {'id': 'cli-1', 'nombre': 'CLIENTE PRUEBA', 'activo': true}
      ];

  @override
  Future<void> entregarTurno(String area, String recibe, String? notas) async => estados.add('turno:$area:$recibe:$notas');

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

  final amarres = <String>[];
  @override
  Future<void> guardarAmarre(String id, Map<String, int>? amarre) async => amarres.add('$id:$amarre');

  @override
  Future<void> guardarJornadaRango(String operador, DateTime desde, DateTime hasta, String? estado, {String? nota}) async =>
      estados.add('rango:$operador:${desde.day}-${hasta.day}:$estado:$nota');

  @override
  Future<List<Map<String, dynamic>>> operadoresStx() async => [
        {'id': 'op-1', 'nombre': 'Operador Prueba Uno', 'linea': 'STX', 'tipo': 'transfer', 'opera_stx': true},
        {'id': 'op-2', 'nombre': 'Operador Caseta', 'linea': 'OTRA', 'tipo': 'nacional', 'opera_stx': false},
      ];

  @override
  Future<void> marcarOperaStx(String id, bool valor) async => estados.add('stx:$id:$valor');
}

/// Tablero con un cruce en LAYOUT PENDING sin asignar y otro con documentos en proceso.
class FuenteDocs extends FuenteFija {
  @override
  Future<List<Map<String, dynamic>>> tablero(DateTime desde, DateTime hasta, {String? area}) async => [
        {'id': 'm-1', 'folio': 'M-000101', 'tipo': 'cruce_transfer', 'estado_op': 'pendiente', 'estado_docs': 'layout_pending',
         'caja': null, 'linea': 'STX', 'cliente': 'CLIENTE PRUEBA', 'origen': 'STX', 'destino': 'PROTRANS',
         'amarre': {'bandas': 2}},
        {'id': 'm-2', 'folio': 'M-000102', 'tipo': 'cruce_transfer', 'estado_op': 'asignado', 'estado_docs': 'layout_email',
         'caja': 'CJ-9', 'unidad_id': 'u-1', 'unidad': 'OPS-T1', 'operador_id': 'o-1', 'operador': 'Ops Cruce Uno',
         'linea': 'MILLENNIAL', 'origen': 'STX', 'destino': 'PROTRANS'},
        {'id': 'm-3', 'folio': 'M-000103', 'tipo': 'trompo', 'estado_op': 'en_camino', 'unidad': 'OPS-T2', 'operador': 'Ops Cruce Dos',
         'ultimo_seguimiento': {'tipo': 'rojo', 'en': '2026-12-31T10:00:00Z'}},
      ];
}

Widget _app(Widget w) => MaterialApp(theme: temaStx(Brightness.light), home: w);

void main() {
  // Las altas de servicios STX las hace servicio a cliente o el supervisor: por omisión
  // las pruebas corren como supervisor; el despachador limitado tiene su propia prueba.
  setUp(() => FuenteOps.comercial = true);
  tearDown(() => FuenteOps.comercial = false);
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
    expect(find.text('Caja'), findsOneWidget);
    expect(find.text('AVC'), findsOneWidget);

    await t.tap(find.text('Trompo'));
    await t.pump();
    expect(find.text('Caja'), findsNothing);
    expect(find.text('AVC'), findsNothing);

    await t.tap(find.text('Cruce B1'));
    await t.pump();
    expect(find.text('Operador 2 (team, opcional)'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Caja'), 'cj-77');
    await _ref(t);
    await t.tap(find.text('Guardar'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados, isEmpty, reason: 'origen y destino son obligatorios');
    await _lugar(t, 'Origen', 'STX');
    await _lugar(t, 'Destino', 'PROTRANS');
    await _ref(t);
    await t.tap(find.text('Guardar'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados.single['tipo'], 'cruce_b1');
    expect(f.guardados.single['destino'], 'PROTRANS');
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
    expect(find.text('Tracto OPS-T1'), findsOneWidget);
    expect(find.text('Operador Ops Cruce Uno'), findsOneWidget);
    expect(find.text('Operador Ops Cruce Dos'), findsOneWidget);
    expect(find.text('Tracto "NO-EXISTE": no encontrado'), findsOneWidget);
    expect(find.text('Operador "Nadie Conocido": no encontrado'), findsOneWidget);
    await t.tap(find.text('Crear 2 movimientos'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados.length, 2);
    expect(f.guardados.first['tipo'], 'cruce_b1');
    expect(f.guardados.first['operador2_id'], isNotNull);
    expect(f.guardados.first['autorizo_medio'], 'Correo');
    expect(f.guardados.last.containsKey('unidad_id'), isFalse);
    expect(f.guardados.last['notas'], contains('No encontrados'));
  });

  test('Lista: nombres incompletos, PEND y tractos con el mismo número', () {
    final ops = ['JORGE ALBERTO PRUEBA AMADOR', 'JORGE PRUEBA LUNA', 'JUAN RODRIGO MEJIA', 'JOSÉ ÁNGEL PRUEBA'];
    String id(String x) => x;
    expect(candidatosPorNombre('JORGE PRUEBA AMADOR', ops, id), ['JORGE ALBERTO PRUEBA AMADOR']);
    expect(candidatosPorNombre('JORGE PRUEBA', ops, id).length, 2, reason: 'se pregunta cuál');
    expect(candidatosPorNombre('jose angel prueba', ops, id), ['JOSÉ ÁNGEL PRUEBA']);
    expect(candidatosPorNombre('JUAN MEJIA RUIZ', ops, id), ['JUAN RODRIGO MEJIA'], reason: 'dos de tres palabras');
    expect(candidatosPorNombre('PEDRO NADIE', ops, id), isEmpty);
    expect(esPendiente('PEND'), isTrue);
    expect(esPendiente('pendiente'), isTrue);
    expect(esPendiente('403'), isFalse);
    final us = ['401M', '401STX', '401', '4010', '880011'];
    expect(candidatosUnidad('401', us, id), ['401', '401M', '401STX']);
    expect(candidatosUnidad('401S', us, id), ['401STX']);
    expect(candidatosUnidad('401M', us, id), ['401M']);
    expect(candidatosUnidad('880011', us, id), ['880011']);
    expect(candidatosUnidad('880 011', us, id), ['880011']);
  });

  testWidgets('Pegar lista del correo: sin encabezado, patio de origen, PEND y elegir el tracto', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = FuenteFija();
    await t.pumpWidget(_app(PegarListaScreen(
      fuente: f,
      textoInicial: '401\tOPS UNO/ OPS DOS\tB0001\tPC00001\t1GR1A0000LK000001\t900001\tPATIO NORTE\tGREER\tCLIENTE X\n'
          'PEND\tOPS UNO / NADIE CONOCIDO\t12001\tPC00002\t1GRAA0000JB000002\t900002\tPATIO NORTE\tDUNCAN\tCLIENTE X\n',
    )));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('2 renglones · 1 por elegir'), findsOneWidget);
    expect(find.text('Tracto "401": ¿cuál? (2)'), findsOneWidget);
    expect(find.text('Operador Ops Cruce Uno'), findsNWidgets(2), reason: 'OPS UNO = Ops Cruce Uno');
    expect(find.text('Tracto pendiente (PEND): se crea sin tracto'), findsOneWidget);
    await t.tap(find.text('Tracto "401": ¿cuál? (2)'));
    await t.pumpAndSettle();
    await t.tap(find.text('401STX'));
    await t.pumpAndSettle();
    expect(find.text('Tracto 401STX'), findsOneWidget);
    expect(f.alias.single, 'unidad:401:00000000-0000-0000-0000-00000000bb01');
    await t.tap(find.text('Crear 2 movimientos'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados.length, 2);
    expect(f.guardados.first['origen'], 'PATIO NORTE');
    expect(f.guardados.first['destino'], 'GREER');
    expect(f.guardados.first['guia'], '900001');
    expect(f.guardados.first['caja_placas'], 'PC00001');
    expect(f.guardados.first['unidad_id'], '00000000-0000-0000-0000-00000000bb01');
    expect(f.guardados.last.containsKey('unidad_id'), isFalse);
    expect(f.guardados.last['notas'], contains('Tracto pendiente'));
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

  testWidgets('Servicio a cliente: solicitud de STX sin asignación, sin trompos ni autorización', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final f = FuenteFija();
    final stx = (_fila('ops_recursos')['lineas'] as List).cast<Map>().firstWhere((l) => l['nombre'] == 'STX')['id'];
    await t.pumpWidget(_app(_ConLineaStx(stx: '$stx', fuente: f)));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('Nueva solicitud'), findsOneWidget);
    expect(find.text('Cruce B1'), findsNothing);
    expect(find.text('Trompo'), findsNothing);
    expect(find.text('Asignación (tractos y operadores de cruce)'), findsNothing);
    expect(find.text('Tracto'), findsNothing);
    expect(find.text('Autorización'), findsNothing);
    expect(find.text('Equipo de amarre'), findsOneWidget);
    await _lugar(t, 'Origen', 'STX');
    await _lugar(t, 'Destino', 'PROTRANS');
    await _ref(t);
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

  group('Fase 2: nacional y órdenes de servicio', () {
    test('Lista pegada reconoce el número de viaje de TSI', () {
      expect(campoDeEncabezado('No. viaje'), CampoLista.viaje);
      expect(campoDeEncabezado('Trip'), CampoLista.viaje);
      expect(campoDeEncabezado('Referencia'), CampoLista.guia);
    });

    test('Mensaje de unidades libres para TSI: sin bloqueos ni permisionarios', () {
      final unidades = [
        {'numero': 'N-1', 'operador_asignado': 'Operador Uno', 'libre_en': 'MONTERREY', 'revision': {'bloqueos': []}, 'movimientos': 0},
        {'numero': 'N-2', 'ubicacion': 'patio', 'revision': {'bloqueos': []}, 'movimientos': 0},
        {'numero': 'N-3', 'revision': {'bloqueos': ['En taller']}, 'movimientos': 0},
        {'numero': 'P-1', 'permisionario': true, 'revision': {'bloqueos': []}, 'movimientos': 0},
        {'numero': 'N-4', 'revision': {'bloqueos': []}, 'movimientos': 2},
      ];
      final t = mensajeUnidadesTsi(unidades, DateTime(2026, 12, 30));
      expect(t, contains('30/12'));
      expect(t, contains('N-1 · Operador Uno · libre en MONTERREY'));
      expect(t, contains('N-2 · en patio STX'));
      expect(t, isNot(contains('N-3')));
      expect(t, isNot(contains('P-1')));
      expect(t, isNot(contains('N-4')));
    });

    testWidgets('Tablero nacional: orden, corto, redondo y carta porte', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(TableroCrucesScreen(fuente: FuenteFija(), tiempoReal: false, area: 'nacional')));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Tablero nacional'), findsOneWidget);
      expect(find.text('Docs pendientes'), findsNothing);
      await t.ensureVisible(find.text('Todos'));
      await t.pumpAndSettle();
      await t.tap(find.text('Todos'));
      await t.pump();
      expect(find.textContaining('tramo 2 de 2'), findsWidgets);
      expect(find.text('Corto'), findsWidgets);
      expect(find.text('Redondo'), findsWidgets);
      expect(find.text('Sin carta porte'), findsWidgets);
    });

    testWidgets('Detalle de viaje nacional: hitos, permisionarios y seguimiento con un toque', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 3000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija(archivoMovimiento: 'ops_viaje');
      await t.pumpWidget(_app(DetalleOpsScreen(id: 'x', fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Hitos del viaje'), findsOneWidget);
      expect(find.text('Llegó a cargar'), findsOneWidget);
      expect(find.text('Carta porte lista'), findsOneWidget);
      expect(find.text('POD recibido'), findsOneWidget);
      expect(find.textContaining('rechazó'), findsOneWidget);
      expect(find.textContaining('aceptó'), findsOneWidget);
      await t.tap(find.text('Comida'));
      await t.pump(const Duration(milliseconds: 100));
      expect(f.estados, contains('seguimiento:comida'));
      await t.tap(find.text('Marcar').first);
      await t.pump(const Duration(milliseconds: 100));
      expect(f.estados, contains('hito:llega_carga'));
    });

    testWidgets('Orden de servicio con sus tramos', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(DetalleOrdenScreen(id: 'x', fuente: FuenteFija())));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Cliente Sur'), findsOneWidget);
      expect(find.textContaining('Recepción de transfer externo'), findsOneWidget);
      expect(find.textContaining('Viaje nacional'), findsOneWidget);
    });

    testWidgets('Lista de órdenes', (t) async {
      await t.pumpWidget(_app(OrdenesScreen(fuente: FuenteFija())));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      await t.tap(find.text('Todas'));
      await t.pump();
      expect(find.textContaining('Cliente Sur'), findsOneWidget);
      expect(find.textContaining('Cliente Norte'), findsOneWidget);
      expect(find.text('Nuevo servicio'), findsOneWidget);
    });

    testWidgets('Nueva orden con ruta típica: el transfer externo toma Millennial', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(NuevaOrdenScreen(fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      await t.enterText(find.widgetWithText(TextField, 'Cliente *'), 'Cliente Prueba');
      await t.enterText(find.widgetWithText(TextField, 'Referencia del cliente *'), 'REF-9');
      await t.enterText(find.widgetWithText(TextField, 'Caja'), 'CJ-77');
      await t.tap(find.text('Armar a mano'));
      await t.pumpAndSettle();
      await t.tap(find.text('Impo al sur (la deja un transfer externo)').last);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await _ref(t);
    await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 100));
      final p = f.guardados.single;
      final tramos = (p['tramos'] as List).cast<Map>();
      expect(tramos.map((x) => x['tipo']), ['recepcion_externo', 'viaje_nacional']);
      expect(tramos.map((x) => x['area']), ['nacional', 'nacional']);
      final millennial = (_fila('ops_recursos')['lineas'] as List).cast<Map>().firstWhere((l) => l['nombre'] == 'MILLENNIAL')['id'];
      expect(tramos.first['linea_id'], millennial);
      expect(tramos.first['destino'], 'STX');
      expect(p['sentido'], 'impo');
    });

    testWidgets('Viaje nacional nuevo: paradas, corto y carta porte; sin AVC', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f, area: 'nacional')));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('AVC'), findsNothing);
      expect(find.text('Carta porte lista'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Caja'), 'CJ-5');
      await _lugar(t, 'Origen', 'STX');
      await _lugar(t, 'Destino', 'BODEGA MTY');
      await t.tap(find.text('Agregar stop'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ListTile, 'BODEGA QRO').last);
      await t.pumpAndSettle();
      expect(find.text('BODEGA QRO'), findsOneWidget);
      await t.tap(find.text('Corto (mismo día)'));
      await t.pump();
      await t.enterText(find.widgetWithText(TextField, 'Folio de carta porte'), 'CP-9');
      await _ref(t);
    await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 500));
      final p = f.guardados.single;
      expect(p['tipo'], 'viaje_nacional');
      expect(p['area'], 'nacional');
      expect(p['corto'], isTrue);
      expect(p['paradas'], [
        {'lugar': 'BODEGA QRO'}
      ]);
      expect(p['carta_porte_folio'], 'CP-9');
      expect(p['avc_tipo'], isNull);
    });

    testWidgets('Servicio completo expo con regreso: un formulario, tramos en orden', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 4000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      await t.enterText(find.widgetWithText(TextField, 'Caja'), 'CJ-SC');
      await _lugar(t, 'Origen', 'STX');
      await _lugar(t, 'Destino', 'PROTRANS');
      await t.tap(find.text('Servicio completo (+ nacional)'));
      await t.pumpAndSettle();
      expect(find.text('Nacional (antes del cruce)'), findsOneWidget);
      // El nacional de expo llega al patio STX: solo falta el origen
      await _lugar(t, 'Origen', 'BODEGA QRO', ultimo: true);
      await t.tap(find.text('Redondo (+ regreso)'));
      await t.pumpAndSettle();
      expect(find.text('Regreso'), findsOneWidget);
      await _ref(t);
    await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 500));
      final o = f.guardados.single;
      final tramos = (o['tramos'] as List).cast<Map>();
      expect([for (final x in tramos) x['tipo']], ['viaje_nacional', 'cruce_transfer', 'viaje_nacional']);
      expect(tramos[0]['origen'], 'BODEGA QRO');
      expect(tramos[0]['destino'], 'STX');
      expect(tramos[2]['regreso_de_paso'], 1);
      expect(tramos[2]['origen'], 'STX');
      expect(tramos[2]['destino'], 'BODEGA QRO');
      expect(tramos[2]['carga'], 'vacia');
      expect(o['caja'], 'CJ-SC');
    });

    testWidgets('Nacional impo con servicio completo (+ cruce): cruce primero, con AVC', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 4000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f, area: 'nacional')));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.text('Impo'));
      await t.pump();
      await t.enterText(find.widgetWithText(TextField, 'Caja'), 'CJ-N');
      await _lugar(t, 'Origen', 'STX');
      await _lugar(t, 'Destino', 'BODEGA QRO');
      expect(find.text('México · QUERÉTARO · El Marqués · Parque Industrial 1'), findsOneWidget);
      expect(find.text('AVC'), findsNothing);
      await t.tap(find.text('Servicio completo (+ cruce)'));
      await t.pumpAndSettle();
      expect(find.text('Cruce (antes del nacional)'), findsOneWidget);
      expect(find.text('AVC'), findsOneWidget);
      expect(find.text('Asignación (tractos y operadores de cruce)'), findsOneWidget);
      await _lugar(t, 'Origen', 'PROTRANS', ultimo: true);
      await _ref(t);
    await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 500));
      final tramos = (f.guardados.single['tramos'] as List).cast<Map>();
      expect([for (final x in tramos) x['tipo']], ['cruce_transfer', 'viaje_nacional']);
      expect(tramos[0]['area'], 'americano');
      expect(tramos[0]['destino'], 'STX');
      expect(tramos[1]['destino'], 'BODEGA QRO');
    });

    testWidgets('Servicios armados: Nuevo servicio deja elegir internacional o nacional', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: FuenteFija(), elegirArea: true)));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.text('Nacional'));
      await t.pumpAndSettle();
      expect(find.text('Viaje nacional'), findsOneWidget);
      expect(find.text('Servicio completo (+ cruce)'), findsOneWidget);
    });

    testWidgets('Colocación nacional sin AVC; lugar nuevo desde el formulario', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f, area: 'nacional')));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.text('Colocación nacional'));
      await t.pump();
      expect(find.text('AVC'), findsNothing);
      expect(find.text('Servicio completo (+ nacional)'), findsNothing);
      await t.tap(find.widgetWithText(InputDecorator, 'Origen *'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'patio este');
      await t.pump();
      await t.tap(find.text('Agregar "PATIO ESTE" como lugar nuevo'));
      await t.pumpAndSettle();
      await t.tap(find.text('Agregar'));
      await t.pumpAndSettle();
      expect(f.lugaresNuevos.single['nombre'], 'PATIO ESTE');
      expect(find.text('PATIO ESTE'), findsOneWidget);
    });

    testWidgets('Entrega de turno: resumen y a quién se entrega', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(TurnoOpsScreen(fuente: f, area: 'nacional')));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('En ruta'), findsOneWidget);
      expect(find.text('Imprevistos y rojos (12 horas)'), findsOneWidget);
      await t.tap(find.text('Entregar turno').last);
      await t.pump(const Duration(milliseconds: 100));
      expect(f.estados, isEmpty);
      await t.tap(find.byType(DropdownButtonFormField<String?>));
      await t.pumpAndSettle();
      await t.tap(find.text('Supervisor Ops').last);
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Notas para el siguiente turno'), 'Revisar OS-C2');
      await t.tap(find.text('Entregar turno').last);
      await t.pump(const Duration(milliseconds: 100));
      expect(f.estados.single, startsWith('turno:nacional:'));
      expect(f.estados.single, endsWith(':Revisar OS-C2'));
    });
  });

  group('3.6.0', () {
    test('Etapas, faltantes y equipo de amarre', () {
      expect(etapaDe({'estado_op': 'pendiente', 'estado_docs': 'layout_pending'}), Etapa.porAsignar);
      expect(etapaDe({'estado_op': 'asignado', 'estado_docs': 'layout_email'}), Etapa.docs);
      expect(etapaDe({'estado_op': 'asignado', 'estado_docs': 'ready'}), Etapa.listos);
      expect(etapaDe({'estado_op': 'asignado'}), Etapa.listos);
      expect(etapaDe({'estado_op': 'cruzando'}), Etapa.enRuta);
      expect(etapaDe({'estado_op': 'entregado'}), Etapa.entregado);
      // B1 puede ir con un solo operador
      expect(faltantesDe({'tipo': 'cruce_b1', 'caja': 'C1', 'unidad': 'T1', 'operador': 'Uno'}), isEmpty);
      expect(faltantesDe({'tipo': 'trompo'}), ['tracto', 'operador']);
      expect(faltantesDe({'tipo': 'recepcion_externo', 'caja': 'C1'}), isEmpty);
      expect(textoAmarre({'bandas': 2, 'gatas': 1}), '2 bandas, 1 gatas');
      expect(textoAmarre(null), '');
      final msg = armarMensaje(TipoMensaje.asignacion, [
        {'folio': 'M-1', 'tipo': 'trompo', 'carga': 'trompo', 'amarre': {'bandas': 2}}
      ]);
      expect(msg, contains('Llevar: 2 bandas'));
    });

    testWidgets('Despachador: solo trompos y cruces de otras líneas; STX lo crea servicio', (t) async {
      FuenteOps.comercial = false;
      await t.binding.setSurfaceSize(const Size(420, 1800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Colocación'), findsNothing);
      expect(find.text('Trompo'), findsOneWidget);
      expect(find.textContaining('Los servicios de STX los crea servicio a cliente'), findsOneWidget);
      expect(find.text('Servicio completo (+ nacional)'), findsNothing);
      await _lugar(t, 'Origen', 'STX');
      await _lugar(t, 'Destino', 'PROTRANS');
      await _ref(t);
    await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 500));
      expect(f.guardados, isEmpty, reason: 'sin línea (o STX) no se guarda');
      await t.pump(const Duration(seconds: 5));

      await t.pumpWidget(_app(MovimientoOpsScreen(key: const ValueKey('nac'), fuente: f, area: 'nacional')));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Viaje nacional'), findsNothing);
      expect(find.text('Trompo'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('Formulario: equipo de amarre se guarda con el movimiento', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      await t.enterText(find.widgetWithText(TextField, 'Caja'), 'CJ-AM');
      await _lugar(t, 'Origen', 'STX');
      await _lugar(t, 'Destino', 'PROTRANS');
      await t.ensureVisible(find.text('Equipo de amarre'));
      await t.pumpAndSettle();
      await t.tap(find.text('Equipo de amarre'));
      await t.pumpAndSettle();
      expect(find.text('Gatas'), findsOneWidget);
      final fila = find.ancestor(of: find.text('Gatas'), matching: find.byType(Row)).first;
      await t.tap(find.descendant(of: fila, matching: find.text('1')));
      await t.pump();
      await _ref(t);
    await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 500));
      expect(f.guardados.single['caja'], 'CJ-AM');
      expect(f.amarres.single, 'nuevo-1:{bandas: 2, gatas: 1}');
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('Tablero: contadores, lo que falta en rojo y ⏭ pide confirmación', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteDocs();
      await t.pumpWidget(_app(TableroCrucesScreen(fuente: f, tiempoReal: false)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Atención'), findsWidgets);
      expect(find.text('Sin caja'), findsWidgets);
      expect(find.text('Sin tracto'), findsOneWidget);
      expect(find.text('Sin operador'), findsOneWidget);
      expect(find.text('Amarre: 2 bandas'), findsOneWidget);
      expect(find.text('Rojo en aduana'), findsOneWidget);

      // LAYOUT PENDING sin asignar: no avanza
      await t.tap(find.byTooltip('Siguiente estatus de documentos').first);
      await t.pump();
      expect(find.textContaining('primero completa: caja, tracto, operador'), findsOneWidget);
      expect(f.estados, isEmpty);
      await t.pump(const Duration(seconds: 5));

      // Con todo asignado pregunta antes de avanzar
      await t.tap(find.byTooltip('Siguiente estatus de documentos').last);
      await t.pumpAndSettle();
      expect(find.text('¿Avanzar M-000102?'), findsOneWidget);
      await t.tap(find.text('Cancelar'));
      await t.pumpAndSettle();
      expect(f.estados, isEmpty);
      await t.tap(find.byTooltip('Siguiente estatus de documentos').last);
      await t.pumpAndSettle();
      await t.tap(find.text('Avanzar'));
      await t.pump(const Duration(milliseconds: 300));
      expect(f.estados, ['docs:paper_pending']);

      // Tocar el contador filtra
      await t.tap(find.text('En ruta').first);
      await t.pump();
      expect(find.text('1 de 3'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('Tablero en PC: vista en columnas por etapa', (t) async {
      t.view.physicalSize = const Size(1400, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(TableroCrucesScreen(fuente: FuenteDocs(), tiempoReal: false)));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byTooltip('Cambiar vista'));
      await t.pumpAndSettle();
      await t.tap(find.text('Columnas por etapa'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Listos para salir'), findsOneWidget);
    });

    testWidgets('3.8.0 Tablero: vista simplificada en tabla', (t) async {
      t.view.physicalSize = const Size(1400, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(TableroCrucesScreen(fuente: FuenteDocs(), tiempoReal: false)));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byTooltip('Cambiar vista'));
      await t.pumpAndSettle();
      await t.tap(find.text('Tabla (simplificada)'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      for (final c in ['Folio', 'Estatus', 'Cliente', 'Origen', 'Destino', 'Caja', 'Tracto', 'Operador', 'Referencia']) {
        expect(find.text(c), findsWidgets, reason: c);
      }
      expect(find.byType(TablaOps), findsOneWidget);
    });

    testWidgets('3.8.0 Tabla en teléfono: menos columnas', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(Scaffold(
          body: TablaOps(movimientos: [
        {'id': '1', 'folio': 'M-000001', 'tipo': 'cruce_b1', 'sentido': 'expo', 'estado_op': 'pendiente', 'caja': 'B5177', 'cliente': 'Cliente Prueba'}
      ], alTocar: (_) {}))));
      expect(find.text('M-000001'), findsOneWidget);
      expect(find.text('B5177'), findsOneWidget);
      expect(find.text('Cliente'), findsNothing);
    });

    test('3.8.0 Etiquetas: caja que se espera y revisión de documentos', () {
      String t(Widget w) => (w as Etiqueta).texto;
      expect(etiquetasLlegada({'estado_op': 'pendiente', 'avisar_caja': true}).map(t), ['Caja aún no llega']);
      expect(etiquetasLlegada({'estado_op': 'asignado', 'avisar_caja': true, 'caja_llego_en': '2026-12-31T15:05:00Z'}).map(t).single,
          startsWith('Caja llegó'));
      expect(etiquetasLlegada({'estado_op': 'asignado', 'revision_requerida': true, 'docs_salida': 0}).map(t),
          ['Sube fotos de documentos']);
      expect(etiquetasLlegada({'estado_op': 'asignado', 'revision_requerida': true, 'revision_salida': 'detenida'}).map(t),
          ['Salida detenida']);
      expect(etiquetasLlegada({'estado_op': 'en_camino', 'avisar_caja': true}), isEmpty);
    });

    testWidgets('Jornada por rango: vacaciones de varios días', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(JornadaScreen(fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byTooltip('Cambiar estado del día').first);
      await t.pumpAndSettle();
      await t.tap(find.text('Varios días (vacaciones…)'));
      await t.pumpAndSettle();
      expect(find.text('7 día(s)'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Nota (opcional)'), 'Vacaciones');
      await _ref(t);
    await t.tap(find.text('Guardar'));
      await t.pumpAndSettle();
      expect(f.estados.single, startsWith('rango:'));
      expect(f.estados.single, endsWith(':vacaciones:Vacaciones'));
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('Operadores de operaciones: el supervisor marca quién opera para STX', (t) async {
      final f = FuenteFija();
      await t.pumpWidget(_app(OperadoresStxScreen(fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Operan para STX (1)'), findsOneWidget);
      await t.tap(find.text('Operador Caseta'));
      await t.pump(const Duration(milliseconds: 100));
      expect(f.estados, ['stx:op-2:true']);
      expect(find.text('Operan para STX (2)'), findsOneWidget);
    });
  });

  group('3.7.0', () {
    test('Servicios armados: el siguiente tramo sigue el sentido (ida y regreso, máximo 4)', () {
      Map<String, dynamic> n(String o, String d) => {'tipo': 'viaje_nacional', 'origen': o, 'destino': d, 'estado_op': 'pendiente'};
      Map<String, dynamic> c(String o, String d) => {'tipo': 'cruce_transfer', 'origen': o, 'destino': d, 'estado_op': 'pendiente'};
      // Expo: nacional (cliente → STX) y luego cruce (STX → EE.UU.)
      var s = siguienteTramo([n('BODEGA', 'STX')], 'expo')!;
      expect((s.tipo, s.origen, s.antes), ('cruce_transfer', 'STX', false));
      // Impo con solo el nacional: el cruce va antes y llega a donde sale el nacional
      s = siguienteTramo([n('STX', 'BODEGA')], 'impo')!;
      expect((s.tipo, s.destino, s.antes), ('cruce_transfer', 'STX', true));
      // Impo completo (cruce + nacional): regreso nacional y luego cruce
      s = siguienteTramo([c('LAREDO', 'STX'), n('STX', 'BODEGA')], 'impo')!;
      expect((s.tipo, s.origen, s.destino, s.regreso), ('viaje_nacional', 'BODEGA', 'STX', true));
      s = siguienteTramo([c('LAREDO', 'STX'), n('STX', 'BODEGA'), n('BODEGA', 'STX')], 'impo')!;
      expect((s.tipo, s.origen, s.destino), ('cruce_transfer', 'STX', 'LAREDO'));
      expect(siguienteTramo([c('L', 'S'), n('S', 'B'), n('B', 'S'), c('S', 'L')], 'impo'), isNull);
      // Los cancelados no cuentan
      expect(siguienteTramo([n('B', 'S')..['estado_op'] = 'cancelado', n('B', 'S')], 'expo')!.tipo, 'cruce_transfer');
    });

    testWidgets('Cliente que no está en el catálogo: pregunta si se agrega', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f)));
      await t.pump(const Duration(milliseconds: 100));
      await t.enterText(find.widgetWithText(TextField, 'Cliente *'), 'Cliente Nuevo');
      await _lugar(t, 'Origen', 'STX');
      await _lugar(t, 'Destino', 'PROTRANS');
      await _ref(t);
      await t.tap(find.text('Guardar'));
      await t.pumpAndSettle();
      expect(find.text('Cliente nuevo'), findsOneWidget);
      await t.tap(find.text('No, solo este servicio'));
      await t.pump(const Duration(milliseconds: 500));
      expect(f.guardados.single['cliente'], 'Cliente Nuevo');
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('Jornada: sin marca se ve lo automático (en viaje, unidad en taller)', (t) async {
      final f = _FuenteJornada();
      await t.pumpWidget(_app(JornadaScreen(fuente: f, area: 'americano')));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Unidad en taller'), findsOneWidget);
      expect(find.textContaining('Unidad en taller (automático)'), findsOneWidget, reason: 'se reportó: se ve Trabajando');
      expect(find.text('Trabajando'), findsOneWidget);
    });
  });

  group('3.6.1', () {
    Map<String, dynamic> stxPendiente() {
      final stx = (_fila('ops_recursos')['lineas'] as List).cast<Map>().firstWhere((l) => l['nombre'] == 'STX')['id'];
      return _fila('ops_movimiento')
        ..['linea_id'] = stx
        ..['linea'] = 'STX'
        ..['estado_op'] = 'pendiente'
        ..['estado_docs'] = 'layout_pending'
        ..['unidad_id'] = null
        ..['operador_id'] = null
        ..['operador2_id'] = null;
    }

    testWidgets('Despachador edita un servicio de STX: completa, no cambia lo capturado', (t) async {
      FuenteOps.comercial = false;
      await t.binding.setSurfaceSize(const Size(420, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f, inicial: stxPendiente())));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Completa caja, tracto, operadores, carta porte, AVC y notas'), findsOneWidget);
      expect(t.widget<TextField>(find.widgetWithText(TextField, 'Guía / referencia')).enabled, isFalse);
      expect(find.text('Puede quedar pendiente'), findsNothing);
      // No cambia el tipo
      await t.tap(find.text('Cruce B1'));
      await t.pump();
      expect(find.text('Operador 2 (team, opcional)'), findsNothing);
    });

    testWidgets('Servicio a cliente: sin AVC ni transfer externo; la referencia es obligatoria', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final f = FuenteFija();
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f, servicio: true)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('AVC'), findsNothing);
      expect(find.text('Transfer externo'), findsNothing);
      expect(find.text('Guía / referencia *'), findsOneWidget);
      await _lugar(t, 'Origen', 'STX');
      await _lugar(t, 'Destino', 'PROTRANS');
      await t.tap(find.text('Guardar'));
      await t.pump(const Duration(milliseconds: 300));
      expect(f.guardados, isEmpty);
      expect(find.text('Escribe la guía / referencia del cliente'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('Cruce expo: el destino solo ofrece lugares de EE.UU.', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 2000));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_app(MovimientoOpsScreen(fuente: FuenteFija())));
      await t.pump(const Duration(milliseconds: 100));
      final destino = find.widgetWithText(InputDecorator, 'Destino *').first;
      await t.ensureVisible(destino);
      await t.pumpAndSettle();
      await t.tap(destino);
      await t.pumpAndSettle();
      expect(find.text('Destino (EE.UU.)'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'PROTRANS'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'BODEGA QRO'), findsNothing);
    });

    testWidgets('Entrega de turno al iniciar sesión: Enterado se habilita a los 3 segundos', (t) async {
      final e = {'id': 'e-1', 'area': 'americano', 'entrega': 'Despacho Uno', 'notas': 'Revisar la cita de mañana',
        'en': DateTime.now().toIso8601String(), 'resumen': {'por_asignar': 2, 'en_ruta': 1, 'citas': 1, 'imprevistos': 0, 'docs': 1}};
      await t.pumpWidget(_app(Builder(builder: (c) => Center(child: TextButton(
          onPressed: () => showDialog<bool>(context: c, barrierDismissible: false, builder: (_) => AvisoTurno(entrega: e)),
          child: const Text('abrir'))))));
      await t.tap(find.text('abrir'));
      await t.pump();
      expect(find.text('Despacho Uno te entregó el turno'), findsOneWidget);
      expect(find.text('Revisar la cita de mañana'), findsOneWidget);
      expect(find.textContaining('Por asignar: 2'), findsOneWidget);
      expect(find.text('Enterado (3)'), findsOneWidget);
      await t.tap(find.text('Enterado (3)'));
      await t.pump();
      expect(find.byType(AvisoTurno), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.tap(find.text('Enterado'));
      await t.pumpAndSettle();
      expect(find.byType(AvisoTurno), findsNothing);
    });

    testWidgets('Aduana: verde, rojo o inspección con hora de liberación', (t) async {
      (String?, DateTime?, String?)? r;
      await t.pumpWidget(_app(Builder(builder: (c) => Center(child: TextButton(
          onPressed: () async => r = await showDialog(context: c, builder: (_) => const DialogoAduana(titulo: 'Aduana americana')),
          child: const Text('abrir'))))));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      await t.tap(find.text('Otra inspección'));
      await t.pump();
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Guardar')).onPressed, isNull);
      await t.enterText(find.byType(TextField), 'Revisión de papeles');
      await t.pump();
      await t.tap(find.text('Guardar'));
      await t.pumpAndSettle();
      expect(r?.$1, 'otra');
      expect(r?.$2, isNotNull);
      expect(r?.$3, 'Revisión de papeles');
    });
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

  @override
  Future<List<Map<String, dynamic>>> clientes() => base.clientes();

}

/// Jornada: uno sin marcar con su unidad en taller y otro que ya se reportó.
class _FuenteJornada extends FuenteFija {
  @override
  Future<Map<String, dynamic>> recursos(DateTime fecha, String? area) async => {
        ..._fila('ops_recursos'),
        'operadores': [
          {'id': 'o1', 'nombre': 'Operador Taller', 'jornada': null, 'jornada_auto': 'unidad_taller', 'unidad_asignada': 'T-1'},
          {'id': 'o2', 'nombre': 'Operador Reportado', 'jornada': 'trabajando', 'jornada_auto': 'unidad_taller', 'unidad_asignada': 'T-2'},
        ],
      };
}
