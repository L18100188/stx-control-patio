import 'dart:math' as math;

import 'package:excel/excel.dart' as xls;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';
import 'reportes_screen.dart';

// Colores de las gráficas: azul = diésel/rendimiento, naranja = mantenimiento,
// rojo solo para lo que está abajo del mínimo (siempre con ícono o texto).
const _azul = Color(0xFF257DE0);
const _naranja = Color(0xFFF47230);
const _aqua = Color(0xFF00B894);
const _rojo = Color(0xFFDC3C3D);
const _verde = Color(0xFF0AAC23);
const _ambar = Color(0xFFFBB315);

/// Análisis de taller y diésel con gráficas: rendimiento, fallas, costos y operadores.
class AnalisisTallerScreen extends StatefulWidget {
  final PermisosOt permisos;
  final Future<Fila> Function(DateTime desde, DateTime hasta)? cargar; // para pruebas
  const AnalisisTallerScreen({super.key, required this.permisos, this.cargar});

  @override
  State<AnalisisTallerScreen> createState() => _AnalisisTallerScreenState();
}

class _AnalisisTallerScreenState extends State<AnalisisTallerScreen> {
  int _dias = 90;
  DateTimeRange? _rangoPropio;
  String _vista = 'resumen';
  late Future<Fila> _datos = _cargar();

  DateTimeRange get _rango {
    if (_rangoPropio != null) return _rangoPropio!;
    final hoy = DateUtils.dateOnly(DateTime.now());
    return DateTimeRange(
      start: hoy.subtract(Duration(days: _dias - 1)),
      end: hoy,
    );
  }

  Future<Fila> _cargar() => (widget.cargar ?? DatosTaller.reporteAvanzado)(_rango.start, _rango.end);

  void _recargar() => setState(() {
    _datos = _cargar();
  });

  Future<void> _elegirRango() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: DateTime.now(),
      initialDateRange: _rango,
    );
    if (r == null) return;
    _rangoPropio = r;
    _recargar();
  }

  void _expediente(String? unidadId) {
    if (unidadId == null) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ExpedienteTallerScreen(unidadId: unidadId, permisos: widget.permisos),
      ),
    );
  }

  void _excel(Fila d) {
    final libro = xls.Excel.createExcel();
    final hojas = <String, (List<String>, List<String>, List)>{
      'Rendimiento por unidad': (
        ['Unidad', 'Cargas', 'Litros', 'Km', 'Km/L', 'Rellenos bajos', 'Costo diésel', 'Diésel por km'],
        ['numero', 'cargas', 'litros', 'km', 'rendimiento', 'bajos', 'costo_diesel', 'costo_km'],
        d['rendimiento_unidades'] as List,
      ),
      'Operadores': (
        ['Operador', 'Cargas', 'Litros', 'Km', 'Km/L', 'Rellenos bajos'],
        ['operador', 'cargas', 'litros', 'km', 'rendimiento', 'bajos'],
        d['rendimiento_operadores'] as List,
      ),
      'Fallas por unidad': (
        [
          'Unidad',
          'Tipo',
          'OT',
          'Fallas',
          'Preventivas',
          'Costo mantenimiento',
          'Días parada',
          'Días entre fallas',
          'Costo diésel',
          'Costo total por km',
        ],
        [
          'numero',
          'unidad_tipo',
          'ots',
          'fallas',
          'preventivas',
          'costo',
          'dias_parada',
          'dias_entre_fallas',
          'costo_diesel',
          'costo_total_km',
        ],
        d['fallas_unidades'] as List,
      ),
      'Sistemas': (
        ['Sistema', 'Fallas', 'Unidades', 'Costo'],
        ['sistema', 'fallas', 'unidades', 'costo'],
        d['sistemas'] as List,
      ),
      'Por mes': (
        ['Mes', 'Km/L', 'Litros', 'Km', 'Costo diésel', 'OT', 'Fallas', 'Costo mantenimiento'],
        ['mes', 'rendimiento', 'litros', 'km', 'costo_diesel', 'ots', 'fallas', 'costo_mant'],
        d['meses'] as List,
      ),
    };
    for (final MapEntry(key: nombre, value: (titulos, claves, filas)) in hojas.entries) {
      final hoja = libro[nombre];
      hoja.appendRow([for (final t in titulos) xls.TextCellValue(t)]);
      for (final f in filas) {
        hoja.appendRow([
          for (final k in claves)
            switch ((f as Map)[k]) {
              final num n => xls.DoubleCellValue(n.toDouble()),
              final x => xls.TextCellValue(x == null ? '' : '$x'),
            },
        ]);
      }
    }
    libro.setDefaultSheet('Rendimiento por unidad');
    for (final n in libro.tables.keys.toList()) {
      if (!hojas.containsKey(n)) libro.delete(n);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo(
        'STX_Analisis_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx',
        bytes,
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Fila>(
      future: _datos,
      builder: (context, snap) => Scaffold(
        appBar: AppBar(
          title: const Text('Análisis de taller y diésel'),
          actions: [
            if (snap.hasData)
              IconButton(
                tooltip: 'Descargar Excel',
                icon: const Icon(Icons.download),
                onPressed: () => _excel(snap.data!),
              ),
            IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar),
          ],
        ),
        body: Angosto(
          ancho: 1100,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 40),
            children: [
              // Filtros en una fila arriba de las gráficas
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (d, t) in const [(30, '30 días'), (90, '3 meses'), (180, '6 meses'), (365, '1 año')])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(t),
                          selected: _rangoPropio == null && _dias == d,
                          onSelected: (_) {
                            _dias = d;
                            _rangoPropio = null;
                            _recargar();
                          },
                        ),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.date_range, size: 18),
                      label: Text(
                        _rangoPropio == null
                            ? 'Otras fechas'
                            : '${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}',
                      ),
                      onPressed: _elegirRango,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'resumen', label: Text('Resumen'), icon: Icon(Icons.dashboard_outlined)),
                    ButtonSegment(value: 'rendimiento', label: Text('Rendimiento'), icon: Icon(Icons.speed)),
                    ButtonSegment(value: 'fallas', label: Text('Fallas'), icon: Icon(Icons.build_outlined)),
                    ButtonSegment(value: 'operadores', label: Text('Operadores'), icon: Icon(Icons.groups_outlined)),
                  ],
                  selected: {_vista},
                  onSelectionChanged: (v) => setState(() => _vista = v.first),
                ),
              ),
              const SizedBox(height: 12),
              if (!snap.hasData)
                SizedBox(
                  height: 300,
                  child: EstadoCarga(snap: snap, reintentar: _recargar),
                )
              else
                ...switch (_vista) {
                  'rendimiento' => _rendimiento(snap.data!),
                  'fallas' => _fallas(snap.data!),
                  'operadores' => _operadores(snap.data!),
                  _ => _resumen(snap.data!),
                },
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  List<Widget> _resumen(Fila d) {
    final k = Map<String, dynamic>.from(d['kpis'] as Map);
    final minimo = (d['rendimiento_minimo'] as num?) ?? 2.8;
    final rend = k['rendimiento'] as num?;
    final km = (k['km'] as num?) ?? 0;
    final costoDiesel = (k['costo_diesel'] as num?) ?? 0;
    final costoMant = (k['costo_mant'] as num?) ?? 0;
    final disp = k['disponibilidad'] as num?;
    final meses = [for (final m in d['meses'] as List) Map<String, dynamic>.from(m as Map)];
    return [
      _Kpis(
        children: [
          _Kpi(
            'Rendimiento de la flota',
            rend == null ? '—' : '${_d(rend, 2)} km/L',
            'Mínimo ${_d(minimo, 1)} km/L',
            Icons.speed,
            estado: rend == null ? null : (rend < minimo ? _Estado.mal : _Estado.bien),
          ),
          _Kpi(
            'Diésel por km',
            k['costo_km_diesel'] != null
                ? _pesos(k['costo_km_diesel'] as num)
                : (k.containsKey('costo_km_diesel') || km <= 0 || costoDiesel <= 0 ? '—' : _pesos(costoDiesel / km)),
            '${miles(km.round())} km recorridos',
            Icons.local_gas_station_outlined,
          ),
          _Kpi(
            'Disponibilidad de tractos',
            disp == null ? '—' : '${_d(disp, 1)} %',
            '${_d(k['dias_parada'] as num? ?? 0, 0)} días-unidad en taller',
            Icons.event_available,
            estado: disp == null ? null : (disp >= 90 ? _Estado.bien : (disp >= 80 ? _Estado.aviso : _Estado.mal)),
          ),
          _Kpi(
            'Días promedio en taller',
            k['dias_promedio_taller'] == null ? '—' : '${_d(k['dias_promedio_taller'] as num, 1)} días',
            'De las OT ya cerradas',
            Icons.timer_outlined,
          ),
          _Kpi(
            'Fallas (correctivas)',
            '${k['fallas'] ?? 0}',
            '${k['preventivas'] ?? 0} preventivas · ${k['abiertas'] ?? 0} OT abiertas',
            Icons.build_outlined,
          ),
          _Kpi('Costo de mantenimiento', _pesos(costoMant), 'OT terminadas y liberadas', Icons.payments_outlined),
          _Kpi(
            'Diésel cargado',
            '${miles(((k['litros'] as num?) ?? 0).round())} L',
            _pesos(costoDiesel),
            Icons.propane_tank_outlined,
          ),
          _Kpi(
            'Rellenos abajo del mínimo',
            '${k['cargas_bajas'] ?? 0} de ${k['cargas'] ?? 0}',
            '${k['retenciones'] ?? 0} unidades retenidas',
            Icons.warning_amber_rounded,
            estado: ((k['cargas_bajas'] as num?) ?? 0) > 0 ? _Estado.aviso : _Estado.bien,
          ),
        ],
      ),
      const SizedBox(height: 12),
      _Seccion(
        titulo: 'Hallazgos para mejorar',
        icono: Icons.lightbulb_outline,
        child: _Hallazgos(datos: d),
      ),
      _Seccion(
        titulo: 'Rendimiento de la flota por mes',
        subtitulo: 'Km/L de todos los tractos. La línea punteada es el mínimo aceptable.',
        icono: Icons.show_chart,
        child: _LineaRendimiento(meses: meses, minimo: minimo.toDouble()),
      ),
      _Seccion(
        titulo: 'Costo por mes',
        subtitulo: 'Diésel y mantenimiento (OT terminadas) de unidades de STX.',
        icono: Icons.bar_chart,
        child: _BarrasCostoMes(meses: meses),
      ),
    ];
  }

  // ---------------------------------------------------------------------------
  List<Widget> _rendimiento(Fila d) {
    final minimo = ((d['rendimiento_minimo'] as num?) ?? 2.8).toDouble();
    final filas = [
      for (final f in d['rendimiento_unidades'] as List)
        if ((f as Map)['rendimiento'] != null) Map<String, dynamic>.from(f),
    ];
    final sinDato = (d['rendimiento_unidades'] as List).length - filas.length;
    final costos = [...filas.where((f) => f['costo_km'] != null)]
      ..sort((a, b) => (b['costo_km'] as num).compareTo(a['costo_km'] as num));
    return [
      if (filas.isEmpty)
        const _Vacio('Sin rellenos con rendimiento en este periodo.')
      else ...[
        _DosColumnas(
          children: [
            (_Top(
              titulo: 'Mejor rendimiento',
              icono: Icons.emoji_events_outlined,
              color: _verde,
              filas: filas.take(math.min(5, (filas.length + 1) ~/ 2)).toList(),
              texto: (f) => 'Unidad ${f['numero']}',
              valor: (f) => '${_d(f['rendimiento'] as num, 2)} km/L',
              onTap: (f) => _expediente(f['unidad_id'] as String?),
            )),
            (_Top(
              titulo: 'Peor rendimiento',
              icono: Icons.trending_down,
              color: _rojo,
              filas: filas.reversed.take(math.min(5, filas.length ~/ 2)).toList(),
              texto: (f) => 'Unidad ${f['numero']}',
              valor: (f) => '${_d(f['rendimiento'] as num, 2)} km/L',
              onTap: (f) => _expediente(f['unidad_id'] as String?),
            )),
          ],
        ),
        _Seccion(
          titulo: 'Km/L por unidad',
          subtitulo:
              'De mejor a peor. En rojo, abajo del mínimo (${_d(minimo, 1)} km/L). Toca una barra para ver su historial.'
              '${sinDato > 0 ? ' $sinDato unidades aún sin rendimiento (primer relleno).' : ''}',
          icono: Icons.speed,
          child: _BarrasH(
            referencia: minimo,
            referenciaTexto: 'Mínimo ${_d(minimo, 1)}',
            filas: [
              for (final f in filas)
                _Barra(
                  'Unidad ${f['numero']}',
                  (f['rendimiento'] as num).toDouble(),
                  '${_d(f['rendimiento'] as num, 2)} km/L',
                  (f['rendimiento'] as num) < minimo ? _rojo : _azul,
                  detalle:
                      '${f['cargas']} rellenos · ${miles((f['km'] as num?)?.round())} km · ${_d(f['litros'] as num?, 0)} L'
                      '${(f['bajos'] as num? ?? 0) > 0 ? ' · ${f['bajos']} bajos' : ''}',
                  alerta: (f['rendimiento'] as num) < minimo,
                  onTap: () => _expediente(f['unidad_id'] as String?),
                ),
            ],
          ),
        ),
        if (costos.isNotEmpty)
          _Seccion(
            titulo: 'Costo de diésel por km',
            subtitulo: 'Cuánto cuesta en diésel cada km recorrido. Las de arriba son las más caras de operar.',
            icono: Icons.local_gas_station_outlined,
            child: _BarrasH(
              filas: [
                for (final f in costos)
                  _Barra(
                    'Unidad ${f['numero']}',
                    (f['costo_km'] as num).toDouble(),
                    '${_pesos(f['costo_km'] as num)}/km',
                    _azul,
                    detalle: '${_pesos(f['costo_diesel'] as num?)} en ${miles((f['km'] as num?)?.round())} km',
                    onTap: () => _expediente(f['unidad_id'] as String?),
                  ),
              ],
            ),
          ),
      ],
    ];
  }

  // ---------------------------------------------------------------------------
  List<Widget> _fallas(Fila d) {
    final filas = [for (final f in d['fallas_unidades'] as List) Map<String, dynamic>.from(f as Map)];
    final conFallas = filas.where((f) => (f['fallas'] as num? ?? 0) > 0).toList();
    final parada = [...filas.where((f) => (f['dias_parada'] as num? ?? 0) > 0)]
      ..sort((a, b) => (b['dias_parada'] as num).compareTo(a['dias_parada'] as num));
    final caras = [...filas.where((f) => (f['costo'] as num? ?? 0) > 0)]
      ..sort((a, b) => (b['costo'] as num).compareTo(a['costo'] as num));
    final sistemas = [for (final s in d['sistemas'] as List) Map<String, dynamic>.from(s as Map)];
    final sinFallas = [for (final n in d['sin_fallas'] as List) '$n'];
    final totalFallas = sistemas.fold<num>(0, (a, s) => a + (s['fallas'] as num));
    return [
      if (conFallas.isEmpty)
        const _Vacio('Sin fallas registradas en este periodo.')
      else
        _Seccion(
          titulo: 'Unidades que más fallan',
          subtitulo: 'OT correctivas abiertas en el periodo. "Cada N días" = días del periodo entre número de fallas.',
          icono: Icons.build_outlined,
          child: _BarrasH(
            filas: [
              for (final f in conFallas.take(15))
                _Barra(
                  '${f['unidad_tipo'] == 'caja' ? 'Caja' : 'Unidad'} ${f['numero']}',
                  (f['fallas'] as num).toDouble(),
                  '${f['fallas']} ${f['fallas'] == 1 ? 'falla' : 'fallas'}',
                  _naranja,
                  icono: iconoUnidad(f['unidad_tipo'] as String?),
                  detalle: [
                    if (f['dias_entre_fallas'] != null) 'cada ${_d(f['dias_entre_fallas'] as num, 0)} días',
                    if ((f['costo'] as num? ?? 0) > 0) _pesos(f['costo'] as num),
                    if (f['ultimo_sistema'] != null) 'última: ${f['ultimo_sistema']}',
                  ].join(' · '),
                  onTap: () => _expediente(f['unidad_id'] as String?),
                ),
            ],
          ),
        ),
      if (sinFallas.isNotEmpty)
        _Seccion(
          titulo: 'Tractos sin fallas (${sinFallas.length})',
          icono: Icons.verified_outlined,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final n in sinFallas)
                Chip(
                  avatar: const Icon(Icons.check, size: 16, color: _verde),
                  label: Text(n),
                ),
            ],
          ),
        ),
      if (sistemas.isNotEmpty)
        _Seccion(
          titulo: 'Fallas por sistema',
          subtitulo: 'Cada falla reportada cuenta en su sistema (una OT puede tener varias). '
              'El costo de la OT se reparte entre sus fallas. Ahí conviene reforzar el preventivo.',
          icono: Icons.category_outlined,
          child: _BarrasH(
            filas: [
              for (final s in sistemas)
                _Barra(
                  '${s['sistema']}',
                  (s['fallas'] as num).toDouble(),
                  '${s['fallas']} (${totalFallas == 0 ? 0 : ((s['fallas'] as num) * 100 / totalFallas).round()} %)',
                  _naranja,
                  detalle: '${s['unidades']} unidades · ${_pesos(s['costo'] as num?)}',
                ),
            ],
          ),
        ),
      if (parada.isNotEmpty)
        _Seccion(
          titulo: 'Días parada en taller',
          subtitulo: 'Días que cada unidad estuvo en taller dentro del periodo (productividad perdida).',
          icono: Icons.timer_outlined,
          child: _BarrasH(
            filas: [
              for (final f in parada.take(15))
                _Barra(
                  '${f['unidad_tipo'] == 'caja' ? 'Caja' : 'Unidad'} ${f['numero']}',
                  (f['dias_parada'] as num).toDouble(),
                  '${_d(f['dias_parada'] as num, 1)} días',
                  _naranja,
                  icono: iconoUnidad(f['unidad_tipo'] as String?),
                  onTap: () => _expediente(f['unidad_id'] as String?),
                ),
            ],
          ),
        ),
      if (caras.isNotEmpty)
        _Seccion(
          titulo: 'Costo de mantenimiento por unidad',
          subtitulo: 'Costo final de las OT terminadas. "Total por km" suma diésel y mantenimiento.',
          icono: Icons.payments_outlined,
          child: _BarrasH(
            filas: [
              for (final f in caras.take(15))
                _Barra(
                  '${f['unidad_tipo'] == 'caja' ? 'Caja' : 'Unidad'} ${f['numero']}',
                  (f['costo'] as num).toDouble(),
                  _pesos(f['costo'] as num),
                  _naranja,
                  icono: iconoUnidad(f['unidad_tipo'] as String?),
                  detalle: f['costo_total_km'] == null ? null : 'Total por km: ${_pesos(f['costo_total_km'] as num)}',
                  onTap: () => _expediente(f['unidad_id'] as String?),
                ),
            ],
          ),
        ),
    ];
  }

  // ---------------------------------------------------------------------------
  List<Widget> _operadores(Fila d) {
    final minimo = ((d['rendimiento_minimo'] as num?) ?? 2.8).toDouble();
    final filas = [
      for (final f in d['rendimiento_operadores'] as List)
        if ((f as Map)['rendimiento'] != null) Map<String, dynamic>.from(f),
    ];
    final conBajos = [...filas.where((f) => (f['bajos'] as num? ?? 0) > 0)]
      ..sort((a, b) => (b['bajos'] as num).compareTo(a['bajos'] as num));
    if (filas.isEmpty) return const [_Vacio('Sin rellenos con rendimiento en este periodo.')];
    return [
      _DosColumnas(
        children: [
          (_Top(
            titulo: 'Mejores operadores',
            icono: Icons.emoji_events_outlined,
            color: _verde,
            filas: filas.take(math.min(5, (filas.length + 1) ~/ 2)).toList(),
            texto: (f) => '${f['operador']}',
            valor: (f) => '${_d(f['rendimiento'] as num, 2)} km/L',
          )),
          (_Top(
            titulo: 'Por mejorar',
            icono: Icons.trending_down,
            color: _rojo,
            filas: filas.reversed.take(math.min(5, filas.length ~/ 2)).toList(),
            texto: (f) => '${f['operador']}',
            valor: (f) => '${_d(f['rendimiento'] as num, 2)} km/L',
          )),
        ],
      ),
      _Seccion(
        titulo: 'Km/L por operador',
        subtitulo: 'Rendimiento de los rellenos de cada operador, con la unidad que traía.',
        icono: Icons.groups_outlined,
        child: _BarrasH(
          referencia: minimo,
          referenciaTexto: 'Mínimo ${_d(minimo, 1)}',
          filas: [
            for (final f in filas)
              _Barra(
                '${f['operador']}',
                (f['rendimiento'] as num).toDouble(),
                '${_d(f['rendimiento'] as num, 2)} km/L',
                (f['rendimiento'] as num) < minimo ? _rojo : _aqua,
                icono: Icons.person_outline,
                alerta: (f['rendimiento'] as num) < minimo,
                detalle: '${f['cargas']} rellenos · ${miles((f['km'] as num?)?.round())} km',
              ),
          ],
        ),
      ),
      if (conBajos.isNotEmpty)
        _Seccion(
          titulo: 'Rellenos abajo del mínimo por operador',
          subtitulo: 'Para pláticas de manejo o revisar la unidad que traen.',
          icono: Icons.warning_amber_rounded,
          child: _BarrasH(
            filas: [
              for (final f in conBajos)
                _Barra(
                  '${f['operador']}',
                  (f['bajos'] as num).toDouble(),
                  '${f['bajos']} de ${f['cargas']}',
                  _rojo,
                  icono: Icons.person_outline,
                  alerta: true,
                ),
            ],
          ),
        ),
    ];
  }
}

// =============================================================================
// Piezas
// =============================================================================
String _d(num? n, int dec) {
  if (n == null) return '—';
  if (dec == 0) return miles(n.round());
  final s = n.toStringAsFixed(dec).split('.');
  return '${miles(int.parse(s[0]))}.${s[1]}';
}

String _pesos(num? n) => n == null ? '—' : '\$${_d(n, n.abs() >= 1000 ? 0 : 2)}';

enum _Estado { bien, aviso, mal }

class _Kpis extends StatelessWidget {
  final List<Widget> children;
  const _Kpis({required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final columnas = c.maxWidth > 900 ? 4 : (c.maxWidth > 560 ? 3 : 2);
      final ancho = (c.maxWidth - (columnas - 1) * 8) / columnas;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final w in children) SizedBox(width: ancho, child: w)],
      );
    },
  );
}

class _Kpi extends StatelessWidget {
  final String titulo;
  final String valor;
  final String detalle;
  final IconData icono;
  final _Estado? estado;
  const _Kpi(this.titulo, this.valor, this.detalle, this.icono, {this.estado});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final (color, iconoEstado) = switch (estado) {
      _Estado.bien => (_verde, Icons.check_circle),
      _Estado.aviso => (_ambar, Icons.error_outline),
      _Estado.mal => (_rojo, Icons.cancel),
      null => (tema.colorScheme.outline, null),
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icono, size: 18, color: tema.colorScheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    titulo,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tema.textTheme.labelMedium?.copyWith(color: tema.colorScheme.onSurfaceVariant),
                  ),
                ),
                if (iconoEstado != null) Icon(iconoEstado, size: 18, color: color),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(valor, style: tema.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            ),
            Text(detalle, maxLines: 2, overflow: TextOverflow.ellipsis, style: tema.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _Seccion extends StatelessWidget {
  final String titulo;
  final String? subtitulo;
  final IconData icono;
  final Widget child;
  const _Seccion({required this.titulo, this.subtitulo, required this.icono, required this.child});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icono, size: 20, color: tema.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(titulo, style: tema.textTheme.titleMedium)),
              ],
            ),
            if (subtitulo != null) ...[const SizedBox(height: 4), Text(subtitulo!, style: tema.textTheme.bodySmall)],
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _Vacio extends StatelessWidget {
  final String texto;
  const _Vacio(this.texto);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: Text(texto, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
  );
}

/// Dos tarjetas lado a lado; en celular, una debajo de otra.
class _DosColumnas extends StatelessWidget {
  final List<Widget> children;
  const _DosColumnas({required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => c.maxWidth < 600
        ? Column(
            children: [
              for (final (i, w) in children.indexed)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                  child: w,
                ),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, w) in children.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: w)],
            ],
          ),
  );
}

class _Top extends StatelessWidget {
  final String titulo;
  final IconData icono;
  final Color color;
  final List<Fila> filas;
  final String Function(Fila) texto;
  final String Function(Fila) valor;
  final void Function(Fila)? onTap;
  const _Top({
    required this.titulo,
    required this.icono,
    required this.color,
    required this.filas,
    required this.texto,
    required this.valor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icono, color: color, size: 20),
                const SizedBox(width: 6),
                Expanded(child: Text(titulo, style: tema.textTheme.titleSmall)),
              ],
            ),
            const SizedBox(height: 6),
            for (final (i, f) in filas.indexed)
              InkWell(
                onTap: onTap == null ? null : () => onTap!(f),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      SizedBox(width: 22, child: Text('${i + 1}.', style: tema.textTheme.bodySmall)),
                      Expanded(child: Text(texto(f), overflow: TextOverflow.ellipsis)),
                      Text(valor(f), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Barra {
  final String etiqueta;
  final double valor;
  final String texto;
  final Color color;
  final String? detalle;
  final IconData? icono;
  final bool alerta;
  final VoidCallback? onTap;
  const _Barra(
    this.etiqueta,
    this.valor,
    this.texto,
    this.color, {
    this.detalle,
    this.icono,
    this.alerta = false,
    this.onTap,
  });
}

/// Barras horizontales ordenadas: etiqueta, barra delgada y valor al final.
/// Con [referencia] dibuja una línea punteada (p. ej. el rendimiento mínimo).
class _BarrasH extends StatelessWidget {
  final List<_Barra> filas;
  final double? referencia;
  final String? referenciaTexto;
  const _BarrasH({required this.filas, this.referencia, this.referenciaTexto});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final maximo = math.max(filas.fold<double>(0, (a, f) => math.max(a, f.valor)), referencia ?? 0) * 1.08;
    return LayoutBuilder(
      builder: (context, c) {
        final angosto = c.maxWidth < 520;
        final anchoEtiqueta = angosto ? 96.0 : 150.0;
        const anchoValor = 92.0;
        final anchoBarra = math.max(40.0, c.maxWidth - anchoEtiqueta - anchoValor - 12);
        return Column(
          children: [
            if (referencia != null && referenciaTexto != null)
              Padding(
                padding: EdgeInsets.only(left: anchoEtiqueta + 6, bottom: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: anchoBarra,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          const SizedBox(height: 16, width: double.infinity),
                          Positioned(
                            left: (referencia! / maximo * anchoBarra - 30).clamp(0, anchoBarra - 60),
                            child: Text(
                              referenciaTexto!,
                              style: tema.textTheme.labelSmall?.copyWith(color: tema.colorScheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            for (final f in filas)
              Tooltip(
                message: [f.etiqueta, f.texto, if (f.detalle != null && f.detalle!.isNotEmpty) f.detalle!].join('\n'),
                child: InkWell(
                  onTap: f.onTap,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: anchoEtiqueta,
                          child: Row(
                            children: [
                              if (f.icono != null) ...[
                                Icon(f.icono, size: 14, color: tema.colorScheme.onSurfaceVariant),
                                const SizedBox(width: 4),
                              ],
                              Expanded(
                                child: Text(
                                  f.etiqueta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tema.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: anchoBarra,
                          height: 22,
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              Container(
                                height: 12,
                                width: maximo <= 0 ? 0 : math.max(3, f.valor / maximo * anchoBarra),
                                decoration: BoxDecoration(
                                  color: f.color,
                                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                                ),
                              ),
                              if (referencia != null)
                                Positioned(
                                  left: referencia! / maximo * anchoBarra,
                                  top: 0,
                                  bottom: 0,
                                  child: Container(
                                    width: 1.5,
                                    color: tema.colorScheme.onSurface.withValues(alpha: 0.55),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: anchoValor,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (f.alerta)
                                const Padding(
                                  padding: EdgeInsets.only(right: 2),
                                  child: Icon(Icons.arrow_downward, size: 13, color: _rojo),
                                ),
                              Flexible(
                                child: Text(
                                  f.texto,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: tema.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

String _mesCorto(String mes) {
  const nombres = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  final p = mes.split('-');
  return '${nombres[int.parse(p[1]) - 1]} ${p[0].substring(2)}';
}

class _LineaRendimiento extends StatelessWidget {
  final List<Fila> meses;
  final double minimo;
  const _LineaRendimiento({required this.meses, required this.minimo});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final puntos = [
      for (final (i, m) in meses.indexed)
        if (m['rendimiento'] != null) FlSpot(i.toDouble(), (m['rendimiento'] as num).toDouble()),
    ];
    if (puntos.isEmpty) return const _Vacio('Aún no hay rendimiento por mes.');
    final maxY = math.max(puntos.fold<double>(0, (a, p) => math.max(a, p.y)), minimo) * 1.2;
    final eje = tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurfaceVariant, fontSize: 11);
    return SizedBox(
      height: 220,
      child: LineChart(
        LineChartData(
          minY: 0,
          maxY: maxY,
          minX: -0.3,
          maxX: meses.length - 0.7,
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: tema.colorScheme.outlineVariant.withValues(alpha: 0.5), strokeWidth: 1),
          ),
          extraLinesData: ExtraLinesData(
            horizontalLines: [
              HorizontalLine(
                y: minimo,
                color: tema.colorScheme.onSurface.withValues(alpha: 0.55),
                strokeWidth: 1.5,
                dashArray: [6, 4],
                label: HorizontalLineLabel(
                  show: true,
                  alignment: Alignment.topRight,
                  style: eje,
                  labelResolver: (_) => 'Mínimo ${_d(minimo, 1)}',
                ),
              ),
            ],
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${_mesCorto(meses[s.x.toInt()]['mes'] as String)}\n${_d(s.y, 2)} km/L',
                    const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: puntos,
              color: _azul,
              barWidth: 2,
              isCurved: false,
              dotData: FlDotData(
                getDotPainter: (s, _, _, _) => FlDotCirclePainter(
                  radius: 4.5,
                  color: s.y < minimo ? _rojo : _azul,
                  strokeWidth: 2,
                  strokeColor: tema.colorScheme.surface,
                ),
              ),
            ),
          ],
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 34,
                getTitlesWidget: (v, meta) => v == meta.max ? const SizedBox.shrink() : Text(_d(v, 1), style: eje),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: 1,
                reservedSize: 24,
                getTitlesWidget: (v, meta) {
                  final i = v.round();
                  if ((v - i).abs() > 0.01 || i < 0 || i >= meses.length) return const SizedBox.shrink();
                  final paso = math.max(1, (meses.length / 7).ceil());
                  if (i % paso != 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(_mesCorto(meses[i]['mes'] as String), style: eje),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Barras apiladas por mes: diésel + mantenimiento (un solo eje en pesos).
class _BarrasCostoMes extends StatelessWidget {
  final List<Fila> meses;
  const _BarrasCostoMes({required this.meses});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    double v(Fila m, String k) => ((m[k] as num?) ?? 0).toDouble();
    final maximo = meses.fold<double>(0, (a, m) => math.max(a, v(m, 'costo_diesel') + v(m, 'costo_mant')));
    if (maximo == 0) return const _Vacio('Sin costos en este periodo.');
    final eje = tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurfaceVariant, fontSize: 11);
    String corto(double n) =>
        n >= 1000000 ? '${_d(n / 1000000, 1)} M' : (n >= 1000 ? '${_d(n / 1000, 0)} k' : _d(n, 0));
    Widget leyenda(Color c, String t) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 6),
        Text(t, style: tema.textTheme.bodySmall),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(spacing: 16, children: [leyenda(_azul, 'Diésel'), leyenda(_naranja, 'Mantenimiento')]),
        const SizedBox(height: 10),
        SizedBox(
          height: 220,
          child: BarChart(
            BarChartData(
              maxY: maximo * 1.15,
              borderData: FlBorderData(show: false),
              gridData: FlGridData(
                drawVerticalLine: false,
                getDrawingHorizontalLine: (_) =>
                    FlLine(color: tema.colorScheme.outlineVariant.withValues(alpha: 0.5), strokeWidth: 1),
              ),
              barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                  getTooltipItem: (g, _, _, _) {
                    final m = meses[g.x];
                    return BarTooltipItem(
                      '${_mesCorto(m['mes'] as String)}\nDiésel ${_pesos(v(m, 'costo_diesel'))}\n'
                      'Mantenimiento ${_pesos(v(m, 'costo_mant'))}\n${m['fallas']} fallas',
                      const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
                    );
                  },
                ),
              ),
              barGroups: [
                for (final (i, m) in meses.indexed)
                  BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: v(m, 'costo_diesel') + v(m, 'costo_mant'),
                        width: meses.length > 8 ? 12 : 22,
                        color: Colors.transparent,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        rodStackItems: [
                          BarChartRodStackItem(0, v(m, 'costo_diesel'), _azul),
                          BarChartRodStackItem(
                            v(m, 'costo_diesel'),
                            v(m, 'costo_diesel') + v(m, 'costo_mant'),
                            _naranja,
                            borderSide: BorderSide(color: tema.colorScheme.surface, width: 2),
                          ),
                        ],
                      ),
                    ],
                  ),
              ],
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 44,
                    getTitlesWidget: (val, meta) =>
                        val == meta.max ? const SizedBox.shrink() : Text('\$${corto(val)}', style: eje),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 24,
                    getTitlesWidget: (val, meta) {
                      final i = val.toInt();
                      final paso = math.max(1, (meses.length / 7).ceil());
                      if (i % paso != 0 || i >= meses.length) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(_mesCorto(meses[i]['mes'] as String), style: eje),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Conclusiones automáticas: qué atender primero.
class _Hallazgos extends StatelessWidget {
  final Fila datos;
  const _Hallazgos({required this.datos});

  @override
  Widget build(BuildContext context) {
    final minimo = ((datos['rendimiento_minimo'] as num?) ?? 2.8).toDouble();
    final k = Map<String, dynamic>.from(datos['kpis'] as Map);
    final flota = (k['rendimiento'] as num?)?.toDouble();
    final unidades = [
      for (final f in datos['rendimiento_unidades'] as List)
        if ((f as Map)['rendimiento'] != null) Map<String, dynamic>.from(f),
    ];
    final operadores = [
      for (final f in datos['rendimiento_operadores'] as List)
        if ((f as Map)['rendimiento'] != null && f['operador_id'] != null) Map<String, dynamic>.from(f),
    ];
    final fallas = [for (final f in datos['fallas_unidades'] as List) Map<String, dynamic>.from(f as Map)];
    final sistemas = [for (final s in datos['sistemas'] as List) Map<String, dynamic>.from(s as Map)];
    final totalFallas = sistemas.fold<num>(0, (a, s) => a + (s['fallas'] as num));
    final h = <(IconData, Color, String)>[];

    final bajas = unidades.where((u) => (u['rendimiento'] as num) < minimo).toList();
    if (bajas.isNotEmpty) {
      h.add((
        Icons.speed,
        _rojo,
        '${bajas.length == 1 ? 'La unidad' : 'Las unidades'} ${bajas.map((u) => u['numero']).join(', ')} '
            '${bajas.length == 1 ? 'rinde' : 'rinden'} abajo de ${_d(minimo, 1)} km/L: revisar inyectores, llantas, fugas o forma de manejo.',
      ));
    }
    if (flota != null && unidades.length >= 2) {
      final mejor = unidades.first;
      final peor = unidades.last;
      final rm = (mejor['rendimiento'] as num).toDouble();
      final rp = (peor['rendimiento'] as num).toDouble();
      if (rm > rp) {
        final litrosPeor = (peor['litros'] as num?)?.toDouble() ?? 0;
        final ahorro = litrosPeor - litrosPeor * rp / flota;
        h.add((
          Icons.compare_arrows,
          _azul,
          'Entre la mejor (${mejor['numero']}, ${_d(rm, 2)}) y la peor (${peor['numero']}, ${_d(rp, 2)}) hay '
              '${((rm - rp) / rp * 100).round()} % de diferencia.'
              '${ahorro > 0 ? ' Si la ${peor['numero']} rindiera como el promedio de la flota, se ahorrarían unos ${_d(ahorro, 0)} L en el periodo.' : ''}',
        ));
      }
    }
    final opBajos = operadores.where((o) => (o['rendimiento'] as num) < minimo).toList();
    if (opBajos.isNotEmpty) {
      h.add((
        Icons.person_search,
        _ambar,
        '${opBajos.length} ${opBajos.length == 1 ? 'operador está' : 'operadores están'} abajo del mínimo: '
            '${opBajos.take(4).map((o) => o['operador']).join(', ')}${opBajos.length > 4 ? '…' : ''}. Conviene plática de manejo.',
      ));
    }
    if (sistemas.isNotEmpty && totalFallas >= 3) {
      final s = sistemas.first;
      final pct = ((s['fallas'] as num) * 100 / totalFallas).round();
      if (pct >= 30 && s['sistema'] != 'Sin clasificar') {
        h.add((
          Icons.category_outlined,
          _naranja,
          '"${s['sistema']}" concentra el $pct % de las fallas: reforzar su revisión en el preventivo.',
        ));
      }
      final sinClas = sistemas.where((s) => s['sistema'] == 'Sin clasificar').firstOrNull;
      if (sinClas != null && (sinClas['fallas'] as num) * 100 / totalFallas >= 30) {
        h.add((
          Icons.label_off_outlined,
          _ambar,
          '${sinClas['fallas']} fallas no tienen sistema: capturarlo en la OT hace que este análisis sea más preciso.',
        ));
      }
    }
    final repetidas = fallas.where((f) => (f['fallas'] as num? ?? 0) >= 3).toList();
    if (repetidas.isNotEmpty) {
      h.add((
        Icons.repeat,
        _naranja,
        '${repetidas.map((f) => f['numero']).join(', ')} ${repetidas.length == 1 ? 'tuvo' : 'tuvieron'} 3 o más fallas: '
            'evaluar reparación mayor o reemplazo.',
      ));
    }
    final disp = (k['disponibilidad'] as num?)?.toDouble();
    if (disp != null && disp < 90) {
      h.add((
        Icons.event_busy,
        disp < 80 ? _rojo : _ambar,
        'Los tractos estuvieron disponibles el ${_d(disp, 1)} % del tiempo. Bajar los días en taller (refacciones a tiempo, '
            'diagnóstico rápido) sube los viajes.',
      ));
    }
    if (((k['preventivas'] as num?) ?? 0) == 0 && ((k['fallas'] as num?) ?? 0) > 0) {
      h.add((
        Icons.event_repeat,
        _azul,
        'No hubo OT preventivas en el periodo. Programar preventivos reduce fallas en ruta.',
      ));
    }
    final dudosas = (k['cargas_dudosas'] as num?) ?? 0;
    if (dudosas > 0) {
      h.add((
        Icons.rule,
        _ambar,
        '$dudosas ${dudosas == 1 ? 'relleno tiene' : 'rellenos tienen'} un rendimiento imposible (km o galones mal capturados) '
            'y no se cuentan en los promedios. Revísalos en Diésel › Cargas.',
      ));
    }
    final sinPrecio = (k['cargas_sin_precio'] as num?) ?? 0;
    if (sinPrecio > 0) {
      h.add((
        Icons.money_off,
        _ambar,
        '$sinPrecio ${sinPrecio == 1 ? 'relleno no tiene' : 'rellenos no tienen'} precio (no había pipa registrada): '
            'el costo del diésel sale incompleto.',
      ));
    }
    if (h.isEmpty) {
      h.add((Icons.check_circle_outline, _verde, 'Todo dentro de lo esperado en este periodo.'));
    }
    final tema = Theme.of(context);
    return Column(
      children: [
        for (final (icono, color, texto) in h)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icono, color: color, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(texto, style: tema.textTheme.bodyMedium)),
              ],
            ),
          ),
      ],
    );
  }
}
