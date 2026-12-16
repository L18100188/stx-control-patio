import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/descarga.dart';
import '../data/repositorio.dart';
import '../util.dart';

// =============================================================================
// Definición de cada reporte
// =============================================================================

typedef Fila = Map<String, dynamic>;

class Columna {
  final String clave;
  final String titulo;
  final String Function(Fila f)? formato;
  final double ancho;
  const Columna(this.clave, this.titulo, {this.formato, this.ancho = 120});

  String valor(Fila f) => formato != null ? formato!(f) : (f[clave]?.toString() ?? '');
}

class FiltroRapido {
  final String etiqueta;
  final bool Function(Fila f) pasa;
  const FiltroRapido(this.etiqueta, this.pasa);
}

class Reporte {
  final String titulo;
  final IconData icono;
  final String vista;
  final String campoFecha; // timestamptz o date
  final bool fechaEsDia;
  final List<Columna> columnas;
  final List<FiltroRapido> filtros;
  /// Reportes calculados en el servidor (en lugar de leer una vista)
  final Future<List<Fila>> Function(DateTime desde, DateTime hasta)? cargar;

  const Reporte({
    required this.titulo,
    required this.icono,
    required this.vista,
    required this.columnas,
    this.campoFecha = 'fecha',
    this.fechaEsDia = false,
    this.filtros = const [],
    this.cargar,
  });
}

String _fh(Fila f, String k) => f[k] == null ? '' : fechaHora(DateTime.parse(f[k] as String)).replaceFirst(' ', '  ');
String _h(Fila f, String k) => f[k] == null ? '' : hora(DateTime.parse(f[k] as String));

const _estados = {
  'confirmado': 'Confirmado',
  'pendiente_autorizacion': 'Pendiente',
  'conflicto': 'Conflicto',
  'descartado': 'Descartado',
  'rechazado': 'Rechazado',
};
const _decisiones = {
  'autorizado': 'Autorizada',
  'rechazado': 'Rechazada',
  'pendiente': 'Pendiente',
  'descartado': 'Descartada',
  'conflicto': 'En conflicto',
};
String _dia(DateTime d) => '${d.year}-${dosDigitos(d.month)}-${dosDigitos(d.day)}';
String _dias(Object? v) => v == null ? '' : (v as num).toStringAsFixed(1);

/// Estadías por caja en el periodo (incluye las que siguen dentro).
Future<List<Fila>> _estadias(DateTime desde, DateTime hasta) async {
  final r = await Supabase.instance.client
      .rpc('reporte_estadias', params: {'p_desde': _dia(desde), 'p_hasta': _dia(hasta)}) as List;
  final filas = r.cast<Fila>().toList()
    ..sort((a, b) => ((b['dias'] as num?) ?? 0).compareTo((a['dias'] as num?) ?? 0));
  return filas;
}

/// Las mismas estadías sumadas por línea.
Future<List<Fila>> _estadiasPorLinea(DateTime desde, DateTime hasta) async {
  final por = <String, Fila>{};
  for (final f in await _estadias(desde, hasta)) {
    final l = por.putIfAbsent(f['linea'] as String? ?? 'Sin línea', () => {
          'linea': f['linea'] ?? 'Sin línea',
          'estadias': 0,
          'cajas': <String>{},
          'dentro': 0,
          'dias_periodo': 0.0,
          'dias_total': 0.0,
          'maximo': 0.0,
        });
    final dias = (f['dias'] as num?)?.toDouble() ?? 0;
    l['estadias'] = (l['estadias'] as int) + 1;
    (l['cajas'] as Set<String>).add(f['caja'] as String);
    if (f['dentro'] == true) l['dentro'] = (l['dentro'] as int) + 1;
    l['dias_periodo'] = (l['dias_periodo'] as double) + ((f['dias_periodo'] as num?)?.toDouble() ?? 0);
    l['dias_total'] = (l['dias_total'] as double) + dias;
    if (dias > (l['maximo'] as double)) l['maximo'] = dias;
  }
  final lista = [
    for (final l in por.values)
      {
        ...l,
        'cajas': (l['cajas'] as Set<String>).length,
        'promedio': (l['dias_total'] as double) / (l['estadias'] as int),
      },
  ]..sort((a, b) => (b['dias_periodo'] as double).compareTo(a['dias_periodo'] as double));
  return lista;
}

const _tiposAcceso = {'empleado': 'Empleado', 'visitante': 'Visitante', 'vehiculo_particular': 'Vehículo particular'};

final reportes = <Reporte>[
  Reporte(
    titulo: 'Movimientos',
    icono: Icons.local_shipping_outlined,
    vista: 'v_rep_movimientos',
    columnas: [
      Columna('fecha', 'Fecha y hora', formato: (f) => _fh(f, 'fecha'), ancho: 110),
      Columna('tipo_movimiento', 'Tipo', formato: (f) => f['tipo_movimiento'] == 'entrada' ? 'Entrada' : 'Salida', ancho: 70),
      Columna('tipo_operacion', 'Operación', formato: (f) => f['tipo_operacion'] == 'caja' ? 'Caja' : 'Trompo', ancho: 80),
      const Columna('caja', 'Caja'),
      const Columna('tractocamion', 'Tracto', ancho: 90),
      Columna('condicion', 'Condición',
          formato: (f) => switch (f['condicion']) { 'cargada' => 'Cargada', 'vacia' => 'Vacía', _ => '' }, ancho: 80),
      const Columna('cliente', 'Cliente', ancho: 160),
      const Columna('empresa', 'Empresa', ancho: 160),
      const Columna('operador', 'Operador', ancho: 160),
      const Columna('sellos', 'Sellos', ancho: 160),
      Columna('anomalias', 'Anomalías', formato: (f) => (f['anomalias'] ?? 0) == 0 ? 'Sin anomalías' : '${f['anomalias']}', ancho: 100),
      Columna('estado', 'Estado', formato: (f) => _estados[f['estado']] ?? '${f['estado']}', ancho: 100),
      Columna('decidio', 'Autorizó / rechazó', ancho: 140),
      const Columna('folio_intercambio', 'Folio intercambio', ancho: 90),
      const Columna('registro', 'Registró', ancho: 140),
      const Columna('observaciones', 'Observaciones', ancho: 200),
    ],
    filtros: [
      FiltroRapido('Todos', (_) => true),
      FiltroRapido('Entradas', (f) => f['tipo_movimiento'] == 'entrada'),
      FiltroRapido('Salidas', (f) => f['tipo_movimiento'] == 'salida'),
      FiltroRapido('Con anomalías', (f) => (f['anomalias'] ?? 0) > 0),
    ],
  ),
  Reporte(
    titulo: 'Accesos',
    icono: Icons.badge_outlined,
    vista: 'v_rep_accesos',
    columnas: [
      Columna('fecha', 'Fecha y hora', formato: (f) => _fh(f, 'fecha'), ancho: 110),
      Columna('sentido', 'Tipo', formato: (f) => f['sentido'] == 'entrada' ? 'Entrada' : 'Salida', ancho: 70),
      Columna('tipo', 'Quién', formato: (f) => _tiposAcceso[f['tipo']] ?? '', ancho: 130),
      const Columna('nombre', 'Nombre', ancho: 180),
      const Columna('empresa', 'Empresa / depto.', ancho: 160),
      const Columna('acompanantes', 'Acompañantes', ancho: 180),
      const Columna('registro', 'Registró', ancho: 140),
      const Columna('observaciones', 'Observaciones', ancho: 200),
    ],
    filtros: [
      FiltroRapido('Todos', (_) => true),
      FiltroRapido('Empleados', (f) => f['tipo'] == 'empleado'),
      FiltroRapido('Visitantes', (f) => f['tipo'] == 'visitante'),
      FiltroRapido('Vehículos', (f) => f['tipo'] == 'vehiculo_particular'),
    ],
  ),
  Reporte(
    titulo: 'Asistencia',
    icono: Icons.schedule,
    vista: 'v_rep_asistencia',
    campoFecha: 'dia',
    fechaEsDia: true,
    columnas: [
      Columna('dia', 'Día', formato: (f) {
        final d = DateTime.parse(f['dia'] as String);
        return '${dosDigitos(d.day)}/${dosDigitos(d.month)}/${d.year}';
      }, ancho: 90),
      const Columna('nombre', 'Empleado', ancho: 180),
      const Columna('numero_empleado', 'No.', ancho: 70),
      const Columna('departamento', 'Departamento', ancho: 140),
      Columna('primera_entrada', 'Primera entrada', formato: (f) => _h(f, 'primera_entrada'), ancho: 90),
      Columna('ultima_salida', 'Última salida', formato: (f) => f['sigue_dentro'] == true ? 'Sigue dentro' : _h(f, 'ultima_salida'), ancho: 100),
      const Columna('entradas', 'Entradas', ancho: 70),
      Columna('horas_dentro', 'Horas dentro', formato: (f) {
        final h = (f['horas_dentro'] as num?)?.toDouble() ?? 0;
        return '${h.floor()} h ${((h - h.floor()) * 60).round()} min';
      }, ancho: 100),
    ],
  ),
  Reporte(
    titulo: 'Estadías por línea',
    icono: Icons.timelapse,
    vista: '',
    cargar: _estadiasPorLinea,
    columnas: [
      const Columna('linea', 'Línea', ancho: 180),
      const Columna('cajas', 'Cajas distintas', ancho: 90),
      const Columna('estadias', 'Estadías', ancho: 80),
      const Columna('dentro', 'Siguen dentro', ancho: 90),
      Columna('dias_periodo', 'Días en el periodo', formato: (f) => _dias(f['dias_periodo']), ancho: 110),
      Columna('promedio', 'Promedio días por estadía', formato: (f) => _dias(f['promedio']), ancho: 130),
      Columna('maximo', 'Máximo días', formato: (f) => _dias(f['maximo']), ancho: 90),
    ],
  ),
  Reporte(
    titulo: 'Estadías por caja',
    icono: Icons.inventory_2_outlined,
    vista: '',
    cargar: _estadias,
    columnas: [
      const Columna('caja', 'Caja', ancho: 100),
      const Columna('linea', 'Línea', ancho: 160),
      const Columna('cliente', 'Cliente', ancho: 160),
      Columna('entrada', 'Entró', formato: (f) => _fh(f, 'entrada'), ancho: 110),
      Columna('salida', 'Salió', formato: (f) => f['dentro'] == true ? 'Sigue dentro' : _fh(f, 'salida'), ancho: 110),
      Columna('dias', 'Días totales', formato: (f) => _dias(f['dias']), ancho: 80),
      Columna('dias_periodo', 'Días en el periodo', formato: (f) => _dias(f['dias_periodo']), ancho: 110),
    ],
    filtros: [
      FiltroRapido('Todas', (_) => true),
      FiltroRapido('Siguen dentro', (f) => f['dentro'] == true),
      FiltroRapido('Ya salieron', (f) => f['dentro'] != true),
      FiltroRapido('Más de 7 días', (f) => ((f['dias'] as num?) ?? 0) > 7),
    ],
  ),
  Reporte(
    titulo: 'Anomalías',
    icono: Icons.warning_amber,
    vista: 'v_rep_anomalias',
    columnas: [
      Columna('fecha', 'Fecha y hora', formato: (f) => _fh(f, 'fecha'), ancho: 110),
      Columna('tipo_movimiento', 'Movimiento', formato: (f) => f['tipo_movimiento'] == 'entrada' ? 'Entrada' : 'Salida', ancho: 80),
      const Columna('unidad', 'Unidad'),
      const Columna('elemento', 'Elemento', ancho: 100),
      Columna('punto', 'Punto', formato: (f) => '${f['punto']}. ${f['descripcion']}', ancho: 240),
      const Columna('observaciones', 'Observación del guardia', ancho: 220),
      const Columna('inspector', 'Inspector', ancho: 140),
      Columna('decision', 'Decisión', formato: (f) => _decisiones[f['decision']] ?? '${f['decision']}', ancho: 90),
      const Columna('decidio', 'Decidió', ancho: 140),
      const Columna('motivo', 'Motivo', ancho: 220),
      Columna('fecha_decision', 'Fecha decisión', formato: (f) => _fh(f, 'fecha_decision'), ancho: 110),
    ],
    filtros: [
      FiltroRapido('Todas', (_) => true),
      FiltroRapido('Pendientes', (f) => f['decision'] == 'pendiente'),
      FiltroRapido('Autorizadas', (f) => f['decision'] == 'autorizado'),
      FiltroRapido('Rechazadas', (f) => f['decision'] == 'rechazado'),
    ],
  ),
];

// =============================================================================
// Pantalla
// =============================================================================

class ReportesScreen extends StatelessWidget {
  const ReportesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: reportes.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Reportes'),
          bottom: TabBar(
            isScrollable: true,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            tabs: [for (final r in reportes) Tab(icon: Icon(r.icono), text: r.titulo)],
          ),
        ),
        body: TabBarView(children: [for (final r in reportes) _VistaReporte(reporte: r)]),
      ),
    );
  }
}

class _VistaReporte extends StatefulWidget {
  final Reporte reporte;
  const _VistaReporte({required this.reporte});

  @override
  State<_VistaReporte> createState() => _VistaReporteState();
}

class _VistaReporteState extends State<_VistaReporte> with AutomaticKeepAliveClientMixin {
  static const _limite = 5000;
  final _busqueda = TextEditingController();
  late DateTimeRange _rango = _ultimosDias(7);
  int _filtro = 0;
  late Future<List<Fila>> _datos = _cargar();

  @override
  bool get wantKeepAlive => true;

  static DateTimeRange _ultimosDias(int n) {
    final hoy = DateUtils.dateOnly(DateTime.now());
    return DateTimeRange(start: hoy.subtract(Duration(days: n - 1)), end: hoy);
  }

  Future<List<Fila>> _cargar() async {
    final r = widget.reporte;
    if (r.cargar != null) return r.cargar!(_rango.start, _rango.end);
    final fin = _rango.end.add(const Duration(days: 1));
    String valor(DateTime d) => r.fechaEsDia
        ? '${d.year}-${dosDigitos(d.month)}-${dosDigitos(d.day)}'
        : d.toUtc().toIso8601String(); // medianoche local
    final filas = await Supabase.instance.client
        .from(r.vista)
        .select()
        .gte(r.campoFecha, valor(_rango.start))
        .lt(r.campoFecha, valor(fin))
        .order(r.campoFecha, ascending: false)
        .limit(_limite);
    return filas;
  }

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  List<Fila> _visibles(List<Fila> todas) {
    final r = widget.reporte;
    final q = _busqueda.text.trim().toLowerCase();
    return todas.where((f) {
      if (r.filtros.isNotEmpty && !r.filtros[_filtro].pasa(f)) return false;
      if (q.isEmpty) return true;
      return r.columnas.any((c) => c.valor(f).toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _elegirRango() async {
    final elegido = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: DateTime.now(),
      initialDateRange: _rango,
      helpText: 'Periodo del reporte',
    );
    if (elegido != null) {
      _rango = elegido;
      _recargar();
    }
  }

  void _excel(List<Fila> filas) {
    final r = widget.reporte;
    final libro = xls.Excel.createExcel();
    final hoja = libro[r.titulo];
    libro.setDefaultSheet(r.titulo);
    for (final nombre in libro.tables.keys.toList()) {
      if (nombre != r.titulo) libro.delete(nombre);
    }
    hoja.appendRow([for (final c in r.columnas) xls.TextCellValue(c.titulo)]);
    for (final f in filas) {
      hoja.appendRow([for (final c in r.columnas) xls.TextCellValue(c.valor(f).replaceAll('  ', ' '))]);
    }
    for (final (i, c) in r.columnas.indexed) {
      hoja.setColumnWidth(i, (c.ancho / 6).clamp(10, 45).toDouble());
    }
    final bytes = libro.encode();
    if (bytes == null) return;
    String d(DateTime x) => '${x.year}${dosDigitos(x.month)}${dosDigitos(x.day)}';
    descargarArchivo('STX_${r.titulo}_${d(_rango.start)}-${d(_rango.end)}.xlsx', bytes,
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final r = widget.reporte;
    final tema = Theme.of(context);
    String f(DateTime x) => '${dosDigitos(x.day)}/${dosDigitos(x.month)}/${x.year}';

    return FutureBuilder<List<Fila>>(
      future: _datos,
      builder: (context, snap) {
        final cargando = snap.connectionState != ConnectionState.done;
        final todas = snap.data ?? const <Fila>[];
        final filas = _visibles(todas);

        final barra = Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _elegirRango,
                icon: const Icon(Icons.date_range),
                label: Text('${f(_rango.start)} – ${f(_rango.end)}'),
              ),
              for (final (n, t) in [(1, 'Hoy'), (7, '7 días'), (30, '30 días')])
                ActionChip(label: Text(t), onPressed: () {
                  _rango = _ultimosDias(n);
                  _recargar();
                }),
              SizedBox(
                width: 260,
                child: TextField(
                  controller: _busqueda,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Buscar',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
              if (puedeDescargar)
                FilledButton.icon(
                  onPressed: filas.isEmpty || cargando ? null : () => _excel(filas),
                  icon: const Icon(Icons.download),
                  label: const Text('Excel'),
                ),
            ],
          ),
        );

        final chips = r.filtros.isEmpty
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(spacing: 6, children: [
                  for (final (i, fl) in r.filtros.indexed)
                    ChoiceChip(
                      label: Text(fl.etiqueta),
                      selected: _filtro == i,
                      onSelected: (_) => setState(() => _filtro = i),
                    ),
                ]),
              );

        Widget cuerpo;
        if (cargando) {
          cuerpo = const Center(child: CircularProgressIndicator());
        } else if (snap.hasError) {
          cuerpo = Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(mensajeDeError(snap.error!))));
        } else if (filas.isEmpty) {
          cuerpo = const Center(child: Text('Sin registros en este periodo'));
        } else {
          cuerpo = LayoutBuilder(
            builder: (context, c) => c.maxWidth >= 800 ? _Tabla(reporte: r, filas: filas) : _Tarjetas(reporte: r, filas: filas),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            barra,
            chips,
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Text(
                cargando
                    ? 'Cargando…'
                    : '${filas.length} registro(s)${todas.length >= _limite ? ' · se muestran los $_limite más recientes; reduce el periodo' : ''}',
                style: tema.textTheme.bodySmall,
              ),
            ),
            Expanded(child: cuerpo),
          ],
        );
      },
    );
  }
}

/// Tabla para pantallas grandes (PC).
class _Tabla extends StatefulWidget {
  final Reporte reporte;
  final List<Fila> filas;
  const _Tabla({required this.reporte, required this.filas});

  @override
  State<_Tabla> createState() => _TablaState();
}

class _TablaState extends State<_Tabla> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();

  @override
  void dispose() {
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cols = widget.reporte.columnas;
    final ancho = cols.fold<double>(0, (s, c) => s + c.ancho + 16) + 16;
    final tema = Theme.of(context);
    final encabezado = tema.colorScheme.surfaceContainerHighest;

    Widget celda(String t, double w, {bool negrita = false}) => Container(
          width: w + 16,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Text(t, style: TextStyle(fontWeight: negrita ? FontWeight.bold : null, fontSize: 13)),
        );

    return Scrollbar(
      controller: _horizontal,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _horizontal,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: ancho,
          child: Column(
            children: [
              Container(
                color: encabezado,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [for (final c in cols) celda(c.titulo, c.ancho, negrita: true)]),
              ),
              Expanded(
                child: Scrollbar(
                  controller: _vertical,
                  thumbVisibility: true,
                  child: ListView.builder(
                    controller: _vertical,
                    itemCount: widget.filas.length,
                    itemBuilder: (context, i) => Container(
                      color: i.isOdd ? encabezado.withValues(alpha: 0.35) : null,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [for (final c in cols) celda(c.valor(widget.filas[i]), c.ancho)],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tarjetas para pantallas chicas (celular).
class _Tarjetas extends StatelessWidget {
  final Reporte reporte;
  final List<Fila> filas;
  const _Tarjetas({required this.reporte, required this.filas});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: filas.length,
      itemBuilder: (context, i) {
        final f = filas[i];
        final datos = [
          for (final c in reporte.columnas)
            if (c.valor(f).isNotEmpty) (c.titulo, c.valor(f)),
        ];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (k, v) in datos)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1.5),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 120, child: Text(k, style: tema.textTheme.bodySmall)),
                      Expanded(child: Text(v)),
                    ]),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
