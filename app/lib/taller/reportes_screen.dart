import 'package:excel/excel.dart' as xls;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';

/// Reportes de taller: por unidad, por mecánico y diésel por operador.
class ReportesTallerScreen extends StatefulWidget {
  final PermisosOt permisos;
  const ReportesTallerScreen({super.key, required this.permisos});

  @override
  State<ReportesTallerScreen> createState() => _ReportesTallerScreenState();
}

class _ReportesTallerScreenState extends State<ReportesTallerScreen> {
  String _vista = 'unidades';
  DateTimeRange _rango = DateTimeRange(
    start: DateUtils.dateOnly(DateTime.now()).subtract(const Duration(days: 30)),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  late Future<List<Fila>> _datos = _cargar();

  Future<List<Fila>> _cargar() => switch (_vista) {
        'mecanicos' => DatosTaller.reporteMecanicos(_rango.start, _rango.end),
        'diesel' => DatosTaller.reporteDieselOperadores(_rango.start, _rango.end),
        _ => DatosTaller.reporteUnidades(_rango.start, _rango.end),
      };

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

  /// Columnas de cada reporte: título y clave (o cálculo).
  List<(String, Object? Function(Fila))> get _columnas => switch (_vista) {
        'mecanicos' => [
            ('Nombre', (f) => f['nombre']),
            ('Especialidad', (f) => f['especialidad']),
            ('Tareas terminadas', (f) => f['tareas_terminadas']),
            ('Horas trabajadas', (f) => _horas(f['minutos_trabajados'])),
            ('Horas estimadas', (f) => _horas(f['minutos_estimados'])),
            ('Horas reales (tareas con estimado)', (f) => _horas(f['minutos_reales_con_estimado'])),
            ('Pausas', (f) => f['pausas']),
            ('Pausa más frecuente', (f) => f['pausa_frecuente']),
            ('Veces regresada', (f) => f['veces_regresada']),
          ],
        'diesel' => [
            ('Operador', (f) => f['operador']),
            ('Cargas', (f) => f['cargas']),
            ('Litros', (f) => f['litros']),
            ('Km', (f) => f['km']),
            ('Km/L', (f) => f['rendimiento']),
            ('Rellenos bajos', (f) => f['rellenos_bajos']),
            ('Retenciones', (f) => f['retenciones']),
            ('Unidades', (f) => f['unidades']),
          ],
        _ => [
            ('Unidad', (f) => f['unidad']),
            ('Tipo', (f) => f['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'),
            ('Línea (servicio externo)', (f) => f['cliente']),
            ('OT', (f) => f['ots']),
            ('Abiertas', (f) => f['abiertas']),
            ('Gasto (costo final)', (f) => f['gasto']),
            ('Facturado', (f) => f['facturado']),
            ('Días en taller', (f) => f['dias_en_taller']),
          ],
      };

  static num? _horas(Object? minutos) => minutos is num ? (minutos / 60 * 10).round() / 10 : null;

  void _excel(List<Fila> filas) {
    final nombre = switch (_vista) { 'mecanicos' => 'Mecanicos', 'diesel' => 'Diesel por operador', _ => 'Unidades' };
    final libro = xls.Excel.createExcel();
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    final cols = _columnas;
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
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Taller_${nombre}_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  void _expediente(String unidadId) => Navigator.push(context,
      MaterialPageRoute<void>(builder: (_) => ExpedienteTallerScreen(unidadId: unidadId, permisos: widget.permisos)));

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reportes de taller'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      body: Angosto(
        ancho: 900,
        child: FutureBuilder<List<Fila>>(
          future: _datos,
          builder: (context, snap) {
            final filas = snap.data ?? const <Fila>[];
            return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'unidades', label: Text('Unidades')),
                    ButtonSegment(value: 'mecanicos', label: Text('Mecánicos')),
                    ButtonSegment(value: 'diesel', label: Text('Diésel por operador')),
                  ],
                  selected: {_vista},
                  onSelectionChanged: (v) {
                    _vista = v.first;
                    _recargar();
                  },
                ),
                OutlinedButton.icon(
                  onPressed: _elegirRango,
                  icon: const Icon(Icons.date_range),
                  label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                ),
                if (kIsWeb && filas.isNotEmpty)
                  OutlinedButton.icon(
                      onPressed: () => _excel(filas), icon: const Icon(Icons.download), label: const Text('Excel')),
              ]),
              const SizedBox(height: 8),
              if (snap.hasError || !snap.hasData)
                SizedBox(height: 200, child: EstadoCarga(snap: snap, reintentar: _recargar))
              else if (filas.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin datos en el periodo')))
              else ...[
                _Resumen(vista: _vista, filas: filas),
                for (final f in filas)
                  Card(
                    child: switch (_vista) {
                      'mecanicos' => ListTile(
                          leading: const Icon(Icons.engineering_outlined),
                          title: Text('${f['nombre']}${f['especialidad'] == null ? '' : ' · ${f['especialidad']}'}'),
                          subtitle: Text([
                            '${f['tareas_terminadas']} tareas terminadas',
                            '${duracion(f['minutos_trabajados'] as num?)} trabajadas',
                            if ((f['minutos_estimados'] as num? ?? 0) > 0)
                              'estimado ${duracion(f['minutos_estimados'] as num?)} · real '
                                  '${duracion(f['minutos_reales_con_estimado'] as num?)}',
                            if ((f['pausas'] as num? ?? 0) > 0)
                              '${f['pausas']} pausas${f['pausa_frecuente'] == null ? '' : ' (más: ${f['pausa_frecuente']})'}',
                            if ((f['veces_regresada'] as num? ?? 0) > 0) 'regresada ${f['veces_regresada']} veces',
                          ].join(' · ')),
                        ),
                      'diesel' => ListTile(
                          leading: Icon(Icons.speed,
                              color: (f['rellenos_bajos'] as num? ?? 0) > 0 ? const Color(0xFFC62828) : null),
                          title: Text('${f['operador']} · ${f['rendimiento'] ?? '—'} km/L'),
                          subtitle: Text([
                            '${f['cargas']} cargas',
                            '${miles(f['litros'] as num?)} L',
                            if (f['km'] != null) '${miles(f['km'] as num?)} km',
                            if ((f['rellenos_bajos'] as num? ?? 0) > 0) '${f['rellenos_bajos']} rellenos bajos',
                            if ((f['retenciones'] as num? ?? 0) > 0) '${f['retenciones']} retenciones',
                            if (f['unidades'] != null) 'unidades ${f['unidades']}',
                          ].join(' · ')),
                        ),
                      _ => ListTile(
                          leading: Icon(f['unidad_tipo'] == 'caja' ? Icons.rv_hookup : Icons.local_shipping_outlined),
                          title: Text('${f['unidad']}${f['cliente'] == null ? '' : ' (${f['cliente']})'} · '
                              '\$${miles((f['gasto'] as num? ?? 0).round())}'),
                          subtitle: Text([
                            '${f['ots']} OT',
                            if ((f['abiertas'] as num? ?? 0) > 0) '${f['abiertas']} abiertas',
                            'facturado \$${miles((f['facturado'] as num? ?? 0).round())}',
                            '${f['dias_en_taller']} días en taller',
                          ].join(' · ')),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _expediente(f['unidad_id'] as String),
                        ),
                    },
                  ),
              ],
              const SizedBox(height: 8),
              Text(
                  switch (_vista) {
                    'mecanicos' => 'Horas: tiempo con la tarea en curso (marcado por taller). Estimado contra real: '
                        'solo tareas que tenían tiempo estimado.',
                    'diesel' => 'Km/L con las cargas que tienen kilometraje anterior. Rellenos bajos: menores al mínimo.',
                    _ => 'OT abiertas en el periodo. Gasto: costo final de las terminadas y liberadas. '
                        'Toca una unidad para ver su expediente.',
                  },
                  style: tema.textTheme.bodySmall),
            ]);
          },
        ),
      ),
    );
  }
}

class _Resumen extends StatelessWidget {
  final String vista;
  final List<Fila> filas;
  const _Resumen({required this.vista, required this.filas});

  num _suma(String k) => filas.fold<num>(0, (s, f) => s + (f[k] as num? ?? 0));

  @override
  Widget build(BuildContext context) {
    final cifras = switch (vista) {
      'mecanicos' => [
          ('Tareas terminadas', '${_suma('tareas_terminadas')}'),
          ('Horas trabajadas', duracion(_suma('minutos_trabajados'))),
          ('Pausas', '${_suma('pausas')}'),
        ],
      'diesel' => [
          ('Cargas', '${_suma('cargas')}'),
          ('Litros', miles(_suma('litros').round())),
          ('Rellenos bajos', '${_suma('rellenos_bajos')}'),
        ],
      _ => [
          ('OT', '${_suma('ots')}'),
          ('Gasto', '\$${miles(_suma('gasto').round())}'),
          ('Días en taller', '${_suma('dias_en_taller')}'),
        ],
    };
    final tema = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          for (final (t, v) in cifras)
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: tema.textTheme.bodySmall),
                Text(v, style: tema.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Expediente de taller de una unidad: todas sus OT, lo gastado y su diésel.
class ExpedienteTallerScreen extends StatefulWidget {
  final String unidadId;
  final PermisosOt permisos;
  const ExpedienteTallerScreen({super.key, required this.unidadId, required this.permisos});

  @override
  State<ExpedienteTallerScreen> createState() => _ExpedienteTallerScreenState();
}

class _ExpedienteTallerScreenState extends State<ExpedienteTallerScreen> {
  late Future<Fila> _datos = DatosTaller.expedienteTaller(widget.unidadId);

  void _recargar() => setState(() {
        _datos = DatosTaller.expedienteTaller(widget.unidadId);
      });

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return FutureBuilder<Fila>(
      future: _datos,
      builder: (context, snap) {
        final e = snap.data;
        final u = e?['unidad'] as Map?;
        final d = e?['diesel'] as Map?;
        final ots = (e?['ots'] as List? ?? const []).cast<Map>();
        return Scaffold(
          appBar: AppBar(
            title: Text(u == null ? 'Expediente' : 'Expediente de ${u['numero']}'),
            actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
          ),
          body: e == null
              ? EstadoCarga(snap: snap, reintentar: _recargar)
              : Angosto(
                  ancho: 860,
                  child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text([
                            u!['tipo'] == 'caja' ? 'Caja' : 'Tracto',
                            '${u['numero']}',
                            if (u['marca'] != null) '${u['marca']} ${u['modelo'] ?? ''}'.trim(),
                          ].join(' · '), style: tema.textTheme.titleLarge),
                          if (u['propia'] != true && u['linea'] != null) Text('De ${u['linea']} (servicio externo)'),
                          if (u['km_actual'] != null) Text('${miles(u['km_actual'] as num?)} km'),
                          const SizedBox(height: 12),
                          Row(children: [
                            for (final (t, v) in [
                              ('OT', '${ots.length}'),
                              ('Gasto total', '\$${miles((e['gasto_total'] as num? ?? 0).round())}'),
                              ('Días en taller', '${e['dias_en_taller']}'),
                            ])
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(t, style: tema.textTheme.bodySmall),
                                  Text(v, style: tema.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                                ]),
                              ),
                          ]),
                        ]),
                      ),
                    ),
                    if (d != null && (d['cargas'] as num? ?? 0) > 0)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Diésel', style: tema.textTheme.titleMedium),
                            Text('${d['cargas']} cargas · ${miles(d['litros'] as num?)} L · '
                                '${d['rendimiento'] ?? '—'} km/L promedio'
                                '${(d['bajos'] as num? ?? 0) > 0 ? ' · ${d['bajos']} rellenos bajos' : ''}'),
                            const SizedBox(height: 6),
                            for (final c in (d['ultimas'] as List? ?? const []).cast<Map>())
                              Text('D-${c['folio']} · ${fechaCorta('${c['creado_en']}'.split('T').first)} · '
                                  '${c['galones']} gal · ${c['rendimiento'] ?? '—'} km/L'
                                  '${c['operador'] == null ? '' : ' · ${c['operador']}'}',
                                  style: tema.textTheme.bodySmall),
                          ]),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                      child: Text('Órdenes de trabajo', style: tema.textTheme.titleMedium),
                    ),
                    if (ots.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Sin órdenes de trabajo')),
                    for (final o in ots)
                      Card(
                        child: ListTile(
                          title: Text('${o['folio_texto']} · ${estadoOt(o['estado'] as String?).$1}'),
                          subtitle: Text([
                            '${o['falla']}',
                            if (o['tareas'] != null) 'Trabajos: ${o['tareas']}',
                            [
                              fechaCorta('${o['creado_en']}'.split('T').first),
                              '${o['dias']} días',
                              if (o['costo_final'] != null) 'costo \$${miles((o['costo_final'] as num).round())}',
                              if ((o['facturas'] as num? ?? 0) > 0) '${o['facturas']} facturas',
                              if ((o['fotos'] as num? ?? 0) > 0) '${o['fotos']} fotos',
                              if (o['origen'] == 'caseta') 'reportada en caseta',
                            ].join(' · '),
                          ].join('\n')),
                          isThreeLine: true,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () async {
                            await Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                    builder: (_) => OtDetalleScreen(id: '${o['id']}', permisos: widget.permisos)));
                            _recargar();
                          },
                        ),
                      ),
                  ]),
                ),
        );
      },
    );
  }
}
