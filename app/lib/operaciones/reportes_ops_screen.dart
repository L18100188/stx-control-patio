import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaIso, fechaCorta;
import '../util.dart';
import 'datos_ops.dart';
import 'mensajes_ops.dart';

/// Lo que sale solo de los movimientos: lista para facturación, bitácora
/// por tracto, control por operador con asistencia y tiempos de documentos.
class ReportesOpsScreen extends StatefulWidget {
  final FuenteOps fuente;
  const ReportesOpsScreen({super.key, this.fuente = const FuenteOps()});

  @override
  State<ReportesOpsScreen> createState() => _ReportesOpsScreenState();
}

enum _Periodo { hoy, semana, semanaPasada, mes }

/// Columnas del Excel de movimientos (facturación).
final columnasMovimientosOps = <(String, Object? Function(Fila))>[
  ('Fecha', (m) => fechaCorta(texto(m['fecha']))),
  ('Semana', (m) => m['semana']),
  ('Folio', (m) => m['folio']),
  ('Tipo', (m) => tiposMovimiento[m['tipo']]),
  ('Expo/Impo', (m) => texto(m['sentido']).toUpperCase()),
  ('Carga', (m) => switch (m['carga']) { 'cargada' => 'Cargada', 'vacia' => 'Vacía', _ => 'Trompo' }),
  ('Línea', (m) => m['linea']),
  ('Cliente', (m) => m['cliente']),
  ('Caja', (m) => m['caja']),
  ('Placas', (m) => m['placas']),
  ('Guía / ref.', (m) => m['guia']),
  ('Origen', (m) => m['origen']),
  ('Destino', (m) => m['destino']),
  ('Tracto', (m) => m['unidad']),
  ('Operador', (m) => m['operador']),
  ('Operador 2', (m) => m['operador2']),
  ('Estatus', (m) => estadosOp[m['estado_op']]),
  ('Documentos', (m) => estadosDocs[m['estado_docs']]),
  ('Salida', (m) => _fh(m['hora_salida'])),
  ('Aduana MX', (m) => _fh(m['hora_aduana_mx'])),
  ('Aduana US', (m) => _fh(m['hora_aduana_us'])),
  ('Llegada', (m) => _fh(m['hora_llegada'])),
  ('Horas docs', (m) => m['horas_docs']),
  ('Horas cruce', (m) => m['horas_cruce']),
  ('Autorizó', (m) => m['autorizo']),
  ('Despachador', (m) => m['despachador']),
  ('Notas', (m) => m['notas'] ?? m['cancelado_motivo']),
];

String? _fh(Object? iso) {
  final d = DateTime.tryParse(texto(iso));
  return d == null ? null : fechaHora(d);
}

const _letraAsistencia = {
  'trabajando': 'T',
  'guardia': 'G',
  'descanso': 'D',
  'pidio_dia': 'P',
  'falta': 'F',
  'incapacidad': 'I',
  'vacaciones': 'V',
  'sin_marcar': '·',
};

class _ReportesOpsScreenState extends State<ReportesOpsScreen> {
  _Periodo _periodo = _Periodo.semana;
  late Future<Fila> _datos;

  (DateTime, DateTime) get _rango {
    final h = DateTime.now();
    final hoy = DateTime(h.year, h.month, h.day);
    final lunes = hoy.subtract(Duration(days: hoy.weekday - 1));
    return switch (_periodo) {
      _Periodo.hoy => (hoy, hoy),
      _Periodo.semana => (lunes, lunes.add(const Duration(days: 6))),
      _Periodo.semanaPasada => (lunes.subtract(const Duration(days: 7)), lunes.subtract(const Duration(days: 1))),
      _Periodo.mes => (DateTime(hoy.year, hoy.month, 1), DateTime(hoy.year, hoy.month + 1, 0)),
    };
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  void _cargar() {
    final (d, h) = _rango;
    _datos = widget.fuente.reporte(d, h, area: 'americano');
  }

  List<Fila> _de(Fila r, String k) => [for (final x in (r[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Reportes de operaciones'),
          bottom: const TabBar(isScrollable: true, tabs: [
            Tab(text: 'Movimientos'),
            Tab(text: 'Bitácora por tracto'),
            Tab(text: 'Operadores'),
            Tab(text: 'Tiempos'),
          ]),
        ),
        body: FutureBuilder<Fila>(
          future: _datos,
          builder: (context, snap) {
            final periodo = Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final (p, t) in const [
                  (_Periodo.hoy, 'Hoy'),
                  (_Periodo.semana, 'Esta semana'),
                  (_Periodo.semanaPasada, 'Semana pasada'),
                  (_Periodo.mes, 'Este mes'),
                ])
                  ChoiceChip(
                    label: Text(t),
                    selected: _periodo == p,
                    onSelected: (_) => setState(() {
                      _periodo = p;
                      _cargar();
                    }),
                  ),
                if (snap.hasData && puedeDescargar)
                  OutlinedButton.icon(onPressed: () => _excel(snap.data!), icon: const Icon(Icons.download), label: const Text('Excel')),
              ]),
            );
            if (!snap.hasData) {
              return Column(children: [periodo, Expanded(child: EstadoCarga(snap: snap, reintentar: () => setState(_cargar)))]);
            }
            final r = snap.data!;
            return Column(children: [
              periodo,
              Expanded(
                child: TabBarView(children: [
                  _movimientos(_de(r, 'movimientos')),
                  _bitacora(_de(r, 'bitacora')),
                  _operadores(_de(r, 'operadores'), [for (final d in (r['dias'] as List? ?? const [])) '$d']),
                  _tiempos(Map<String, dynamic>.from(r['tiempos'] as Map? ?? const {})),
                ]),
              ),
            ]);
          },
        ),
      ),
    );
  }

  Widget _movimientos(List<Fila> movs) {
    final activos = movs.where((m) => m['estado_op'] != 'cancelado').toList();
    int n(bool Function(Fila) f) => activos.where(f).length;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        _Dato('Movimientos', '${activos.length}'),
        _Dato('Cargados', '${n((m) => m['carga'] == 'cargada' && m['tipo'] != 'colocacion')}'),
        _Dato('Vacíos', '${n((m) => m['carga'] == 'vacia' && m['tipo'] != 'colocacion')}'),
        _Dato('Trompos', '${n((m) => m['carga'] == 'trompo')}'),
        _Dato('Colocaciones', '${n((m) => m['tipo'] == 'colocacion')}'),
        _Dato('Entregados', '${n((m) => m['estado_op'] == 'entregado')}'),
        _Dato('Cancelados', '${movs.length - activos.length}'),
      ]),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: activos.isEmpty ? null : () => mostrarMensajes(context, activos, inicial: TipoMensaje.estatus),
          icon: const Icon(Icons.forum_outlined),
          label: const Text('Mensaje de estatus'),
        ),
      ),
      for (final m in movs)
        ListTile(
          dense: true,
          leading: Icon(iconoTipo(m['tipo'] as String?)),
          title: Text('${m['folio']} · ${m['carga'] == 'trompo' ? 'Trompo' : 'Caja ${texto(m['caja'])}'} · ${texto(m['linea'])}'),
          subtitle: Text([
            fechaCorta(texto(m['fecha'])),
            asignacionTexto(m),
            if (rutaTexto(m).isNotEmpty) rutaTexto(m),
          ].join(' · ')),
          trailing: Etiqueta(estadosOp[m['estado_op']] ?? '', colorOp(m['estado_op'] as String?)),
        ),
      if (movs.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin movimientos en el periodo'))),
    ]);
  }

  Widget _bitacora(List<Fila> tractos) => ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
        if (tractos.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin movimientos en el periodo'))),
        for (final b in tractos)
          Card(
            child: ExpansionTile(
              title: Text('Tracto ${b['unidad']}${b['linea'] != null ? ' · ${b['linea']}' : ''}'),
              subtitle: Text([
                '${b['cargados']} cargados',
                '${b['vacios']} vacíos',
                '${b['trompos']} trompos',
                if ((b['colocaciones'] as num? ?? 0) > 0) '${b['colocaciones']} colocaciones',
                '${b['dias']} días',
                'caseta ${b['salidas_caseta']} sal. / ${b['entradas_caseta']} ent.',
                '${b['litros']} L diésel',
              ].join(' · ')),
              children: [
                if (b['operadores'] != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Align(alignment: Alignment.centerLeft, child: Text('Operadores: ${b['operadores']}')),
                  ),
                for (final d in (b['detalle'] as List? ?? const []).map((x) => Map<String, dynamic>.from(x as Map)))
                  ListTile(
                    dense: true,
                    title: Text('${fechaCorta(texto(d['fecha']))} · ${tiposMovimiento[d['tipo']]}'
                        '${d['sentido'] != null ? ' ${texto(d['sentido']).toUpperCase()}' : ''} · '
                        '${d['carga'] == 'trompo' ? 'Trompo' : 'Caja ${texto(d['caja'])}${d['carga'] == 'vacia' ? ' vacía' : ''}'}'),
                    subtitle: Text([
                      if (rutaTexto(d).isNotEmpty) rutaTexto(d),
                      [d['operador'], d['operador2']].whereType<String>().join(' / '),
                      if (d['hora_salida'] != null) 'sale ${_fh(d['hora_salida'])}',
                      if (d['hora_llegada'] != null) 'llega ${_fh(d['hora_llegada'])}',
                    ].join(' · ')),
                  ),
              ],
            ),
          ),
      ]);

  Widget _operadores(List<Fila> ops, List<String> dias) {
    return ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
      Wrap(spacing: 10, runSpacing: 4, children: [
        for (final e in _letraAsistencia.entries)
          Text('${e.value} = ${estadosJornada[e.key] ?? 'Sin marcar'}', style: Theme.of(context).textTheme.bodySmall),
      ]),
      const SizedBox(height: 8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columnSpacing: 12,
          headingRowHeight: 36,
          dataRowMinHeight: 32,
          dataRowMaxHeight: 40,
          columns: [
            const DataColumn(label: Text('Operador')),
            const DataColumn(label: Text('Mov.'), numeric: true),
            const DataColumn(label: Text('Carg.'), numeric: true),
            const DataColumn(label: Text('Vac.'), numeric: true),
            const DataColumn(label: Text('Tromp.'), numeric: true),
            for (final d in dias) DataColumn(label: Text(_diaCorto(d))),
          ],
          rows: [
            for (final o in ops)
              DataRow(cells: [
                DataCell(Text('${o['operador']}')),
                DataCell(Text('${o['movimientos']}')),
                DataCell(Text('${o['cargados']}')),
                DataCell(Text('${o['vacios']}')),
                DataCell(Text('${o['trompos']}')),
                for (final d in dias)
                  DataCell(() {
                    final e = '${(o['asistencia'] as Map?)?[d] ?? 'sin_marcar'}';
                    return Text(_letraAsistencia[e] ?? '·',
                        style: TextStyle(fontWeight: FontWeight.w700, color: e == 'sin_marcar' ? Colors.grey : colorJornada(e)));
                  }()),
              ]),
          ],
        ),
      ),
    ]);
  }

  String _diaCorto(String iso) {
    final d = DateTime.parse(iso);
    const n = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];
    return '${n[d.weekday - 1]}${d.day}';
  }

  Widget _tiempos(Fila t) {
    List<Fila> lista(String k) => [for (final x in (t[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    String h(Object? v) => v == null ? '—' : '$v h';
    Widget tabla(String titulo, List<Fila> filas, List<(String, String)> cols) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            Text(titulo, style: Theme.of(context).textTheme.titleMedium),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 16,
                columns: [
                  const DataColumn(label: Text('Nombre')),
                  const DataColumn(label: Text('Mov.'), numeric: true),
                  for (final c in cols) DataColumn(label: Text(c.$2), numeric: true),
                ],
                rows: [
                  for (final f in filas)
                    DataRow(cells: [
                      DataCell(Text('${f['nombre']}')),
                      DataCell(Text('${f['movimientos']}')),
                      for (final c in cols) DataCell(Text(h(f[c.$1]))),
                    ]),
                ],
              ),
            ),
          ],
        );
    return ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
      const Text('Horas promedio que tarda cada paso. Sirve para ver qué cliente o agente aduanal manda tarde sus documentos.'),
      tabla('Por cliente', lista('por_cliente'), const [
        ('horas_ccp', 'Esperando CCP'),
        ('horas_docs_cruce', 'Esperando docs cruce'),
        ('horas_docs', 'Hasta docs listos'),
        ('horas_espera_operador', 'Esperando operador'),
      ]),
      tabla('Por línea', lista('por_linea'), const [
        ('horas_docs', 'Hasta docs listos'),
        ('horas_espera_operador', 'Esperando operador'),
        ('horas_cruce', 'Salida a llegada'),
      ]),
    ]);
  }

  void _excel(Fila r) {
    final libro = xls.Excel.createExcel();
    final encabezado = xls.CellStyle(
      bold: true,
      backgroundColorHex: xls.ExcelColor.fromHexString('FF1F3864'),
      fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
    );
    void hoja(String nombre, List<String> cols, List<List<Object?>> filas) {
      final h = libro[nombre];
      h.appendRow([for (final c in cols) xls.TextCellValue(c)]);
      for (var i = 0; i < cols.length; i++) {
        h.cell(xls.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).cellStyle = encabezado;
        h.setColumnWidth(i, i == 0 ? 22 : 14);
      }
      for (final f in filas) {
        h.appendRow([
          for (final v in f)
            switch (v) {
              final num n => xls.DoubleCellValue(n.toDouble()),
              _ => xls.TextCellValue(v == null ? '' : '$v'),
            }
        ]);
      }
    }

    final movs = _de(r, 'movimientos');
    hoja('Movimientos', [for (final c in columnasMovimientosOps) c.$1], [
      for (final m in movs) [for (final c in columnasMovimientosOps) c.$2(m)]
    ]);
    final bit = _de(r, 'bitacora');
    hoja('Bitácora por tracto', ['Tracto', 'Línea', 'Movimientos', 'Cargados', 'Vacíos', 'Trompos', 'Colocaciones', 'Días',
      'Salidas caseta', 'Entradas caseta', 'Litros diésel', 'Operadores'], [
      for (final b in bit)
        [b['unidad'], b['linea'], b['movimientos'], b['cargados'], b['vacios'], b['trompos'], b['colocaciones'], b['dias'],
          b['salidas_caseta'], b['entradas_caseta'], b['litros'], b['operadores']]
    ]);
    hoja('Detalle bitácora', ['Tracto', 'Fecha', 'Folio', 'Tipo', 'Carga', 'Caja', 'Origen', 'Destino', 'Operador', 'Operador 2', 'Salida', 'Llegada'], [
      for (final b in bit)
        for (final d in (b['detalle'] as List? ?? const []).map((x) => Map<String, dynamic>.from(x as Map)))
          [b['unidad'], fechaCorta(texto(d['fecha'])), d['folio'], tiposMovimiento[d['tipo']], d['carga'], d['caja'], d['origen'],
            d['destino'], d['operador'], d['operador2'], _fh(d['hora_salida']), _fh(d['hora_llegada'])]
    ]);
    final dias = [for (final d in (r['dias'] as List? ?? const [])) '$d'];
    final ops = _de(r, 'operadores');
    hoja('Operadores', ['Operador', 'Línea', 'Movimientos', 'Cargados', 'Vacíos', 'Trompos', 'Colocaciones',
      for (final d in dias) fechaCorta(d), 'Días trabajados', 'Faltas'], [
      for (final o in ops)
        [o['operador'], o['linea'], o['movimientos'], o['cargados'], o['vacios'], o['trompos'], o['colocaciones'],
          for (final d in dias) estadosJornada[(o['asistencia'] as Map?)?[d]] ?? '',
          dias.where((d) => (o['asistencia'] as Map?)?[d] == 'trabajando').length,
          dias.where((d) => (o['asistencia'] as Map?)?[d] == 'falta').length]
    ]);
    final t = Map<String, dynamic>.from(r['tiempos'] as Map? ?? const {});
    hoja('Tiempos por cliente', ['Cliente', 'Movimientos', 'Esperando CCP (h)', 'Esperando docs cruce (h)', 'Hasta docs listos (h)', 'Esperando operador (h)'], [
      for (final f in (t['por_cliente'] as List? ?? const []).map((x) => Map<String, dynamic>.from(x as Map)))
        [f['nombre'], f['movimientos'], f['horas_ccp'], f['horas_docs_cruce'], f['horas_docs'], f['horas_espera_operador']]
    ]);
    for (final n in libro.tables.keys.toList()) {
      if (n == 'Sheet1') libro.delete(n);
    }
    libro.setDefaultSheet('Movimientos');
    final bytes = libro.encode();
    final (d, h) = _rango;
    if (bytes != null) {
      descargarArchivo('STX_Operaciones_${fechaIso(d)}_${fechaIso(h)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }
}

class _Dato extends StatelessWidget {
  final String titulo;
  final String valor;
  const _Dato(this.titulo, this.valor);

  @override
  Widget build(BuildContext context) => Container(
        width: 110,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(valor, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text(titulo, style: const TextStyle(fontSize: 12)),
        ]),
      );
}
