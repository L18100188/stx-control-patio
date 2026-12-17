import 'dart:async';

import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';

/// Pantalla del mecánico: su tarea en curso, su cola y las tareas libres.
class MisTareasScreen extends StatefulWidget {
  const MisTareasScreen({super.key});

  @override
  State<MisTareasScreen> createState() => _MisTareasScreenState();
}

class _MisTareasScreenState extends State<MisTareasScreen> {
  late Future<List<Fila>> _tareas = DatosTaller.tareasAbiertas();
  Timer? _auto;
  bool _ocupado = false;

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
    if (!mounted || _ocupado) return;
    setState(() {
      _tareas = DatosTaller.tareasAbiertas();
    });
  }

  Future<void> _hacer(Future<void> Function() accion, String exito) async {
    setState(() => _ocupado = true);
    await intentar(context, accion, exito: exito);
    if (!mounted) return;
    _ocupado = false;
    _recargar();
  }

  Future<void> _pausar(Fila t) async {
    final m = await elegirMotivoPausa(context);
    if (m != null && mounted) await _hacer(() => DatosTaller.pausarTarea('${t['id']}', m), 'Tarea en pausa');
  }

  Future<void> _terminar(Fila t) async {
    final nota = await pedirTexto(context, 'Terminar tarea', etiqueta: '¿Qué hiciste? (opcional)', boton: 'Terminar');
    if (nota != null && mounted) {
      await _hacer(
        () => DatosTaller.terminarTarea('${t['id']}', nota.isEmpty ? null : nota),
        'Terminada. Taller la revisará.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final yo = DatosTaller.miId;
    return DefaultTabController(
      length: 2,
      child: FutureBuilder<List<Fila>>(
        future: _tareas,
        builder: (context, snap) {
          final todas = snap.data ?? const <Fila>[];
          final mias = todas.where((t) => t['mecanico_id'] == yo).toList();
          final libres = todas.where((t) => t['estado'] == 'libre').toList()..sort(compararCola);
          final enCurso = mias.where((t) => t['estado'] == 'en_curso').firstOrNull;
          final cola = mias.where((t) => t['estado'] == 'asignada' || t['estado'] == 'en_pausa').toList()
            ..sort(compararCola);
          final revision = mias.where((t) => t['estado'] == 'por_revisar').toList();
          return Scaffold(
            appBar: AppBar(
              title: const Text('Mis tareas'),
              actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
              bottom: TabBar(
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white70,
                indicatorColor: Colors.white,
                labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                tabs: [
                  Tab(text: 'Mis tareas (${cola.length + (enCurso == null ? 0 : 1)})'),
                  Tab(text: 'Disponibles (${libres.length})'),
                ],
              ),
            ),
            body: !snap.hasData
                ? EstadoCarga(snap: snap, reintentar: _recargar)
                : TabBarView(
                    children: [
                      RefreshIndicator(
                        onRefresh: () async => _recargar(),
                        child: Angosto(
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                            children: [
                              if (enCurso != null)
                                _TareaEnCurso(
                                  t: enCurso,
                                  onPausar: _ocupado ? null : () => _pausar(enCurso),
                                  onTerminar: _ocupado ? null : () => _terminar(enCurso),
                                )
                              else
                                Card(
                                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                  child: ListTile(
                                    leading: const Icon(Icons.coffee_outlined),
                                    title: const Text('No tienes una tarea en curso'),
                                    subtitle: Text(
                                      cola.isNotEmpty
                                          ? 'Inicia la siguiente de tu cola.'
                                          : libres.isNotEmpty
                                          ? 'Tu cola está vacía: toma una en Disponibles.'
                                          : 'Tu cola está vacía.',
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 12),
                              if (cola.isNotEmpty) _Titulo('Mi cola (${cola.length})'),
                              for (final (i, t) in cola.indexed)
                                _TarjetaTarea(
                                  t: t,
                                  siguiente: i == 0 && enCurso == null,
                                  boton: FilledButton.icon(
                                    onPressed: _ocupado || enCurso != null
                                        ? null
                                        : () => _hacer(
                                            () => DatosTaller.iniciarTarea('${t['id']}'),
                                            t['estado'] == 'en_pausa' ? 'Tarea reanudada' : 'Tarea iniciada',
                                          ),
                                    icon: const Icon(Icons.play_arrow),
                                    label: Text(t['estado'] == 'en_pausa' ? 'Reanudar' : 'Iniciar'),
                                  ),
                                ),
                              if (revision.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                _Titulo('Esperando revisión de taller (${revision.length})'),
                                for (final t in revision) _TarjetaTarea(t: t),
                              ],
                            ],
                          ),
                        ),
                      ),
                      RefreshIndicator(
                        onRefresh: () async => _recargar(),
                        child: Angosto(
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                            children: [
                              if (libres.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.all(32),
                                  child: Text('No hay tareas libres por ahora.', textAlign: TextAlign.center),
                                ),
                              for (final t in libres)
                                _TarjetaTarea(
                                  t: t,
                                  boton: FilledButton.tonalIcon(
                                    onPressed: _ocupado
                                        ? null
                                        : () => _hacer(
                                            () => DatosTaller.tomarTarea('${t['id']}'),
                                            'La tarea quedó en tu cola',
                                          ),
                                    icon: const Icon(Icons.pan_tool_alt),
                                    label: const Text('Tomar'),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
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
  final VoidCallback? onPausar;
  final VoidCallback? onTerminar;
  const _TareaEnCurso({required this.t, this.onPausar, this.onTerminar});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    const naranja = Color(0xFFEF6C00);
    final est = (t['minutos_estimados'] as num?)?.toInt();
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
            const SizedBox(height: 12),
            Center(
              child: Cronometro(
                minutosBase: (t['minutos_trabajados'] as num?) ?? 0,
                corriendo: true,
                estilo: tema.textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (est != null) Center(child: Text('Estimado: ${duracion(est)}')),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: onPausar,
                    icon: const Icon(Icons.pause),
                    label: const Text('Pausar'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor: const Color(0xFF2E7D32),
                    ),
                    onPressed: onTerminar,
                    icon: const Icon(Icons.check),
                    label: const Text('Terminar'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TarjetaTarea extends StatelessWidget {
  final Fila t;
  final Widget? boton;
  final bool siguiente;
  const _TarjetaTarea({required this.t, this.boton, this.siguiente = false});

  @override
  Widget build(BuildContext context) {
    final (texto, color, icono) = estadoTarea(t['estado'] as String?);
    final est = (t['minutos_estimados'] as num?)?.toInt();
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
                if (((t['minutos_trabajados'] as num?) ?? 0) > 0)
                  Etiqueta('Llevas ${duracion(t['minutos_trabajados'] as num?)}', const Color(0xFF455A64)),
                if (est != null) Etiqueta('Estimado ${duracion(est)}', const Color(0xFF455A64)),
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
            if (boton != null) ...[const SizedBox(height: 10), Align(alignment: Alignment.centerRight, child: boton!)],
          ],
        ),
      ),
    );
  }
}

/// Tablero de taller: quién trabaja en qué, colas, libres y por revisar.
class TableroTallerScreen extends StatefulWidget {
  final PermisosOt permisos;
  const TableroTallerScreen({super.key, required this.permisos});

  @override
  State<TableroTallerScreen> createState() => _TableroTallerScreenState();
}

class _TableroTallerScreenState extends State<TableroTallerScreen> {
  late Future<(List<Fila>, List<Fila>)> _datos = _cargar();
  Timer? _auto;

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
    if (!mounted) return;
    setState(() {
      _datos = _cargar();
    });
  }

  Future<void> _abrirOt(Fila t) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => OtDetalleScreen(id: '${t['ot_id']}', permisos: widget.permisos),
      ),
    );
    _recargar();
  }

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
    if (await intentar(
      context,
      () => DatosTaller.ordenarCola('${m['id']}', [for (final t in lista) '${t['id']}']),
      exito: 'Orden guardado',
    )) {
      _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tablero de taller'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<(List<Fila>, List<Fila>)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (tareas, mecanicos) = snap.data!;
          final libres = tareas.where((t) => t['estado'] == 'libre').toList()..sort(compararCola);
          final revisar = tareas.where((t) => t['estado'] == 'por_revisar').toList();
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
                        Etiqueta(
                          '${tareas.where((t) => t['estado'] == 'en_curso').length} en curso',
                          const Color(0xFFEF6C00),
                          icono: Icons.play_circle_outline,
                        ),
                        Etiqueta(
                          '${libres.length} libres sin tomar',
                          const Color(0xFF607D8B),
                          icono: Icons.pan_tool_alt_outlined,
                        ),
                        Etiqueta(
                          '${revisar.length} por revisar',
                          const Color(0xFF8E24AA),
                          icono: Icons.fact_check_outlined,
                        ),
                      ],
                    ),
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
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _abrirOt(t),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                    const _Titulo('Mecánicos'),
                    if (mecanicos.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Aún no hay mecánicos. Dalos de alta en "Mecánicos".'),
                      ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final m in mecanicos)
                          SizedBox(
                            width: ancho,
                            child: _TarjetaMecanico(
                              m: m,
                              tareas: tareas.where((t) => t['mecanico_id'] == m['id']).toList(),
                              onTarea: _abrirOt,
                              onOrdenar: widget.permisos.administra ? _ordenar : null,
                            ),
                          ),
                      ],
                    ),
                    if (libres.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _Titulo('Libres sin tomar (${libres.length})'),
                      for (final t in libres)
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.pan_tool_alt_outlined),
                            title: Text('${t['descripcion']}'),
                            subtitle: Text(
                              '${t['folio_texto']} · ${unidadTexto(t)} · hace '
                              '${duracion(t['minutos_totales'] as num?)}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _abrirOt(t),
                          ),
                        ),
                    ],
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
  final void Function(Fila) onTarea;
  final void Function(Fila, List<Fila>)? onOrdenar;
  const _TarjetaMecanico({required this.m, required this.tareas, required this.onTarea, this.onOrdenar});

  @override
  Widget build(BuildContext context) {
    final enCurso = tareas.where((t) => t['estado'] == 'en_curso').firstOrNull;
    final cola = tareas.where((t) => t['estado'] == 'asignada' || t['estado'] == 'en_pausa').toList()
      ..sort(compararCola);
    final tema = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: enCurso != null ? const Color(0xFFEF6C00) : Colors.grey,
                  foregroundColor: Colors.white,
                  child: const Icon(Icons.handyman_outlined),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text('${m['nombre']}', style: tema.textTheme.titleMedium)),
                if (onOrdenar != null && cola.length > 1)
                  IconButton(
                    tooltip: 'Ordenar cola',
                    icon: const Icon(Icons.swap_vert),
                    onPressed: () => onOrdenar!(m, cola),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (enCurso != null)
              InkWell(
                onTap: () => onTarea(enCurso),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF6C00).withValues(alpha: 0.1),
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
                          Cronometro(minutosBase: (enCurso['minutos_trabajados'] as num?) ?? 0, corriendo: true),
                          if (enCurso['minutos_estimados'] != null)
                            Text(' / ${duracion(enCurso['minutos_estimados'] as num?)}'),
                        ],
                      ),
                    ],
                  ),
                ),
              )
            else
              Text('Sin tarea en curso', style: tema.textTheme.bodySmall),
            const SizedBox(height: 8),
            Text('En cola: ${cola.length}', style: tema.textTheme.labelLarge),
            for (final (i, t) in cola.take(4).indexed)
              InkWell(
                onTap: () => onTarea(t),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    '${i + 1}. ${t['descripcion']} (${t['unidad_numero']})'
                    '${t['estado'] == 'en_pausa' ? ' — en pausa' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            if (cola.length > 4) Text('… y ${cola.length - 4} más', style: tema.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
