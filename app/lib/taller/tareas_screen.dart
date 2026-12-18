import 'dart:async';

import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';

/// Pantalla del mecánico que usa la app con su usuario (opcional):
/// su tarea en curso, su cola y las tareas sin asignar.
/// Lo normal es que taller marque las tareas desde el tablero.
class MisTareasScreen extends StatefulWidget {
  const MisTareasScreen({super.key});

  @override
  State<MisTareasScreen> createState() => _MisTareasScreenState();
}

class _MisTareasScreenState extends State<MisTareasScreen> {
  late Future<List<Fila>> _tareas = _cargar();
  String? _yo; // mi registro en personal de taller

  Future<List<Fila>> _cargar() async {
    final r = await Future.wait([DatosTaller.tareasAbiertas(), DatosTaller.mecanicos()]);
    _yo = r[1].where((m) => m['perfil_id'] == DatosTaller.miId).firstOrNull?['id'] as String?;
    return r[0];
  }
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
      _tareas = _cargar();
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
    return DefaultTabController(
      length: 2,
      child: FutureBuilder<List<Fila>>(
        future: _tareas,
        builder: (context, snap) {
          final todas = snap.data ?? const <Fila>[];
          final mias = _yo == null ? const <Fila>[] : todas.where((t) => t['mecanico_id'] == _yo).toList();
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
                  Tab(text: 'Sin asignar (${libres.length})'),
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
                              if (_yo == null)
                                const Card(
                                  child: ListTile(
                                    leading: Icon(Icons.info_outline),
                                    title: Text('Tu usuario no está en el personal de taller'),
                                    subtitle: Text('Taller marca tus tareas desde el tablero.'),
                                  ),
                                )
                              else if (enCurso != null)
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
                                          ? 'Tu cola está vacía: toma una en Sin asignar.'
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
                                  child: Text('No hay tareas sin asignar.', textAlign: TextAlign.center),
                                ),
                              for (final t in libres)
                                _TarjetaTarea(
                                  t: t,
                                  boton: FilledButton.tonalIcon(
                                    onPressed: _ocupado || _yo == null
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
    _ocupado = false;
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
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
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
                    if (sinAsignar.isNotEmpty) ...[
                      const SizedBox(height: 16),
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
                          Cronometro(minutosBase: (enCurso['minutos_trabajados'] as num?) ?? 0, corriendo: true),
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
