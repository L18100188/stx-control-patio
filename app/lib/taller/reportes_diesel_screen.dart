import 'dart:math' as math;

import 'package:excel/excel.dart' as xls;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';

const _azul = Color(0xFF257DE0);
const _naranja = Color(0xFFF47230);

typedef _Columna = (String, Object? Function(Fila));

String _n(num? n, [int dec = 0]) {
  if (n == null) return '—';
  final s = n.toStringAsFixed(dec);
  final partes = s.split('.');
  final entero = partes[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  return partes.length > 1 ? '$entero.${partes[1]}' : entero;
}

String _pesos(num? n) => n == null ? '—' : '\$${_n(n, 2)}';

/// Reportes de diésel: pipas (entradas al tanque), rellenos a unidades,
/// rendimiento por unidad y por operador, con Excel de todo el periodo.
class ReportesDieselScreen extends StatefulWidget {
  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<Fila> Function(DateTime desde, DateTime hasta)? cargar;
  const ReportesDieselScreen({super.key, this.cargar});

  @override
  State<ReportesDieselScreen> createState() => _ReportesDieselScreenState();
}

class _ReportesDieselScreenState extends State<ReportesDieselScreen> {
  DateTimeRange _rango = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month, 1),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() => (widget.cargar ?? DatosTaller.reporteDieselPeriodo)(_rango.start, _rango.end);

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _elegirRango() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _rango,
    );
    if (r != null) {
      _rango = r;
      _recargar();
    }
  }

  void _atajo(int dias) {
    final hoy = DateUtils.dateOnly(DateTime.now());
    _rango = dias == 0
        ? DateTimeRange(start: DateTime(hoy.year, hoy.month, 1), end: hoy)
        : DateTimeRange(start: hoy.subtract(Duration(days: dias - 1)), end: hoy);
    _recargar();
  }

  static List<Fila> _lista(Fila d, String k) => [for (final m in (d[k] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];

  static final _colPipas = <_Columna>[
    ('Fecha', (f) => fechaCorta(f['fecha'] as String?)),
    ('Proveedor', (f) => f['proveedor']),
    ('Litros', (f) => f['litros']),
    ('Precio/L', (f) => f['precio_litro']),
    ('Total', (f) => f['total']),
    ('Factura', (f) => f['factura']),
    ('Registró', (f) => f['registro']),
    ('Nota', (f) => f['nota']),
  ];
  static final _colProveedores = <_Columna>[
    ('Proveedor', (f) => f['proveedor']),
    ('Pipas', (f) => f['pipas']),
    ('Litros', (f) => f['litros']),
    ('Total', (f) => f['total']),
    ('Precio promedio', (f) => f['precio_promedio']),
  ];
  static final _colCargas = <_Columna>[
    ('Folio', (f) => 'D-${f['folio']}'),
    ('Fecha', (f) => fechaCorta(f['fecha'] as String?)),
    ('Unidad', (f) => f['unidad']),
    ('Operador', (f) => f['operador']),
    ('Km', (f) => f['km']),
    ('Km recorridos', (f) => f['recorridos']),
    ('Galones', (f) => f['galones']),
    ('Litros', (f) => f['litros']),
    ('Km/L', (f) => f['rendimiento']),
    ('Costo', (f) => f['costo']),
    ('Alertas', (f) => (f['alertas'] as List?)?.join(', ')),
    ('Registró', (f) => f['registro']),
  ];
  static final _colUnidades = <_Columna>[
    ('Unidad', (f) => f['unidad']),
    ('Línea', (f) => f['linea']),
    ('Operador asignado', (f) => f['operador_asignado']),
    ('Rellenos', (f) => f['cargas']),
    ('Litros', (f) => f['litros']),
    ('Km', (f) => f['km']),
    ('Km/L', (f) => f['rendimiento']),
    ('Costo', (f) => f['costo']),
    ('Costo por km', (f) => f['costo_km']),
    ('Rellenos bajos', (f) => f['rellenos_bajos']),
  ];
  static final _colOperadores = <_Columna>[
    ('Operador', (f) => f['operador']),
    ('Rellenos', (f) => f['cargas']),
    ('Litros', (f) => f['litros']),
    ('Km', (f) => f['km']),
    ('Km/L', (f) => f['rendimiento']),
    ('Costo', (f) => f['costo']),
    ('Rellenos bajos', (f) => f['rellenos_bajos']),
    ('Retenciones', (f) => f['retenciones']),
    ('Unidades', (f) => f['unidades']),
  ];

  void _excel(Fila d) {
    final libro = xls.Excel.createExcel();
    final r = Map<String, dynamic>.from(d['resumen'] as Map);
    final hojas = <String, (List<_Columna>, List<Fila>)>{
      'Resumen': (
        [('Concepto', (f) => f['c']), ('Valor', (f) => f['v'])],
        [
          {'c': 'Periodo', 'v': '${fechaIso(_rango.start)} a ${fechaIso(_rango.end)}'},
          {'c': 'Pipas recibidas', 'v': r['pipas']},
          {'c': 'Litros que entraron', 'v': r['litros_pipas']},
          {'c': 'Costo de pipas', 'v': r['costo_pipas']},
          {'c': 'Precio promedio por litro', 'v': r['precio_promedio']},
          {'c': 'Rellenos a unidades', 'v': r['cargas']},
          {'c': 'Litros cargados', 'v': r['litros_cargados']},
          {'c': 'Costo cargado', 'v': r['costo_cargado']},
          {'c': 'Km recorridos', 'v': r['km']},
          {'c': 'Rendimiento promedio (km/L)', 'v': r['rendimiento']},
          {'c': 'Rellenos bajos', 'v': r['rellenos_bajos']},
          {'c': 'Retenciones', 'v': r['retenciones']},
        ],
      ),
      'Pipas': (_colPipas, _lista(d, 'pipas')),
      'Proveedores': (_colProveedores, _lista(d, 'proveedores')),
      'Rellenos': (_colCargas, _lista(d, 'cargas')),
      'Unidades': (_colUnidades, _lista(d, 'unidades')),
      'Operadores': (_colOperadores, _lista(d, 'operadores')),
    };
    for (final MapEntry(key: nombre, value: (cols, filas)) in hojas.entries) {
      final hoja = libro[nombre];
      hoja.appendRow([for (final c in cols) xls.TextCellValue(c.$1)]);
      for (final f in filas) {
        hoja.appendRow([
          for (final c in cols)
            switch (c.$2(f)) {
              final num n => xls.DoubleCellValue(n.toDouble()),
              final x => xls.TextCellValue(x == null ? '' : '$x'),
            },
        ]);
      }
    }
    libro.setDefaultSheet('Resumen');
    for (final n in libro.tables.keys.toList()) {
      if (!hojas.containsKey(n)) libro.delete(n);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Diesel_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          final d = snap.data;
          return Scaffold(
            appBar: AppBar(
              title: const Text('Reportes de diésel'),
              actions: [
                if (kIsWeb && d != null)
                  IconButton(tooltip: 'Excel de todo el periodo', onPressed: () => _excel(d), icon: const Icon(Icons.download)),
                IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
              ],
              bottom: const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
                Tab(text: 'Resumen'),
                Tab(text: 'Pipas'),
                Tab(text: 'Rellenos'),
                Tab(text: 'Unidades'),
                Tab(text: 'Operadores'),
              ]),
            ),
            body: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  ActionChip(
                    avatar: const Icon(Icons.date_range, size: 18),
                    label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                    onPressed: _elegirRango,
                  ),
                  ActionChip(label: const Text('Este mes'), onPressed: () => _atajo(0)),
                  ActionChip(label: const Text('7 días'), onPressed: () => _atajo(7)),
                  ActionChip(label: const Text('30 días'), onPressed: () => _atajo(30)),
                  ActionChip(label: const Text('90 días'), onPressed: () => _atajo(90)),
                ]),
              ),
              Expanded(
                child: d == null
                    ? EstadoCarga(snap: snap, reintentar: _recargar)
                    : TabBarView(children: [
                        _Resumen(d: d),
                        _Tabla(
                          titulo: 'Por proveedor',
                          columnas: _colProveedores,
                          filas: _lista(d, 'proveedores'),
                          debajoTitulo: 'Pipas recibidas',
                          debajoColumnas: _colPipas,
                          debajoFilas: _lista(d, 'pipas'),
                          vacio: 'Sin pipas en el periodo',
                        ),
                        _Tabla(columnas: _colCargas, filas: _lista(d, 'cargas'), vacio: 'Sin rellenos en el periodo',
                            resaltar: (f) => (f['alertas'] as List?)?.isNotEmpty == true),
                        _Tabla(columnas: _colUnidades, filas: _lista(d, 'unidades'), vacio: 'Sin rellenos en el periodo',
                            resaltar: (f) => ((f['rellenos_bajos'] as num?) ?? 0) > 0),
                        _Tabla(columnas: _colOperadores, filas: _lista(d, 'operadores'), vacio: 'Sin rellenos en el periodo',
                            resaltar: (f) => ((f['rellenos_bajos'] as num?) ?? 0) > 0),
                      ]),
              ),
            ]),
          );
        },
      ),
    );
  }
}

class _Resumen extends StatelessWidget {
  final Fila d;
  const _Resumen({required this.d});

  @override
  Widget build(BuildContext context) {
    final r = Map<String, dynamic>.from(d['resumen'] as Map);
    final dias = [for (final m in (d['por_dia'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
    final minimo = (r['rendimiento_minimo'] as num?) ?? 2.8;
    final rend = r['rendimiento'] as num?;
    final entrado = (r['litros_pipas'] as num?) ?? 0;
    final cargado = (r['litros_cargados'] as num?) ?? 0;
    Widget cifra(String t, String v, {Color? color, String? sub}) => SizedBox(
          width: 170,
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: Theme.of(context).textTheme.bodySmall),
                Text(v, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: color)),
                if (sub != null) Text(sub, style: Theme.of(context).textTheme.labelSmall),
              ]),
            ),
          ),
        );
    return Angosto(
      ancho: 1000,
      child: ListView(padding: const EdgeInsets.all(12), children: [
        Text('Tanque', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          cifra('Litros que entraron (pipas)', '${_n(entrado)} L', color: _azul, sub: '${r['pipas']} pipas'),
          cifra('Costo de pipas', _pesos(r['costo_pipas'] as num?),
              sub: 'Promedio ${_pesos(r['precio_promedio'] as num?)}/L'),
          cifra('Litros cargados a unidades', '${_n(cargado)} L', color: _naranja, sub: '${r['cargas']} rellenos'),
          cifra('Entró menos cargado', '${_n(entrado - cargado)} L'),
          cifra('Nivel actual', r['tanque_nivel'] == null ? 'Sin medición' : '${_n(r['tanque_nivel'] as num?)} L',
              sub: r['tanque_capacidad'] == null ? null : 'de ${_n(r['tanque_capacidad'] as num?)} L'),
        ]),
        const SizedBox(height: 16),
        Text('Unidades', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          cifra('Rendimiento promedio', rend == null ? '—' : '${_n(rend, 2)} km/L',
              color: rend != null && rend < minimo ? const Color(0xFFC62828) : const Color(0xFF2E7D32),
              sub: 'Mínimo ${_n(minimo, 1)}'),
          cifra('Km recorridos', _n(r['km'] as num?)),
          cifra('Costo cargado', _pesos(r['costo_cargado'] as num?),
              sub: (r['km'] as num? ?? 0) > 0
                  ? '${_pesos(((r['costo_cargado'] as num?) ?? 0) / (r['km'] as num))} por km'
                  : null),
          cifra('Unidades / operadores', '${r['unidades']} / ${r['operadores']}'),
          cifra('Rellenos bajos', '${r['rellenos_bajos']}',
              color: ((r['rellenos_bajos'] as num?) ?? 0) > 0 ? const Color(0xFFC62828) : null),
          cifra('Retenciones', '${r['retenciones']}',
              color: ((r['retenciones'] as num?) ?? 0) > 0 ? const Color(0xFFC62828) : null),
        ]),
        if (dias.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Litros por día', style: Theme.of(context).textTheme.titleMedium),
          Row(children: [
            _Leyenda(color: _azul, texto: 'Entró (pipas)'),
            const SizedBox(width: 12),
            _Leyenda(color: _naranja, texto: 'Cargado a unidades'),
          ]),
          const SizedBox(height: 8),
          SizedBox(height: 220, child: _GraficaDias(dias: dias)),
        ] else
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text('La gráfica por día se muestra con periodos de hasta 3 meses.'),
          ),
      ]),
    );
  }
}

class _Leyenda extends StatelessWidget {
  final Color color;
  final String texto;
  const _Leyenda({required this.color, required this.texto});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 4),
        Text(texto, style: Theme.of(context).textTheme.bodySmall),
      ]);
}

class _GraficaDias extends StatelessWidget {
  final List<Fila> dias;
  const _GraficaDias({required this.dias});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    double v(Fila m, String k) => ((m[k] as num?) ?? 0).toDouble();
    final maximo = dias.fold<double>(1, (a, m) => math.max(a, math.max(v(m, 'entrado'), v(m, 'cargado'))));
    final eje = tema.textTheme.labelSmall;
    final ancho = dias.length > 40 ? 3.0 : (dias.length > 15 ? 5.0 : 10.0);
    return BarChart(
      BarChartData(
        maxY: maximo * 1.15,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => FlLine(color: tema.colorScheme.outlineVariant.withValues(alpha: 0.5), strokeWidth: 1),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (g, _, _, _) {
              final m = dias[g.x];
              return BarTooltipItem(
                '${fechaCorta(m['fecha'] as String?)}\nEntró ${_n(v(m, 'entrado'))} L\nCargado ${_n(v(m, 'cargado'))} L',
                const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
              );
            },
          ),
        ),
        barGroups: [
          for (final (i, m) in dias.indexed)
            BarChartGroupData(x: i, barsSpace: 1, barRods: [
              BarChartRodData(toY: v(m, 'entrado'), width: ancho, color: _azul, borderRadius: BorderRadius.zero),
              BarChartRodData(toY: v(m, 'cargado'), width: ancho, color: _naranja, borderRadius: BorderRadius.zero),
            ]),
        ],
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 48,
              getTitlesWidget: (val, meta) => val == meta.max ? const SizedBox.shrink() : Text(_n(val), style: eje),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              getTitlesWidget: (val, meta) {
                final i = val.toInt();
                final paso = math.max(1, (dias.length / 7).ceil());
                if (i % paso != 0 || i >= dias.length) return const SizedBox.shrink();
                final f = (dias[i]['fecha'] as String?) ?? '';
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(f.length >= 10 ? '${f.substring(8, 10)}/${f.substring(5, 7)}' : f, style: eje),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Tabla con desplazamiento horizontal (sirve en teléfono y en la web).
class _Tabla extends StatelessWidget {
  final String? titulo;
  final List<_Columna> columnas;
  final List<Fila> filas;
  final String vacio;
  final bool Function(Fila)? resaltar;
  final String? debajoTitulo;
  final List<_Columna>? debajoColumnas;
  final List<Fila>? debajoFilas;
  const _Tabla({
    this.titulo,
    required this.columnas,
    required this.filas,
    required this.vacio,
    this.resaltar,
    this.debajoTitulo,
    this.debajoColumnas,
    this.debajoFilas,
  });

  static String _texto(Object? x) => switch (x) {
        null => '',
        final int n => _n(n),
        final double n => _n(n, n == n.roundToDouble() ? 0 : 2),
        _ => '$x',
      };

  Widget _tabla(BuildContext context, List<_Columna> cols, List<Fila> fs, bool Function(Fila)? marca) {
    if (fs.isEmpty) return Padding(padding: const EdgeInsets.all(24), child: Text(vacio, textAlign: TextAlign.center));
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowHeight: 40,
        dataRowMinHeight: 36,
        dataRowMaxHeight: 48,
        columnSpacing: 20,
        columns: [for (final c in cols) DataColumn(label: Text(c.$1, style: const TextStyle(fontWeight: FontWeight.bold)))],
        rows: [
          for (final f in fs)
            DataRow(
              color: marca != null && marca(f)
                  ? WidgetStatePropertyAll(const Color(0xFFC62828).withValues(alpha: 0.06))
                  : null,
              cells: [for (final c in cols) DataCell(Text(_texto(c.$2(f))))],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return ListView(padding: const EdgeInsets.all(12), children: [
      if (titulo != null) Text(titulo!, style: tema.textTheme.titleMedium),
      Card(child: _tabla(context, columnas, filas, resaltar)),
      if (debajoColumnas != null) ...[
        const SizedBox(height: 12),
        if (debajoTitulo != null) Text(debajoTitulo!, style: tema.textTheme.titleMedium),
        Card(child: _tabla(context, debajoColumnas!, debajoFilas ?? const [], null)),
      ],
    ]);
  }
}
