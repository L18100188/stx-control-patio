import 'package:flutter/material.dart';

import '../data/repositorio.dart' show mensajeDeError;
import '../data/tiempo_real.dart';
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import 'datos_ops.dart';
import 'detalle_ops_screen.dart';
import 'jornada_screen.dart';
import 'lugares_screen.dart';
import 'mensajes_ops.dart';
import 'movimiento_ops_screen.dart';
import 'ordenes_screen.dart';
import 'pegar_lista_screen.dart';
import 'tabla_ops.dart';
import 'tablero_comun.dart';
import 'turno_ops_screen.dart';

/// Tablero de cruces (americano) o tablero nacional.
/// Un renglón por movimiento, con su estatus de documentos y de operación.
class TableroCrucesScreen extends StatefulWidget {
  final FuenteOps fuente;
  final bool tiempoReal;
  final bool opera; // false = solo consulta (facturación)
  final bool servicio; // servicio a cliente: da de alta solicitudes de STX
  final String area; // americano | nacional
  const TableroCrucesScreen(
      {super.key,
      this.fuente = const FuenteOps(),
      this.tiempoReal = true,
      this.opera = true,
      this.servicio = false,
      this.area = 'americano'});

  @override
  State<TableroCrucesScreen> createState() => _TableroCrucesScreenState();
}

enum _Periodo { ayer, hoy, manana, semana }

enum _Vista { activos, porAsignar, docs, listos, enRuta, atencion, terminados, todos }

class _TableroCrucesScreenState extends State<TableroCrucesScreen> {
  _Periodo _periodo = _Periodo.hoy;
  _Vista _vista = _Vista.activos;
  String _buscar = '';
  late String? _linea = widget.servicio ? 'STX' : null;
  String? _tipo;
  late Future<List<Fila>> _datos;
  EscuchaCambios? _escucha;
  List<Fila> _visibles = const [];
  bool _columnas = false; // vista por etapa (PC)
  bool _tabla = false; // vista simplificada (un renglón por movimiento)

  FuenteOps get _f => widget.fuente;
  bool get _nacional => widget.area == 'nacional';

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
    PreferenciaVista.leer('cruces_${widget.area}').then((v) {
      if (mounted) {
        setState(() {
          _tabla = v == VistaTablero.tabla;
          _columnas = v == VistaTablero.columnas;
        });
      }
    });
    _cargar();
    if (widget.tiempoReal) {
      try {
        _escucha = EscuchaCambios('ops-tablero-${widget.area}', ['ops_movimientos'], () {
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
    _datos = _f.tablero(d, h, area: widget.area);
  }

  void _recargar() => setState(_cargar);

  bool _pasaVista(Fila m) {
    final op = m['estado_op'];
    final e = etapaDe(m);
    return switch (_vista) {
      _Vista.activos => op != 'entregado' && op != 'cancelado',
      _Vista.porAsignar => e == Etapa.porAsignar && m['espera_tramo'] != true,
      _Vista.docs => e == Etapa.docs,
      _Vista.listos => e == Etapa.listos,
      _Vista.enRuta => e == Etapa.enRuta,
      _Vista.atencion => pideAtencion(m),
      _Vista.terminados => op == 'entregado' || op == 'cancelado',
      _Vista.todos => true,
    };
  }

  List<Fila> _filtrar(List<Fila> todos, {bool sinVista = false}) {
    final q = _buscar.trim().toUpperCase();
    return [
      for (final m in todos)
        if ((sinVista ? m['estado_op'] != 'cancelado' : _pasaVista(m)) &&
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
    final falta = faltantesDe(m);
    if (m['estado_docs'] == 'layout_pending' && falta.isNotEmpty) {
      avisar(context, 'Para avanzar de LAYOUT PENDING primero completa: ${falta.join(', ')}');
      return;
    }
    final si = await confirmar(context,
        titulo: '¿Avanzar ${m['folio']}?',
        mensaje: '${texto(m['caja']).isEmpty ? '' : 'Caja ${m['caja']}: '}'
            'pasar de ${estadosDocs[m['estado_docs']] ?? m['estado_docs']} a ${estadosDocs[sig]}.',
        boton: 'Avanzar');
    if (!si || !mounted) return;
    if (await intentar(context, () => _f.cambiarEstado('${m['id']}', 'docs', sig), exito: '${m['folio']}: ${estadosDocs[sig]}')) {
      _recargar();
    }
  }

  Future<void> _unidadesTsi() async {
    final hoy = DateTime.now();
    try {
      final r = await _f.recursos(hoy, 'nacional');
      final unidades = [for (final u in (r['unidades'] as List? ?? const [])) Map<String, dynamic>.from(u as Map)];
      if (!mounted) return;
      await mostrarTextoCopiable(context, 'Unidades libres (para Teams con TSI)', mensajeUnidadesTsi(unidades, hoy),
          copiado: 'Copiado: pégalo en Teams');
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_nacional ? 'Tablero nacional' : 'Tablero de cruces'),
        actions: [
          BotonVista(
            vista: _tabla ? VistaTablero.tabla : (_columnas ? VistaTablero.columnas : VistaTablero.tarjetas),
            columnas: MediaQuery.sizeOf(context).width >= anchoColumnas,
            alCambiar: (v) {
              setState(() {
                _tabla = v == VistaTablero.tabla;
                _columnas = v == VistaTablero.columnas;
              });
              PreferenciaVista.guardar('cruces_${widget.area}', v);
            },
          ),
          IconButton(
            tooltip: 'Mensaje para WhatsApp o correo (lo que está en pantalla)',
            icon: const Icon(Icons.forum_outlined),
            onPressed: () => _visibles.isEmpty
                ? avisar(context, 'No hay movimientos en pantalla')
                : mostrarMensajes(context, _visibles, inicial: TipoMensaje.docsListos),
          ),
          // Las asignaciones de TSI son viajes STX: las pega quien crea servicios (servicio, supervisor)
          if (widget.opera && (!_nacional || FuenteOps.comercial))
            IconButton(
              tooltip: _nacional ? 'Pegar lista (asignaciones de TSI)' : 'Pegar lista de asignaciones',
              icon: const Icon(Icons.content_paste_go),
              onPressed: () => _abrir(PegarListaScreen(fuente: _f, area: widget.area)),
            ),
          PopupMenuButton<String>(
            onSelected: (v) => switch (v) {
              'jornada' => _abrir(JornadaScreen(fuente: _f, area: widget.area)),
              'lugares' => _abrir(LugaresScreen(fuente: _f)),
              'ordenes' => _abrir(OrdenesScreen(fuente: _f, opera: widget.opera || widget.servicio)),
              'turno' => _abrir(TurnoOpsScreen(fuente: _f, area: widget.area)),
              'tsi' => _unidadesTsi(),
              _ => _recargar(),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                  value: 'ordenes', child: ListTile(leading: Icon(Icons.assignment_outlined), title: Text('Servicios armados'))),
              if (widget.opera || widget.servicio)
                const PopupMenuItem(value: 'lugares', child: ListTile(leading: Icon(Icons.place_outlined), title: Text('Lugares'))),
              if (widget.opera) ...[
                const PopupMenuItem(
                    value: 'turno', child: ListTile(leading: Icon(Icons.swap_horizontal_circle_outlined), title: Text('Entrega de turno'))),
                if (_nacional)
                  const PopupMenuItem(
                      value: 'tsi', child: ListTile(leading: Icon(Icons.groups_outlined), title: Text('Unidades libres / para TSI'))),
                const PopupMenuItem(
                    value: 'jornada', child: ListTile(leading: Icon(Icons.event_available), title: Text('Jornada de operadores'))),
              ],
              const PopupMenuItem(value: 'recargar', child: ListTile(leading: Icon(Icons.refresh), title: Text('Actualizar'))),
            ],
          ),
        ],
      ),
      floatingActionButton: widget.opera
          ? FloatingActionButton.extended(
              onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f, area: widget.area)),
              icon: const Icon(Icons.add),
              label: const Text('Nuevo'),
            )
          : widget.servicio
              ? FloatingActionButton.extended(
                  onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f, servicio: true, area: widget.area)),
                  icon: const Icon(Icons.add),
                  label: const Text('Nueva solicitud'),
                )
              : null,
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todos = snap.data!;
          final columnas = _columnas && MediaQuery.sizeOf(context).width >= anchoColumnas;
          final lista = _filtrar(todos, sinVista: columnas);
          _visibles = lista;
          final encabezado = _encabezado(todos, lista, columnas);
          if (_tabla) {
            return Column(children: [
              Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 4), child: encabezado),
              Expanded(
                child: TablaOps(
                  movimientos: lista,
                  alTocar: (m) =>
                      _abrir(DetalleOpsScreen(id: '${m['id']}', fuente: _f, opera: widget.opera, servicio: widget.servicio)),
                ),
              ),
            ]);
          }
          if (columnas) {
            return Column(children: [
              Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 4), child: encabezado),
              Expanded(
                child: ColumnasTablero(
                  movimientos: lista,
                  etapas: [Etapa.porAsignar, if (!_nacional) Etapa.docs, Etapa.listos, Etapa.enRuta, Etapa.entregado],
                  tarjeta: (m) => _tarjeta(m, compacta: true),
                ),
              ),
            ]);
          }
          return RefreshIndicator(
            onRefresh: () async {
              _recargar();
              await _datos;
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                encabezado,
                const SizedBox(height: 4),
                if (lista.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: Text('Sin movimientos con estos filtros')),
                  ),
                for (final m in lista) _tarjeta(m),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Periodo, contadores grandes, búsqueda y filtros.
  Widget _encabezado(List<Fila> todos, List<Fila> lista, bool columnas) {
    final lineas = {for (final m in todos) if (m['linea'] != null) '${m['linea']}', ?_linea}.toList()..sort();
    int n(bool Function(Fila) f) => todos.where(f).length;
    Contador contador(String t, _Vista v, Color c, IconData i, bool Function(Fila) f) => Contador(t, n(f), c, i,
        elegido: !columnas && _vista == v,
        alTocar: () => setState(() {
              _columnas = false;
              _vista = _vista == v ? _Vista.activos : v;
            }));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
      const SizedBox(height: 10),
      ResumenTablero(contadores: [
        contador('Por asignar', _Vista.porAsignar, Etapa.porAsignar.color, Etapa.porAsignar.icono,
            (m) => etapaDe(m) == Etapa.porAsignar && m['espera_tramo'] != true),
        if (!_nacional)
          contador('Docs pendientes', _Vista.docs, Etapa.docs.color, Etapa.docs.icono, (m) => etapaDe(m) == Etapa.docs),
        contador('En ruta', _Vista.enRuta, Etapa.enRuta.color, Etapa.enRuta.icono, (m) => etapaDe(m) == Etapa.enRuta),
        contador('Atención', _Vista.atencion, const Color(0xFFC62828), Icons.warning_amber_rounded, pideAtencion),
        contador('Entregados', _Vista.terminados, Etapa.entregado.color, Etapa.entregado.icono, (m) => etapaDe(m) == Etapa.entregado),
      ]),
      const SizedBox(height: 10),
      TextField(
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Buscar caja, guía, tracto, operador, cliente…',
          isDense: true,
        ),
        onChanged: (v) => setState(() => _buscar = v),
      ),
      const SizedBox(height: 8),
      if (!columnas)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (v, t) in const [
              (_Vista.activos, 'Activos'),
              (_Vista.porAsignar, 'Por asignar'),
              (_Vista.docs, 'Docs pendientes'),
              (_Vista.listos, 'Listos para salir'),
              (_Vista.enRuta, 'En ruta'),
              (_Vista.atencion, 'Atención'),
              (_Vista.terminados, 'Terminados'),
              (_Vista.todos, 'Todos'),
            ])
              if (!(_nacional && v == _Vista.docs))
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
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: DropdownButton<String?>(
            isExpanded: true,
            value: _tipo,
            hint: const Text('Todos los tipos'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Todos los tipos')),
              for (final t in _nacional ? tiposNacional : tiposAmericano)
                DropdownMenuItem(value: t, child: Text(tiposMovimiento[t] ?? t, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _tipo = v),
          ),
        ),
        Text('${lista.length} de ${todos.length}', style: Theme.of(context).textTheme.bodySmall),
      ]),
    ]);
  }

  Widget _tarjeta(Fila m, {bool compacta = false}) {
    final avc = avcEtiqueta(m);
    final cita = citaEtiqueta(m);
    final oferta = m['oferta'] is Map && (m['oferta'] as Map)['respuesta'] == 'pendiente' ? m['oferta'] as Map : null;
    return TarjetaOps(
      m: m,
      compacta: compacta,
      alTocar: () => _abrir(DetalleOpsScreen(id: '${m['id']}', fuente: _f, opera: widget.opera, servicio: widget.servicio)),
      alAvanzar: widget.opera ? () => _avanzarDocs(m) : null,
      extra: [
        if (avc != null) Etiqueta(avc.texto, avc.color, icono: Icons.event_outlined),
        if (m['inspeccionada'] == true) const Etiqueta('Inspeccionada', Color(0xFF2E7D32), icono: Icons.verified_outlined),
        if (m['forzado_motivo'] != null) const Etiqueta('Forzado', Color(0xFFC62828), icono: Icons.gpp_maybe_outlined),
        if (m['orden'] != null)
          Etiqueta('${m['orden']} · tramo ${m['orden_paso']} de ${m['orden_tramos']}', const Color(0xFF283593),
              icono: Icons.assignment_outlined),
        if (m['espera_tramo'] == true && m['estado_op'] == 'pendiente')
          const Etiqueta('Espera el tramo anterior', Colors.blueGrey, icono: Icons.hourglass_empty),
        if (cita != null && !pideAtencion(m)) Etiqueta(cita.texto, cita.color, icono: Icons.alarm),
        if (m['corto'] == true) const Etiqueta('Corto', Color(0xFF00838F), icono: Icons.timelapse),
        if (m['redondo'] == true) const Etiqueta('Redondo', Color(0xFF00838F), icono: Icons.loop),
        if (m['tipo'] == 'viaje_nacional' && m['unidad'] != null && m['carta_porte_lista'] != true &&
            m['estado_op'] != 'entregado' && m['estado_op'] != 'cancelado')
          const Etiqueta('Sin carta porte', Color(0xFF6A1B9A), icono: Icons.receipt_long_outlined),
        if (oferta != null) Etiqueta('Ofrecido a ${oferta['operador']}', const Color(0xFFEF6C00), icono: Icons.handshake_outlined),
      ],
    );
  }
}
