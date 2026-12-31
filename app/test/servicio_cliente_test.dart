import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/operaciones/clientes_screen.dart';
import 'package:stx_control_patio/operaciones/datos_ops.dart';
import 'package:stx_control_patio/operaciones/detalle_ops_screen.dart';
import 'package:stx_control_patio/operaciones/indicadores_clientes_screen.dart';
import 'package:stx_control_patio/data/leer_xlsx.dart';
import 'package:stx_control_patio/operaciones/movimiento_ops_screen.dart';
import 'package:stx_control_patio/operaciones/pegar_lista_screen.dart' show textoDeExcel;
import 'package:stx_control_patio/operaciones/servicio_cliente_screen.dart';
import 'package:stx_control_patio/operaciones/tarifas_screen.dart';
import 'package:stx_control_patio/theme.dart';

// Datos inventados (clientes, contactos y precios de prueba).
dynamic _json(String n) => jsonDecode(File('test/datos/$n.json').readAsStringSync());
Map<String, dynamic> _fila(String n) => Map<String, dynamic>.from(_json(n) as Map);

Widget _app(Widget w) => MaterialApp(theme: temaStx(Brightness.light), home: w);

const _cliente = {
  'id': 'cli-1',
  'nombre': 'CLIENTE PRUEBA',
  'activo': true,
  'instrucciones': 'Avisar 30 min antes de llegar',
  'whatsapp': '5550000000',
  'correos': 'estatus@ejemplo.test',
  'contactos': [
    {'nombre': 'Ana Ejemplo', 'whatsapp': '5550000001', 'correo': 'ana@ejemplo.test', 'recibe_estatus': true},
  ],
  'servicios_30': 3,
  'tarifas': 1,
};

Map<String, dynamic> _mov(String folio, Map<String, dynamic> extra) => {
      'id': 'id-$folio',
      'folio': folio,
      'tipo': 'cruce_transfer',
      'area': 'americano',
      'estado_op': 'en_camino',
      'cliente': 'Cliente Prueba',
      'caja': 'CJ-$folio',
      'fecha': '2027-01-29',
      'origen': 'PROTRANS',
      'destino': 'STX',
      ...extra,
    };

class FuenteServicio extends FuenteOps {
  final pedidos = <String>[];
  final clientesGuardados = <Map<String, dynamic>>[];
  final plantillasGuardadas = <Map<String, dynamic>>[];
  final guardados = <Map<String, dynamic>>[];
  Map<String, dynamic>? movimientoFijo;
  List<Map<String, dynamic>> tableroFijo = const [];

  @override
  Future<Map<String, dynamic>> recursos(DateTime fecha, String? area) async => _fila('ops_recursos');

  @override
  Future<Map<String, dynamic>> disponibilidad(Map<String, dynamic> p) async =>
      {'bloqueos': <String>[], 'avisos': <String>[], 'puede': true};

  @override
  Future<List<Map<String, dynamic>>> clientes() async => [Map<String, dynamic>.from(_cliente)];

  @override
  Future<String> guardarCliente(Map<String, dynamic> p) async {
    clientesGuardados.add(p);
    return 'cli-nuevo';
  }

  @override
  Future<List<Map<String, dynamic>>> tarifas() async => [
        {'id': 't1', 'cliente_id': 'cli-1', 'cliente': 'CLIENTE PRUEBA', 'origen': 'PROTRANS', 'destino': 'STX', 'flete': 400, 'cruce': 100, 'moneda': 'USD'},
      ];

  @override
  Future<List<Map<String, dynamic>>> plantillas() async => [
        {
          'id': 'p1',
          'cliente_id': 'cli-1',
          'cliente': 'CLIENTE PRUEBA',
          'nombre': 'Cruce Protrans',
          'datos': {'tipo': 'cruce_transfer', 'area': 'americano', 'sentido': 'expo', 'carga': 'cargada', 'origen': 'PROTRANS', 'destino': 'STX'},
        },
      ];

  @override
  Future<String> guardarPlantilla(Map<String, dynamic> p) async {
    plantillasGuardadas.add(p);
    return 'p-nueva';
  }

  @override
  Future<Map<String, dynamic>> guardar(Map<String, dynamic> p) async {
    guardados.add(p);
    return {'id': 'nuevo-${guardados.length}', 'folio': 'M-00009${guardados.length}', 'avisos': <String>[]};
  }

  @override
  Future<void> precio(String id, num? precio, String moneda) async => pedidos.add('precio:$id:$precio:$moneda');

  @override
  Future<void> facturacion(String id, String accion, {String? folio}) async => pedidos.add('factura:$accion:${folio ?? ''}');

  @override
  Future<List<Map<String, dynamic>>> documentos(String mov) async => [
        {'id': 'd1', 'tipo': 'pod', 'nombre': 'pod.pdf', 'ruta': 'mov/$mov/1.pdf', 'en': '2027-01-29T18:00:00Z'},
      ];

  @override
  Future<Map<String, dynamic>> movimiento(String id) async => movimientoFijo ?? _fila('ops_movimiento');

  @override
  Future<List<Map<String, dynamic>>> tablero(DateTime desde, DateTime hasta, {String? area}) async => tableroFijo;

  @override
  Future<List<Map<String, dynamic>>> indicadoresClientes(DateTime desde, DateTime hasta) async => [
        {'cliente': 'CLIENTE PRUEBA', 'servicios': 10, 'entregados': 9, 'con_cita': 8, 'a_tiempo': 6, 'rojos': 1, 'sin_pod': 2, 'importe_usd': 4200},
      ];
}

void main() {
  tearDown(() {
    FuenteOps.comercial = false;
    FuenteOps.factura = false;
  });

  group('Importes y tarifas', () {
    test('lee importes como vienen en el Excel', () {
      expect(leerDinero(r'$1,750.00'), 1750);
      expect(leerDinero(r'$120'), 120);
      expect(leerDinero('1.750,50'), 1750.5);
      expect(leerDinero(''), isNull);
      expect(dinero(1750, 'USD'), r'$1,750.00 USD');
      expect(dinero(1234567.5), r'$1,234,567.50');
    });

    test('lee la tabla de tarifas de facturación con y sin encabezado', () {
      const conEnc = 'Cliente\tOrigen\tEdo. Origen\tDestino\tEdo. Destino\tCarrier\tCRUCE\n'
          'CLIENTE UNO\tBODEGA A\tNL\tLAREDO\tTX\t\$1,750.00\t\$120.00\n'
          '\t\t\t\t\t\t\n'
          'CLIENTE DOS\tBODEGA B\tCOAH\tLAREDO\tTX\t\$900\t\$120\n';
      final t = leerTarifas(conEnc);
      expect(t, hasLength(2));
      expect(t.first['cliente'], 'CLIENTE UNO');
      expect(t.first['estado_origen'], 'NL', reason: 'el formato viejo (Edo. Origen) se sigue leyendo');
      expect(t.first['flete'], 1750);
      expect(t.first['cruce'], 120);
      expect(t.first['moneda'], 'USD');
      final sin = leerTarifas('CLIENTE TRES\tPATIO X\tMéxico\tTAMPS\tReynosa\tDALLAS\tEE.UU.\tTX\tDallas\t2000\t120', moneda: 'MXN');
      expect(sin.single['pais_destino'], 'EE.UU.');
      expect(sin.single['ciudad_origen'], 'Reynosa');
      expect(sin.single['destino'], 'DALLAS');
      expect(sin.single['flete'], 2000);
      expect(sin.single['moneda'], 'MXN');
    });

    test('el formato de tarifas se llena y se vuelve a leer', () {
      final libro = xls.Excel.decodeBytes(formatoTarifas()!);
      expect(libro.tables.keys.first, 'Tarifas');
      expect(leerTarifas(textoDeExcel(formatoTarifas()!)), isEmpty, reason: 'el formato vacío no trae tarifas');
      libro['Tarifas'].appendRow([
        for (final v in ['CLIENTE UNO', 'BODEGA A', 'México', 'NL', 'Monterrey', 'STX', 'México', 'TAMPS', 'Nuevo Laredo'])
          xls.TextCellValue(v),
        xls.DoubleCellValue(850),
        xls.DoubleCellValue(120),
        xls.TextCellValue('MXN'),
      ]);
      final t = leerTarifas(textoDeExcel(libro.encode()!));
      expect(t.single['cliente'], 'CLIENTE UNO');
      expect(t.single['ciudad_origen'], 'Monterrey');
      expect(t.single['estado_destino'], 'TAMPS');
      expect(t.single['flete'], 850);
      expect(t.single['cruce'], 120);
      expect(t.single['moneda'], 'MXN');
    });

    test('lee un xlsx con formato en columnas enteras (hasta XFD)', () {
      List<int> u(String x) => x.codeUnits;
      final zip = Archive()
        ..addFile(ArchiveFile.string('xl/workbook.xml',
            '<workbook xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Hoja" sheetId="1" r:id="rId1"/></sheets></workbook>'))
        ..addFile(ArchiveFile.string('xl/_rels/workbook.xml.rels',
            '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>'))
        ..addFile(ArchiveFile.string('xl/sharedStrings.xml',
            '<sst><si><t>Cliente</t></si><si><t>Origen</t></si><si><t>Destino</t></si><si><t>Carrier</t></si><si><t>CRUCE</t></si>'
            '<si><r><t>CLIENTE </t></r><r><t>DOS</t></r></si><si><t>BODEGA B</t></si><si><t>LAREDO</t></si></sst>'))
        ..addFile(ArchiveFile('xl/worksheets/sheet1.xml', 0, u(
            '<worksheet><cols><col min="1" max="16384" width="12" style="1"/></cols><sheetData>'
            '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c><c r="D1" t="s"><v>3</v></c><c r="E1" t="s"><v>4</v></c><c r="XFD1" s="1"/></row>'
            '<row r="2"><c r="A2" t="s"><v>5</v></c><c r="B2" t="s"><v>6</v></c><c r="C2" t="s"><v>7</v></c><c r="D2"><v>1750</v></c><c r="E2"><v>120.5</v></c></row>'
            '<row r="3"><c r="A3" s="1"/></row>'
            '</sheetData></worksheet>')));
      final bytes = ZipEncoder().encode(zip)!;
      expect(leerXlsxComoTexto(bytes), 'Cliente\tOrigen\tDestino\tCarrier\tCRUCE\nCLIENTE DOS\tBODEGA B\tLAREDO\t1750\t120.5');
      final t = leerTarifas(leerXlsxComoTexto(bytes));
      expect(t.single['cliente'], 'CLIENTE DOS');
      expect(t.single['flete'], 1750);
      expect(t.single['cruce'], 120.5);
    });

    test('busca la tarifa por ruta sin importar acentos ni nombre parcial', () {
      final tarifas = [
        {'origen': 'QUERÉTARO', 'destino': 'LAREDO TX', 'flete': 1},
        {'origen': 'BODEGA A', 'destino': 'STX', 'flete': 2},
      ];
      expect(tarifaPara(tarifas, 'Queretaro', 'laredo tx')?['flete'], 1);
      expect(tarifaPara(tarifas, 'BODEGA A NORTE', 'STX')?['flete'], 2);
      expect(tarifaPara(tarifas, 'OTRA', 'STX'), isNull);
    });

    test('semáforo del servicio', () {
      expect(semaforoDe(_mov('1', {'estado_op': 'pendiente'})), Semaforo.porAsignar);
      expect(semaforoDe(_mov('2', {})), Semaforo.enRuta);
      expect(semaforoDe(_mov('3', {'ultimo_seguimiento': {'tipo': 'imprevisto', 'nota': 'Llanta'}})), Semaforo.atencion);
      expect(motivoAtencion(_mov('3', {'ultimo_seguimiento': {'tipo': 'imprevisto', 'nota': 'Llanta'}})), 'Imprevisto: Llanta');
      expect(semaforoDe(_mov('4', {'cita_estado': 'en_riesgo'})), Semaforo.atencion);
      expect(semaforoDe(_mov('5', {'estado_op': 'entregado'})), Semaforo.sinPod);
      expect(semaforoDe(_mov('6', {'estado_op': 'entregado', 'pod_recibido': true})), Semaforo.porCerrar);
      expect(semaforoDe(_mov('7', {'estado_op': 'entregado', 'tipo': 'trompo'})), Semaforo.porCerrar);
      expect(semaforoDe(_mov('8', {'estado_op': 'entregado', 'listo_facturar': true})), Semaforo.listo);
      expect(semaforoDe(_mov('9', {'estado_op': 'entregado', 'listo_facturar': true, 'facturado': true})), Semaforo.facturado);
      expect(semaforoDe(_mov('10', {'estado_op': 'cancelado'})), isNull);
    });
  });

  testWidgets('Alta de cliente uno a uno con contactos e instrucciones', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    FuenteOps.comercial = true;
    final f = FuenteServicio();
    await t.pumpWidget(_app(EditarClienteScreen(fuente: f)));
    await t.pump(const Duration(milliseconds: 100));
    if (find.widgetWithText(TextField, 'Guía / referencia *').evaluate().isNotEmpty) {
      await t.enterText(find.widgetWithText(TextField, 'Guía / referencia *'), 'REF-1');
    }
    await t.tap(find.text('Guardar'));
    await t.pump();
    expect(f.clientesGuardados, isEmpty, reason: 'el nombre es obligatorio');
    await t.enterText(find.widgetWithText(TextField, 'Nombre del cliente *'), 'Cliente Nuevo');
    await t.enterText(find.widgetWithText(TextField, 'RFC / Tax ID'), 'CNU010101AAA');
    await t.tap(find.text('Agregar contacto'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Luis Ejemplo');
    await t.enterText(find.widgetWithText(TextField, 'WhatsApp'), '5551112222');
    await t.tap(find.text('Recibe el estatus'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Instrucciones fijas'), 'Sellos en foto');
    if (find.widgetWithText(TextField, 'Guía / referencia *').evaluate().isNotEmpty) {
      await t.enterText(find.widgetWithText(TextField, 'Guía / referencia *'), 'REF-1');
    }
    await t.tap(find.text('Guardar'));
    await t.pump(const Duration(milliseconds: 300));
    final c = f.clientesGuardados.single;
    expect(c['nombre'], 'Cliente Nuevo');
    expect(c['rfc'], 'CNU010101AAA');
    expect(c['instrucciones'], 'Sellos en foto');
    final k = (c['contactos'] as List).single as Map;
    expect(k['nombre'], 'Luis Ejemplo');
    expect(k['whatsapp'], '5551112222');
    expect(k['recibe_estatus'], isTrue);
  });

  testWidgets('Formulario: instrucciones del cliente, precio sugerido por tarifa y plantilla', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 2400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    FuenteOps.comercial = true;
    final f = FuenteServicio();
    await t.pumpWidget(_app(MovimientoOpsScreen(fuente: f, servicio: true)));
    await t.pump(const Duration(milliseconds: 200));
    expect(t.takeException(), isNull);
    expect(find.text('Precio al cliente'), findsOneWidget);

    // Plantilla del cliente: llena la ruta
    await t.tap(find.byTooltip('Plantillas'));
    await t.pumpAndSettle();
    await t.tap(find.text('Usar plantilla'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Cruce Protrans'));
    await t.pumpAndSettle();

    await t.enterText(find.widgetWithText(TextField, 'Cliente *'), 'Cliente Prueba');
    await t.pumpAndSettle();
    expect(find.text('Avisar 30 min antes de llegar'), findsOneWidget);
    expect(find.text(r'Usar tarifa $500.00 USD'), findsOneWidget, reason: 'cruce: carrier 400 + cruce 100');
    await t.ensureVisible(find.text(r'Usar tarifa $500.00 USD'));
    await t.tap(find.text(r'Usar tarifa $500.00 USD'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Caja'), 'PRB-1');

    await t.tap(find.byTooltip('Plantillas'));
    await t.pumpAndSettle();
    await t.tap(find.text('Guardar como plantilla'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Otra ruta');
    await t.tap(find.widgetWithText(FilledButton, 'Aceptar').last);
    await t.pumpAndSettle();
    expect(f.plantillasGuardadas.single['cliente_id'], 'cli-1');
    expect((f.plantillasGuardadas.single['datos'] as Map)['origen'], 'PROTRANS');

    if (find.widgetWithText(TextField, 'Guía / referencia *').evaluate().isNotEmpty) {
      await t.enterText(find.widgetWithText(TextField, 'Guía / referencia *'), 'REF-1');
    }
    await t.tap(find.text('Guardar'));
    await t.pump(const Duration(milliseconds: 500));
    expect(f.guardados.single['origen'], 'PROTRANS');
    expect(f.guardados.single['destino'], 'STX');
    expect(f.pedidos, contains('precio:nuevo-1:500.0:USD'));
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('Mi tablero: semáforo, alertas y estatus por cliente con un toque', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    FuenteOps.comercial = true;
    final f = FuenteServicio()
      ..tableroFijo = [
        _mov('M-1', {'ultimo_seguimiento': {'tipo': 'rojo', 'en': '2027-01-29T15:00:00Z'}}),
        _mov('M-2', {'estado_op': 'entregado'}),
        _mov('M-3', {'estado_op': 'entregado', 'pod_recibido': true, 'listo_facturar': true, 'precio': 500, 'moneda': 'USD'}),
        _mov('M-4', {'estado_op': 'pendiente', 'cliente': 'Otro Cliente'}),
        _mov('M-5', {'estado_op': 'cancelado'}),
      ];
    await t.pumpWidget(_app(ServicioClienteScreen(fuente: f)));
    await t.pump(const Duration(milliseconds: 200));
    expect(t.takeException(), isNull);
    expect(find.text('Todos (4)'), findsOneWidget);
    expect(find.text('Atención (1)'), findsOneWidget);
    expect(find.text('Entregado sin POD (1)'), findsOneWidget);
    expect(find.text('Listo para facturar (1)'), findsOneWidget);
    expect(find.text('Por asignar (1)'), findsOneWidget);
    expect(find.text('Rojo en aduana'), findsWidgets);

    await t.tap(find.text('Listo para facturar (1)'));
    await t.pump();
    expect(find.text(r'$500.00 USD'), findsOneWidget);

    await t.tap(find.byTooltip('Estatus al cliente'));
    await t.pumpAndSettle();
    await t.tap(find.text('CLIENTE PRUEBA'));
    await t.pumpAndSettle();
    expect(find.text('Estatus · CLIENTE PRUEBA'), findsOneWidget);
    expect(find.text('WhatsApp Principal'), findsOneWidget);
    expect(find.text('WhatsApp Ana Ejemplo'), findsOneWidget);
    expect(find.text('Correo (2)'), findsOneWidget);
    expect(find.textContaining('CJ-M-1'), findsWidgets);
    expect(find.textContaining('CJ-M-4'), findsNothing, reason: 'solo los servicios de ese cliente');
  });

  testWidgets('Cierre: POD, listo para facturar y facturado con folio', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 2600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    FuenteOps.comercial = true;
    final f = FuenteServicio()
      ..movimientoFijo = {..._fila('ops_movimiento'), 'pod_recibido': true, 'documentos': 1, 'precio': 450, 'moneda': 'USD'};
    await t.pumpWidget(_app(DetalleOpsScreen(id: 'x', fuente: f, opera: false, servicio: true)));
    await t.pumpAndSettle();
    expect(find.text('Cierre y facturación'), findsOneWidget);
    expect(find.text(r'$450.00 USD'), findsOneWidget);
    expect(find.text('POD · pod.pdf'), findsOneWidget);
    await t.ensureVisible(find.text('Listo para facturar'));
    await t.tap(find.text('Listo para facturar'));
    await t.pumpAndSettle();
    expect(f.pedidos, contains('factura:listo:'));

    // Facturación marca facturado con el folio
    FuenteOps.comercial = false;
    FuenteOps.factura = true;
    f.movimientoFijo = {...f.movimientoFijo!, 'listo_facturar': true, 'listo_facturar_en': '2027-01-29T20:00:00Z'};
    await t.pumpWidget(_app(DetalleOpsScreen(key: const ValueKey('y'), id: 'y', fuente: f, opera: false)));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Marcar facturado'));
    await t.tap(find.text('Marcar facturado'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'F-100');
    await t.tap(find.widgetWithText(FilledButton, 'Aceptar').last);
    await t.pumpAndSettle();
    expect(f.pedidos, contains('factura:facturado:F-100'));
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('Indicadores por cliente', (t) async {
    await t.pumpWidget(_app(IndicadoresClientesScreen(fuente: FuenteServicio())));
    await t.pumpAndSettle();
    expect(find.text('CLIENTE PRUEBA'), findsOneWidget);
    expect(find.text('75.0% a tiempo'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
