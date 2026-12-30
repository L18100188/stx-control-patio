import 'package:flutter/material.dart';

import '../data/tiempo_real.dart';
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import '../util.dart';
import 'datos_ops.dart';
import 'detalle_ops_screen.dart';
import 'jornada_screen.dart';
import 'lugares_screen.dart';
import 'mensajes_ops.dart';
import 'movimiento_ops_screen.dart';
import 'pegar_lista_screen.dart';

/// Tablero de cruces: reemplaza la hoja de estatus de documentos.
/// Un renglón por movimiento, con su estatus de documentos y de operación.
class TableroCrucesScreen extends StatefulWidget {
  final FuenteOps fuente;
  final bool tiempoReal;
  final bool opera; // false = solo consulta (facturación)
  final bool servicio; // servicio a cliente: da de alta solicitudes de STX
  const TableroCrucesScreen(
      {super.key, this.fuente = const FuenteOps(), this.tiempoReal = true, this.opera = true, this.servicio = false});

  @override
  State<TableroCrucesScreen> createState() => _TableroCrucesScreenState();
}

enum _Periodo { ayer, hoy, manana, semana }

enum _Vista { activos, porAsignar, docs, terminados, todos }

class _TableroCrucesScreenState extends State<TableroCrucesScreen> {
  _Periodo _periodo = _Periodo.hoy;
  _Vista _vista = _Vista.activos;
  String _buscar = '';
  late String? _linea = widget.servicio ? 'STX' : null;
  String? _tipo;
  late Future<List<Fila>> _datos;
  EscuchaCambios? _escucha;
  List<Fila> _visibles = const [];

  FuenteOps get _f => widget.fuente;

  (DateTime, DateTime) get _rango {
    final h = DateTime.now();
    final hoy = DateTime(h.year, h.month, h.day);
    return switch (_periodo) {
      _Periodo.ayer => (hoy.subtract(const Duration(days: 1)), hoy.subtract(const Duration(days: 1))),
      _Periodo.hoy => (hoy, hoy),
      _Periodo.manana => (hoy.add(const Duration(days: 1)), hoy.add(const Duration(days: 1))),
      _Periodo.semana => (hoy.subtract(Duration(days: hoy.weekday - 1)), hoy.add(Duration(days: 7 - hoy.weekday))),
    };
  }

  @override
  void initState() {
    super.initState();
    _cargar();
    if (widget.tiempoReal) {
      try {
        _escucha = EscuchaCambios('ops-tablero', ['ops_movimientos'], () {
          if (mounted) setState(_cargar);
        });
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _escucha?.cerrar();
    super.dispose();
  }

  void _cargar() {
    final (d, h) = _rango;
    _datos = _f.tablero(d, h, area: 'americano');
  }

  void _recargar() => setState(_cargar);

  bool _pasaVista(Fila m) {
    final op = m['estado_op'];
    return switch (_vista) {
      _Vista.activos => op != 'entregado' && op != 'cancelado',
      _Vista.porAsignar => op == 'pendiente',
      _Vista.docs => m['estado_docs'] != null &&
          !const {'paper_ready', 'ready', 'crossing', 'closed'}.contains(m['estado_docs']) &&
          op != 'cancelado',
      _Vista.terminados => op == 'entregado' || op == 'cancelado',
      _Vista.todos => true,
    };
  }

  List<Fila> _filtrar(List<Fila> todos) {
    final q = _buscar.trim().toUpperCase();
    return [
      for (final m in todos)
        if (_pasaVista(m) &&
            (_linea == null || m['linea'] == _linea) &&
            (_tipo == null || m['tipo'] == _tipo) &&
            (q.isEmpty ||
                [m['folio'], m['caja'], m['guia'], m['unidad'], m['operador'], m['operador2'], m['cliente'], m['destino'], m['origen']]
                    .any((x) => texto(x).toUpperCase().contains(q))))
          m
    ];
  }

  Future<void> _abrir(Widget w) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => w));
    if (mounted) _recargar();
  }

  Future<void> _avanzarDocs(Fila m) async {
    final orden = estadosDocs.keys.toList();
    final i = orden.indexOf('${m['estado_docs']}');
    if (i < 0 || i >= orden.length - 1) return;
    final sig = orden[i + 1];
    if (await intentar(context, () => _f.cambiarEstado('${m['id']}', 'docs', sig), exito: '${m['folio']}: ${estadosDocs[sig]}')) {
      _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tablero de cruces'),
        actions: [
          IconButton(
            tooltip: 'Mensaje para WhatsApp o correo (lo que está en pantalla)',
            icon: const Icon(Icons.forum_outlined),
            onPressed: () => _visibles.isEmpty
                ? avisar(context, 'No hay movimientos en pantalla')
                : mostrarMensajes(context, _visibles, inicial: TipoMensaje.docsListos),
          ),
          if (widget.opera)
            IconButton(
              tooltip: 'Pegar lista de asignaciones',
              icon: const Icon(Icons.content_paste_go),
              onPressed: () => _abrir(PegarListaScreen(fuente: _f)),
            ),
          if (widget.opera)
            PopupMenuButton<String>(
            onSelected: (v) => switch (v) {
              'jornada' => _abrir(JornadaScreen(fuente: _f)),
              'lugares' => _abrir(LugaresScreen(fuente: _f)),
              _ => _recargar(),
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'jornada', child: ListTile(leading: Icon(Icons.event_available), title: Text('Jornada de operadores'))),
              PopupMenuItem(value: 'lugares', child: ListTile(leading: Icon(Icons.place_outlined), title: Text('Lugares'))),
              PopupMenuItem(value: 'recargar', child: ListTile(leading: Icon(Icons.refresh), title: Text('Actualizar'))),
            ],
          ),
        ],
      ),
      floatingActionButton: widget.opera
          ? FloatingActionButton.extended(
              onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f)),
              icon: const Icon(Icons.add),
              label: const Text('Nuevo'),
            )
          : widget.servicio
              ? FloatingActionButton.extended(
                  onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f, servicio: true)),
                  icon: const Icon(Icons.add),
                  label: const Text('Nueva solicitud'),
                )
              : null,
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todos = snap.data!;
          final lista = _filtrar(todos);
          _visibles = lista;
          final lineas = {for (final m in todos) if (m['linea'] != null) '${m['linea']}', ?_linea}.toList()..sort();
          return RefreshIndicator(
            onRefresh: () async {
              _recargar();
              await _datos;
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final (p, t) in const [
                    (_Periodo.ayer, 'Ayer'),
                    (_Periodo.hoy, 'Hoy'),
                    (_Periodo.manana, 'Mañana'),
                    (_Periodo.semana, 'Semana')
                  ])
                    ChoiceChip(
                      label: Text(t),
                      selected: _periodo == p,
                      onSelected: (_) => setState(() {
                        _periodo = p;
                        _cargar();
                      }),
                    ),
                ]),
                const SizedBox(height: 8),
                _Resumen(todos: todos),
                const SizedBox(height: 8),
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Buscar caja, guía, tracto, operador, cliente…',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _buscar = v),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final (v, t) in const [
                      (_Vista.activos, 'Activos'),
                      (_Vista.porAsignar, 'Por asignar'),
                      (_Vista.docs, 'Docs pendientes'),
                      (_Vista.terminados, 'Terminados'),
                      (_Vista.todos, 'Todos'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(label: Text(t), selected: _vista == v, onSelected: (_) => setState(() => _vista = v)),
                      ),
                  ]),
                ),
                const SizedBox(height: 6),
                Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  DropdownButton<String?>(
                    value: _linea,
                    hint: const Text('Todas las líneas'),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('Todas las líneas')),
                      for (final l in lineas) DropdownMenuItem(value: l, child: Text(l)),
                    ],
                    onChanged: (v) => setState(() => _linea = v),
                  ),
                  DropdownButton<String?>(
                    value: _tipo,
                    hint: const Text('Todos los tipos'),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('Todos los tipos')),
                      for (final e in tiposMovimiento.entries)
                        if (e.key != 'viaje_nacional') DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => _tipo = v),
                  ),
                  Text('${lista.length} de ${todos.length}', style: Theme.of(context).textTheme.bodySmall),
                ]),
                const SizedBox(height: 4),
                if (lista.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: Text('Sin movimientos con estos filtros')),
                  ),
                for (final m in lista)
                  _TarjetaMovimiento(
                    m: m,
                    alTocar: () => _abrir(DetalleOpsScreen(id: '${m['id']}', fuente: _f, opera: widget.opera, servicio: widget.servicio)),
                    alAvanzar: widget.opera ? () => _avanzarDocs(m) : null,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Resumen extends StatelessWidget {
  final List<Fila> todos;
  const _Resumen({required this.todos});

  @override
  Widget build(BuildContext context) {
    int n(bool Function(Fila) f) => todos.where(f).length;
    final datos = [
      ('Por asignar', n((m) => m['estado_op'] == 'pendiente'), colorOp('pendiente')),
      (
        'Docs pendientes',
        n((m) =>
            m['estado_docs'] != null &&
            !const {'paper_ready', 'ready', 'crossing', 'closed'}.contains(m['estado_docs']) &&
            m['estado_op'] != 'cancelado'),
        colorDocs('layout_pending')
      ),
      ('Docs listos', n((m) => m['estado_docs'] == 'paper_ready'), colorDocs('paper_ready')),
      ('En ruta', n((m) => const {'en_camino', 'en_aduana', 'cruzando'}.contains(m['estado_op'])), colorOp('en_camino')),
      ('Entregados', n((m) => m['estado_op'] == 'entregado'), colorOp('entregado')),
      ('AVC vencido', n((m) => m['avc_estado'] == 'vencido'), const Color(0xFFC62828)),
    ];
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final (t, v, c) in datos)
        Container(
          width: 112,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: c.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.withValues(alpha: 0.35)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$v', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c)),
            Text(t, style: const TextStyle(fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
    ]);
  }
}

class _TarjetaMovimiento extends StatelessWidget {
  final Fila m;
  final VoidCallback alTocar;
  final VoidCallback? alAvanzar;
  const _TarjetaMovimiento({required this.m, required this.alTocar, required this.alAvanzar});

  @override
  Widget build(BuildContext context) {
    final docs = m['estado_docs'] as String?;
    final avc = avcEtiqueta(m);
    final desde = DateTime.tryParse(texto(m['docs_desde']));
    final ruta = rutaTexto(m);
    final detalle = [
      if (m['carga'] == 'trompo') 'Trompo' else 'Caja ${texto(m['caja'])}${m['carga'] == 'vacia' ? ' (vacía)' : ''}',
      if (m['linea'] != null) texto(m['linea']),
      if (m['cliente'] != null) texto(m['cliente']),
      if (m['guia'] != null) 'Ref ${m['guia']}',
    ].join(' · ');
    final abierto = docs != null && docs != 'closed' && m['estado_op'] != 'cancelado';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: alTocar,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(iconoTipo(m['tipo'] as String?), size: 18),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${m['folio']} · ${tiposMovimiento[m['tipo']] ?? ''}${m['sentido'] != null ? ' ${texto(m['sentido']).toUpperCase()}' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (m['hora_cita'] != null) ...[
                    const SizedBox(width: 6),
                    Text(texto(m['hora_cita']).substring(0, 5), style: Theme.of(context).textTheme.bodySmall),
                  ],
                ]),
                const SizedBox(height: 2),
                Text(detalle, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (ruta.isNotEmpty) Text(ruta, style: Theme.of(context).textTheme.bodySmall),
                Text(asignacionTexto(m),
                    style: TextStyle(
                        color: m['unidad'] == null ? colorOp('pendiente') : null,
                        fontWeight: m['unidad'] == null ? FontWeight.w600 : null)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  Etiqueta(estadosOp[m['estado_op']] ?? texto(m['estado_op']), colorOp(m['estado_op'] as String?)),
                  if (docs != null)
                    Etiqueta(
                      '${estadosDocs[docs]}${desde != null && abierto ? ' · ${duracionDesde(desde)}' : ''}',
                      colorDocs(docs),
                      icono: Icons.description_outlined,
                    ),
                  if (avc != null) Etiqueta(avc.texto, avc.color, icono: Icons.event_outlined),
                  if (m['inspeccionada'] == true) const Etiqueta('Inspeccionada', Color(0xFF2E7D32), icono: Icons.verified_outlined),
                  if (m['forzado_motivo'] != null) const Etiqueta('Forzado', Color(0xFFC62828), icono: Icons.gpp_maybe_outlined),
                ]),
              ]),
            ),
            if (abierto && alAvanzar != null)
              IconButton(
                tooltip: 'Siguiente estatus de documentos',
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: alAvanzar,
              ),
          ]),
        ),
      ),
    );
  }
}
