import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositorio.dart';
import '../util.dart';

/// Colores de series validados (daltonismo y contraste) para claro y oscuro.
class _Serie {
  static Color entradas(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFF338CED) : const Color(0xFF257DE0);
  static Color salidas(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFFE76624) : const Color(0xFFF47230);
}

/// Tablero con gráficas para administrador, despachador y consulta.
class TableroScreen extends StatefulWidget {
  /// Solo para vistas previas y pruebas: datos fijos en lugar de consultar Supabase.
  final Map<String, dynamic>? datosPrueba;
  const TableroScreen({super.key, this.datosPrueba});

  @override
  State<TableroScreen> createState() => _TableroScreenState();
}

class _TableroScreenState extends State<TableroScreen> {
  int _dias = 30;
  late Future<Map<String, dynamic>> _datos = _cargar();

  Future<Map<String, dynamic>> _cargar() async {
    if (widget.datosPrueba != null) return widget.datosPrueba!;
    final hoy = DateUtils.dateOnly(DateTime.now());
    final desde = hoy.subtract(Duration(days: _dias - 1));
    String f(DateTime d) => '${d.year}-${dosDigitos(d.month)}-${dosDigitos(d.day)}';
    final r = await Supabase.instance.client.rpc('datos_graficas', params: {'p_desde': f(desde), 'p_hasta': f(hoy)});
    return Map<String, dynamic>.from(r as Map);
  }

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tablero'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _datos,
        builder: (context, snap) {
          final filtros = Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Wrap(spacing: 8, children: [
              for (final d in [7, 30, 90])
                ChoiceChip(
                  label: Text('$d días'),
                  selected: _dias == d,
                  onSelected: (_) {
                    _dias = d;
                    _recargar();
                  },
                ),
            ]),
          );
          if (snap.connectionState != ConnectionState.done) {
            return Column(children: [filtros, const Expanded(child: Center(child: CircularProgressIndicator()))]);
          }
          if (snap.hasError) {
            return Column(children: [
              filtros,
              Padding(padding: const EdgeInsets.all(24), child: Text(mensajeDeError(snap.error!))),
            ]);
          }
          final d = snap.data!;
          final tot = Map<String, dynamic>.from(d['totales'] as Map);
          final porDia = (d['por_dia'] as List).cast<Map>();
          final tiempo = (d['tiempo_patio'] as List).cast<Map>();
          final anomalias = (d['anomalias_empresa'] as List).cast<Map>();
          final clientes = (d['patio_por_cliente'] as List).cast<Map>();
          final movs = ((tot['entradas'] as num?) ?? 0) + ((tot['salidas'] as num?) ?? 0);
          final pctAnom = movs == 0 ? 0.0 : 100.0 * ((tot['con_anomalia'] as num?) ?? 0) / movs;

          final secciones = <Widget>[
            _Indicadores(items: [
              ('Entradas', '${tot['entradas'] ?? 0}', Icons.login_rounded),
              ('Salidas', '${tot['salidas'] ?? 0}', Icons.logout_rounded),
              ('Con anomalía', '${pctAnom.toStringAsFixed(1)} %', Icons.warning_amber_rounded),
              ('Promedio en patio', tot['horas_promedio_patio'] == null ? '—' : _horas((tot['horas_promedio_patio'] as num).toDouble()),
                  Icons.schedule),
            ]),
            _Tarjeta(
              titulo: 'Entradas y salidas por día',
              subtitulo: 'Cajas y trompos confirmados',
              child: _LineasPorDia(datos: porDia),
            ),
            _Tarjeta(
              titulo: 'Tiempo promedio en patio',
              subtitulo: 'Horas desde la entrada hasta la salida, por día de salida',
              child: tiempo.isEmpty ? const _SinDatos() : _BarrasTiempo(datos: tiempo),
            ),
            _Tarjeta(
              titulo: 'Cajas en patio por cliente',
              subtitulo: 'Ahora mismo',
              child: clientes.isEmpty
                  ? const _SinDatos()
                  : _BarrasHorizontales(filas: [
                      for (final c in clientes) (c['cliente'] as String, (c['cajas'] as num).toDouble(), '${c['cajas']}'),
                    ]),
            ),
            _Tarjeta(
              titulo: 'Movimientos con anomalía por empresa',
              subtitulo: 'Porcentaje de sus entradas y salidas con alguna anomalía',
              child: anomalias.isEmpty
                  ? const _SinDatos()
                  : _BarrasHorizontales(filas: [
                      for (final a in anomalias)
                        (
                          a['empresa'] as String,
                          (a['movimientos'] as num) == 0 ? 0.0 : 100.0 * (a['con_anomalia'] as num) / (a['movimientos'] as num),
                          '${a['con_anomalia']} de ${a['movimientos']}',
                        ),
                    ], maximo: 100),
            ),
          ];

          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Align(alignment: Alignment.centerLeft, child: filtros),
                      for (final (i, s) in secciones.indexed)
                        s.animate().fadeIn(delay: (70 * i).ms, duration: 350.ms).slideY(begin: 0.06),
                    ]),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

String _horas(double h) => h < 48 ? '${h.toStringAsFixed(1)} h' : '${(h / 24).toStringAsFixed(1)} días';

String _diaCorto(String iso) {
  final d = DateTime.parse(iso);
  return '${dosDigitos(d.day)}/${dosDigitos(d.month)}';
}

class _Tarjeta extends StatelessWidget {
  final String titulo;
  final String subtitulo;
  final Widget child;
  const _Tarjeta({required this.titulo, required this.subtitulo, required this.child});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titulo, style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            Text(subtitulo, style: tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}

class _SinDatos extends StatelessWidget {
  const _SinDatos();
  @override
  Widget build(BuildContext context) =>
      const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Center(child: Text('Sin datos en este periodo')));
}

/// Cifras principales del periodo.
class _Indicadores extends StatelessWidget {
  final List<(String, String, IconData)> items;
  const _Indicadores({required this.items});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: LayoutBuilder(builder: (context, c) {
        final col = c.maxWidth > 700 ? 4 : 2;
        final ancho = (c.maxWidth - 10 * (col - 1)) / col;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final (t, v, i) in items)
            SizedBox(
              width: ancho,
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(i, size: 18, color: tema.colorScheme.primary),
                      const SizedBox(width: 6),
                      Expanded(child: Text(t, style: tema.textTheme.bodySmall, overflow: TextOverflow.ellipsis)),
                    ]),
                    const SizedBox(height: 6),
                    Text(v, style: tema.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
                  ]),
                ),
              ),
            ),
        ]);
      }),
    );
  }
}

/// Dos líneas (entradas y salidas) en una sola escala, con leyenda y tabla.
class _LineasPorDia extends StatefulWidget {
  final List<Map> datos;
  const _LineasPorDia({required this.datos});

  @override
  State<_LineasPorDia> createState() => _LineasPorDiaState();
}

class _LineasPorDiaState extends State<_LineasPorDia> {
  bool _tabla = false;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final datos = widget.datos;
    if (datos.isEmpty) return const _SinDatos();
    final cE = _Serie.entradas(context), cS = _Serie.salidas(context);
    double v(Map m, String k) => (m[k] as num).toDouble();
    final maximo = datos.fold<double>(1, (a, m) => math.max(a, math.max(v(m, 'entradas'), v(m, 'salidas'))));
    final paso = math.max(1, (datos.length / 6).ceil());
    final textoEje = tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurfaceVariant, fontSize: 11);
    final mostrarPuntos = datos.length <= 14;

    LineChartBarData linea(String k, Color c) => LineChartBarData(
          spots: [for (final (i, m) in datos.indexed) FlSpot(i.toDouble(), v(m, k))],
          color: c,
          barWidth: 2,
          isCurved: false,
          dotData: FlDotData(
            show: mostrarPuntos,
            getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                radius: 4, color: c, strokeWidth: 2, strokeColor: tema.cardTheme.color ?? tema.colorScheme.surface),
          ),
        );

    Widget leyenda(String t, Color c) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 14, height: 3, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 6),
          Text(t, style: tema.textTheme.bodySmall),
        ]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          leyenda('Entradas', cE),
          const SizedBox(width: 16),
          leyenda('Salidas', cS),
          const Spacer(),
          TextButton.icon(
            onPressed: () => setState(() => _tabla = !_tabla),
            icon: Icon(_tabla ? Icons.show_chart : Icons.table_rows_outlined, size: 18),
            label: Text(_tabla ? 'Gráfica' : 'Tabla'),
          ),
        ]),
        const SizedBox(height: 8),
        if (_tabla)
          _TablaDatos(
            encabezados: const ['Día', 'Entradas', 'Salidas'],
            filas: [
              for (final m in datos.reversed) [_diaCorto(m['dia'] as String), '${m['entradas']}', '${m['salidas']}'],
            ],
          )
        else
          SizedBox(
            height: 220,
            child: LineChart(
              LineChartData(
                minY: 0,
                maxY: (maximo * 1.15).ceilToDouble(),
                lineBarsData: [linea('entradas', cE), linea('salidas', cS)],
                borderData: FlBorderData(show: false),
                gridData: FlGridData(
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) =>
                      FlLine(color: tema.colorScheme.outlineVariant.withValues(alpha: 0.5), strokeWidth: 1),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      getTitlesWidget: (val, meta) => val % 1 != 0 || val == meta.max
                          ? const SizedBox.shrink()
                          : Text(val.toInt().toString(), style: textoEje),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      interval: 1,
                      reservedSize: 24,
                      getTitlesWidget: (val, meta) {
                        final i = val.toInt();
                        if (i % paso != 0 || i >= datos.length) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(_diaCorto(datos[i]['dia'] as String), style: textoEje),
                        );
                      },
                    ),
                  ),
                ),
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => tema.colorScheme.inverseSurface,
                    getTooltipItems: (puntos) => [
                      for (final (j, p) in puntos.indexed)
                        LineTooltipItem(
                          '${j == 0 ? '${_diaCorto(datos[p.x.toInt()]['dia'] as String)}\n' : ''}'
                          '${p.barIndex == 0 ? 'Entradas' : 'Salidas'}: ${p.y.toInt()}',
                          TextStyle(color: tema.colorScheme.onInverseSurface, fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Barras verticales de una sola serie (horas promedio en patio).
class _BarrasTiempo extends StatelessWidget {
  final List<Map> datos;
  const _BarrasTiempo({required this.datos});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final color = _Serie.entradas(context);
    final textoEje = tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurfaceVariant, fontSize: 11);
    final maximo = datos.fold<double>(1, (a, m) => math.max(a, (m['horas'] as num).toDouble()));
    final paso = math.max(1, (datos.length / 6).ceil());
    return SizedBox(
      height: 200,
      child: BarChart(
        BarChartData(
          maxY: (maximo * 1.15).ceilToDouble(),
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: tema.colorScheme.outlineVariant.withValues(alpha: 0.5), strokeWidth: 1),
          ),
          barGroups: [
            for (final (i, m) in datos.indexed)
              BarChartGroupData(x: i, barRods: [
                BarChartRodData(
                  toY: (m['horas'] as num).toDouble(),
                  color: color,
                  width: datos.length > 20 ? 6 : 12,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                ),
              ]),
          ],
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 36,
                getTitlesWidget: (val, meta) =>
                    val == meta.max ? const SizedBox.shrink() : Text('${val.toInt()} h', style: textoEje),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                getTitlesWidget: (val, meta) {
                  final i = val.toInt();
                  if (i % paso != 0 || i >= datos.length) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(_diaCorto(datos[i]['dia'] as String), style: textoEje),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => tema.colorScheme.inverseSurface,
              getTooltipItem: (g, _, r, _) => BarTooltipItem(
                '${_diaCorto(datos[g.x]['dia'] as String)}\n${_horas(r.toY)} · ${datos[g.x]['cajas']} cajas',
                TextStyle(color: tema.colorScheme.onInverseSurface, fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Barras horizontales de una sola serie, con su valor escrito.
class _BarrasHorizontales extends StatelessWidget {
  final List<(String, double, String)> filas;
  final double? maximo;
  const _BarrasHorizontales({required this.filas, this.maximo});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final color = _Serie.entradas(context);
    final tope = maximo ?? filas.fold<double>(1, (a, f) => math.max(a, f.$2));
    return Column(
      children: [
        for (final (i, (nombre, valor, texto)) in filas.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                SizedBox(
                  width: 130,
                  child: Text(nombre, style: tema.textTheme.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) => Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 14,
                        width: math.max(3, c.maxWidth * (valor / tope)),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                        ),
                      ).animate().scaleX(begin: 0, alignment: Alignment.centerLeft, delay: (60 * i).ms, duration: 500.ms, curve: Curves.easeOutCubic),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 72,
                  child: Text(
                    maximo == 100 ? '${valor.toStringAsFixed(0)} %' : texto,
                    style: tema.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (maximo == 100) SizedBox(width: 64, child: Text(texto, style: tema.textTheme.bodySmall)),
              ],
            ),
          ),
      ],
    );
  }
}

class _TablaDatos extends StatelessWidget {
  final List<String> encabezados;
  final List<List<String>> filas;
  const _TablaDatos({required this.encabezados, required this.filas});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    Widget fila(List<String> c, {bool negrita = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            for (final t in c)
              Expanded(
                child: Text(t,
                    style: tema.textTheme.bodySmall?.copyWith(fontWeight: negrita ? FontWeight.bold : null)),
              ),
          ]),
        );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260),
      child: ListView(shrinkWrap: true, children: [
        fila(encabezados, negrita: true),
        const Divider(height: 1),
        for (final f in filas) fila(f),
      ]),
    );
  }
}
