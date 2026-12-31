import 'package:flutter/material.dart';

import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaIso;
import '../util.dart';
import 'clientes_screen.dart' show preguntarAltaCliente;
import 'datos_ops.dart';
import 'detalle_ops_screen.dart';
import 'mensajes_ops.dart';
import 'movimiento_ops_screen.dart';

/// Órdenes de servicio: lo que pidió el cliente, armado con tramos.
class OrdenesScreen extends StatefulWidget {
  final FuenteOps fuente;
  final bool opera; // da de alta y cambia órdenes (servicio a cliente o despacho)
  final bool servicio; // servicio a cliente: no asigna
  const OrdenesScreen({super.key, this.fuente = const FuenteOps(), this.opera = true, this.servicio = false});

  @override
  State<OrdenesScreen> createState() => _OrdenesScreenState();
}

enum _VistaOrden { abiertas, terminadas, todas }

class _OrdenesScreenState extends State<OrdenesScreen> {
  late Future<List<Fila>> _datos;
  _VistaOrden _vista = _VistaOrden.abiertas;
  String _buscar = '';

  FuenteOps get _f => widget.fuente;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  void _cargar() {
    final h = DateTime.now();
    _datos = _f.ordenes(DateTime(h.year, h.month, h.day).subtract(const Duration(days: 14)), DateTime(h.year, h.month, h.day));
  }

  void _recargar() => setState(_cargar);

  Future<void> _abrir(Widget w) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => w));
    if (mounted) _recargar();
  }

  bool _pasa(Fila o) {
    final abierta = const {'solicitada', 'confirmada', 'en_proceso'}.contains(o['estado']);
    final q = _buscar.trim().toUpperCase();
    return switch (_vista) {
          _VistaOrden.abiertas => abierta,
          _VistaOrden.terminadas => !abierta,
          _VistaOrden.todas => true,
        } &&
        (q.isEmpty ||
            [o['folio'], o['cliente'], o['ref_cliente'], o['caja'], o['destino'], o['origen']]
                .any((x) => texto(x).toUpperCase().contains(q)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Servicios armados'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      floatingActionButton: widget.opera
          ? FloatingActionButton.extended(
              // Se arma en el mismo formulario: cruce + nacional, redondo y stops
              onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f, servicio: widget.servicio, elegirArea: true)),
              icon: const Icon(Icons.add),
              label: const Text('Nuevo servicio'),
            )
          : null,
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final lista = snap.data!.where(_pasa).toList();
          return RefreshIndicator(
            onRefresh: () async {
              _recargar();
              await _datos;
            },
            child: Angosto(
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
                TextField(
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search), hintText: 'Buscar cliente, referencia, caja…', isDense: true),
                  onChanged: (v) => setState(() => _buscar = v),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 6, children: [
                  for (final (v, t) in const [
                    (_VistaOrden.abiertas, 'Abiertas'),
                    (_VistaOrden.terminadas, 'Terminadas'),
                    (_VistaOrden.todas, 'Todas'),
                  ])
                    ChoiceChip(label: Text(t), selected: _vista == v, onSelected: (_) => setState(() => _vista = v)),
                ]),
                const SizedBox(height: 4),
                if (lista.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(
                      child: Text(
                        'Sin servicios armados.\n\nAquí salen los servicios de varios tramos (servicio completo cruce + nacional, '
                        'redondos o con stops). Las solicitudes de un solo movimiento están en "Mi tablero".',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                for (final o in lista)
                  _TarjetaOrden(
                    o: o,
                    alTocar: () => _abrir(DetalleOrdenScreen(
                        id: '${o['id']}', fuente: _f, opera: widget.opera, servicio: widget.servicio)),
                  ),
              ]),
            ),
          );
        },
      ),
    );
  }
}

class _TarjetaOrden extends StatelessWidget {
  final Fila o;
  final VoidCallback alTocar;
  const _TarjetaOrden({required this.o, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final tramos = [for (final t in (o['tramos'] as List? ?? const [])) Map<String, dynamic>.from(t as Map)];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: alTocar,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('${o['folio']} · ${o['cliente']}',
                    style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
              ),
              Etiqueta(estadosOrden[o['estado']] ?? '', colorOrden(o['estado'] as String?)),
            ]),
            const SizedBox(height: 2),
            Text(
              [
                if (o['caja'] != null) 'Caja ${o['caja']}',
                if (o['ref_cliente'] != null) 'Ref ${o['ref_cliente']}',
                if (o['ruta'] != null) '${o['ruta']}',
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (rutaTexto(o).isNotEmpty) Text(rutaTexto(o), style: Theme.of(context).textTheme.bodySmall),
            if (tramos.isNotEmpty) ...[
              const SizedBox(height: 6),
              _LineaTramos(tramos: tramos),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Tramos como pasos: icono del tipo con el color de su estatus.
class _LineaTramos extends StatelessWidget {
  final List<Fila> tramos;
  const _LineaTramos({required this.tramos});

  @override
  Widget build(BuildContext context) {
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (var i = 0; i < tramos.length; i++) ...[
        if (i > 0) const Icon(Icons.chevron_right, size: 16, color: Colors.grey),
        Tooltip(
          message: '${tramos[i]['folio']} · ${tiposMovimiento[tramos[i]['tipo']] ?? ''} · ${estadosOp[tramos[i]['estado_op']] ?? ''}',
          child: CircleAvatar(
            radius: 13,
            backgroundColor: colorOp(tramos[i]['estado_op'] as String?).withValues(alpha: 0.15),
            child: Icon(iconoTipo(tramos[i]['tipo'] as String?), size: 15, color: colorOp(tramos[i]['estado_op'] as String?)),
          ),
        ),
      ],
    ]);
  }
}

// ---------------------------------------------------------------------
// Detalle de la orden
// ---------------------------------------------------------------------
class DetalleOrdenScreen extends StatefulWidget {
  final String id;
  final FuenteOps fuente;
  final bool opera;
  final bool servicio;
  const DetalleOrdenScreen(
      {super.key, required this.id, this.fuente = const FuenteOps(), this.opera = true, this.servicio = false});

  @override
  State<DetalleOrdenScreen> createState() => _DetalleOrdenScreenState();
}

class _DetalleOrdenScreenState extends State<DetalleOrdenScreen> {
  late Future<Fila> _datos;
  FuenteOps get _f => widget.fuente;

  @override
  void initState() {
    super.initState();
    _datos = _f.orden(widget.id);
  }

  void _recargar() => setState(() {
        _datos = _f.orden(widget.id);
      });

  Future<void> _abrir(Widget w) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => w));
    if (mounted) _recargar();
  }

  Future<void> _mover(List<Fila> tramos, int i, int a) async {
    final ids = [for (final t in tramos) '${t['id']}'];
    final x = ids.removeAt(i);
    ids.insert(a, x);
    if (await intentar(context, () => _f.ordenarTramos(widget.id, ids))) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Fila>(
      future: _datos,
      builder: (context, snap) {
        final o = snap.data;
        final abierta = o != null && const {'solicitada', 'confirmada', 'en_proceso'}.contains(o['estado']);
        final tramos = [for (final t in (o?['tramos'] as List? ?? const [])) Map<String, dynamic>.from(t as Map)];
        final siguiente = o == null ? null : siguienteTramo(tramos, '${o['sentido'] ?? 'expo'}');
        return Scaffold(
          appBar: AppBar(
            title: Text(o == null ? 'Orden' : '${o['folio']}'),
            actions: [
              if (o != null && tramos.isNotEmpty)
                IconButton(
                  tooltip: 'Estatus al cliente',
                  icon: const Icon(Icons.forum_outlined),
                  onPressed: () => mostrarMensajes(context, tramos, inicial: TipoMensaje.estatus),
                ),
              if (o != null && abierta && widget.opera)
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'confirmar') {
                      if (await intentar(context, () => _f.estadoOrden(widget.id, 'confirmada'), exito: 'Confirmada')) _recargar();
                    } else if (v == 'editar') {
                      await _abrir(NuevaOrdenScreen(fuente: _f, inicial: o));
                    } else if (v == 'cancelar') {
                      final motivo = await pedirMotivo(context, 'Cancelar ${o['folio']}');
                      if (motivo != null && context.mounted &&
                          await intentar(context, () => _f.estadoOrden(widget.id, 'cancelada', motivo: motivo), exito: 'Cancelada')) {
                        _recargar();
                      }
                    }
                  },
                  itemBuilder: (_) => [
                    if (o['estado'] == 'solicitada')
                      const PopupMenuItem(value: 'confirmar', child: ListTile(leading: Icon(Icons.check), title: Text('Confirmar'))),
                    const PopupMenuItem(value: 'editar', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Editar'))),
                    const PopupMenuItem(
                        value: 'cancelar', child: ListTile(leading: Icon(Icons.cancel_outlined), title: Text('Cancelar orden'))),
                  ],
                ),
            ],
          ),
          floatingActionButton: o != null && abierta && widget.opera && siguiente != null
              ? FloatingActionButton.extended(
                  onPressed: () => _abrir(MovimientoOpsScreen(
                      fuente: _f,
                      ordenId: widget.id,
                      servicio: widget.servicio,
                      area: siguiente.area,
                      tipoInicial: siguiente.tipo,
                      areaFija: true,
                      inicial: {
                        'cliente': o['cliente'],
                        'caja': o['caja'],
                        'guia': o['ref_cliente'],
                        'sentido': o['sentido'],
                        'carga': siguiente.regreso ? 'vacia' : o['carga'],
                        'area': siguiente.area,
                        'tipo': siguiente.tipo,
                        'origen': siguiente.origen,
                        'destino': siguiente.destino,
                        if (siguiente.antes) 'orden_paso': 0,
                      },
                      copiar: true)),
                  icon: const Icon(Icons.add),
                  label: Text(siguiente.titulo),
                )
              : null,
          body: o == null
              ? EstadoCarga(snap: snap, reintentar: _recargar)
              : Angosto(
                  child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text('${o['cliente']}', style: Theme.of(context).textTheme.titleMedium)),
                            Etiqueta(estadosOrden[o['estado']] ?? '', colorOrden(o['estado'] as String?)),
                          ]),
                          const Divider(),
                          for (final (t, v) in [
                            ('Referencia', o['ref_cliente']),
                            ('Contacto', o['contacto']),
                            ('Caja', o['caja'] == null ? null : '${o['caja']}${o['caja_de'] != null ? ' (${cajaDe[o['caja_de']]})' : ''}'),
                            ('Carga', [
                              o['carga'] == 'vacia' ? 'Vacía' : 'Cargada',
                              if (o['sentido'] != null) texto(o['sentido']).toUpperCase()
                            ].join(' · ')),
                            ('Ruta', rutaTexto(o)),
                            ('Plantilla', o['ruta']),
                            ('Cita de carga', _fh(o['cita_carga'])),
                            ('Cita de entrega', _fh(o['cita_entrega'])),
                            ('Instrucciones', o['instrucciones']),
                            ('Capturó', o['creado_por']),
                            ('Cancelada', o['cancelado_motivo']),
                          ])
                            if (v != null && '$v'.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  SizedBox(width: 110, child: Text(t, style: Theme.of(context).textTheme.bodySmall)),
                                  Expanded(child: Text('$v')),
                                ]),
                              ),
                        ]),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('Tramos', style: Theme.of(context).textTheme.titleMedium),
                    if (tramos.isEmpty)
                      const Card(child: ListTile(title: Text('Sin tramos'), subtitle: Text('Agrega el primero con el botón'))),
                    for (var i = 0; i < tramos.length; i++)
                      Card(
                        child: ListTile(
                          leading: CircleAvatar(child: Text('${i + 1}')),
                          title: Text('${tramos[i]['folio']} · ${tiposMovimiento[tramos[i]['tipo']] ?? ''}'),
                          subtitle: Text([
                            tramos[i]['area'] == 'nacional' ? 'Nacional' : 'Internacional',
                            if (rutaTexto(tramos[i]).isNotEmpty) rutaTexto(tramos[i]),
                            if (!esExterno(tramos[i]['tipo'])) asignacionTexto(tramos[i]),
                            if (tramos[i]['espera_tramo'] == true && tramos[i]['estado_op'] == 'pendiente') 'Espera el tramo anterior',
                          ].join(' · ')),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Etiqueta(estadosOp[tramos[i]['estado_op']] ?? '', colorOp(tramos[i]['estado_op'] as String?)),
                            if (abierta && widget.opera && tramos.length > 1)
                              PopupMenuButton<int>(
                                tooltip: 'Mover',
                                onSelected: (d) => _mover(tramos, i, i + d),
                                itemBuilder: (_) => [
                                  if (i > 0) const PopupMenuItem(value: -1, child: Text('Subir')),
                                  if (i < tramos.length - 1) const PopupMenuItem(value: 1, child: Text('Bajar')),
                                ],
                              ),
                          ]),
                          onTap: () => _abrir(DetalleOpsScreen(
                              id: '${tramos[i]['id']}', fuente: _f, opera: !widget.servicio, servicio: widget.servicio)),
                        ),
                      ),
                  ]),
                ),
        );
      },
    );
  }

  String? _fh(Object? iso) {
    final d = DateTime.tryParse(texto(iso));
    return d == null ? null : fechaHora(d.toLocal());
  }
}

/// Siguiente tramo de un servicio armado, con sentido:
///  * con un solo tramo: el que falta (nacional ↔ cruce). En impo el cruce va antes del nacional
///    y en expo el nacional va antes del cruce;
///  * ida completa: el regreso en orden inverso (impo: nacional y luego cruce; expo: cruce y luego nacional);
///  * ida y regreso completos (4 tramos): ya no se agrega nada.
({String tipo, String area, String titulo, String? origen, String? destino, bool antes, bool regreso})? siguienteTramo(
    List<Map> tramos, String sentido) {
  bool cruce(Map t) => t['tipo'] == 'cruce_transfer' || t['tipo'] == 'cruce_b1';
  final ts = [for (final t in tramos) if (t['estado_op'] != 'cancelado' && (cruce(t) || t['tipo'] == 'viaje_nacional')) t];
  String? lugar(Map t, String k) => texto(t[k]).isEmpty ? null : '${t[k]}';
  final c = (tipo: 'cruce_transfer', area: 'americano');
  final n = (tipo: 'viaje_nacional', area: 'nacional');
  switch (ts.length) {
    case 0:
      return null; // el primero se arma en el formulario del servicio (o "Nuevo servicio")
    case 1:
      final t = ts.first;
      final falta = cruce(t) ? n : c;
      // impo: cruce → nacional; expo: nacional → cruce. Si el que existe es el segundo, el nuevo va antes.
      final antes = sentido == 'impo' ? !cruce(t) : cruce(t);
      return (
        tipo: falta.tipo,
        area: falta.area,
        titulo: falta == c ? 'Agregar cruce' : 'Agregar viaje nacional',
        origen: antes ? null : lugar(t, 'destino'),
        destino: antes ? lugar(t, 'origen') : null,
        antes: antes,
        regreso: false,
      );
    case 2:
    case 3:
      // Regreso: primero el inverso del 2º tramo y luego el del 1º
      final base = ts.length == 2 ? ts[1] : ts[0];
      final r = cruce(base) ? c : n;
      return (
        tipo: r.tipo,
        area: r.area,
        titulo: r == c ? 'Agregar regreso (cruce)' : 'Agregar regreso (nacional)',
        origen: lugar(base, 'destino'),
        destino: lugar(base, 'origen'),
        antes: false,
        regreso: true,
      );
    default:
      return null;
  }
}

// ---------------------------------------------------------------------
// Nueva orden / edición
// ---------------------------------------------------------------------
class NuevaOrdenScreen extends StatefulWidget {
  final FuenteOps fuente;
  final Fila? inicial; // edición (sin tramos: esos se editan en cada movimiento)
  const NuevaOrdenScreen({super.key, this.fuente = const FuenteOps(), this.inicial});

  @override
  State<NuevaOrdenScreen> createState() => _NuevaOrdenScreenState();
}

class _TramoEditable {
  String tipo;
  String? sentido;
  String? lineaId; // transfer externo
  final TextEditingController origen;
  final TextEditingController destino;
  _TramoEditable(this.tipo, {this.sentido, String? origen, String? destino})
      : origen = TextEditingController(text: origen ?? ''),
        destino = TextEditingController(text: destino ?? '');

  void dispose() {
    origen.dispose();
    destino.dispose();
  }
}

class _NuevaOrdenScreenState extends State<NuevaOrdenScreen> {
  final _cliente = TextEditingController();
  final _ref = TextEditingController();
  final _contacto = TextEditingController();
  final _caja = TextEditingController();
  final _origen = TextEditingController();
  final _destino = TextEditingController();
  final _instrucciones = TextEditingController();
  String? _cajaDe;
  String _carga = 'cargada';
  String? _sentido;
  String? _plantilla;
  bool _confirmada = false;
  late DateTime _fecha;
  TimeOfDay? _cita;
  final List<_TramoEditable> _tramos = [];
  Fila? _recursos;
  bool _guardando = false;

  List<Fila> _catalogo = const [];
  FuenteOps get _f => widget.fuente;
  bool get _editando => widget.inicial != null;

  @override
  void initState() {
    super.initState();
    widget.fuente.clientes().then((l) => _catalogo = l).catchError((_) => <Fila>[]);
    final h = DateTime.now();
    _fecha = DateTime(h.year, h.month, h.day);
    final o = widget.inicial;
    if (o != null) {
      _cliente.text = texto(o['cliente']);
      _ref.text = texto(o['ref_cliente']);
      _contacto.text = texto(o['contacto']);
      _caja.text = texto(o['caja']);
      _origen.text = texto(o['origen']);
      _destino.text = texto(o['destino']);
      _instrucciones.text = texto(o['instrucciones']);
      _cajaDe = o['caja_de'] as String?;
      _carga = o['carga'] as String? ?? 'cargada';
      _sentido = o['sentido'] as String?;
      _plantilla = o['ruta'] as String?;
      final c = DateTime.tryParse(texto(o['cita_entrega']))?.toLocal();
      if (c != null) {
        _fecha = DateTime(c.year, c.month, c.day);
        _cita = TimeOfDay(hour: c.hour, minute: c.minute);
      }
    }
    _f.recursos(_fecha, null).then((r) {
      if (mounted) setState(() => _recursos = r);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    for (final c in [_cliente, _ref, _contacto, _caja, _origen, _destino, _instrucciones]) {
      c.dispose();
    }
    for (final t in _tramos) {
      t.dispose();
    }
    super.dispose();
  }

  List<Fila> _de(String k) => [for (final x in (_recursos?[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  String? get _millennial =>
      _de('lineas').where((l) => texto(l['nombre']).toUpperCase() == 'MILLENNIAL').map((l) => '${l['id']}').firstOrNull;

  void _usarPlantilla(String? nombre) {
    setState(() {
      _plantilla = nombre;
      for (final t in _tramos) {
        t.dispose();
      }
      _tramos.clear();
      for (final t in plantillasRuta[nombre] ?? const <Tramo>[]) {
        _tramos.add(_TramoEditable(t.tipo,
            sentido: t.sentido ?? _sentido,
            origen: t.origen ?? (t == plantillasRuta[nombre]!.first ? _origen.text.trim() : null),
            destino: t.destino ?? (t == plantillasRuta[nombre]!.last ? _destino.text.trim() : null))
          ..lineaId = esExterno(t.tipo) ? _millennial : null);
      }
      if (_sentido == null) {
        final s = plantillasRuta[nombre]?.map((t) => t.sentido).whereType<String>().firstOrNull;
        if (s != null) _sentido = s;
      }
    });
  }

  String? get _citaIso {
    if (_cita == null) return null;
    return DateTime(_fecha.year, _fecha.month, _fecha.day, _cita!.hour, _cita!.minute).toUtc().toIso8601String();
  }

  Future<void> _guardar() async {
    if (_cliente.text.trim().isEmpty) {
      avisar(context, 'Escribe el cliente');
      return;
    }
    // La caja puede quedar pendiente: despacho la completa. La referencia del cliente es obligatoria.
    if (!_editando && _ref.text.trim().isEmpty) {
      avisar(context, 'Escribe la referencia del cliente');
      return;
    }
    if (!_editando && !await preguntarAltaCliente(context, _f, _cliente.text, _catalogo)) return;
    if (!mounted) return;
    setState(() => _guardando = true);
    try {
      final r = await _f.guardarOrden({
        if (_editando) 'id': widget.inicial!['id'],
        'cliente': _cliente.text.trim(),
        'ref_cliente': _ref.text.trim(),
        'contacto': _contacto.text.trim(),
        'caja': _caja.text.trim(),
        'caja_de': _cajaDe,
        'carga': _carga,
        'sentido': _sentido,
        'origen': _origen.text.trim(),
        'destino': _destino.text.trim(),
        'cita_entrega': _citaIso,
        'ruta': _plantilla,
        'instrucciones': _instrucciones.text.trim(),
        'confirmada': _confirmada,
        if (!_editando)
          'tramos': [
            for (final t in _tramos)
              {
                'tipo': t.tipo,
                'area': areaDeTipo(t.tipo),
                'sentido': t.sentido ?? _sentido,
                'origen': t.origen.text.trim(),
                'destino': t.destino.text.trim(),
                'fecha': fechaIso(_fecha),
                if (t.lineaId != null) 'linea_id': t.lineaId,
              }
          ],
      });
      if (!mounted) return;
      avisar(context, '${r['folio']} guardada');
      Navigator.pop(context, r['id']);
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lugares = [for (final l in _de('lugares')) if (l['activo'] != false) '${l['nombre']}'];
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(_editando ? 'Editar ${widget.inicial!['folio']}' : 'Nueva orden de servicio')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _guardando ? null : _guardar,
            icon: _guardando
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_outlined),
            label: const Text('Guardar'),
          ),
        ),
      ),
      body: Angosto(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
          TextField(
            controller: _cliente,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Cliente *'),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _ref,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(labelText: _editando ? 'Referencia del cliente' : 'Referencia del cliente *'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _contacto, decoration: const InputDecoration(labelText: 'Contacto'))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _caja,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Caja'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<String?>(
                isExpanded: true,
                initialValue: _cajaDe,
                decoration: const InputDecoration(labelText: 'La caja es de'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('—')),
                  for (final e in cajaDe.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _cajaDe = v),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 16, runSpacing: 8, children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'cargada', label: Text('Cargada')),
                ButtonSegment(value: 'vacia', label: Text('Vacía'))
              ],
              selected: {_carga},
              onSelectionChanged: (s) => setState(() => _carga = s.first),
            ),
            SegmentedButton<String?>(
              segments: const [
                ButtonSegment(value: null, label: Text('—')),
                ButtonSegment(value: 'expo', label: Text('Expo')),
                ButtonSegment(value: 'impo', label: Text('Impo')),
              ],
              selected: {_sentido},
              onSelectionChanged: (s) => setState(() => _sentido = s.first),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: _CampoLugar(controlador: _origen, etiqueta: 'Origen (donde se recoge)', opciones: lugares)),
            const SizedBox(width: 12),
            Expanded(child: _CampoLugar(controlador: _destino, etiqueta: 'Destino final', opciones: lugares)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: CampoFecha(
                etiqueta: 'Fecha',
                valor: fechaIso(_fecha),
                alCambiar: (v) {
                  if (v != null) setState(() => _fecha = DateTime.parse(v));
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: InkWell(
                onTap: () async {
                  final t = await showTimePicker(context: context, initialTime: _cita ?? TimeOfDay.now());
                  if (t != null) setState(() => _cita = t);
                },
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Cita de entrega', suffixIcon: Icon(Icons.schedule)),
                  child: Text(_cita == null ? 'Sin hora' : _cita!.format(context)),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          TextField(
            controller: _instrucciones,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Instrucciones del cliente'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Confirmada con el cliente'),
            value: _confirmada || widget.inicial?['estado'] == 'confirmada',
            onChanged: widget.inicial?['estado'] == 'confirmada' ? null : (v) => setState(() => _confirmada = v),
          ),
          if (!_editando) ...[
            const SizedBox(height: 8),
            Text('Tramos', style: tema.textTheme.titleMedium),
            Text('Elige una ruta típica o arma los tramos; cada uno cae en el tablero de su área.',
                style: tema.textTheme.bodySmall),
            const SizedBox(height: 6),
            DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: _plantilla,
              decoration: const InputDecoration(labelText: 'Ruta típica'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Armar a mano')),
                for (final k in plantillasRuta.keys) DropdownMenuItem(value: k, child: Text(k)),
              ],
              onChanged: _usarPlantilla,
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < _tramos.length; i++) _editorTramo(i, lugares),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _tramos.add(_TramoEditable('viaje_nacional', sentido: _sentido))),
                icon: const Icon(Icons.add),
                label: const Text('Agregar tramo'),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _editorTramo(int i, List<String> lugares) {
    final t = _tramos[i];
    return Card(
      key: ObjectKey(t),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(children: [
          Row(children: [
            CircleAvatar(radius: 12, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: t.tipo,
                decoration: const InputDecoration(isDense: true, labelText: 'Tipo'),
                items: [
                  for (final k in const [
                    'cruce_transfer',
                    'cruce_b1',
                    'colocacion',
                    'viaje_nacional',
                    'recepcion_externo',
                    'entrega_externo',
                    'trompo'
                  ])
                    DropdownMenuItem(value: k, child: Text(tiposMovimiento[k]!, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() {
                  t.tipo = v ?? t.tipo;
                  t.lineaId = esExterno(t.tipo) ? (t.lineaId ?? _millennial) : null;
                }),
              ),
            ),
            IconButton(
              tooltip: 'Subir',
              icon: const Icon(Icons.arrow_upward),
              onPressed: i == 0 ? null : () => setState(() => _tramos.insert(i - 1, _tramos.removeAt(i))),
            ),
            IconButton(
              tooltip: 'Quitar tramo',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => setState(() => _tramos.removeAt(i).dispose()),
            ),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: _CampoLugar(controlador: t.origen, etiqueta: 'Origen', opciones: lugares)),
            const SizedBox(width: 8),
            Expanded(child: _CampoLugar(controlador: t.destino, etiqueta: 'Destino', opciones: lugares)),
            const SizedBox(width: 8),
          ]),
          if (esExterno(t.tipo)) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: DropdownButtonFormField<String?>(
                isExpanded: true,
                initialValue: t.lineaId,
                decoration: const InputDecoration(isDense: true, labelText: 'Transfer externo'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('—')),
                  for (final l in _de('lineas')) DropdownMenuItem(value: '${l['id']}', child: Text('${l['nombre']}')),
                ],
                onChanged: (v) => setState(() => t.lineaId = v),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Lugar con sugerencias del catálogo (si no existe se da de alta al guardar).
class _CampoLugar extends StatelessWidget {
  final TextEditingController controlador;
  final String etiqueta;
  final List<String> opciones;
  const _CampoLugar({required this.controlador, required this.etiqueta, required this.opciones});

  @override
  Widget build(BuildContext context) {
    return Autocomplete<String>(
      initialValue: controlador.value,
      optionsBuilder: (v) {
        final q = v.text.trim().toUpperCase();
        if (q.isEmpty) return const Iterable<String>.empty();
        return opciones.where((o) => o.contains(q)).take(8);
      },
      onSelected: (v) => controlador.text = v,
      fieldViewBuilder: (context, c, foco, alEnviar) => TextField(
        controller: c,
        focusNode: foco,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(labelText: etiqueta, isDense: true),
        onChanged: (v) => controlador.text = v,
        onSubmitted: (_) => alEnviar(),
      ),
    );
  }
}
