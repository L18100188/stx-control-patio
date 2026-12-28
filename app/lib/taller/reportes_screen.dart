import 'package:excel/excel.dart' as xls;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';

typedef ColReporte = (String, Object? Function(Fila));

num? _horas(Object? minutos) => minutos is num ? (minutos / 60 * 10).round() / 10 : null;
String _pesos(Object? n) => n is num ? '\$${miles(n.round())}' : '—';
String _tipoUnidad(Object? t) => t == 'caja' ? 'Caja' : 'Tracto';
String _tipoOt(Object? t) => t == 'preventiva' ? 'Preventiva' : 'Correctiva';
const _origenes = {
  'taller': 'Taller',
  'caseta': 'Caseta',
  'despacho': 'Despacho',
  'operador': 'Operador',
};

/// Columnas de cada reporte (pantalla y Excel).
final columnasReporteTaller = <String, List<ColReporte>>{
  'ordenes': [
    ('Folio', (f) => f['folio_texto']),
    ('Fecha', (f) => fechaCorta('${f['creado_en']}'.split('T').first)),
    ('Unidad', (f) => f['unidad']),
    ('Tipo de unidad', (f) => _tipoUnidad(f['unidad_tipo'])),
    ('Línea', (f) => f['linea']),
    ('Tipo de OT', (f) => _tipoOt(f['tipo'])),
    ('Origen', (f) => _origenes[f['origen']] ?? f['origen']),
    ('Prioridad', (f) => f['prioridad']),
    ('Estado', (f) => estadoOt(f['estado'] as String?).$1),
    ('Fallas', (f) => f['fallas']),
    ('Sistemas', (f) => f['sistemas']),
    ('Falla', (f) => f['falla']),
    ('Diagnóstico', (f) => f['diagnostico']),
    ('Trabajo realizado', (f) => f['trabajo_realizado']),
    ('Mecánicos', (f) => f['mecanicos']),
    ('Tareas', (f) => f['tareas']),
    ('Tareas hechas', (f) => f['tareas_hechas']),
    ('Horas de mecánico', (f) => _horas(f['minutos'])),
    ('Km', (f) => f['km']),
    ('Taller externo', (f) => f['externo'] == true ? (f['proveedor'] ?? 'Sí') : ''),
    ('Costo estimado', (f) => f['costo_estimado']),
    ('Refacciones (almacén)', (f) => f['refacciones']),
    ('Externo y otros', (f) => f['externo_otros']),
    ('Costo final', (f) => f['costo_final']),
    ('Facturado', (f) => f['facturado']),
    ('Cobro (servicio externo)', (f) => f['cobro_monto']),
    ('Terminada', (f) => f['terminada_en'] == null ? null : fechaCorta('${f['terminada_en']}'.split('T').first)),
    ('Liberada', (f) => f['liberada_en'] == null ? null : fechaCorta('${f['liberada_en']}'.split('T').first)),
    ('Días en taller', (f) => f['dias']),
  ],
  'unidades': [
    ('Unidad', (f) => f['unidad']),
    ('Tipo', (f) => _tipoUnidad(f['unidad_tipo'])),
    ('Línea', (f) => f['linea']),
    ('Servicio externo para', (f) => f['cliente']),
    ('Km actual', (f) => f['km_actual']),
    ('OT', (f) => f['ots']),
    ('Correctivas', (f) => f['correctivas']),
    ('Preventivas', (f) => f['preventivas']),
    ('Urgentes', (f) => f['urgentes']),
    ('Abiertas', (f) => f['abiertas']),
    ('Fallas', (f) => f['fallas']),
    ('Sistema que más falla', (f) => f['sistema_frecuente']),
    ('Refacciones (almacén)', (f) => f['refacciones']),
    ('Externo y otros', (f) => f['externo_otros']),
    ('Gasto (costo final)', (f) => f['gasto']),
    ('Costo promedio por OT', (f) => f['costo_promedio']),
    ('Facturado', (f) => f['facturado']),
    ('Cobrado (servicio externo)', (f) => f['cobrado']),
    ('Horas de mecánico', (f) => f['horas_mecanico']),
    ('Días en taller', (f) => f['dias_en_taller']),
    ('Última OT', (f) => f['ultima_ot_folio']),
  ],
  'mecanicos': [
    ('Nombre', (f) => f['nombre']),
    ('Especialidad', (f) => f['especialidad']),
    ('OT atendidas', (f) => f['ots_atendidas']),
    ('Unidades', (f) => f['unidades']),
    ('Tareas terminadas', (f) => f['tareas_terminadas']),
    ('Tareas pendientes (hoy)', (f) => f['tareas_pendientes']),
    ('Horas trabajadas', (f) => _horas(f['minutos_trabajados'])),
    ('Horas por tarea', (f) => _horas(f['minutos_por_tarea'])),
    ('Horas estimadas', (f) => _horas(f['minutos_estimados'])),
    ('Horas reales (tareas con estimado)', (f) => _horas(f['minutos_reales_con_estimado'])),
    ('Eficiencia %', (f) => f['eficiencia']),
    ('Pausas', (f) => f['pausas']),
    ('Pausa más frecuente', (f) => f['pausa_frecuente']),
    ('Veces regresada', (f) => f['veces_regresada']),
  ],
  'diesel': [
    ('Operador', (f) => f['operador']),
    ('Cargas', (f) => f['cargas']),
    ('Litros', (f) => f['litros']),
    ('Km', (f) => f['km']),
    ('Km/L', (f) => f['rendimiento']),
    ('Rellenos bajos', (f) => f['rellenos_bajos']),
    ('Retenciones', (f) => f['retenciones']),
    ('Unidades', (f) => f['unidades']),
  ],
};

/// Reportes de taller: por OT, por unidad, por mecánico y diésel por operador.
class ReportesTallerScreen extends StatefulWidget {
  final PermisosOt permisos;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<List<Fila>> Function(String vista, DateTime desde, DateTime hasta)? cargar;
  const ReportesTallerScreen({super.key, required this.permisos, this.cargar});

  @override
  State<ReportesTallerScreen> createState() => _ReportesTallerScreenState();
}

class _ReportesTallerScreenState extends State<ReportesTallerScreen> {
  String _vista = 'ordenes';
  String _tipo = 'todas';
  String _estado = 'todas';
  String _buscar = '';
  DateTimeRange _rango = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month, 1),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  late Future<List<Fila>> _datos = _cargar();

  Future<List<Fila>> _cargar() {
    if (widget.cargar != null) return widget.cargar!(_vista, _rango.start, _rango.end);
    return switch (_vista) {
      'ordenes' => DatosTaller.reporteOrdenes(_rango.start, _rango.end),
      'mecanicos' => DatosTaller.reporteMecanicos(_rango.start, _rango.end),
      'diesel' => DatosTaller.reporteDieselOperadores(_rango.start, _rango.end),
      _ => DatosTaller.reporteUnidades(_rango.start, _rango.end),
    };
  }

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

  void _atajo(String p) {
    final hoy = DateUtils.dateOnly(DateTime.now());
    _rango = switch (p) {
      'mes_pasado' => DateTimeRange(start: DateTime(hoy.year, hoy.month - 1, 1), end: DateTime(hoy.year, hoy.month, 0)),
      '3m' => DateTimeRange(start: DateTime(hoy.year, hoy.month - 2, 1), end: hoy),
      'anio' => DateTimeRange(start: DateTime(hoy.year, 1, 1), end: hoy),
      _ => DateTimeRange(start: DateTime(hoy.year, hoy.month, 1), end: hoy),
    };
    _recargar();
  }

  /// Filtra por tipo de unidad, estado (OT) y texto.
  List<Fila> _filtrar(List<Fila> filas) {
    final q = _buscar.trim().toLowerCase();
    return [
      for (final f in filas)
        if ((_tipo == 'todas' || !f.containsKey('unidad_tipo') || (_tipo == 'caja') == (f['unidad_tipo'] == 'caja')) &&
            (_vista != 'ordenes' ||
                _estado == 'todas' ||
                (_estado == 'abiertas') == !const {'terminada', 'liberada'}.contains(f['estado'])) &&
            (q.isEmpty || f.values.any((v) => v is String && v.toLowerCase().contains(q))))
          f,
    ];
  }

  void _excel(List<Fila> filas) {
    final nombre = switch (_vista) {
      'ordenes' => 'Ordenes',
      'mecanicos' => 'Mecanicos',
      'diesel' => 'Diesel por operador',
      _ => 'Unidades',
    };
    final libro = xls.Excel.createExcel();
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    final cols = columnasReporteTaller[_vista]!;
    hoja.appendRow([for (final c in cols) xls.TextCellValue(c.$1)]);
    for (var i = 0; i < cols.length; i++) {
      hoja.cell(xls.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).cellStyle =
          xls.CellStyle(bold: true, backgroundColorHex: xls.ExcelColor.fromHexString('FFD9E2F3'));
      hoja.setColumnWidth(i, 16);
    }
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

  Future<void> _ot(String id) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => OtDetalleScreen(id: id, permisos: widget.permisos)));
    _recargar();
  }

  Widget _tarjeta(Fila f, ThemeData tema) => switch (_vista) {
        'ordenes' => Card(
            child: ListTile(
              leading: Icon(f['unidad_tipo'] == 'caja' ? Icons.rv_hookup : Icons.local_shipping_outlined,
                  color: estadoOt(f['estado'] as String?).$2),
              title: Text('${f['folio_texto']} · ${f['unidad']} · ${estadoOt(f['estado'] as String?).$1}'),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${f['falla'] ?? ''}${(f['fallas'] as num? ?? 0) > 1 ? ' (+${(f['fallas'] as num) - 1} fallas)' : ''}',
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                Text([
                  fechaCorta('${f['creado_en']}'.split('T').first),
                  _tipoOt(f['tipo']),
                  if (f['prioridad'] == 'urgente') 'URGENTE',
                  if (f['sistemas'] != null) '${f['sistemas']}',
                  if (f['mecanicos'] != null) '${f['mecanicos']}',
                  '${f['tareas_hechas']}/${f['tareas']} tareas',
                  if ((f['minutos'] as num? ?? 0) > 0) '${duracion(f['minutos'] as num?)} de mecánico',
                  '${f['dias']} días',
                  if ((f['refacciones'] as num? ?? 0) != 0) 'refacciones ${_pesos(f['refacciones'])}',
                  if (f['costo_final'] != null) 'costo ${_pesos(f['costo_final'])}',
                  if (f['externo'] == true) 'externo${f['proveedor'] == null ? '' : ': ${f['proveedor']}'}',
                ].join(' · '), style: tema.textTheme.bodySmall),
              ]),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _ot('${f['id']}'),
            ),
          ),
        'mecanicos' => Card(
            child: ListTile(
              leading: const Icon(Icons.engineering_outlined),
              title: Text('${f['nombre']}${f['especialidad'] == null ? '' : ' · ${f['especialidad']}'}'
                  '${f['eficiencia'] == null ? '' : ' · ${f['eficiencia']}% eficiencia'}'),
              subtitle: Text([
                '${f['ots_atendidas'] ?? 0} OT atendidas',
                '${f['tareas_terminadas']} tareas terminadas',
                if ((f['tareas_pendientes'] as num? ?? 0) > 0) '${f['tareas_pendientes']} pendientes hoy',
                '${duracion(f['minutos_trabajados'] as num?)} trabajadas',
                if (f['minutos_por_tarea'] != null && (f['minutos_por_tarea'] as num) > 0)
                  '${duracion(f['minutos_por_tarea'] as num?)} por tarea',
                if ((f['minutos_estimados'] as num? ?? 0) > 0)
                  'estimado ${duracion(f['minutos_estimados'] as num?)} · real '
                      '${duracion(f['minutos_reales_con_estimado'] as num?)}',
                if ((f['pausas'] as num? ?? 0) > 0)
                  '${f['pausas']} pausas${f['pausa_frecuente'] == null ? '' : ' (más: ${f['pausa_frecuente']})'}',
                if ((f['veces_regresada'] as num? ?? 0) > 0) 'regresada ${f['veces_regresada']} veces',
                if (f['unidades'] != null) 'unidades ${f['unidades']}',
              ].join(' · ')),
            ),
          ),
        'diesel' => Card(
            child: ListTile(
              leading:
                  Icon(Icons.speed, color: (f['rellenos_bajos'] as num? ?? 0) > 0 ? const Color(0xFFC62828) : null),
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
          ),
        _ => Card(
            child: ListTile(
              leading: Icon(f['unidad_tipo'] == 'caja' ? Icons.rv_hookup : Icons.local_shipping_outlined),
              title: Text('${f['unidad']}${f['cliente'] == null ? '' : ' (${f['cliente']})'} · ${_pesos(f['gasto'])}'),
              subtitle: Text([
                '${f['ots']} OT (${f['correctivas'] ?? 0} correctivas, ${f['preventivas'] ?? 0} preventivas)',
                if ((f['abiertas'] as num? ?? 0) > 0) '${f['abiertas']} abiertas',
                if ((f['fallas'] as num? ?? 0) > 0) '${f['fallas']} fallas',
                if (f['sistema_frecuente'] != null) 'más falla: ${f['sistema_frecuente']}',
                'refacciones ${_pesos(f['refacciones'])}',
                'externo y otros ${_pesos(f['externo_otros'])}',
                if (f['costo_promedio'] != null) 'promedio ${_pesos(f['costo_promedio'])} por OT',
                if ((f['horas_mecanico'] as num? ?? 0) > 0) '${f['horas_mecanico']} h de mecánico',
                '${f['dias_en_taller']} días en taller',
                if (f['km_actual'] != null) '${miles(f['km_actual'] as num?)} km',
              ].join(' · ')),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _expediente(f['unidad_id'] as String),
            ),
          ),
      };

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reportes de taller'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      body: Angosto(
        ancho: 960,
        child: FutureBuilder<List<Fila>>(
          future: _datos,
          builder: (context, snap) {
            final todas = snap.data ?? const <Fila>[];
            final filas = _filtrar(todas);
            return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'ordenes', label: Text('Por OT')),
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
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ActionChip(
                  avatar: const Icon(Icons.date_range, size: 18),
                  label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                  onPressed: _elegirRango,
                ),
                for (final (k, t) in [('mes', 'Este mes'), ('mes_pasado', 'Mes pasado'), ('3m', '3 meses'), ('anio', 'Este año')])
                  ActionChip(label: Text(t), onPressed: () => _atajo(k)),
                if (kIsWeb && filas.isNotEmpty)
                  ActionChip(
                      avatar: const Icon(Icons.download, size: 18),
                      label: const Text('Excel'),
                      onPressed: () => _excel(filas)),
              ]),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                SizedBox(
                  width: 240,
                  child: TextField(
                    decoration: const InputDecoration(
                        isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Buscar unidad, falla, mecánico…'),
                    onChanged: (v) => setState(() => _buscar = v),
                  ),
                ),
                if (_vista == 'ordenes' || _vista == 'unidades')
                  DropdownButton<String>(
                    value: _tipo,
                    items: const [
                      DropdownMenuItem(value: 'todas', child: Text('Tractos y cajas')),
                      DropdownMenuItem(value: 'tracto', child: Text('Solo tractos')),
                      DropdownMenuItem(value: 'caja', child: Text('Solo cajas')),
                    ],
                    onChanged: (v) => setState(() => _tipo = v!),
                  ),
                if (_vista == 'ordenes')
                  DropdownButton<String>(
                    value: _estado,
                    items: const [
                      DropdownMenuItem(value: 'todas', child: Text('Todas')),
                      DropdownMenuItem(value: 'abiertas', child: Text('Abiertas')),
                      DropdownMenuItem(value: 'cerradas', child: Text('Cerradas')),
                    ],
                    onChanged: (v) => setState(() => _estado = v!),
                  ),
              ]),
              const SizedBox(height: 8),
              if (snap.hasError || !snap.hasData)
                SizedBox(height: 200, child: EstadoCarga(snap: snap, reintentar: _recargar))
              else if (filas.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin datos en el periodo')))
              else ...[
                ResumenReporteTaller(vista: _vista, filas: filas),
                for (final f in filas) _tarjeta(f, tema),
              ],
              const SizedBox(height: 8),
              Text(
                  switch (_vista) {
                    'ordenes' => 'OT abiertas en el periodo (sin canceladas ni rechazadas). Refacciones: lo que salió del '
                        'almacén. Externo y otros: el resto del costo final (facturas de taller externo, servicios). '
                        'Toca una OT para abrirla. El Excel trae todas las columnas.',
                    'mecanicos' => 'Horas: tiempo con la tarea en curso. Eficiencia: horas estimadas ÷ horas reales '
                        '(100% = tal como se estimó; más de 100% = más rápido). Pendientes: tareas sin terminar hoy.',
                    'diesel' => 'Km/L con las cargas que tienen kilometraje anterior. Rellenos bajos: menores al mínimo.',
                    _ => 'OT abiertas en el periodo. Gasto: costo final de las terminadas y liberadas. Días en taller: '
                        'solo los del periodo. Toca una unidad para ver su expediente.',
                  },
                  style: tema.textTheme.bodySmall),
            ]);
          },
        ),
      ),
    );
  }
}

/// Totales del reporte que se está viendo.
class ResumenReporteTaller extends StatelessWidget {
  final String vista;
  final List<Fila> filas;
  const ResumenReporteTaller({super.key, required this.vista, required this.filas});

  num _suma(String k) => filas.fold<num>(0, (s, f) => s + (f[k] as num? ?? 0));
  int _cuenta(bool Function(Fila) p) => filas.where(p).length;

  @override
  Widget build(BuildContext context) {
    final cifras = switch (vista) {
      'ordenes' => [
          ('OT', '${filas.length}'),
          ('Abiertas', '${_cuenta((f) => !const {'terminada', 'liberada'}.contains(f['estado']))}'),
          ('Correctivas', '${_cuenta((f) => f['tipo'] != 'preventiva')}'),
          ('Preventivas', '${_cuenta((f) => f['tipo'] == 'preventiva')}'),
          ('Urgentes', '${_cuenta((f) => f['prioridad'] == 'urgente')}'),
          ('Fallas', '${_suma('fallas')}'),
          ('Refacciones', _pesos(_suma('refacciones'))),
          ('Costo final', _pesos(_suma('costo_final'))),
          ('Horas de mecánico', duracion(_suma('minutos'))),
          (
            'Días promedio',
            filas.isEmpty ? '—' : (_suma('dias') / filas.length).toStringAsFixed(1),
          ),
        ],
      'mecanicos' => [
          ('Tareas terminadas', '${_suma('tareas_terminadas')}'),
          ('Horas trabajadas', duracion(_suma('minutos_trabajados'))),
          ('Pendientes hoy', '${_suma('tareas_pendientes')}'),
          ('Pausas', '${_suma('pausas')}'),
          ('Regresadas', '${_suma('veces_regresada')}'),
        ],
      'diesel' => [
          ('Cargas', '${_suma('cargas')}'),
          ('Litros', miles(_suma('litros').round())),
          ('Rellenos bajos', '${_suma('rellenos_bajos')}'),
        ],
      _ => [
          ('Unidades', '${filas.length}'),
          ('OT', '${_suma('ots')}'),
          ('Fallas', '${_suma('fallas')}'),
          ('Gasto', _pesos(_suma('gasto'))),
          ('Refacciones', _pesos(_suma('refacciones'))),
          ('Externo y otros', _pesos(_suma('externo_otros'))),
          ('Días en taller', _suma('dias_en_taller').toStringAsFixed(1)),
        ],
    };
    final tema = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(spacing: 24, runSpacing: 12, children: [
          for (final (t, v) in cifras)
            SizedBox(
              width: 130,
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
