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

const _kmAMillas = 0.621371;

/// Columna con el formato de la hoja de control de diésel: título, color del
/// encabezado (ARGB, el mismo en pantalla y en Excel) y valor.
typedef _ColHoja = (String, int, Object? Function(Fila));

const _rojo = 0xFFFF6B6B, _amarillo = 0xFFFFD966, _rosa = 0xFFF8C6E3, _crema = 0xFFFFF2CC;
const _salmon = 0xFFF8CBAD, _rojoClaro = 0xFFF4CCCC, _blanco = 0xFFFFFFFF, _gris = 0xFFE7E6E6;

num? _millas(Fila f) => f['recorridos'] == null ? null : ((f['recorridos'] as num) * _kmAMillas * 100).round() / 100;

/// Rellenos en el orden de la hoja: km inicial, km final, distancia, litros,
/// rendimiento, semana, camión, millas, total y fecha del relleno.
final colHojaDiesel = <_ColHoja>[
  ('Km inicial', _rojo, (f) => f['km_inicial']),
  ('Km final', _rojo, (f) => f['km']),
  ('Distancia', _amarillo, (f) => f['recorridos']),
  ('Litros', _rojo, (f) => f['litros']),
  ('Rendimiento', _rosa, (f) => f['rendimiento']),
  ('Semana', _rojoClaro, (f) => f['semana']),
  ('Camión', _crema, (f) => f['unidad']),
  ('Millas', _salmon, _millas),
  ('Precio/L', _blanco, (f) => f['precio_litro']),
  ('Total del diésel', _blanco, (f) => f['costo']),
  ('Fecha de relleno', _blanco, (f) => fechaCorta(f['fecha'] as String?)),
  ('Operador', _gris, (f) => f['operador']),
  ('Folio', _gris, (f) => 'D-${f['folio']}'),
  ('Alertas', _gris, (f) => (f['alertas'] as List?)?.join(', ')),
];

/// Totales de un grupo de rellenos (rendimiento ponderado: km ÷ litros).
Fila totalesRellenos(List<Fila> fs) {
  num suma(String k) => fs.fold<num>(0, (a, f) => a + ((f[k] as num?) ?? 0));
  final conRend = fs.where((f) => f['rendimiento'] != null && f['recorridos'] != null);
  final km = conRend.fold<num>(0, (a, f) => a + (f['recorridos'] as num));
  final lt = conRend.fold<num>(0, (a, f) => a + (f['litros'] as num));
  return {
    'rellenos': fs.length,
    'recorridos': suma('recorridos'),
    'millas': ((suma('recorridos') * _kmAMillas) * 100).round() / 100,
    'litros': (suma('litros') * 10).round() / 10,
    'rendimiento': lt > 0 ? (km / lt * 100).round() / 100 : null,
    'costo': (suma('costo') * 100).round() / 100,
  };
}

/// Rellenos agrupados por semana (año ISO + semana), de la más reciente a la más antigua.
List<Fila> rellenosPorSemana(List<Fila> fs) {
  final grupos = <String, List<Fila>>{};
  for (final f in fs) {
    final k = '${f['anio_semana'] ?? ''}-${(f['semana'] ?? 0).toString().padLeft(2, '0')}';
    grupos.putIfAbsent(k, () => []).add(f);
  }
  final claves = grupos.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final k in claves)
      {
        'semana': grupos[k]!.first['semana'],
        'anio': grupos[k]!.first['anio_semana'],
        'camiones': {for (final f in grupos[k]!) f['unidad']}.length,
        ...totalesRellenos(grupos[k]!),
      },
  ];
}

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
    _hojaRellenos(libro, _lista(d, 'cargas'), (r['rendimiento_minimo'] as num?) ?? 2.8);
    libro.setDefaultSheet('Resumen');
    for (final n in libro.tables.keys.toList()) {
      if (!hojas.containsKey(n) && n != 'Rellenos' && n != 'Por semana') libro.delete(n);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Diesel_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  /// Hojas "Rellenos" (formato de la hoja de control, con totales) y "Por semana".
  static void _hojaRellenos(xls.Excel libro, List<Fila> cargas, num minimo) {
    xls.CellValue valor(Object? x) => switch (x) {
          final num n => xls.DoubleCellValue(n.toDouble()),
          final x => xls.TextCellValue(x == null ? '' : '$x'),
        };
    xls.ExcelColor color(int c) => xls.ExcelColor.fromHexString(c.toRadixString(16).toUpperCase().padLeft(8, 'F'));
    final borde = xls.Border(borderStyle: xls.BorderStyle.Thin);
    void encabezado(xls.Sheet h, List<(String, int)> cols) {
      h.appendRow([for (final c in cols) xls.TextCellValue(c.$1)]);
      for (final (i, c) in cols.indexed) {
        h.cell(xls.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: h.maxRows - 1)).cellStyle = xls.CellStyle(
          bold: true,
          backgroundColorHex: color(c.$2),
          horizontalAlign: xls.HorizontalAlign.Center,
          textWrapping: xls.TextWrapping.WrapText,
          leftBorder: borde, rightBorder: borde, topBorder: borde, bottomBorder: borde,
        );
      }
    }

    final h = libro['Rellenos'];
    encabezado(h, [for (final c in colHojaDiesel) (c.$1, c.$2)]);
    final iRend = colHojaDiesel.indexWhere((c) => c.$1 == 'Rendimiento');
    for (final f in cargas) {
      h.appendRow([for (final c in colHojaDiesel) valor(c.$3(f))]);
      final rend = f['rendimiento'] as num?;
      if (rend != null) {
        h.cell(xls.CellIndex.indexByColumnRow(columnIndex: iRend, rowIndex: h.maxRows - 1)).cellStyle = xls.CellStyle(
          bold: true,
          fontColorHex: rend < minimo ? xls.ExcelColor.red : xls.ExcelColor.green800,
        );
      }
    }
    final t = totalesRellenos(cargas);
    h.appendRow([
      for (final c in colHojaDiesel)
        switch (c.$1) {
          'Km inicial' => xls.TextCellValue('TOTAL (${t['rellenos']})'),
          'Distancia' => valor(t['recorridos']),
          'Litros' => valor(t['litros']),
          'Rendimiento' => valor(t['rendimiento']),
          'Millas' => valor(t['millas']),
          'Total del diésel' => valor(t['costo']),
          _ => xls.TextCellValue(''),
        },
    ]);
    for (var i = 0; i < colHojaDiesel.length; i++) {
      h.cell(xls.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: h.maxRows - 1)).cellStyle =
          xls.CellStyle(bold: true, backgroundColorHex: color(_gris), topBorder: borde);
      h.setColumnWidth(i, 14);
    }

    final s = libro['Por semana'];
    encabezado(s, [
      ('Semana', _rojoClaro), ('Rellenos', _gris), ('Camiones', _crema), ('Distancia', _amarillo),
      ('Millas', _salmon), ('Litros', _rojo), ('Rendimiento', _rosa), ('Total del diésel', _blanco),
    ]);
    for (final w in rellenosPorSemana(cargas)) {
      s.appendRow([
        valor(w['semana']), valor(w['rellenos']), valor(w['camiones']), valor(w['recorridos']),
        valor(w['millas']), valor(w['litros']), valor(w['rendimiento']), valor(w['costo']),
      ]);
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
                        RellenosHoja(
                          cargas: _lista(d, 'cargas'),
                          minimo: (Map<String, dynamic>.from(d['resumen'] as Map)['rendimiento_minimo'] as num?) ?? 2.8,
                        ),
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

/// Pestaña Rellenos con el formato de la hoja de control: filtro por camión,
/// totales y resumen por semana.
class RellenosHoja extends StatefulWidget {
  final List<Fila> cargas;
  final num minimo;
  const RellenosHoja({super.key, required this.cargas, required this.minimo});

  @override
  State<RellenosHoja> createState() => _RellenosHojaState();
}

class _RellenosHojaState extends State<RellenosHoja> {
  String? _camion;

  static String _texto(Object? x) => switch (x) {
        null => '',
        final int n => _n(n),
        final double n => _n(n, n == n.roundToDouble() ? 0 : 2),
        _ => '$x',
      };

  DataColumn _col(String t, int c) => DataColumn(
        label: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(color: Color(c), borderRadius: BorderRadius.circular(4)),
          child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.black87)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final camiones = {for (final f in widget.cargas) '${f['unidad']}'}.toList()..sort();
    final fs = _camion == null ? widget.cargas : widget.cargas.where((f) => '${f['unidad']}' == _camion).toList();
    final t = totalesRellenos(fs);
    final semanas = rellenosPorSemana(fs);
    final iRend = colHojaDiesel.indexWhere((c) => c.$1 == 'Rendimiento');
    if (widget.cargas.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Sin rellenos en el periodo')));
    }
    return ListView(padding: const EdgeInsets.all(12), children: [
      Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        DropdownButton<String?>(
          value: _camion,
          hint: const Text('Todos los camiones'),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('Todos los camiones')),
            for (final c in camiones) DropdownMenuItem<String?>(value: c, child: Text('Camión $c')),
          ],
          onChanged: (v) => setState(() => _camion = v),
        ),
        Text('${t['rellenos']} rellenos · ${_n(t['recorridos'] as num?)} km · ${_n(t['millas'] as num?, 2)} millas · '
            '${_n(t['litros'] as num?, 1)} L · ${t['rendimiento'] ?? '—'} km/L · ${_pesos(t['costo'] as num?)}',
            style: tema.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
      ]),
      const SizedBox(height: 8),
      Card(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 48,
            dataRowMinHeight: 34,
            dataRowMaxHeight: 44,
            columnSpacing: 14,
            columns: [for (final c in colHojaDiesel) _col(c.$1, c.$2)],
            rows: [
              for (final f in fs)
                DataRow(
                  color: (f['alertas'] as List?)?.isNotEmpty == true
                      ? WidgetStatePropertyAll(const Color(0xFFC62828).withValues(alpha: 0.06))
                      : null,
                  cells: [
                    for (final (i, c) in colHojaDiesel.indexed)
                      DataCell(Text(
                        c.$1 == 'Total del diésel' || c.$1 == 'Precio/L' ? _pesos(c.$3(f) as num?) : _texto(c.$3(f)),
                        style: i == iRend && f['rendimiento'] != null
                            ? TextStyle(
                                fontWeight: FontWeight.bold,
                                color: (f['rendimiento'] as num) < widget.minimo ? const Color(0xFFC62828) : const Color(0xFF2E7D32))
                            : null,
                      )),
                  ],
                ),
              DataRow(
                color: WidgetStatePropertyAll(tema.colorScheme.surfaceContainerHighest),
                cells: [
                  for (final c in colHojaDiesel)
                    DataCell(Text(
                      switch (c.$1) {
                        'Km inicial' => 'TOTAL',
                        'Distancia' => _n(t['recorridos'] as num?),
                        'Litros' => _n(t['litros'] as num?, 1),
                        'Rendimiento' => '${t['rendimiento'] ?? '—'}',
                        'Millas' => _n(t['millas'] as num?, 2),
                        'Total del diésel' => _pesos(t['costo'] as num?),
                        _ => '',
                      },
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    )),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text('Por semana', style: tema.textTheme.titleMedium),
      Card(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 48,
            columnSpacing: 16,
            columns: [
              _col('Semana', _rojoClaro), _col('Rellenos', _gris), _col('Camiones', _crema), _col('Distancia', _amarillo),
              _col('Millas', _salmon), _col('Litros', _rojo), _col('Rendimiento', _rosa), _col('Total del diésel', _blanco),
            ],
            rows: [
              for (final w in semanas)
                DataRow(cells: [
                  DataCell(Text('${w['semana']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                  DataCell(Text('${w['rellenos']}')),
                  DataCell(Text('${w['camiones']}')),
                  DataCell(Text(_n(w['recorridos'] as num?))),
                  DataCell(Text(_n(w['millas'] as num?, 2))),
                  DataCell(Text(_n(w['litros'] as num?, 1))),
                  DataCell(Text('${w['rendimiento'] ?? '—'}',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: w['rendimiento'] == null
                              ? null
                              : (w['rendimiento'] as num) < widget.minimo
                                  ? const Color(0xFFC62828)
                                  : const Color(0xFF2E7D32)))),
                  DataCell(Text(_pesos(w['costo'] as num?))),
                ]),
            ],
          ),
        ),
      ),
      const SizedBox(height: 6),
      Text('Millas = km × 0.6214. Rendimiento en verde si llega al mínimo de ajustes (${widget.minimo} km/L), en rojo si no.',
          style: tema.textTheme.bodySmall),
    ]);
  }
}
