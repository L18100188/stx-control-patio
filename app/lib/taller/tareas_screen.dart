import 'dart:async';

import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';

/// Pantalla del mecánico que usa la app con su usuario (opcional).
/// Solo consulta: ve lo que le asignó taller. Los tiempos y costos son
/// internos de taller: el servidor no se los manda.
class MisTareasScreen extends StatefulWidget {
  const MisTareasScreen({super.key});

  @override
  State<MisTareasScreen> createState() => _MisTareasScreenState();
}

class _MisTareasScreenState extends State<MisTareasScreen> {
  late Future<List<Fila>> _tareas = _cargar();
  bool _ligado = true; // ¿su usuario está ligado al personal de taller?
  Timer? _auto;

  Future<List<Fila>> _cargar() async {
    final (ligado, tareas) = await DatosTaller.misTareasMecanico();
    _ligado = ligado;
    return tareas;
  }

  @override
  void initState() {
    super.initState();
    // Se actualiza sola cada 30 s (tareas nuevas, reasignaciones)
    _auto = Timer.periodic(const Duration(seconds: 30), (_) => _recargar());
  }

  @override
  void dispose() {
    _auto?.cancel();
    super.dispose();
  }

  void _recargar() {
    if (!mounted) return;
    setState(() {
      _tareas = _cargar();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis tareas'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<List<Fila>>(
        future: _tareas,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final mias = snap.data!;
          final enCurso = mias.where((t) => t['estado'] == 'en_curso').firstOrNull;
          final cola = mias.where((t) => t['estado'] == 'asignada' || t['estado'] == 'en_pausa').toList()
            ..sort(compararCola);
          final revision = mias.where((t) => t['estado'] == 'por_revisar').toList();
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: Angosto(
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  Card(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: ListTile(
                      leading: const Icon(Icons.info_outline),
                      title: Text(!_ligado
                          ? 'Tu usuario no está ligado al personal de taller'
                          : 'Aquí ves lo que te asignó taller'),
                      subtitle: Text(!_ligado
                          ? 'Pide al jefe de taller o a Alexis que te liguen en "Personal de taller".'
                          : 'El jefe o Alexis marcan cuándo empiezas, pausas y terminas.'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (enCurso != null) _TareaEnCurso(t: enCurso),
                  if (_ligado && enCurso == null)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('Sin tarea en curso.'),
                    ),
                  const SizedBox(height: 12),
                  if (cola.isNotEmpty) _Titulo('Siguen en tu cola (${cola.length})'),
                  for (final (i, t) in cola.indexed) _TarjetaTarea(t: t, siguiente: i == 0 && enCurso == null),
                  if (_ligado && cola.isEmpty)
                    const Padding(padding: EdgeInsets.all(8), child: Text('Tu cola está vacía.')),
                  if (revision.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _Titulo('Esperando revisión de taller (${revision.length})'),
                    for (final t in revision) _TarjetaTarea(t: t),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Titulo extends StatelessWidget {
  final String texto;
  const _Titulo(this.texto);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
    child: Text(texto, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _TareaEnCurso extends StatelessWidget {
  final Fila t;
  const _TareaEnCurso({required this.t});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    const naranja = Color(0xFFEF6C00);
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: naranja, width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.play_circle, color: naranja),
                SizedBox(width: 6),
                Text(
                  'EN CURSO',
                  style: TextStyle(color: naranja, fontWeight: FontWeight.bold, letterSpacing: 1),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('${t['descripcion']}', style: tema.textTheme.titleLarge),
            Text('${t['folio_texto']} · ${unidadTexto(t)}'),
          ],
        ),
      ),
    );
  }
}

class _TarjetaTarea extends StatelessWidget {
  final Fila t;
  final bool siguiente;
  const _TarjetaTarea({required this.t, this.siguiente = false});

  @override
  Widget build(BuildContext context) {
    final (texto, color, icono) = estadoTarea(t['estado'] as String?);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('${t['descripcion']}', style: Theme.of(context).textTheme.titleMedium)),
                if (t['prioridad'] == 'urgente')
                  const Etiqueta('Urgente', Color(0xFFC62828), icono: Icons.priority_high),
              ],
            ),
            const SizedBox(height: 2),
            Text('${t['folio_texto']} · ${unidadTexto(t)}'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Etiqueta(siguiente ? 'Siguiente' : texto, siguiente ? const Color(0xFF2E7D32) : color, icono: icono),
              ],
            ),
            if (t['estado'] == 'en_pausa' && t['motivo_pausa'] != null) ...[
              const SizedBox(height: 6),
              Text('Pausa: ${t['motivo_pausa']}'),
            ],
            if (t['motivo_regreso'] != null && t['estado'] == 'asignada') ...[
              const SizedBox(height: 6),
              Text(
                'Corregir: ${t['motivo_regreso']}',
                style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tablero de taller: el jefe o Alexis ven quién trabaja en qué y marcan
/// las tareas a nombre de cada mecánico (empezar, pausar, terminada).
class TableroTallerScreen extends StatefulWidget {
  final PermisosOt permisos;
  const TableroTallerScreen({super.key, required this.permisos});

  @override
  State<TableroTallerScreen> createState() => _TableroTallerScreenState();
}

class _TableroTallerScreenState extends State<TableroTallerScreen> {
  late Future<(List<Fila>, List<Fila>)> _datos = _cargar();
  Timer? _auto;
  bool _ocupado = false;

  Future<(List<Fila>, List<Fila>)> _cargar() async {
    final r = await Future.wait([DatosTaller.tareasAbiertas(), DatosTaller.mecanicos()]);
    return (r[0], r[1]);
  }

  @override
  void initState() {
    super.initState();
    _auto = Timer.periodic(const Duration(seconds: 30), (_) => _recargar());
  }

  @override
  void dispose() {
    _auto?.cancel();
    super.dispose();
  }

  void _recargar() {
    if (!mounted || _ocupado) return;
    setState(() {
      _datos = _cargar();
    });
  }

  /// Corre una acción sin que la recarga automática interrumpa.
  Future<void> _hacer(Future<bool> Function() accion) async {
    setState(() => _ocupado = true);
    final cambio = await accion();
    if (!mounted) return;
    // setState: si se cerró la ventana sin elegir nada, los botones se vuelven a activar
    setState(() => _ocupado = false);
    if (cambio) _recargar();
  }

  Future<void> _abrirOt(Fila t) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => OtDetalleScreen(id: '${t['ot_id']}', permisos: widget.permisos)),
    );
    _recargar();
  }

  void _acciones(Fila t, List<Fila> personal) => _hacer(
      () => accionesTareaTaller(context, t, personal: personal, abrirOt: () => _abrirOt(t)));

  Future<void> _ordenar(Fila m, List<Fila> cola) async {
    final lista = [...cola];
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text('Cola de ${m['nombre']}'),
          content: SizedBox(
            width: 460,
            height: 360,
            child: ReorderableListView(
              buildDefaultDragHandles: true,
              onReorder: (a, b) => set(() {
                if (b > a) b--;
                lista.insert(b, lista.removeAt(a));
              }),
              children: [
                for (final (i, t) in lista.indexed)
                  ListTile(
                    key: ValueKey(t['id']),
                    leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
                    title: Text('${t['descripcion']}'),
                    subtitle: Text('${t['folio_texto']} · ${unidadTexto(t)}'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Guardar orden')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _hacer(() => intentar(
          context,
          () => DatosTaller.ordenarCola('${m['id']}', [for (final t in lista) '${t['id']}']),
          exito: 'Orden guardado',
        ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tablero de taller'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: () {
              _ocupado = false;
              _recargar();
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<(List<Fila>, List<Fila>)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (tareas, personal) = snap.data!;
          final sinAsignar = tareas.where((t) => t['estado'] == 'libre').toList()..sort(compararCola);
          final revisar = tareas.where((t) => t['estado'] == 'por_revisar').toList();
          final trabajando = tareas.where((t) => t['estado'] == 'en_curso').length;
          // Primero quien trabaja, luego quien tiene cola, luego el resto
          int carga(Fila m) {
            final suyas = tareas.where((t) => t['mecanico_id'] == m['id']);
            if (suyas.any((t) => t['estado'] == 'en_curso')) return 0;
            return suyas.isNotEmpty ? 1 : 2;
          }

          final orden = [...personal]..sort((a, b) => carga(a).compareTo(carga(b)));
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: LayoutBuilder(
              builder: (context, c) {
                final columnas = c.maxWidth > 1100 ? 3 : (c.maxWidth > 700 ? 2 : 1);
                final ancho = (c.maxWidth - 24 - 12 * (columnas - 1)) / columnas;
                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(12),
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Etiqueta('$trabajando de ${personal.length} trabajando', const Color(0xFFEF6C00),
                            icono: Icons.play_circle_outline),
                        Etiqueta('${sinAsignar.length} sin asignar', const Color(0xFF607D8B),
                            icono: Icons.pan_tool_alt_outlined),
                        if (revisar.isNotEmpty)
                          Etiqueta('${revisar.length} por revisar', const Color(0xFF8E24AA),
                              icono: Icons.fact_check_outlined),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('Toca una tarea para empezarla, pausarla, terminarla o reasignarla.',
                        style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 12),
                    if (revisar.isNotEmpty) ...[
                      const _Titulo('Por revisar'),
                      for (final t in revisar)
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.fact_check_outlined, color: Color(0xFF8E24AA)),
                            title: Text('${t['descripcion']}'),
                            subtitle: Text(
                              '${t['folio_texto']} · ${unidadTexto(t)} · ${t['mecanico'] ?? ''}'
                              '${t['nota_mecanico'] != null ? '\n${t['nota_mecanico']}' : ''}',
                            ),
                            trailing: const Icon(Icons.more_vert),
                            onTap: _ocupado ? null : () => _acciones(t, personal),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                    if (sinAsignar.isNotEmpty) ...[
                      _Titulo('Sin asignar (${sinAsignar.length})'),
                      for (final t in sinAsignar)
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.pan_tool_alt_outlined),
                            title: Text('${t['descripcion']}'),
                            subtitle: Text(
                              '${t['folio_texto']} · ${unidadTexto(t)} · hace '
                              '${duracion(t['minutos_totales'] as num?)}',
                            ),
                            trailing: TextButton.icon(
                              onPressed: _ocupado ? null : () => _acciones(t, personal),
                              icon: const Icon(Icons.person_add_alt),
                              label: const Text('Asignar'),
                            ),
                            onTap: _ocupado ? null : () => _acciones(t, personal),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                    const _Titulo('Personal de taller'),
                    if (personal.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Aún no hay personal. Agrégalo en "Personal de taller".'),
                      ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final m in orden)
                          SizedBox(
                            key: ValueKey('${m['id']}'),
                            width: ancho,
                            child: _TarjetaMecanico(
                              m: m,
                              tareas: tareas.where((t) => t['mecanico_id'] == m['id']).toList(),
                              ocupado: _ocupado,
                              onTarea: (t) => _acciones(t, personal),
                              onEmpezar: (t) => _hacer(() => empezarTarea(context, t)),
                              onPausar: (t) => _hacer(() => pausarTareaTaller(context, t)),
                              onTerminar: (t) => _hacer(() => aprobarTarea(context, t)),
                              onOrdenar: _ordenar,
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _TarjetaMecanico extends StatelessWidget {
  final Fila m;
  final List<Fila> tareas;
  final bool ocupado;
  final void Function(Fila) onTarea;
  final void Function(Fila) onEmpezar;
  final void Function(Fila) onPausar;
  final void Function(Fila) onTerminar;
  final void Function(Fila, List<Fila>) onOrdenar;
  const _TarjetaMecanico({
    required this.m,
    required this.tareas,
    required this.ocupado,
    required this.onTarea,
    required this.onEmpezar,
    required this.onPausar,
    required this.onTerminar,
    required this.onOrdenar,
  });

  @override
  Widget build(BuildContext context) {
    final enCurso = tareas.where((t) => t['estado'] == 'en_curso').firstOrNull;
    final cola = tareas.where((t) => t['estado'] == 'asignada' || t['estado'] == 'en_pausa').toList()
      ..sort(compararCola);
    final siguiente = cola.firstOrNull;
    final tema = Theme.of(context);
    const naranja = Color(0xFFEF6C00);
    return Card(
      shape: enCurso == null
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12), side: const BorderSide(color: naranja, width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: enCurso != null ? naranja : Colors.grey,
                  foregroundColor: Colors.white,
                  child: const Icon(Icons.engineering_outlined),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${m['nombre']}', style: tema.textTheme.titleMedium),
                    Text(enCurso != null ? 'Trabajando' : (cola.isEmpty ? 'Libre, sin tareas' : 'Sin tarea en curso'),
                        style: tema.textTheme.bodySmall),
                  ]),
                ),
                if (cola.length > 1)
                  IconButton(
                    tooltip: 'Ordenar cola',
                    icon: const Icon(Icons.swap_vert),
                    onPressed: ocupado ? null : () => onOrdenar(m, cola),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (enCurso != null)
              InkWell(
                onTap: ocupado ? null : () => onTarea(enCurso),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: naranja.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${enCurso['descripcion']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('${enCurso['folio_texto']} · ${unidadTexto(enCurso)}'),
                      Row(
                        children: [
                          const Icon(Icons.timer_outlined, size: 16),
                          const SizedBox(width: 4),
                          Cronometro(
                              key: ValueKey('${enCurso['id']}'),
                              minutosBase: (enCurso['minutos_trabajados'] as num?) ?? 0,
                              corriendo: true),
                          if (enCurso['minutos_estimados'] != null)
                            Text(' / ${duracion(enCurso['minutos_estimados'] as num?)}'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: ocupado ? null : () => onPausar(enCurso),
                            icon: const Icon(Icons.pause),
                            label: const Text('Pausar'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2E7D32)),
                            onPressed: ocupado ? null : () => onTerminar(enCurso),
                            icon: const Icon(Icons.check),
                            label: const Text('Terminada'),
                          ),
                        ),
                      ]),
                    ],
                  ),
                ),
              )
            else if (siguiente != null && !puedeTrabajarOt(siguiente['estado_ot'] as String?))
              Text('Siguiente: ${siguiente['descripcion']} (falta autorizar la ${siguiente['folio_texto']})',
                  style: tema.textTheme.bodySmall)
            else if (siguiente != null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: ocupado ? null : () => onEmpezar(siguiente),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    '${siguiente['estado'] == 'en_pausa' ? 'Reanudar' : 'Empezar'}: ${siguiente['descripcion']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            if (cola.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('En cola: ${cola.length}', style: tema.textTheme.labelLarge),
              for (final (i, t) in cola.take(5).indexed)
                InkWell(
                  onTap: ocupado ? null : () => onTarea(t),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      '${i + 1}. ${t['descripcion']} (${t['unidad_numero']})'
                      '${t['estado'] == 'en_pausa' ? ' — en pausa: ${t['motivo_pausa'] ?? ''}' : ''}'
                      '${t['motivo_regreso'] != null && t['estado'] == 'asignada' ? ' — corregir' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              if (cola.length > 5) Text('… y ${cola.length - 5} más', style: tema.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

/// Órdenes abiertas para el mecánico: qué unidades están en taller y qué
/// se les hace. Sin costos, proveedor ni tiempos.
class OtAbiertasMecanicoScreen extends StatefulWidget {
  const OtAbiertasMecanicoScreen({super.key});

  @override
  State<OtAbiertasMecanicoScreen> createState() => _OtAbiertasMecanicoScreenState();
}

class _OtAbiertasMecanicoScreenState extends State<OtAbiertasMecanicoScreen> {
  late Future<List<Fila>> _lista = DatosTaller.otAbiertasMecanico();
  String _buscar = '';

  void _recargar() => setState(() {
        _lista = DatosTaller.otAbiertasMecanico();
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Órdenes abiertas'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<List<Fila>>(
        future: _lista,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final q = _buscar.trim().toUpperCase();
          final lista = snap.data!
              .where((o) =>
                  q.isEmpty ||
                  [o['folio_texto'], o['unidad_numero'], o['falla'], o['sistema']]
                      .any((x) => (x ?? '').toString().toUpperCase().contains(q)))
              .toList();
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: Angosto(
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  TextField(
                    decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search), hintText: 'Buscar por folio, unidad o falla'),
                    onChanged: (v) => setState(() => _buscar = v),
                  ),
                  const SizedBox(height: 8),
                  if (lista.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('No hay órdenes abiertas.', textAlign: TextAlign.center),
                    ),
                  for (final o in lista) _TarjetaOtMecanico(o: o),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TarjetaOtMecanico extends StatelessWidget {
  final Fila o;
  const _TarjetaOtMecanico({required this.o});

  @override
  Widget build(BuildContext context) {
    final (texto, color, icono) = estadoOt(o['estado'] as String?);
    final tareas = [for (final t in (o['tareas'] as List? ?? const [])) Map<String, dynamic>.from(t as Map)];
    final unidad = [unidadTexto(o), o['marca'], o['modelo']].where((x) => x != null).join(' · ');
    return Card(
      child: ExpansionTile(
        shape: const Border(),
        title: Text('${o['folio_texto']} · $unidad'),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(spacing: 6, runSpacing: 4, children: [
            Etiqueta(texto, color, icono: icono),
            if (o['prioridad'] == 'urgente') const Etiqueta('Urgente', Color(0xFFC62828), icono: Icons.priority_high),
            if (o['externo'] == true) const Etiqueta('Taller externo', Color(0xFF6D4C41)),
          ]),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (o['sistema'] != null) Text('Sistema: ${o['sistema']}'),
          Text('Falla: ${o['falla'] ?? '—'}'),
          if (o['diagnostico'] != null) Text('Diagnóstico: ${o['diagnostico']}'),
          const SizedBox(height: 8),
          Text('Tareas', style: Theme.of(context).textTheme.titleSmall),
          if (tareas.isEmpty) const Text('Sin tareas todavía.'),
          for (final t in tareas)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Icon(estadoTarea(t['estado'] as String?).$3, size: 18, color: estadoTarea(t['estado'] as String?).$2),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('${t['descripcion']} — ${t['mecanico'] ?? 'Sin asignar'} '
                      '(${estadoTarea(t['estado'] as String?).$1})'),
                ),
              ]),
            ),
        ],
      ),
    );
  }
}
