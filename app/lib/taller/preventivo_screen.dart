import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';
import 'revision_llantas_screen.dart';

/// Estados del preventivo: texto, color e ícono.
const estadosPreventivo = <String, (String, Color, IconData)>{
  'vencido': ('Vencido', Color(0xFFC62828), Icons.error_outline),
  'por_vencer': ('Por vencer', Color(0xFFEF6C00), Icons.schedule),
  'sin_dato': ('Sin dato', Color(0xFF607D8B), Icons.help_outline),
  'en_ot': ('En OT', Color(0xFF1565C0), Icons.build_outlined),
  'al_dia': ('Al día', Color(0xFF2E7D32), Icons.check_circle_outline),
  'no_aplica': ('No aplica', Color(0xFF9E9E9E), Icons.block),
};

(String, Color, IconData) estadoPreventivo(String? e) => estadosPreventivo[e] ?? ('$e', Colors.grey, Icons.help_outline);

String intervaloServicio(Fila s) => [
      if (s['cada_km'] != null) 'cada ${miles(s['cada_km'] as num?)} km',
      if (s['cada_dias'] != null) 'cada ${s['cada_dias']} días',
    ].join(' o ');

String _faltan(num? km, num? dias) {
  final partes = <String>[
    if (km != null) km <= 0 ? 'pasado por ${miles(-km)} km' : 'faltan ${miles(km)} km',
    if (dias != null) dias <= 0 ? 'vencido hace ${-dias} días' : 'faltan $dias días',
  ];
  return partes.join(' · ');
}

// =====================================================================
// Lista de unidades con su preventivo
// =====================================================================
class PreventivoScreen extends StatefulWidget {
  final PermisosOt permisos;

  /// Filtro inicial: todas, vencido, por_vencer, sin_dato, en_ot, al_dia.
  final String filtro;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<List<Fila>> Function()? cargar;
  const PreventivoScreen({super.key, required this.permisos, this.filtro = 'todas', this.cargar});

  @override
  State<PreventivoScreen> createState() => _PreventivoScreenState();
}

class _PreventivoScreenState extends State<PreventivoScreen> {
  late Future<List<Fila>> _datos = _cargar();
  late String _filtro = widget.filtro;
  String _tipo = 'todas';
  String _buscar = '';

  Future<List<Fila>> _cargar() => (widget.cargar ?? DatosTaller.preventivoUnidades)();

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _abrir(Widget w) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => w));
    if (mounted) _recargar();
  }

  int _n(Fila u, String k) => (u[k] as num?)?.toInt() ?? 0;

  bool _pasa(Fila u, String f) => switch (f) {
        'todas' => true,
        'vencido' => _n(u, 'vencidos') > 0,
        'por_vencer' => _n(u, 'por_vencer') > 0,
        'sin_dato' => _n(u, 'sin_dato') > 0,
        'en_ot' => _n(u, 'en_ot') > 0,
        _ => u['estado'] == f,
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Preventivo'),
        actions: [
          IconButton(
            tooltip: 'Cumplimiento',
            icon: const Icon(Icons.insights_outlined),
            onPressed: () => _abrir(const CumplimientoPreventivoScreen()),
          ),
          if (widget.permisos.administra)
            IconButton(
              tooltip: 'Plan de servicios',
              icon: const Icon(Icons.playlist_add_check),
              onPressed: () => _abrir(const PlanServiciosScreen()),
            ),
          IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todas = snap.data!;
          final porTipo = todas.where((u) => _tipo == 'todas' || u['tipo'] == _tipo).toList();
          final q = _buscar.trim().toUpperCase();
          final lista = porTipo.where((u) {
            if (!_pasa(u, _filtro)) return false;
            if (q.isEmpty) return true;
            return [u['numero'], u['operador'], u['linea'], u['proximo']]
                .any((x) => (x ?? '').toString().toUpperCase().contains(q));
          }).toList();
          int cuenta(String f) => porTipo.where((u) => _pasa(u, f)).length;
          final tractos = todas.where((u) => u['tipo'] == 'tractocamion').length;
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: Angosto(
              ancho: 900,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Número, operador o servicio'),
                    onChanged: (v) => setState(() => _buscar = v),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'todas', label: Text('Todas (${todas.length})')),
                      ButtonSegment(value: 'tractocamion', label: Text('Tractos ($tractos)')),
                      ButtonSegment(value: 'caja', label: Text('Cajas (${todas.length - tractos})')),
                    ],
                    selected: {_tipo},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => _tipo = s.first),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final (k, t) in [
                      ('todas', 'Todas'),
                      ('vencido', 'Con vencidos'),
                      ('por_vencer', 'Por vencer'),
                      ('sin_dato', 'Sin dato'),
                      ('en_ot', 'En OT'),
                      ('al_dia', 'Todo al día'),
                    ])
                      ChoiceChip(
                        label: Text('$t (${cuenta(k)})'),
                        selected: _filtro == k,
                        onSelected: (_) => setState(() => _filtro = k),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  if (todas.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('No hay unidades registradas. Dalas de alta en "Unidades de STX".',
                          textAlign: TextAlign.center),
                    )
                  else if (lista.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('Ninguna unidad coincide.', textAlign: TextAlign.center),
                    ),
                  for (final u in lista)
                    _TarjetaUnidadPrev(
                      u: u,
                      alTocar: () => _abrir(PreventivoUnidadScreen(unidadId: u['id'] as String, permisos: widget.permisos)),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TarjetaUnidadPrev extends StatelessWidget {
  final Fila u;
  final VoidCallback alTocar;
  const _TarjetaUnidadPrev({required this.u, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final tipo = u['tipo'] as String?;
    final (estado, color, icono) = estadoPreventivo(u['estado'] as String?);
    int n(String k) => (u[k] as num?)?.toInt() ?? 0;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: alTocar,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
              backgroundColor: colorUnidad(tipo).withValues(alpha: 0.12),
              child: Icon(iconoUnidad(tipo), color: colorUnidad(tipo)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${tipo == 'caja' ? 'Caja' : 'Tracto'} ${u['numero']}', style: tema.textTheme.titleMedium),
                Text(
                  [
                    if (u['km_actual'] != null) '${miles(u['km_actual'] as num?)} km',
                    if (u['operador'] != null) '${u['operador']}',
                  ].join(' · '),
                  style: tema.textTheme.bodySmall,
                ),
                if (u['proximo'] != null) ...[
                  const SizedBox(height: 2),
                  Text('Próximo: ${u['proximo']} (${_faltan(u['proximo_km'] as num?, u['proximo_dias'] as num?)})',
                      style: tema.textTheme.bodySmall),
                ],
                const SizedBox(height: 6),
                Wrap(spacing: 4, runSpacing: 4, children: [
                  for (final (k, e) in [
                    ('vencidos', 'vencido'),
                    ('por_vencer', 'por_vencer'),
                    ('en_ot', 'en_ot'),
                    ('sin_dato', 'sin_dato'),
                  ])
                    if (n(k) > 0)
                      Etiqueta('${n(k)} ${estadoPreventivo(e).$1.toLowerCase()}', estadoPreventivo(e).$2,
                          icono: estadoPreventivo(e).$3),
                ]),
              ]),
            ),
            const SizedBox(width: 8),
            Column(children: [
              Icon(icono, color: color),
              Text(estado, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          ]),
        ),
      ),
    );
  }
}

// =====================================================================
// Servicios de una unidad
// =====================================================================
class PreventivoUnidadScreen extends StatefulWidget {
  final String unidadId;
  final PermisosOt permisos;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<Fila> Function()? cargar;
  const PreventivoUnidadScreen({super.key, required this.unidadId, required this.permisos, this.cargar});

  @override
  State<PreventivoUnidadScreen> createState() => _PreventivoUnidadScreenState();
}

class _PreventivoUnidadScreenState extends State<PreventivoUnidadScreen> {
  late Future<Fila> _datos = _cargar();
  final Set<String> _elegidos = {};

  Future<Fila> _cargar() => (widget.cargar ?? () => DatosTaller.preventivoDeUnidad(widget.unidadId))();

  void _recargar() => setState(() {
        _datos = _cargar();
        _elegidos.clear();
      });

  bool get _adm => widget.permisos.administra;

  Future<void> _empezarHoy(Fila u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Empezar a contar desde hoy?'),
        content: Text(u['tipo'] == 'caja'
            ? 'Los servicios sin dato toman la fecha de hoy como último servicio.'
            : 'Los servicios sin dato toman hoy y el km actual (${miles(u['km_actual'] as num?)}) como último servicio. '
                'Úsalo si no sabes cuándo se hizo cada uno.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Empezar hoy')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (await intentar(context, () => DatosTaller.iniciarPreventivo(widget.unidadId), exito: 'Listo: se cuenta desde hoy')) {
      _recargar();
    }
  }

  Future<void> _revisionLlantas(Fila u) async {
    final r = await Navigator.push<Fila>(
        context, MaterialPageRoute(builder: (_) => RevisionLlantasScreen(unidad: u)));
    if (r == null || !mounted) return;
    _recargar();
    if (r['ot_id'] != null) {
      await Navigator.push<void>(context,
          MaterialPageRoute(builder: (_) => OtDetalleScreen(id: r['ot_id'] as String, permisos: widget.permisos)));
      if (mounted) _recargar();
    }
  }

  Future<void> _registrar(Fila u, Fila s) async {
    final r = await showDialog<(num?, DateTime)>(
      context: context,
      builder: (_) => _DialogoUltimoServicio(servicio: s, kmActual: u['km_actual'] as num?),
    );
    if (r == null || !mounted) return;
    if (await intentar(context,
        () => DatosTaller.registrarServicioHecho(widget.unidadId, s['servicio_id'] as String, r.$1, r.$2),
        exito: 'Último servicio guardado')) {
      _recargar();
    }
  }

  Future<void> _aplica(Fila s, bool aplica) async {
    if (await intentar(context, () => DatosTaller.aplicaServicio(widget.unidadId, s['servicio_id'] as String, aplica),
        exito: aplica ? 'El servicio vuelve a contar' : 'Marcado como no aplica')) {
      _recargar();
    }
  }

  Future<void> _abrirOt(Fila u, List<Fila> servicios) async {
    final elegidos = servicios.where((s) => _elegidos.contains(s['servicio_id'])).toList();
    final tracto = u['tipo'] != 'caja';
    final km = TextEditingController(text: tracto && u['km_actual'] != null ? '${(u['km_actual'] as num).round()}' : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(u['ot_abierta'] == null ? 'Abrir OT preventiva' : 'Agregar a la ${u['ot_abierta']}'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final s in elegidos) Text('• ${s['servicio']}'),
            const SizedBox(height: 8),
            Text(
              u['ot_abierta'] == null
                  ? 'Se crea la OT con las tareas de cada servicio. Al terminarla se reinicia el contador.'
                  : 'La unidad ya tiene abierta la ${u['ot_abierta']}: los servicios y sus tareas se agregan ahí.',
              style: const TextStyle(fontSize: 13),
            ),
            if (tracto) ...[
              const SizedBox(height: 12),
              TextField(
                controller: km,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Kilometraje actual'),
              ),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(u['ot_abierta'] == null ? 'Abrir OT' : 'Agregar')),
        ],
      ),
    );
    final valorKm = num.tryParse(km.text.replaceAll(',', '').trim());
    Future.delayed(const Duration(seconds: 1), km.dispose);
    if (ok != true || !mounted) return;
    String? id;
    final hecho = await intentar(context, () async {
      id = await DatosTaller.otPreventiva(widget.unidadId, [for (final s in elegidos) s['servicio_id'] as String],
          tracto ? valorKm : null);
    }, exito: 'OT preventiva lista');
    if (!hecho || !mounted) return;
    _recargar();
    if (id != null) {
      await Navigator.push<void>(
          context, MaterialPageRoute(builder: (_) => OtDetalleScreen(id: id!, permisos: widget.permisos)));
      if (mounted) _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Fila>(
      future: _datos,
      builder: (context, snap) {
        final d = snap.data;
        final u = d == null ? null : Map<String, dynamic>.from(d['unidad'] as Map);
        final servicios = d == null ? const <Fila>[] : [for (final m in d['servicios'] as List) Map<String, dynamic>.from(m as Map)];
        final historial = d == null ? const <Fila>[] : [for (final m in d['historial'] as List) Map<String, dynamic>.from(m as Map)];
        final llantasId = d?['llantas_servicio_id'] as String?;
        final revisiones = d == null
            ? const <Fila>[]
            : [for (final m in d['revisiones_llantas'] as List? ?? const []) Map<String, dynamic>.from(m as Map)];
        final sinDato = servicios.where((s) => s['estado'] == 'sin_dato').length;
        return Scaffold(
          appBar: AppBar(
            title: Text(u == null ? 'Preventivo' : '${u['tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${u['numero']}'),
            actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
          ),
          bottomNavigationBar: _adm && _elegidos.isNotEmpty && u != null
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: FilledButton.icon(
                      onPressed: () => _abrirOt(u, servicios),
                      icon: const Icon(Icons.build_outlined),
                      label: Text(u['ot_abierta'] == null
                          ? 'Abrir OT preventiva (${_elegidos.length})'
                          : 'Agregar a la ${u['ot_abierta']} (${_elegidos.length})'),
                    ),
                  ),
                )
              : null,
          body: d == null
              ? EstadoCarga(snap: snap, reintentar: _recargar)
              : Angosto(
                  ancho: 860,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                    children: [
                      Card(
                        child: ListTile(
                          leading: Icon(iconoUnidad(u!['tipo'] as String?), color: colorUnidad(u['tipo'] as String?)),
                          title: Text(u['tipo'] == 'caja'
                              ? 'Las cajas van por días'
                              : 'Km actual: ${u['km_actual'] == null ? 'sin capturar' : miles(u['km_actual'] as num?)}'),
                          subtitle: Text([
                            if (u['tipo'] != 'caja' && u['km_actualizado_en'] != null)
                              'Actualizado ${fechaCorta(u['km_actualizado_en'] as String?)} (se actualiza con cada relleno de diésel)',
                            if (u['ot_abierta'] != null) 'Tiene abierta la ${u['ot_abierta']}',
                          ].join('\n')),
                        ),
                      ),
                      if (sinDato > 0 && _adm)
                        Card(
                          color: const Color(0xFF607D8B).withValues(alpha: 0.08),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('$sinDato servicio${sinDato == 1 ? '' : 's'} sin dato',
                                  style: Theme.of(context).textTheme.titleSmall),
                              const SizedBox(height: 4),
                              const Text('Captura cuándo se hizo cada uno (toca el servicio) o, si no lo sabes, '
                                  'empieza a contar desde hoy.'),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () => _empezarHoy(u),
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('Empezar a contar desde hoy'),
                              ),
                            ]),
                          ),
                        ),
                      if (_adm)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(4, 8, 4, 4),
                          child: Text('Marca los servicios que se van a hacer y abre la OT preventiva.',
                              style: TextStyle(fontSize: 12, color: Colors.grey)),
                        ),
                      for (final s in servicios)
                        _TarjetaServicio(
                          s: s,
                          llantas: s['servicio_id'] == llantasId && llantasId != null,
                          alRevisar: _adm ? () => _revisionLlantas(u) : null,
                          elegible: _adm && const {'vencido', 'por_vencer', 'al_dia', 'sin_dato'}.contains(s['estado']),
                          elegido: _elegidos.contains(s['servicio_id']),
                          alElegir: (v) => setState(() {
                            if (v) {
                              _elegidos.add(s['servicio_id'] as String);
                            } else {
                              _elegidos.remove(s['servicio_id']);
                            }
                          }),
                          acciones: !_adm
                              ? null
                              : (accion) => switch (accion) {
                                    'registrar' when s['servicio_id'] == llantasId => _revisionLlantas(u),
                                    'registrar' => _registrar(u, s),
                                    'no_aplica' => _aplica(s, false),
                                    'aplica' => _aplica(s, true),
                                    'ot' when s['en_ot_id'] != null => Navigator.push<void>(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) =>
                                                OtDetalleScreen(id: s['en_ot_id'] as String, permisos: widget.permisos))),
                                    _ => null,
                                  },
                        ),
                      if (revisiones.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('Revisiones de llantas', style: Theme.of(context).textTheme.titleMedium),
                        for (final r in revisiones) TarjetaRevisionLlantas(r: r),
                      ],
                      if (historial.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('Servicios hechos', style: Theme.of(context).textTheme.titleMedium),
                        Card(
                          child: Column(children: [
                            for (final h in historial)
                              ListTile(
                                dense: true,
                                leading: Icon(h['a_tiempo'] == false ? Icons.running_with_errors : Icons.task_alt,
                                    color: h['a_tiempo'] == false ? const Color(0xFFEF6C00) : const Color(0xFF2E7D32)),
                                title: Text('${h['servicio']}'),
                                subtitle: Text([
                                  fechaCorta(h['fecha'] as String?),
                                  if (h['km'] != null) '${miles(h['km'] as num?)} km',
                                  '${h['ot']}',
                                  h['a_tiempo'] == false ? 'tarde' : 'a tiempo',
                                ].join(' · ')),
                              ),
                          ]),
                        ),
                      ],
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _TarjetaServicio extends StatelessWidget {
  final Fila s;
  final bool elegible;
  final bool elegido;
  final ValueChanged<bool> alElegir;
  final void Function(String accion)? acciones;
  final bool llantas;
  final VoidCallback? alRevisar;
  const _TarjetaServicio(
      {required this.s,
      required this.elegible,
      required this.elegido,
      required this.alElegir,
      this.acciones,
      this.llantas = false,
      this.alRevisar});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final estado = s['estado'] as String?;
    final (texto, color, icono) = estadoPreventivo(estado);
    final avance = ((s['avance'] as num?) ?? 0).toDouble();
    final lineas = <String>[
      intervaloServicio(s),
      if (s['ultima_fecha'] != null)
        'Último: ${fechaCorta(s['ultima_fecha'] as String?)}${s['ultimo_km'] == null ? '' : ' · ${miles(s['ultimo_km'] as num?)} km'}',
      if (estado == 'en_ot') 'En la ${s['en_ot']}',
      if (const {'vencido', 'por_vencer', 'al_dia'}.contains(estado))
        'Próximo: ${[
          if (s['proximo_km'] != null) '${miles(s['proximo_km'] as num?)} km',
          if (s['proxima_fecha'] != null) fechaCorta(s['proxima_fecha'] as String?),
        ].join(' o ')} (${_faltan(s['km_restantes'] as num?, s['dias_restantes'] as num?)})',
      if (estado == 'sin_dato' && !llantas) 'Toca ⋮ para capturar cuándo se hizo',
    ];
    return Card(
      color: estado == 'no_aplica' ? Colors.grey.withValues(alpha: 0.06) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (elegible)
            Checkbox(value: elegido, onChanged: (v) => alElegir(v ?? false))
          else
            Padding(padding: const EdgeInsets.all(12), child: Icon(icono, color: color, size: 24)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Text('${s['servicio']}', style: tema.textTheme.titleSmall)),
                Etiqueta(texto, color),
              ]),
              const SizedBox(height: 2),
              Text(lineas.join('\n'), style: tema.textTheme.bodySmall),
              if (llantas && alRevisar != null && estado != 'no_aplica') ...[
                const SizedBox(height: 6),
                FilledButton.tonalIcon(
                  onPressed: alRevisar,
                  icon: const Icon(Icons.tire_repair, size: 18),
                  label: const Text('Registrar revisión'),
                ),
              ],
              if (avance > 0 && estado != 'no_aplica') ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: avance.clamp(0, 1),
                  color: color,
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(3),
                ),
              ],
            ]),
          ),
          if (acciones != null)
            PopupMenuButton<String>(
              onSelected: acciones,
              itemBuilder: (_) => [
                if (estado != 'no_aplica')
                  PopupMenuItem(value: 'registrar', child: Text(llantas ? 'Registrar revisión' : 'Registrar último servicio')),
                if (s['en_ot_id'] != null) PopupMenuItem(value: 'ot', child: Text('Ver la ${s['en_ot']}')),
                if (estado == 'no_aplica')
                  const PopupMenuItem(value: 'aplica', child: Text('Sí aplica a esta unidad'))
                else if (estado != 'en_ot')
                  const PopupMenuItem(value: 'no_aplica', child: Text('No aplica a esta unidad')),
              ],
            )
          else
            const SizedBox(width: 8),
        ]),
      ),
    );
  }
}

class _DialogoUltimoServicio extends StatefulWidget {
  final Fila servicio;
  final num? kmActual;
  const _DialogoUltimoServicio({required this.servicio, this.kmActual});

  @override
  State<_DialogoUltimoServicio> createState() => _DialogoUltimoServicioState();
}

class _DialogoUltimoServicioState extends State<_DialogoUltimoServicio> {
  late DateTime _fecha = DateTime.tryParse('${widget.servicio['ultima_fecha'] ?? ''}') ?? DateUtils.dateOnly(DateTime.now());
  late final _km = TextEditingController(
      text: widget.servicio['ultimo_km'] != null ? '${(widget.servicio['ultimo_km'] as num).round()}' : '');

  bool get _pideKm => widget.servicio['cada_km'] != null;

  @override
  void dispose() {
    _km.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final km = num.tryParse(_km.text.replaceAll(',', '').trim());
    final listo = !_pideKm || km != null;
    return AlertDialog(
      title: Text('${widget.servicio['servicio']}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('¿Cuándo se hizo por última vez?', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 12),
        CampoFecha(
          etiqueta: 'Fecha',
          valor: fechaIso(_fecha),
          alCambiar: (v) {
            final d = v == null ? null : DateTime.tryParse(v);
            if (d != null && !d.isAfter(DateTime.now())) setState(() => _fecha = d);
          },
        ),
        if (_pideKm) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _km,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Kilometraje en ese servicio *',
              helperText: widget.kmActual == null ? null : 'Km actual: ${miles(widget.kmActual)}',
            ),
          ),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: listo ? () => Navigator.pop(context, (_pideKm ? km : null, _fecha)) : null, child: const Text('Guardar')),
      ],
    );
  }
}

// =====================================================================
// Plan de servicios (catálogo)
// =====================================================================
class PlanServiciosScreen extends StatefulWidget {
  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<Fila> Function()? cargar;
  const PlanServiciosScreen({super.key, this.cargar});

  @override
  State<PlanServiciosScreen> createState() => _PlanServiciosScreenState();
}

class _PlanServiciosScreenState extends State<PlanServiciosScreen> {
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() => (widget.cargar ?? DatosTaller.serviciosPreventivos)();

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _editar({Fila? s, String tipo = 'tractocamion'}) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogoServicio(servicio: s, tipo: tipo));
    if (ok == true) _recargar();
  }

  Future<void> _aviso(Fila d) async {
    final km = TextEditingController(text: '${((d['aviso_km'] as num?) ?? 2000).round()}');
    final dias = TextEditingController(text: '${d['aviso_dias'] ?? 7}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Cuándo avisar "por vencer"?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: km, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Km antes')),
          const SizedBox(height: 8),
          TextField(controller: dias, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Días antes')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Guardar')),
        ],
      ),
    );
    final vKm = num.tryParse(km.text.trim());
    final vDias = int.tryParse(dias.text.trim());
    Future.delayed(const Duration(seconds: 1), () {
      km.dispose();
      dias.dispose();
    });
    if (ok != true || !mounted) return;
    if (vKm == null || vDias == null) {
      avisar(context, 'Escribe números');
      return;
    }
    if (await intentar(context, () => DatosTaller.guardarAvisoPreventivo(vKm, vDias), exito: 'Aviso guardado')) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Plan de servicios'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editar(),
        icon: const Icon(Icons.add),
        label: const Text('Nuevo servicio'),
      ),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final d = snap.data!;
          final servicios = [for (final m in d['servicios'] as List) Map<String, dynamic>.from(m as Map)];
          Widget grupo(String titulo, String tipo) {
            final lista = servicios.where((s) => s['tipo_unidad'] == tipo).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                child: Row(children: [
                  Icon(iconoUnidad(tipo), color: colorUnidad(tipo)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(titulo, style: Theme.of(context).textTheme.titleMedium)),
                  TextButton.icon(onPressed: () => _editar(tipo: tipo), icon: const Icon(Icons.add), label: const Text('Agregar')),
                ]),
              ),
              if (lista.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Sin servicios'))),
              for (final s in lista)
                Card(
                  child: ListTile(
                    onTap: () => _editar(s: s),
                    enabled: true,
                    leading: Icon(s['activo'] == true ? Icons.event_repeat : Icons.pause_circle_outline,
                        color: s['activo'] == true ? colorUnidad(tipo) : Colors.grey),
                    title: Text('${s['nombre']}',
                        style: TextStyle(color: s['activo'] == true ? null : Colors.grey)),
                    subtitle: Text([
                      intervaloServicio(s),
                      if (s['sistema'] != null) '${s['sistema']}',
                      '${(s['tareas'] as List?)?.length ?? 0} tareas',
                      if (s['activo'] != true) 'pausado',
                    ].join(' · ')),
                    trailing: const Icon(Icons.edit_outlined),
                  ),
                ),
            ]);
          }

          return Angosto(
            ancho: 860,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: const Text('Aviso de "por vencer"'),
                    subtitle: Text('${miles(d['aviso_km'] as num?)} km o ${d['aviso_dias']} días antes. '
                        'Al vencer, taller recibe una notificación.'),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => _aviso(d),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text('Cada servicio vence por km o por días, lo que pase primero. Las tareas se copian a la OT preventiva.',
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                ),
                grupo('Tractos', 'tractocamion'),
                grupo('Cajas (solo por días)', 'caja'),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DialogoServicio extends StatefulWidget {
  final Fila? servicio;
  final String tipo;
  const _DialogoServicio({this.servicio, required this.tipo});

  @override
  State<_DialogoServicio> createState() => _DialogoServicioState();
}

class _DialogoServicioState extends State<_DialogoServicio> {
  late String _tipo = widget.servicio?['tipo_unidad'] as String? ?? widget.tipo;
  late final _nombre = TextEditingController(text: widget.servicio?['nombre'] as String?);
  late final _km = TextEditingController(
      text: widget.servicio?['cada_km'] == null ? '' : '${(widget.servicio!['cada_km'] as num).round()}');
  late final _dias = TextEditingController(text: widget.servicio?['cada_dias']?.toString() ?? '');
  late final _tareas =
      TextEditingController(text: [for (final t in (widget.servicio?['tareas'] as List? ?? const [])) '$t'].join('\n'));
  late String? _sistema = widget.servicio?['sistema'] as String?;
  late bool _activo = widget.servicio?['activo'] as bool? ?? true;
  bool _enviando = false;

  @override
  void dispose() {
    _nombre.dispose();
    _km.dispose();
    _dias.dispose();
    _tareas.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarServicioPreventivo({
        if (widget.servicio != null) 'id': widget.servicio!['id'],
        'nombre': _nombre.text,
        'tipo_unidad': _tipo,
        'cada_km': _tipo == 'caja' ? null : num.tryParse(_km.text.replaceAll(',', '').trim()),
        'cada_dias': int.tryParse(_dias.text.trim()),
        'sistema': _sistema,
        'tareas': [for (final t in _tareas.text.split('\n')) if (t.trim().isNotEmpty) t.trim()],
        'activo': _activo,
      }),
      exito: 'Servicio guardado',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lista = _tipo == 'caja' ? sistemasCaja : sistemas;
    return AlertDialog(
      title: Text(widget.servicio == null ? 'Nuevo servicio' : 'Editar servicio'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'tractocamion', label: Text('Tracto')),
              ButtonSegment(value: 'caja', label: Text('Caja')),
            ],
            selected: {_tipo},
            showSelectedIcon: false,
            onSelectionChanged: widget.servicio != null
                ? null
                : (s) => setState(() {
                      _tipo = s.first;
                      if (!(_tipo == 'caja' ? sistemasCaja : sistemas).contains(_sistema)) _sistema = null;
                    }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nombre,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nombre *'),
          ),
          const SizedBox(height: 8),
          Row(children: [
            if (_tipo != 'caja') ...[
              Expanded(
                child: TextField(
                  controller: _km,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Cada km'),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: TextField(
                controller: _dias,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Cada días'),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: lista.contains(_sistema) ? _sistema : null,
            decoration: const InputDecoration(labelText: 'Sistema'),
            items: [for (final s in lista) DropdownMenuItem(value: s, child: Text(s))],
            onChanged: (v) => setState(() => _sistema = v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _tareas,
            minLines: 3,
            maxLines: 8,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Tareas (una por renglón)', alignLabelWithHint: true),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Activo'),
            subtitle: const Text('Pausado: no cuenta ni avisa'),
            value: _activo,
            onChanged: (v) => setState(() => _activo = v),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}

// =====================================================================
// Cumplimiento del preventivo
// =====================================================================
class CumplimientoPreventivoScreen extends StatefulWidget {
  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<Fila> Function(DateTime desde, DateTime hasta)? cargar;
  const CumplimientoPreventivoScreen({super.key, this.cargar});

  @override
  State<CumplimientoPreventivoScreen> createState() => _CumplimientoPreventivoScreenState();
}

class _CumplimientoPreventivoScreenState extends State<CumplimientoPreventivoScreen> {
  DateTimeRange _rango = DateTimeRange(
    start: DateUtils.dateOnly(DateTime.now()).subtract(const Duration(days: 89)),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() => (widget.cargar ?? DatosTaller.reportePreventivo)(_rango.start, _rango.end);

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

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cumplimiento del preventivo'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final d = snap.data!;
          int n(String k) => (d[k] as num?)?.toInt() ?? 0;
          final hechos = n('hechos');
          final pct = hechos == 0 ? null : (n('a_tiempo') / hechos * 100).round();
          final tipos = [for (final m in d['tipos'] as List) Map<String, dynamic>.from(m as Map)];
          final lista = [for (final m in d['lista'] as List) Map<String, dynamic>.from(m as Map)];
          Widget cifra(String t, String v, [Color? c]) => SizedBox(
                width: 150,
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(v, style: tema.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold, color: c)),
                      Text(t, style: tema.textTheme.bodySmall),
                    ]),
                  ),
                ),
              );
          return Angosto(
            ancho: 900,
            child: ListView(padding: const EdgeInsets.all(12), children: [
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.date_range),
                  title: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                  trailing: const Icon(Icons.edit_calendar_outlined),
                  onTap: _elegirRango,
                ),
              ),
              const SizedBox(height: 8),
              Text('En el periodo', style: tema.textTheme.titleMedium),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                cifra('Servicios hechos', '$hechos'),
                cifra('A tiempo', pct == null ? '—' : '$pct %', const Color(0xFF2E7D32)),
                cifra('Tarde', '${n('tarde')}', n('tarde') > 0 ? const Color(0xFFEF6C00) : null),
              ]),
              const SizedBox(height: 16),
              Text('Hoy', style: tema.textTheme.titleMedium),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                cifra('Vencidos', '${n('vencidos_hoy')}', n('vencidos_hoy') > 0 ? const Color(0xFFC62828) : null),
                cifra('Por vencer', '${n('por_vencer_hoy')}', n('por_vencer_hoy') > 0 ? const Color(0xFFEF6C00) : null),
                cifra('Sin dato', '${n('sin_dato_hoy')}'),
              ]),
              const SizedBox(height: 16),
              Text('Preventivo contra correctivo (OT de STX)', style: tema.textTheme.titleMedium),
              Card(
                child: Column(children: [
                  if (tipos.isEmpty) const ListTile(title: Text('Sin OT en el periodo')),
                  for (final t in tipos)
                    ListTile(
                      leading: Icon(t['tipo'] == 'preventiva' ? Icons.event_repeat : Icons.build_outlined),
                      title: Text(t['tipo'] == 'preventiva' ? 'Preventivas' : 'Correctivas'),
                      subtitle: Text('${t['ots']} OT · \$${miles(t['costo'] as num?)}'
                          '${t['dias_promedio'] == null ? '' : ' · ${t['dias_promedio']} días en promedio'}'),
                    ),
                ]),
              ),
              const SizedBox(height: 16),
              Text('Servicios hechos', style: tema.textTheme.titleMedium),
              Card(
                child: Column(children: [
                  if (lista.isEmpty) const ListTile(title: Text('Sin servicios en el periodo')),
                  for (final h in lista)
                    ListTile(
                      dense: true,
                      leading: Icon(h['a_tiempo'] == false ? Icons.running_with_errors : Icons.task_alt,
                          color: h['a_tiempo'] == false ? const Color(0xFFEF6C00) : const Color(0xFF2E7D32)),
                      title: Text('${h['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${h['unidad']} · ${h['servicio']}'),
                      subtitle: Text([
                        fechaCorta(h['fecha'] as String?),
                        if (h['km'] != null) '${miles(h['km'] as num?)} km',
                        '${h['ot']}',
                        h['a_tiempo'] == false ? 'tarde' : 'a tiempo',
                      ].join(' · ')),
                    ),
                ]),
              ),
            ]),
          );
        },
      ),
    );
  }
}
