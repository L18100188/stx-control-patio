import 'dart:math' as math;

import 'package:excel/excel.dart' as xls;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'inventario_screen.dart';

const _verde = Color(0xFF2E7D32);
const _rojo = Color(0xFFC62828);

typedef _Columna = (String, Object? Function(Fila));

/// Reportes del inventario por periodo: resumen con gráficas, consumo por
/// unidad, refacciones, compras, ajustes y por comprar. Excel de todo.
class ReporteInventarioScreen extends StatefulWidget {
  /// Solo para pruebas.
  final Future<Fila> Function(DateTime desde, DateTime hasta)? cargar;
  const ReporteInventarioScreen({super.key, this.cargar});

  @override
  State<ReporteInventarioScreen> createState() => _ReporteInventarioScreenState();
}

class _ReporteInventarioScreenState extends State<ReporteInventarioScreen> {
  DateTimeRange _rango = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month, 1),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() => (widget.cargar ?? DatosTaller.reporteInventario)(_rango.start, _rango.end);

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
    _rango = switch (dias) {
      0 => DateTimeRange(start: DateTime(hoy.year, hoy.month, 1), end: hoy),
      -1 => DateTimeRange(start: DateTime(hoy.year, hoy.month - 1, 1), end: DateTime(hoy.year, hoy.month, 0)),
      365 => DateTimeRange(start: DateTime(hoy.year, 1, 1), end: hoy),
      _ => DateTimeRange(start: hoy.subtract(Duration(days: dias - 1)), end: hoy),
    };
    _recargar();
  }

  static List<Fila> _l(Fila d, String k) => [for (final m in (d[k] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];

  static String _uni(Fila f) => '${f['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${f['unidad']}';

  static final _colUnidad = <_Columna>[
    ('Unidad', _uni),
    ('OT', (f) => f['ots']),
    ('Renglones', (f) => f['renglones']),
    ('Refacciones distintas', (f) => f['refacciones']),
    ('Principales', (f) => f['principales']),
    ('Última salida', (f) => fechaCorta(f['ultima'] as String?)),
    ('Importe', (f) => f['importe']),
  ];
  static final _colOt = <_Columna>[
    ('OT', (f) => f['ot']),
    ('Fecha', (f) => fechaCorta(f['fecha'] as String?)),
    ('Unidad', _uni),
    ('Renglones', (f) => f['renglones']),
    ('Recibió', (f) => f['recibe']),
    ('Importe', (f) => f['importe']),
  ];
  static const _estados = {
    'agotada': 'Agotada',
    'minimo': 'En mínimo',
    'sobre_maximo': 'Sobre el máximo',
    'ok': 'Bien',
  };
  static final colExistencias = <_Columna>[
    ('Clave', (f) => f['codigo']),
    ('Descripción', (f) => f['descripcion']),
    ('Categoría', (f) => f['categoria']),
    ('Marca', (f) => f['marca']),
    ('Ubicación', (f) => f['ubicacion']),
    ('Unidad', (f) => unidadesMedida[f['unidad_medida']] ?? f['unidad_medida']),
    ('Hay', (f) => f['existencia']),
    ('Mínimo', (f) => f['minimo']),
    ('Máximo', (f) => f['maximo']),
    ('Estado', (f) => _estados[f['estado']] ?? f['estado']),
    ('Costo promedio', (f) => f['costo_promedio']),
    ('Último costo', (f) => f['ultimo_costo']),
    ('Valor', (f) => f['valor']),
    ('Salió en el periodo', (f) => f['consumo']),
    ('Entró en el periodo', (f) => f['compras']),
    ('Días que alcanza', (f) => f['dias_alcanza']),
    ('Última salida', (f) => f['ultima_salida'] == null ? 'Nunca' : fechaCorta(f['ultima_salida'] as String?)),
    ('Último conteo', (f) => f['ultimo_conteo'] == null ? '' : fechaCorta(f['ultimo_conteo'] as String?)),
    ('Proveedor', (f) => f['proveedor']),
  ];
  static const _tiposMov = {'entrada': 'Entrada', 'salida': 'Salida', 'devolucion': 'Devolución', 'ajuste': 'Ajuste'};
  static final colMovimientos = <_Columna>[
    ('Folio', (f) => f['folio']),
    ('Fecha', (f) => fechaCorta(f['fecha'] as String?)),
    ('Tipo', (f) => _tiposMov[f['tipo']] ?? f['tipo']),
    ('Clave', (f) => f['codigo']),
    ('Descripción', (f) => f['descripcion']),
    ('Cantidad', (f) => f['cantidad']),
    ('Costo unitario', (f) => f['costo_unitario']),
    ('Importe', (f) => f['importe']),
    ('Quedó', (f) => f['existencia_despues']),
    ('OT', (f) => f['ot']),
    ('Unidad', (f) => f['unidad']),
    ('Proveedor', (f) => f['proveedor']),
    ('Factura', (f) => f['factura']),
    ('Recibió', (f) => f['recibe']),
    ('Motivo', (f) => f['motivo']),
    ('Registró', (f) => f['registro']),
  ];
  static final _colCompras = <_Columna>[
    ('Folio', (f) => f['folio']),
    ('Fecha', (f) => fechaCorta(f['fecha'] as String?)),
    ('Proveedor', (f) => f['proveedor']),
    ('Factura', (f) => f['factura']),
    ('Renglones', (f) => f['renglones']),
    ('Importe', (f) => f['importe']),
    ('Registró', (f) => f['registro']),
  ];
  static final _colUsadas = <_Columna>[
    ('Clave', (f) => f['codigo']),
    ('Descripción', (f) => f['descripcion']),
    ('Cantidad', (f) => f['cantidad']),
    ('Unidad', (f) => unidadesMedida[f['unidad_medida']]),
    ('Importe', (f) => f['importe']),
  ];
  static final _colSinMov = <_Columna>[
    ('Clave', (f) => f['codigo']),
    ('Descripción', (f) => f['descripcion']),
    ('Hay', (f) => f['existencia']),
    ('Valor', (f) => f['valor']),
    ('Última salida', (f) => f['ultima_salida'] == null ? 'Nunca' : fechaCorta(f['ultima_salida'] as String?)),
  ];
  static final _colCategoria = <_Columna>[
    ('Categoría', (f) => f['categoria']),
    ('Refacciones', (f) => f['refacciones']),
    ('Importe', (f) => f['importe']),
  ];
  static final _colProveedor = <_Columna>[
    ('Proveedor', (f) => f['proveedor']),
    ('Compras', (f) => f['compras']),
    ('Importe', (f) => f['importe']),
  ];
  static final _colAjustes = <_Columna>[
    ('Folio', (f) => f['folio']),
    ('Fecha', (f) => fechaCorta(f['fecha'] as String?)),
    ('Clave', (f) => f['codigo']),
    ('Descripción', (f) => f['descripcion']),
    ('Diferencia', (f) => f['cantidad']),
    ('Importe', (f) => f['importe']),
    ('Motivo', (f) => f['motivo']),
    ('Registró', (f) => f['registro']),
  ];
  static final _colComprar = <_Columna>[
    ('Proveedor', (f) => f['proveedor'] ?? 'Sin proveedor'),
    ('Clave', (f) => f['codigo']),
    ('Descripción', (f) => f['descripcion']),
    ('Hay', (f) => f['existencia']),
    ('Mínimo', (f) => f['minimo']),
    ('Máximo', (f) => f['maximo']),
    ('Pedir', (f) => f['sugerido']),
    ('Último costo', (f) => f['ultimo_costo']),
    ('Estimado', (f) => f['costo_estimado']),
  ];

  void _excel(Fila d) {
    final libro = xls.Excel.createExcel();
    final hojas = <(String, List<_Columna>, List<Fila>)>[
      ('Existencias', colExistencias, _l(d, 'existencias')),
      ('Movimientos', colMovimientos, _l(d, 'movimientos')),
      ('Por unidad', _colUnidad, _l(d, 'por_unidad')),
      ('Por OT', _colOt, _l(d, 'por_ot')),
      ('Por categoría', _colCategoria, _l(d, 'por_categoria')),
      ('Más usadas', _colUsadas, _l(d, 'mas_usadas')),
      ('Compras por proveedor', _colProveedor, _l(d, 'por_proveedor')),
      ('Compras', _colCompras, _l(d, 'compras_lista')),
      ('Ajustes', _colAjustes, _l(d, 'ajustes_lista')),
      ('Sin movimiento', _colSinMov, _l(d, 'sin_movimiento')),
      ('Por comprar', _colComprar, _l(d, 'por_comprar')),
    ];
    final resumen = libro['Resumen'];
    for (final (t, v) in [
      ('Periodo', '${fechaIso(_rango.start)} a ${fechaIso(_rango.end)}'),
      ('Valor del almacén', d['valor_almacen']),
      ('Compras', d['entradas']),
      ('Consumo', d['salidas']),
      ('Consumo cargado a OT', d['salidas_ot']),
      ('Ajustes', d['ajustes']),
      ('Vales de salida', d['vales']),
      ('Entradas de compra', d['compras']),
      ('Agotadas', d['agotadas']),
      ('En mínimo', d['en_minimo']),
      ('Sobre el máximo', d['sobre_maximo']),
      ('Dinero parado (90 días sin salida)', d['valor_sin_movimiento']),
    ]) {
      resumen.appendRow([xls.TextCellValue(t), v is num ? xls.DoubleCellValue(v.toDouble()) : xls.TextCellValue('$v')]);
    }
    libro.setDefaultSheet('Resumen');
    for (final n in libro.tables.keys.toList()) {
      if (n != 'Resumen') libro.delete(n);
    }
    for (final (nombre, cols, filas) in hojas) {
      final h = libro[nombre];
      h.appendRow([for (final c in cols) xls.TextCellValue(c.$1)]);
      for (var i = 0; i < cols.length; i++) {
        h.cell(xls.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).cellStyle =
            xls.CellStyle(bold: true, backgroundColorHex: xls.ExcelColor.fromHexString('FFD9E2F3'));
        h.setColumnWidth(i, 15);
      }
      for (final f in filas) {
        h.appendRow([
          for (final c in cols)
            switch (c.$2(f)) {
              final num n => xls.DoubleCellValue(n.toDouble()),
              final x => xls.TextCellValue(x == null ? '' : '$x'),
            },
        ]);
      }
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Inventario_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 8,
      child: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          final d = snap.data;
          return Scaffold(
            appBar: AppBar(
              title: const Text('Reportes de inventario'),
              actions: [
                if (kIsWeb && d != null)
                  IconButton(tooltip: 'Excel de todo el periodo', onPressed: () => _excel(d), icon: const Icon(Icons.download)),
                IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
              ],
              bottom: const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
                Tab(text: 'Resumen'),
                Tab(text: 'Existencias'),
                Tab(text: 'Movimientos'),
                Tab(text: 'Por unidad'),
                Tab(text: 'Refacciones'),
                Tab(text: 'Compras'),
                Tab(text: 'Ajustes'),
                Tab(text: 'Por comprar'),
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
                  ActionChip(label: const Text('Mes pasado'), onPressed: () => _atajo(-1)),
                  ActionChip(label: const Text('30 días'), onPressed: () => _atajo(30)),
                  ActionChip(label: const Text('90 días'), onPressed: () => _atajo(90)),
                  ActionChip(label: const Text('Este año'), onPressed: () => _atajo(365)),
                ]),
              ),
              Expanded(
                child: d == null
                    ? EstadoCarga(snap: snap, reintentar: _recargar)
                    : TabBarView(children: [
                        _Resumen(d: d),
                        _Tabla(
                          titulo: 'Existencias hoy (salidas y entradas: del periodo)',
                          columnas: colExistencias,
                          filas: _l(d, 'existencias'),
                          vacio: 'Sin refacciones dadas de alta',
                          buscar: true,
                          filtros: _estados,
                          campoFiltro: 'estado',
                          resaltar: (f) => f['estado'] == 'agotada' || f['estado'] == 'minimo',
                        ),
                        _Tabla(
                          titulo: 'Todos los movimientos del periodo',
                          columnas: colMovimientos,
                          filas: _l(d, 'movimientos'),
                          vacio: 'Sin movimientos en el periodo',
                          buscar: true,
                          filtros: _tiposMov,
                          campoFiltro: 'tipo',
                          resaltar: (f) => f['tipo'] == 'ajuste' && ((f['cantidad'] as num?) ?? 0) < 0,
                        ),
                        _Tabla(
                          columnas: _colUnidad,
                          filas: _l(d, 'por_unidad'),
                          vacio: 'Sin consumo a OT en el periodo',
                          titulo: 'Refacciones del almacén cargadas a cada unidad',
                          debajoTitulo: 'Por OT',
                          debajoColumnas: _colOt,
                          debajoFilas: _l(d, 'por_ot'),
                        ),
                        _Tabla(
                          titulo: 'Las más usadas',
                          columnas: _colUsadas,
                          filas: _l(d, 'mas_usadas'),
                          vacio: 'Sin consumo en el periodo',
                          debajoTitulo: 'Sin movimiento en 90 días (dinero parado)',
                          debajoColumnas: _colSinMov,
                          debajoFilas: _l(d, 'sin_movimiento'),
                        ),
                        _Tabla(
                          titulo: 'Compras por proveedor',
                          columnas: _colProveedor,
                          filas: _l(d, 'por_proveedor'),
                          vacio: 'Sin compras en el periodo',
                          debajoTitulo: 'Cada compra (folio de entrada)',
                          debajoColumnas: _colCompras,
                          debajoFilas: _l(d, 'compras_lista'),
                        ),
                        _Tabla(titulo: 'Ajustes por conteo (faltantes y sobrantes)', columnas: _colAjustes,
                            filas: _l(d, 'ajustes_lista'), vacio: 'Sin ajustes en el periodo',
                            resaltar: (f) => ((f['cantidad'] as num?) ?? 0) < 0),
                        _Tabla(titulo: 'Para llegar al máximo', columnas: _colComprar, filas: _l(d, 'por_comprar'),
                            vacio: 'Nada por comprar', resaltar: (f) => ((f['existencia'] as num?) ?? 0) == 0),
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
    final tema = Theme.of(context);
    final dias = [for (final m in (d['por_dia'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
    final cats = [for (final m in (d['por_categoria'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
    final totalCat = cats.fold<num>(0, (a, c) => a + ((c['importe'] as num?) ?? 0));
    final ajustes = (d['ajustes'] as num?) ?? 0;
    Widget cifra(String t, String v, {Color? color, String? sub}) => SizedBox(
          width: 170,
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: tema.textTheme.bodySmall),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(v, style: tema.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: color)),
                ),
                if (sub != null) Text(sub, style: tema.textTheme.labelSmall),
              ]),
            ),
          ),
        );
    return Angosto(
      ancho: 1000,
      child: ListView(padding: const EdgeInsets.all(12), children: [
        Text('Hoy', style: tema.textTheme.titleMedium),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          cifra('Valor del almacén', pesos(d['valor_almacen'] as num?), sub: '${d['refacciones']} refacciones'),
          cifra('Agotadas', '${d['agotadas']}', color: ((d['agotadas'] as num?) ?? 0) > 0 ? _rojo : null),
          cifra('En mínimo', '${d['en_minimo']}', color: ((d['en_minimo'] as num?) ?? 0) > 0 ? const Color(0xFFEF6C00) : null),
          cifra('Sobre el máximo', '${d['sobre_maximo'] ?? 0}'),
          cifra('Dinero parado', pesos(d['valor_sin_movimiento'] as num?), sub: '90 días sin salida'),
        ]),
        const SizedBox(height: 16),
        Text('En el periodo', style: tema.textTheme.titleMedium),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          cifra('Compras', pesos(d['entradas'] as num?), color: _verde, sub: '${d['compras']} entradas'),
          cifra('Consumo', pesos(d['salidas'] as num?), color: _rojo, sub: '${d['vales']} vales'),
          cifra('Cargado a OT', pesos(d['salidas_ot'] as num?),
              sub: 'Uso general ${pesos(((d['salidas'] as num?) ?? 0) - ((d['salidas_ot'] as num?) ?? 0))}'),
          cifra('Ajustes por conteo', pesos(ajustes), color: ajustes < 0 ? _rojo : null, sub: ajustes < 0 ? 'Faltante' : null),
        ]),
        if (dias.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Compras contra consumo por día', style: tema.textTheme.titleMedium),
          Row(children: [
            const _Leyenda(color: _verde, texto: 'Compras'),
            const SizedBox(width: 12),
            const _Leyenda(color: _rojo, texto: 'Consumo'),
          ]),
          const SizedBox(height: 8),
          SizedBox(height: 220, child: _GraficaDias(dias: dias)),
        ] else
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text('La gráfica por día se muestra con periodos de hasta 3 meses.'),
          ),
        const SizedBox(height: 16),
        Text('Valor del almacén por categoría', style: tema.textTheme.titleMedium),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              for (final c in [for (final m in (d['valor_por_categoria'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(child: Text('${c['categoria']} (${c['refacciones']})')),
                    Text(pesos(c['valor'] as num?)),
                  ]),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Text('Consumo por categoría', style: tema.textTheme.titleMedium),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              if (cats.isEmpty) const Text('Sin consumo en el periodo'),
              for (final c in cats)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text('${c['categoria']}')),
                      Text(pesos(c['importe'] as num?)),
                    ]),
                    const SizedBox(height: 3),
                    LinearProgressIndicator(
                      value: totalCat == 0 ? 0 : (((c['importe'] as num?) ?? 0) / totalCat).toDouble(),
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ]),
                ),
            ]),
          ),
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
    final maximo = dias.fold<double>(1, (a, m) => math.max(a, math.max(v(m, 'entradas'), v(m, 'salidas'))));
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
                '${fechaCorta(m['dia'] as String?)}\nCompras ${pesos(v(m, 'entradas'))}\nConsumo ${pesos(v(m, 'salidas'))}',
                const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
              );
            },
          ),
        ),
        barGroups: [
          for (final (i, m) in dias.indexed)
            BarChartGroupData(x: i, barsSpace: 1, barRods: [
              BarChartRodData(toY: v(m, 'entradas'), width: ancho, color: _verde, borderRadius: BorderRadius.zero),
              BarChartRodData(toY: v(m, 'salidas'), width: ancho, color: _rojo, borderRadius: BorderRadius.zero),
            ]),
        ],
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 56,
              getTitlesWidget: (val, meta) =>
                  val == meta.max ? const SizedBox.shrink() : Text('\$${miles(val)}', style: eje),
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
                final f = (dias[i]['dia'] as String?) ?? '';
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

/// Tabla con desplazamiento horizontal (sirve en teléfono y en la web),
/// con búsqueda y filtro opcionales.
class _Tabla extends StatefulWidget {
  final String? titulo;
  final List<_Columna> columnas;
  final List<Fila> filas;
  final String vacio;
  final bool Function(Fila)? resaltar;
  final String? debajoTitulo;
  final List<_Columna>? debajoColumnas;
  final List<Fila>? debajoFilas;
  final bool buscar;
  final Map<String, String>? filtros;
  final String? campoFiltro;
  const _Tabla({
    this.titulo,
    required this.columnas,
    required this.filas,
    required this.vacio,
    this.resaltar,
    this.debajoTitulo,
    this.debajoColumnas,
    this.debajoFilas,
    this.buscar = false,
    this.filtros,
    this.campoFiltro,
  });

  @override
  State<_Tabla> createState() => _TablaState();
}

class _TablaState extends State<_Tabla> {
  String _q = '';
  String? _filtro;

  static const _dinero = {'Importe', 'Valor', 'Último costo', 'Estimado', 'Costo promedio', 'Costo unitario'};

  static String _texto(String col, Object? x) => switch (x) {
        null => '',
        final num n when _dinero.contains(col) => pesos(n),
        final num n => cant(n),
        _ => '$x',
      };

  Widget _tabla(List<_Columna> cols, List<Fila> fs, bool Function(Fila)? marca, String vacioTexto) {
    if (fs.isEmpty) return Padding(padding: const EdgeInsets.all(24), child: Text(vacioTexto, textAlign: TextAlign.center));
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
              color: marca != null && marca(f) ? WidgetStatePropertyAll(_rojo.withValues(alpha: 0.06)) : null,
              cells: [for (final c in cols) DataCell(Text(_texto(c.$1, c.$2(f))))],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final q = _q.trim().toLowerCase();
    final fs = [
      for (final f in widget.filas)
        if ((_filtro == null || f[widget.campoFiltro] == _filtro) &&
            (q.isEmpty || f.values.any((v) => v != null && '$v'.toLowerCase().contains(q))))
          f,
    ];
    final importe = fs.fold<num>(0, (a, f) => a + ((f['importe'] ?? f['valor']) as num? ?? 0));
    return ListView(padding: const EdgeInsets.all(12), children: [
      if (widget.titulo != null) Text(widget.titulo!, style: tema.textTheme.titleMedium),
      if (widget.buscar) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(
            width: 240,
            child: TextField(
              decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Buscar…'),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          if (widget.filtros != null)
            for (final MapEntry(key: k, value: t) in widget.filtros!.entries)
              FilterChip(
                label: Text(t),
                selected: _filtro == k,
                onSelected: (v) => setState(() => _filtro = v ? k : null),
              ),
        ]),
        const SizedBox(height: 4),
        Text('${fs.length} de ${widget.filas.length} · ${pesos(importe)}', style: tema.textTheme.bodySmall),
      ],
      Card(child: _tabla(widget.columnas, fs, widget.resaltar, widget.vacio)),
      if (widget.debajoColumnas != null) ...[
        const SizedBox(height: 12),
        if (widget.debajoTitulo != null) Text(widget.debajoTitulo!, style: tema.textTheme.titleMedium),
        Card(child: _tabla(widget.debajoColumnas!, widget.debajoFilas ?? const [], null, 'Sin datos en el periodo')),
      ],
    ]);
  }
}
