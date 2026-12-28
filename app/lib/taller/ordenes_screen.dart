import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';
import 'inventario_screen.dart';
import 'documentos_ot.dart';
import 'ot_comun.dart';
import '../widgets/lista_fallas.dart';

/// Permisos de la pantalla de OT (se pasan desde el menú).
class PermisosOt {
  final bool administra; // jefe de taller, Alexis, admin, directora
  final bool autoriza; // admin y directora
  const PermisosOt({required this.administra, required this.autoriza});
}

/// Lista de órdenes de trabajo: abiertas, por autorizar y cerradas.
class OrdenesScreen extends StatefulWidget {
  final PermisosOt permisos;
  final bool soloPorAutorizar;
  final bool soloAbiertas; // mecánico: solo consulta las abiertas
  const OrdenesScreen({super.key, required this.permisos, this.soloPorAutorizar = false, this.soloAbiertas = false});

  @override
  State<OrdenesScreen> createState() => _OrdenesScreenState();
}

class _OrdenesScreenState extends State<OrdenesScreen> {
  late String _vista = widget.soloPorAutorizar ? 'autorizar' : 'abiertas';
  late Future<List<Fila>> _lista = _cargar();
  String _buscar = '';

  Future<List<Fila>> _cargar() => DatosTaller.ordenes(abiertas: _vista != 'cerradas');

  void _recargar() => setState(() {
        _lista = _cargar();
      });

  Future<void> _abrir(String id) async {
    await Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => OtDetalleScreen(id: id, permisos: widget.permisos)));
    if (mounted) _recargar();
  }

  Future<void> _nueva() async {
    final id = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const NuevaOtScreen()));
    if (id != null && mounted) await _abrir(id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.soloAbiertas ? 'Órdenes abiertas' : 'Órdenes de trabajo'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      floatingActionButton: widget.permisos.administra
          ? FloatingActionButton.extended(onPressed: _nueva, icon: const Icon(Icons.add), label: const Text('Nueva OT'))
          : null,
      body: RefreshIndicator(
        onRefresh: () async {
          _recargar();
          await _lista.catchError((_) => <Fila>[]);
        },
        child: FutureBuilder<List<Fila>>(
          future: _lista,
          builder: (context, snap) {
            final todas = snap.data;
            final q = _buscar.trim().toUpperCase();
            final lista = (todas ?? const <Fila>[])
                .where((o) =>
                    (_vista != 'autorizar' || o['estado'] == 'por_autorizar') &&
                    (q.isEmpty ||
                        [o['folio_texto'], o['unidad_numero'], o['falla'], o['sistema'], o['proveedor']]
                            .any((x) => (x ?? '').toString().toUpperCase().contains(q))))
                .toList();
            final porAutorizar = (todas ?? const <Fila>[]).where((o) => o['estado'] == 'por_autorizar').length;
            final solicitudes = widget.permisos.administra
                ? (todas ?? const <Fila>[]).where((o) => o['estado'] == 'solicitud').length
                : 0;
            return Angosto(
              ancho: 860,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                children: [
                  if (solicitudes > 0 && _vista == 'abiertas')
                    Card(
                      color: Colors.orange.withValues(alpha: 0.12),
                      child: ListTile(
                        leading: Icon(Icons.inbox_outlined, color: Colors.orange.shade800),
                        title: Text(solicitudes == 1
                            ? '1 solicitud de OT por aceptar o rechazar'
                            : '$solicitudes solicitudes de OT por aceptar o rechazar'),
                        subtitle: const Text('Ábrelas para aceptarlas (la unidad pasa a taller) o rechazarlas.'),
                      ),
                    ),
                  if (!widget.soloAbiertas) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<String>(
                      segments: [
                        const ButtonSegment(value: 'abiertas', label: Text('Abiertas')),
                        ButtonSegment(
                            value: 'autorizar',
                            label: Text(_vista != 'cerradas' && porAutorizar > 0
                                ? 'Por autorizar ($porAutorizar)'
                                : 'Por autorizar')),
                        const ButtonSegment(value: 'cerradas', label: Text('Cerradas')),
                      ],
                      selected: {_vista},
                      onSelectionChanged: (s) {
                        final antes = _vista;
                        setState(() => _vista = s.first);
                        if ((antes == 'cerradas') != (_vista == 'cerradas')) _recargar();
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  ],
                  TextField(
                    decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search), hintText: 'Buscar por folio, unidad, falla o proveedor'),
                    onChanged: (v) => setState(() => _buscar = v),
                  ),
                  const SizedBox(height: 8),
                  if (todas == null)
                    SizedBox(height: 240, child: EstadoCarga(snap: snap, reintentar: _recargar))
                  else if (lista.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                          switch (_vista) {
                            'autorizar' => 'No hay órdenes esperando autorización.',
                            'cerradas' => 'No hay órdenes cerradas.',
                            _ => todas.isEmpty ? 'No hay órdenes abiertas.' : 'Ninguna orden coincide.',
                          },
                          textAlign: TextAlign.center),
                    ),
                  for (final o in lista) _TarjetaOt(o: o, onTap: () => _abrir('${o['id']}')),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TarjetaOt extends StatelessWidget {
  final Fila o;
  final VoidCallback onTap;
  const _TarjetaOt({required this.o, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final (texto, color, icono) = estadoOt(o['estado'] as String?);
    final tema = Theme.of(context);
    final total = (o['tareas_total'] as num?)?.toInt() ?? 0;
    final aprobadas = (o['tareas_aprobadas'] as num?)?.toInt() ?? 0;
    final porRevisar = (o['tareas_por_revisar'] as num?)?.toInt() ?? 0;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('${o['folio_texto']}', style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              Expanded(child: Text(unidadTexto(o), overflow: TextOverflow.ellipsis, style: tema.textTheme.titleSmall)),
              if (o['prioridad'] == 'urgente') const Etiqueta('Urgente', Color(0xFFC62828), icono: Icons.priority_high),
            ]),
            const SizedBox(height: 6),
            Text('${o['falla']}', maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Etiqueta(texto, color, icono: icono),
              if (o['externo'] == true) Etiqueta('Externo: ${o['proveedor'] ?? '—'}', const Color(0xFF6D4C41)),
              if (total > 0) Etiqueta('Tareas $aprobadas/$total', const Color(0xFF455A64), icono: Icons.checklist),
              if (porRevisar > 0) Etiqueta('$porRevisar por revisar', const Color(0xFF8E24AA)),
              Text('${o['dias_abierta'] ?? 0} d', style: tema.textTheme.bodySmall),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Alta de una OT por taller.
class NuevaOtScreen extends StatefulWidget {
  const NuevaOtScreen({super.key});

  @override
  State<NuevaOtScreen> createState() => _NuevaOtScreenState();
}

class _NuevaOtScreenState extends State<NuevaOtScreen> {
  final _unidades = DatosTaller.unidades();
  final _lineas = DatosTaller.lineas().catchError((_) => <Fila>[]);
  final _km = TextEditingController();
  final _numero = TextEditingController();
  bool _externa = false; // unidad de otra línea
  String? _linea;
  String _tipoUnidad = 'tractocamion';
  final _fallas = ListaFallasController();
  final _buscar = TextEditingController();
  String _tipoStx = 'tractocamion';
  Fila? _unidad;
  String _prioridad = 'normal';
  String _tipo = 'correctiva';
  bool? _puedeRodar;
  bool _guardando = false;

  @override
  void dispose() {
    _km.dispose();
    _fallas.dispose();
    _numero.dispose();
    _buscar.dispose();
    super.dispose();
  }

  String get _tipoActual => _externa ? _tipoUnidad : _tipoStx;

  void _cambiarTipo(String t) => setState(() {
        if (_externa) {
          _tipoUnidad = t;
        } else if (_tipoStx != t) {
          _tipoStx = t;
          _unidad = null;
          _buscar.clear();
          _km.clear();
        }
      });

  Future<void> _guardar() async {
    if (_externa) {
      if (_linea == null) return avisar(context, 'Elige la línea');
      if (_numero.text.trim().isEmpty) return avisar(context, 'Escribe el número de la unidad');
    } else if (_unidad == null) {
      return avisar(context, 'Elige la unidad');
    }
    if (_fallas.vacia) return avisar(context, 'Describe la falla o el trabajo');
    setState(() => _guardando = true);
    try {
      final id = await DatosTaller.crearOt({
        if (_externa) ...{
          'linea_externa_id': _linea,
          'tipo_unidad': _tipoUnidad,
          'numero_unidad': _numero.text.trim(),
        } else
          'unidad_id': _unidad!['id'],
        if (_tipoActual == 'tractocamion') 'km': num.tryParse(_km.text.replaceAll(',', '').trim()),
        'prioridad': _prioridad,
        'tipo': _tipo,
        'fallas': _fallas.valor,
        'puede_rodar': _puedeRodar,
      });
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) {
        setState(() => _guardando = false);
        await intentar(context, () => Future.error(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nueva orden de trabajo')),
      body: FutureBuilder<List<Fila>>(
        future: _unidades,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: () => setState(() {}));
          final caja = _tipoActual == 'caja';
          final color = colorUnidad(_tipoActual);
          final activas = snap.data!.where((u) => u['activa'] == true && u['tipo'] == _tipoStx).toList();
          final tema = Theme.of(context);
          return Angosto(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Unidad de STX'), icon: Icon(Icons.business)),
                    ButtonSegment(value: true, label: Text('Otra línea'), icon: Icon(Icons.handshake_outlined)),
                  ],
                  selected: {_externa},
                  onSelectionChanged: (v) => setState(() => _externa = v.first),
                ),
                const SizedBox(height: 12),
                // Tracto o caja: cambia el ícono, los sistemas y si lleva km
                Row(children: [
                  for (final t in const [('tractocamion', 'Tracto'), ('caja', 'Caja')])
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: t.$1 == 'tractocamion' ? 6 : 0, left: t.$1 == 'caja' ? 6 : 0),
                        child: _TipoUnidadBoton(
                          tipo: t.$1,
                          texto: t.$2,
                          elegido: _tipoActual == t.$1,
                          onTap: () => _cambiarTipo(t.$1),
                        ),
                      ),
                    ),
                ]),
                const SizedBox(height: 12),
                if (_externa) ...[
                  const Text('Servicio a otra línea: solo se guarda la línea y el número de la unidad, para cobrarle.'),
                  const SizedBox(height: 8),
                  FutureBuilder<List<Fila>>(
                    future: _lineas,
                    builder: (context, s) => DropdownButtonFormField<String>(
                      initialValue: _linea,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Línea a la que se cobra *'),
                      items: [
                        for (final l in s.data ?? const <Fila>[])
                          DropdownMenuItem(value: l['id'] as String, child: Text('${l['nombre']}')),
                      ],
                      onChanged: (v) => setState(() => _linea = v),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _numero,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                        labelText: caja ? 'Número de la caja *' : 'Número del tracto *',
                        prefixIcon: Icon(iconoUnidad(_tipoActual), color: color)),
                  ),
                ] else ...[
                  Autocomplete<Fila>(
                    key: ValueKey(_tipoStx),
                    displayStringForOption: unidadTexto2,
                    optionsBuilder: (v) {
                      final q = v.text.trim().toUpperCase();
                      return activas.where((u) => q.isEmpty || '${u['numero']}'.toUpperCase().contains(q)).take(30);
                    },
                    optionsViewBuilder: (context, elegir, opciones) => Align(
                      alignment: Alignment.topLeft,
                      child: Material(
                        elevation: 4,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 300, maxWidth: 560),
                          child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
                            for (final u in opciones)
                              ListTile(
                                dense: true,
                                leading: Icon(iconoUnidad(u['tipo'] as String?), color: colorUnidad(u['tipo'] as String?)),
                                title: Text(unidadTexto2(u)),
                                subtitle: Text([
                                  if (u['operador_asignado'] != null) '${u['operador_asignado']}',
                                  if (u['ot_abierta'] != null) 'Ya tiene la ${u['ot_abierta']}',
                                  if (u['km_actual'] != null) '${miles((u['km_actual'] as num).round())} km',
                                ].join(' · ')),
                                onTap: () => elegir(u),
                              ),
                          ]),
                        ),
                      ),
                    ),
                    onSelected: (u) => setState(() {
                      _unidad = u;
                      if (!caja && u['km_actual'] != null) _km.text = '${(u['km_actual'] as num).round()}';
                    }),
                    fieldViewBuilder: (context, c, foco, enviar) => TextField(
                      controller: c,
                      focusNode: foco,
                      decoration: InputDecoration(
                          labelText: caja ? 'Caja *' : 'Tracto *',
                          hintText: 'Número económico',
                          prefixIcon: Icon(iconoUnidad(_tipoStx), color: color)),
                    ),
                  ),
                  if (activas.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('No hay ${caja ? 'cajas' : 'tractos'} de STX dados de alta (Unidades de STX).'),
                    ),
                  if (_unidad != null && (_unidad!['ot_abierta'] != null || _unidad!['operador_asignado'] != null))
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(spacing: 6, runSpacing: 4, children: [
                        if (_unidad!['operador_asignado'] != null)
                          Etiqueta('${_unidad!['operador_asignado']}', const Color(0xFF455A64), icono: Icons.person_outline),
                        if (_unidad!['ot_abierta'] != null)
                          Etiqueta('Ya tiene la ${_unidad!['ot_abierta']}', const Color(0xFFC62828), icono: Icons.warning_amber),
                      ]),
                    ),
                  if (!caja) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _km,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Kilometraje', suffixText: 'km', prefixIcon: Icon(Icons.speed)),
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Las cajas no llevan kilometraje.', style: tema.textTheme.bodySmall),
                    ),
                ],
                const SizedBox(height: 16),
                const Text('Prioridad'),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: [for (final e in prioridades.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                  selected: {_prioridad},
                  onSelectionChanged: (s) => setState(() => _prioridad = s.first),
                ),
                const SizedBox(height: 16),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'correctiva', label: Text('Correctiva')),
                    ButtonSegment(value: 'preventiva', label: Text('Preventiva')),
                  ],
                  selected: {_tipo},
                  onSelectionChanged: (s) => setState(() => _tipo = s.first),
                ),
                const SizedBox(height: 16),
                Text('Fallas o trabajos a realizar *', style: tema.textTheme.titleSmall),
                const SizedBox(height: 8),
                ListaFallas(controller: _fallas, tipoUnidad: _tipoActual),
                const SizedBox(height: 16),
                Text(caja ? '¿La caja puede rodar?' : '¿La unidad puede rodar?'),
                const SizedBox(height: 6),
                SegmentedButton<bool?>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Sí')),
                    ButtonSegment(value: false, label: Text('No')),
                    ButtonSegment(value: null, label: Text('No sé')),
                  ],
                  selected: {_puedeRodar},
                  onSelectionChanged: (s) => setState(() => _puedeRodar = s.first),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _guardando ? null : _guardar,
                  icon: const Icon(Icons.save),
                  label: Text(_guardando ? 'Guardando…' : 'Crear OT'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TipoUnidadBoton extends StatelessWidget {
  final String tipo;
  final String texto;
  final bool elegido;
  final VoidCallback onTap;
  const _TipoUnidadBoton({required this.tipo, required this.texto, required this.elegido, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = colorUnidad(tipo);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: elegido ? color.withValues(alpha: 0.14) : null,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: elegido ? color : Colors.grey.shade400, width: elegido ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(children: [
            Icon(iconoUnidad(tipo), size: 34, color: elegido ? color : Colors.grey),
            const SizedBox(height: 4),
            Text(texto, style: TextStyle(fontWeight: FontWeight.w700, color: elegido ? color : null)),
          ]),
        ),
      ),
    );
  }
}

/// Unidad de la vista v_unidades_propias (campos tipo/numero).
String unidadTexto2(Fila u) => '${u['tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${u['numero']}';

/// Detalle de la OT: datos, autorización, tareas e historial.
class OtDetalleScreen extends StatefulWidget {
  final String id;
  final PermisosOt permisos;
  const OtDetalleScreen({super.key, required this.id, required this.permisos});

  @override
  State<OtDetalleScreen> createState() => _OtDetalleScreenState();
}

class _OtDetalleScreenState extends State<OtDetalleScreen> {
  late Future<(Fila, List<Fila>, List<Fila>)> _datos = _cargar();
  List<Fila> _mecanicos = const [];

  Future<(Fila, List<Fila>, List<Fila>)> _cargar() async {
    final r = await Future.wait([
      DatosTaller.orden(widget.id),
      DatosTaller.tareasDeOt(widget.id),
      DatosTaller.historialOt(widget.id),
      if (widget.permisos.administra && _mecanicos.isEmpty) DatosTaller.mecanicos(),
    ]);
    if (r.length > 3) _mecanicos = r[3] as List<Fila>;
    return (r[0] as Fila, r[1] as List<Fila>, r[2] as List<Fila>);
  }

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _hacer(Future<void> Function() accion, String exito) async {
    if (await intentar(context, accion, exito: exito)) _recargar();
  }

  // ----- Acciones de la OT -----

  Future<void> _editar(Fila o) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogoDiagnostico(o: o));
    if (ok == true) _recargar();
  }

  /// Solicitud de despacho o caseta: taller la acepta (pasa a taller) o la rechaza.
  Future<void> _responderSolicitud(Fila o, bool aceptar) async {
    String? motivo;
    final autoriza = o['autoriza_linea'] as String?;
    if (aceptar && autoriza != null) {
      // Viaje de otra línea: la reparación la autoriza esa línea
      motivo = await pedirTexto(context, 'Aceptar la solicitud ${o['folio_texto']}',
          etiqueta: '¿Quién de $autoriza autorizó la reparación?', obligatorio: true, boton: 'Aceptar');
      if (motivo == null) return;
    } else if (aceptar) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Aceptar la solicitud ${o['folio_texto']}'),
          content: Text('La unidad ${o['unidad_numero']} pasa a "En taller" en el inventario y caseta no le da salida '
              'hasta que taller la libere.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Aceptar')),
          ],
        ),
      );
      if (ok != true) return;
    } else {
      motivo = await pedirTexto(context, 'Rechazar la solicitud',
          etiqueta: '¿Por qué se rechaza?', obligatorio: true, boton: 'Rechazar');
      if (motivo == null) return;
    }
    if (!mounted) return;
    if (await intentar(context, () => DatosTaller.responderSolicitudOt(widget.id, aceptar, motivo),
        exito: aceptar ? 'Solicitud aceptada: la unidad está en taller' : 'Solicitud rechazada')) {
      _recargar();
    }
  }

  Future<void> _autorizarTaller(Fila o) async {
    final aDireccion = o['requiere_direccion'] == true && !widget.permisos.autoriza;
    final si = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(aDireccion ? 'Mandar a la directora' : 'Autorizar la OT'),
        content: Text(aDireccion
            ? 'Esta OT ${o['externo'] == true ? 'es de taller externo' : 'pasa del monto autorizado por taller'}. '
                'Se le avisará a la directora para que la autorice.'
            : 'Costo estimado: \$${miles(o['costo_estimado'] as num?)} MXN. Se podrá empezar a trabajar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(aDireccion ? 'Mandar' : 'Autorizar')),
        ],
      ),
    );
    if (si != true || !mounted) return;
    await _hacer(() => DatosTaller.pedirAutorizacion(widget.id),
        aDireccion ? 'Se mandó a la directora' : 'OT autorizada');
  }

  Future<void> _decidir(bool aprobar) async {
    final motivo = await pedirTexto(context, aprobar ? 'Autorizar OT' : 'Rechazar OT',
        etiqueta: aprobar ? 'Comentario (opcional)' : 'Motivo del rechazo',
        obligatorio: !aprobar,
        boton: aprobar ? 'Autorizar' : 'Rechazar');
    if (motivo == null || !mounted) return;
    await _hacer(() => DatosTaller.autorizarOt(widget.id, aprobar, motivo.isEmpty ? null : motivo),
        aprobar ? 'OT autorizada' : 'OT rechazada');
  }

  Future<void> _liberar() async {
    final nota = await pedirTexto(context, 'Liberar unidad', etiqueta: 'Nota (prueba de camino, etc.)', boton: 'Liberar');
    if (nota == null || !mounted) return;
    await _hacer(() => DatosTaller.liberarOt(widget.id, nota.isEmpty ? null : nota), 'Unidad liberada');
  }

  /// Taller termina la OT capturando lo que se gastó.
  Future<void> _terminar(Fila o) async {
    num facturado = 0;
    num refacciones = 0;
    try {
      facturado = (await DatosTaller.documentosOt(widget.id))['facturado'] as num? ?? 0;
    } catch (_) {}
    try {
      refacciones = (await DatosTaller.refaccionesDeOt(widget.id))['total'] as num? ?? 0;
    } catch (_) {}
    if (!mounted) return;
    final r = await showDialog<(num, String)>(
        context: context, builder: (_) => _DialogoTerminar(o: o, facturado: facturado, refacciones: refacciones));
    if (r == null || !mounted) return;
    String? nuevo;
    final ok = await intentar(context, () async {
      nuevo = await DatosTaller.terminarOt(widget.id, r.$1, r.$2.isEmpty ? null : r.$2);
    });
    if (!mounted || !ok) return;
    avisar(context, nuevo == 'por_autorizar'
        ? 'Lo gastado pasó de lo autorizado: se mandó a la directora. Al autorizarla, termínala.'
        : 'OT terminada. Falta liberar la unidad.');
    _recargar();
  }

  Future<void> _cobro(Fila o) async {
    num? facturado;
    try {
      facturado = (await DatosTaller.documentosOt(widget.id))['facturado'] as num?;
    } catch (_) {}
    if (!mounted) return;
    final r = await showDialog<(num, bool, String)>(
        context: context, builder: (_) => _DialogoCobro(o: o, facturado: facturado ?? 0));
    if (r == null || !mounted) return;
    await _hacer(() => DatosTaller.registrarCobroOt(widget.id, r.$1, r.$2, r.$3.isEmpty ? null : r.$3),
        r.$2 ? 'Marcada como cobrada' : 'Monto a cobrar guardado');
  }

  /// Taller deja (o ya no) que la unidad salga por caseta con la OT abierta.
  Future<void> _permitirSalida(bool permite) async {
    String? nota;
    if (permite) {
      nota = await pedirTexto(context, 'Dejar salir la unidad',
          etiqueta: 'Por qué puede salir (ej. espera refacción y puede rodar)', obligatorio: true, boton: 'Puede salir');
      if (nota == null || !mounted) return;
    }
    await _hacer(() => DatosTaller.permitirSalidaOt(widget.id, permite, nota),
        permite ? 'Caseta ya puede dejarla salir' : 'Caseta ya no la dejará salir');
  }

  Future<void> _cancelar() async {
    final motivo = await pedirMotivo(context, 'Cancelar la OT (no se borra; queda en el historial)',
        ayuda: 'Motivo de la cancelación');
    if (motivo == null || !mounted) return;
    await _hacer(() => DatosTaller.cancelarOt(widget.id, motivo), 'OT cancelada');
  }

  // ----- Tareas -----

  Future<void> _nuevaTarea(Fila o) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (_) => _DialogoTarea(
            otId: widget.id, mecanicos: _mecanicos, puedeEmpezar: puedeTrabajarOt(o['estado'] as String?)));
    if (ok == true) _recargar();
  }

  Future<void> _accionesTarea(Fila t) async {
    final cambio = await accionesTareaTaller(context, t, personal: _mecanicos, editar: () async {
      final ok = await showDialog<bool>(
          context: context, builder: (_) => _DialogoTarea(otId: widget.id, mecanicos: _mecanicos, tarea: t));
      return ok == true;
    });
    if (cambio) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(Fila, List<Fila>, List<Fila>)>(
      future: _datos,
      builder: (context, snap) {
        final o = snap.data?.$1;
        return Scaffold(
          appBar: AppBar(
            title: Text(o == null ? 'Orden de trabajo' : '${o['folio_texto']}'),
            actions: [
              IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
              if (o != null && widget.permisos.administra && otAbierta(o['estado'] as String?))
                PopupMenuButton<String>(
                  onSelected: (v) => v == 'cancelar' ? _cancelar() : null,
                  // En solicitud no se cancela: taller la acepta o la rechaza
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'cancelar',
                      enabled: o['estado'] != 'solicitud',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.cancel_outlined, color: Color(0xFFC62828)),
                        title: const Text('Cancelar la OT'),
                        subtitle: o['estado'] == 'solicitud' ? const Text('Primero acepta o rechaza la solicitud') : null,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          body: o == null
              ? EstadoCarga(snap: snap, reintentar: _recargar)
              : RefreshIndicator(
                  onRefresh: () async {
                    _recargar();
                    await _datos.catchError((_) => (o, <Fila>[], <Fila>[]));
                  },
                  child: _cuerpo(o, snap.data!.$2, snap.data!.$3),
                ),
        );
      },
    );
  }

  Widget _cuerpo(Fila o, List<Fila> tareas, List<Fila> historial) {
    final tema = Theme.of(context);
    final estado = o['estado'] as String?;
    final (texto, color, icono) = estadoOt(estado);
    final abierta = otAbierta(estado);
    final adm = widget.permisos.administra;
    final pendientes = tareas.where((t) => !const {'aprobada', 'cancelada'}.contains(t['estado'])).length;
    final aprobadas = tareas.where((t) => t['estado'] == 'aprobada').toList();

    final acciones = <Widget>[
      if (adm && estado == 'solicitud') ...[
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2E7D32)),
          onPressed: () => _responderSolicitud(o, true),
          icon: const Icon(Icons.check),
          label: const Text('Aceptar solicitud'),
        ),
        OutlinedButton.icon(
          onPressed: () => _responderSolicitud(o, false),
          icon: const Icon(Icons.close),
          label: const Text('Rechazar'),
        ),
      ],
      if (adm && estado == 'diagnostico')
        FilledButton.icon(
          onPressed: () => _autorizarTaller(o),
          icon: const Icon(Icons.verified_outlined),
          label: Text(o['requiere_direccion'] == true && !widget.permisos.autoriza
              ? 'Mandar a la directora'
              : 'Autorizar'),
        ),
      if (widget.permisos.autoriza && estado == 'por_autorizar') ...[
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2E7D32)),
          onPressed: () => _decidir(true),
          icon: const Icon(Icons.check),
          label: const Text('Autorizar'),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFC62828)),
          onPressed: () => _decidir(false),
          icon: const Icon(Icons.close),
          label: const Text('Rechazar'),
        ),
      ],
      if (adm && estado == 'espera_refaccion')
        OutlinedButton.icon(
          onPressed: () => _hacer(() => DatosTaller.cambiarEstadoOt(widget.id, 'en_reparacion'), 'Reparación reanudada'),
          icon: const Icon(Icons.play_arrow),
          label: const Text('Llegó la refacción'),
        ),
      if (adm && pendientes == 0 && aprobadas.isNotEmpty && puedeTrabajarOt(estado))
        FilledButton.icon(
          onPressed: () => _terminar(o),
          icon: const Icon(Icons.task_alt),
          label: const Text('Terminar OT'),
        ),
      if (adm && estado == 'terminada')
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2E7D32)),
          onPressed: _liberar,
          icon: const Icon(Icons.check_circle),
          label: const Text('Liberar unidad'),
        ),
    ];

    String? dinero(String k) => o[k] == null ? null : '\$${miles(o[k] as num?)}';
    final fallas = [for (final f in o['fallas'] as List? ?? const []) Map<String, dynamic>.from(f as Map)];

    return Angosto(
      ancho: 860,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(unidadTexto(o), style: tema.textTheme.titleLarge)),
                  Etiqueta(texto, color, icono: icono),
                ]),
                const SizedBox(height: 4),
                Text([
                  if (o['marca'] != null) '${o['marca']} ${o['modelo'] ?? ''}'.trim(),
                  if (o['km'] != null) '${miles(o['km'] as num?)} km',
                  prioridades[o['prioridad']] ?? '',
                  o['tipo'] == 'preventiva' ? 'Preventiva' : 'Correctiva',
                  if (o['sistema'] != null) '${o['sistema']}',
                ].join(' · ')),
                const Divider(height: 20),
                if (fallas.length > 1 || (fallas.length == 1 && widget.permisos.administra))
                  FallasOt(
                    fallas: fallas,
                    puedePasar: widget.permisos.administra && otAbierta(o['estado'] as String?) && o['estado'] != 'terminada',
                    alPasar: (f) => _hacer(() => DatosTaller.fallasATareas(widget.id, f),
                        f == null ? 'Fallas pasadas a tareas' : 'Falla pasada a tarea'),
                  )
                else ...[
                  Text('Falla', style: tema.textTheme.labelLarge),
                  Text('${o['falla']}'),
                ],
                if (o['cliente'] != null) ...[
                  const SizedBox(height: 6),
                  Etiqueta('Servicio a ${o['cliente']} (se cobra)', const Color(0xFF6A1B9A), icono: Icons.handshake_outlined),
                ],
                if (o['autoriza_linea'] != null) ...[
                  const SizedBox(height: 6),
                  Etiqueta(
                      'Viaje de ${o['autoriza_linea']}${o['autoriza_grupo'] == 'permisionario' ? ' (permisionario)' : ''}: '
                      'la reparación la autoriza esa línea',
                      const Color(0xFFEF6C00),
                      icono: Icons.verified_user_outlined),
                ],
                if (o['operador_asignado'] != null) ...[
                  const SizedBox(height: 6),
                  Etiqueta('Operador: ${o['operador_asignado']}', const Color(0xFF455A64), icono: Icons.person_outline),
                ],
                if (o['origen'] == 'despacho') ...[
                  const SizedBox(height: 6),
                  const Etiqueta('Pedida por despacho', Color(0xFF455A64), icono: Icons.support_agent),
                ],
                if (o['origen'] == 'operador') ...[
                  const SizedBox(height: 6),
                  const Etiqueta('Reportada por el operador (link de reportes)', Color(0xFF455A64), icono: Icons.phone_android),
                ],
                if (o['origen'] == 'caseta') ...[
                  const SizedBox(height: 6),
                  const Etiqueta('Reportada en caseta al entrar', Color(0xFF455A64), icono: Icons.security),
                ],
                if (o['puede_rodar'] == false) ...[
                  const SizedBox(height: 6),
                  const Etiqueta('No puede rodar', Color(0xFFC62828), icono: Icons.warning_amber),
                ],
                if (o['motivo'] != null) ...[
                  const SizedBox(height: 8),
                  Text('Motivo: ${o['motivo']}', style: TextStyle(color: color)),
                ],
                const SizedBox(height: 8),
                Text(
                    'Abierta hace ${o['dias_abierta'] ?? 0} días · por ${o['creado_por_nombre'] ?? '—'}'
                    '${o['autorizada_por_nombre'] != null ? ' · autorizó ${o['autorizada_por_nombre']}' : ''}',
                    style: tema.textTheme.bodySmall),
              ]),
            ),
          ),
          if (acciones.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Wrap(spacing: 8, runSpacing: 8, children: acciones),
            ),
          if (adm && estado == 'solicitud')
            Card(
              color: Colors.orange.withValues(alpha: 0.10),
              child: ListTile(
                leading: Icon(Icons.inbox_outlined, color: Colors.orange.shade800),
                title: Text('Solicitud de ${o['creado_por_nombre'] ?? 'despacho'}'),
                subtitle: const Text('Si la aceptas, la unidad pasa a taller en el inventario y no sale hasta que la liberes.'),
              ),
            ),
          if (adm && estado == 'diagnostico')
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline, color: Color(0xFF1565C0)),
                title: Text('Falta autorizar la OT'),
                subtitle: Text('Puedes agregar y asignar tareas, pero ninguna empieza hasta autorizar.'),
              ),
            ),
          if (estado == 'por_autorizar' && !widget.permisos.autoriza)
            const Card(
              child: ListTile(
                leading: Icon(Icons.hourglass_top, color: Color(0xFF8E24AA)),
                title: Text('Esperando a la directora'),
                subtitle: Text('Mientras tanto no se pueden iniciar tareas.'),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('Diagnóstico y costos', style: tema.textTheme.titleMedium)),
                  if (adm && abierta)
                    TextButton.icon(onPressed: () => _editar(o), icon: const Icon(Icons.edit), label: const Text('Editar')),
                ]),
                const SizedBox(height: 4),
                _Dato('Diagnóstico', o['diagnostico'] as String?),
                _Dato('Taller', o['externo'] == true ? 'Externo: ${o['proveedor'] ?? '—'}' : 'Interno'),
                _Dato('Costo estimado', dinero('costo_estimado')),
                _Dato('Costo final', dinero('costo_final')),
                _Dato('Autorizado hasta', dinero('monto_autorizado')),
              ]),
            ),
          ),
          if (o['cliente'] != null)
            Card(
              child: ListTile(
                leading: Icon(o['cobrada_en'] != null ? Icons.paid : Icons.request_quote_outlined,
                    color: o['cobrada_en'] != null ? const Color(0xFF2E7D32) : const Color(0xFF6A1B9A)),
                title: Text(o['cobro_monto'] == null
                    ? 'Cobro a ${o['cliente']}: sin monto'
                    : 'Cobro a ${o['cliente']}: \$${miles(o['cobro_monto'] as num?)}'),
                subtitle: Text([
                  o['cobrada_en'] != null ? 'Cobrada el ${fechaCorta(o['cobrada_en'] as String?)}' : 'Por cobrar',
                  if (o['cobro_nota'] != null) '${o['cobro_nota']}',
                ].join(' · ')),
                trailing: adm && !const {'rechazada', 'cancelada'}.contains(estado)
                    ? TextButton(onPressed: () => _cobro(o), child: const Text('Editar'))
                    : null,
              ),
            ),
          if (abierta && o['unidad_propia'] == true)
            Card(
              color: o['permite_salida'] == true ? null : const Color(0xFFFFEBEE),
              child: ListTile(
                leading: Icon(o['permite_salida'] == true ? Icons.lock_open : Icons.lock,
                    color: o['permite_salida'] == true ? const Color(0xFF2E7D32) : const Color(0xFFC62828)),
                title: Text(o['permite_salida'] == true
                    ? 'Caseta: puede salir mientras se repara'
                    : 'Caseta: no puede salir hasta liberar la OT'),
                subtitle: const Text('Las unidades de STX con OT abierta no salen, salvo que taller lo permita.'),
                trailing: adm
                    ? TextButton(
                        onPressed: () => _permitirSalida(o['permite_salida'] != true),
                        child: Text(o['permite_salida'] == true ? 'Ya no' : 'Dejar salir'),
                      )
                    : null,
              ),
            ),
          DocumentosOt(
            key: ValueKey('docs-${o['actualizado_en']}'),
            otId: widget.id,
            estado: estado,
            administra: adm,
            tareas: tareas,
            costoEstimado: o['costo_estimado'] as num?,
            alCambiarOt: _recargar,
          ),
          RefaccionesOt(
            key: ValueKey('refs-${o['actualizado_en']}'),
            otId: widget.id,
            otTexto: o['folio_texto'] as String?,
            estado: estado ?? '',
            administra: adm,
            alCambiar: _recargar,
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const SizedBox(width: 8),
                  Expanded(child: Text('Tareas', style: tema.textTheme.titleMedium)),
                  if (adm && abierta && estado != 'terminada')
                    TextButton.icon(onPressed: () => _nuevaTarea(o), icon: const Icon(Icons.add), label: const Text('Agregar')),
                ]),
                if (tareas.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Sin tareas. Agrega las tareas y asígnalas a alguien del taller.'),
                  ),
                for (final t in tareas) _FilaTarea(t: t, onTap: adm ? () => _accionesTarea(t) : null),
              ]),
            ),
          ),
          if (aprobadas.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Trabajo realizado', style: tema.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  for (final t in aprobadas)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text('• ${t['descripcion']} — ${t['mecanico'] ?? '—'}, '
                          '${duracion(t['minutos_trabajados'] as num?)}'
                          '${t['nota_mecanico'] != null ? '. ${t['nota_mecanico']}' : ''}'),
                    ),
                  if (o['trabajo_realizado'] != null) ...[
                    const SizedBox(height: 4),
                    Text('${o['trabajo_realizado']}'),
                  ],
                ]),
              ),
            ),
          Card(
            child: ExpansionTile(
              title: const Text('Historial'),
              children: [
                for (final h in historial)
                  ListTile(
                    dense: true,
                    leading: h['tarea_id'] != null
                        ? const Icon(Icons.build_circle_outlined, color: Color(0xFF455A64))
                        : h['estado_anterior'] == h['estado']
                        ? const Icon(Icons.receipt_long_outlined, color: Color(0xFF6D4C41))
                        : Icon(estadoOt(h['estado'] as String?).$3, color: estadoOt(h['estado'] as String?).$2),
                    title: Text(h['tarea_id'] != null || h['estado_anterior'] == h['estado']
                        ? '${h['nota'] ?? ''}'
                        : estadoOt(h['estado'] as String?).$1 + (h['nota'] != null ? ' — ${h['nota']}' : '')),
                    subtitle: Text('${fechaHora(h['en'] as String?)} · ${h['usuario'] ?? 'Sistema'}'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String fechaHora(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '—';
  return '${fechaCorta(iso)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class _Dato extends StatelessWidget {
  final String etiqueta;
  final String? valor;
  const _Dato(this.etiqueta, this.valor);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(etiqueta, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: Text(valor == null || valor!.isEmpty ? '—' : valor!)),
        ]),
      );
}

class _FilaTarea extends StatelessWidget {
  final Fila t;
  final VoidCallback? onTap;
  const _FilaTarea({required this.t, this.onTap});

  @override
  Widget build(BuildContext context) {
    final (texto, color, icono) = estadoTarea(t['estado'] as String?);
    final corriendo = t['estado'] == 'en_curso';
    final est = (t['minutos_estimados'] as num?)?.toInt();
    return ListTile(
      onTap: onTap,
      leading: Icon(icono, color: color),
      title: Text('${t['descripcion']}',
          style: TextStyle(decoration: t['estado'] == 'cancelada' ? TextDecoration.lineThrough : null)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$texto · ${t['mecanico'] ?? 'Sin mecánico'}'),
        Row(children: [
          const Icon(Icons.timer_outlined, size: 14),
          const SizedBox(width: 4),
          Cronometro(
              key: ValueKey('${t['id']}'), minutosBase: (t['minutos_trabajados'] as num?) ?? 0, corriendo: corriendo),
          if (est != null) Text(' de ${duracion(est)} estimados'),
        ]),
        if (t['motivo_pausa'] != null && t['estado'] == 'en_pausa') Text('Pausa: ${t['motivo_pausa']}'),
        if (t['nota_mecanico'] != null) Text('Nota: ${t['nota_mecanico']}'),
        if (t['motivo_regreso'] != null && t['estado'] != 'aprobada')
          Text('Regresada: ${t['motivo_regreso']}', style: const TextStyle(color: Color(0xFFC62828))),
      ]),
      trailing: onTap == null ? null : const Icon(Icons.more_vert),
    );
  }
}

/// Diagnóstico, taller externo y costos.
class _DialogoDiagnostico extends StatefulWidget {
  final Fila o;
  const _DialogoDiagnostico({required this.o});

  @override
  State<_DialogoDiagnostico> createState() => _DialogoDiagnosticoState();
}

class _DialogoDiagnosticoState extends State<_DialogoDiagnostico> {
  late final _diag = TextEditingController(text: widget.o['diagnostico'] as String?);
  late final _estimado = TextEditingController(text: _num(widget.o['costo_estimado']));
  late final _final = TextEditingController(text: _num(widget.o['costo_final']));
  late final _falla = TextEditingController(text: widget.o['falla'] as String?);
  late bool _externo = widget.o['externo'] == true;
  late final bool _autorizada =
      const {'autorizada', 'en_reparacion', 'espera_refaccion', 'terminada'}.contains(widget.o['estado']);
  late String? _proveedor = widget.o['proveedor_id'] as String?;
  late String _prioridad = '${widget.o['prioridad'] ?? 'normal'}';
  late String? _sistema = widget.o['sistema'] as String?;
  final _proveedores = DatosTaller.proveedores();
  bool _guardando = false;

  static String _num(Object? x) => x == null ? '' : '${(x as num).round()}';

  @override
  void dispose() {
    for (final c in [_diag, _estimado, _final, _falla]) {
      c.dispose();
    }
    super.dispose();
  }

  num? _leer(TextEditingController c) => num.tryParse(c.text.replaceAll(',', '').replaceAll('\$', '').trim());

  Future<void> _guardar() async {
    if (_externo && _proveedor == null) return avisar(context, 'Elige el proveedor del taller externo');
    setState(() => _guardando = true);
    String? nuevo;
    final ok = await intentar(context, () async {
      nuevo = await DatosTaller.editarOt({
        'id': widget.o['id'],
        'falla': _falla.text.trim(),
        'prioridad': _prioridad,
        'sistema': _sistema,
        'diagnostico': _diag.text.trim(),
        'externo': _externo,
        'proveedor_id': _externo ? _proveedor : null,
        'costo_estimado': _leer(_estimado),
        if (_autorizada) 'costo_final': _leer(_final),
      });
    });
    if (!mounted) return;
    if (ok) {
      if (nuevo == 'por_autorizar' && widget.o['estado'] != 'por_autorizar') {
        avisar(context, 'El costo pasó de lo autorizado: se mandó a la directora');
      }
      Navigator.pop(context, true);
    } else {
      setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Diagnóstico y costos'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _falla,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Falla'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: prioridades.containsKey(_prioridad) ? _prioridad : 'normal',
              decoration: const InputDecoration(labelText: 'Prioridad'),
              items: [for (final e in prioridades.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _prioridad = v ?? 'normal'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: sistemas.contains(_sistema) ? _sistema : null,
              decoration: const InputDecoration(labelText: 'Sistema'),
              items: [for (final s in sistemas) DropdownMenuItem(value: s, child: Text(s))],
              onChanged: (v) => setState(() => _sistema = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _diag,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Diagnóstico'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Taller externo'),
              subtitle: const Text('Siempre lo autoriza la directora'),
              value: _externo,
              onChanged: (v) => setState(() => _externo = v),
            ),
            if (_externo)
              FutureBuilder<List<Fila>>(
                future: _proveedores,
                builder: (context, snap) {
                  final lista = (snap.data ?? const <Fila>[]).where((p) => p['activo'] == true).toList();
                  return DropdownButtonFormField<String>(
                    initialValue: lista.any((p) => p['id'] == _proveedor) ? _proveedor : null,
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: 'Proveedor *',
                        helperText: lista.isEmpty && snap.hasData ? 'Da de alta el taller en Proveedores' : null),
                    items: [
                      for (final p in lista)
                        DropdownMenuItem(value: '${p['id']}', child: Text('${p['nombre']}', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setState(() => _proveedor = v),
                  );
                },
              ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _estimado,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Costo estimado', prefixText: '\$ ', suffixText: 'MXN'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _final,
                  enabled: _autorizada,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Costo final',
                    prefixText: '\$ ',
                    suffixText: 'MXN',
                    helperText: _autorizada ? 'Lo que se gastó' : 'Se captura después de autorizar',
                  ),
                ),
              ),
            ]),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _guardando ? null : _guardar, child: Text(_guardando ? 'Guardando…' : 'Guardar')),
      ],
    );
  }
}

/// Nueva tarea o edición.
class _DialogoTarea extends StatefulWidget {
  final String otId;
  final List<Fila> mecanicos;
  final Fila? tarea;
  final bool puedeEmpezar; // la OT ya está autorizada
  const _DialogoTarea({required this.otId, required this.mecanicos, this.tarea, this.puedeEmpezar = false});

  @override
  State<_DialogoTarea> createState() => _DialogoTareaState();
}

class _DialogoTareaState extends State<_DialogoTarea> {
  late final _desc = TextEditingController(text: widget.tarea?['descripcion'] as String?);
  late final _min = TextEditingController(
      text: widget.tarea?['minutos_estimados'] == null ? '' : '${widget.tarea!['minutos_estimados']}');
  String? _mecanico; // null = sin asignar
  bool _empezar = false;
  bool _guardando = false;

  @override
  void dispose() {
    _desc.dispose();
    _min.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_desc.text.trim().isEmpty) return avisar(context, 'Describe la tarea');
    final min = int.tryParse(_min.text.trim());
    setState(() => _guardando = true);
    final ok = await intentar(context, () async {
      if (widget.tarea == null) {
        await DatosTaller.agregarTarea({
          'ot_id': widget.otId,
          'descripcion': _desc.text.trim(),
          'mecanico_id': _mecanico,
          'minutos_estimados': min,
          'iniciar': widget.puedeEmpezar && _mecanico != null && _empezar,
        });
      } else {
        await DatosTaller.editarTarea({'id': widget.tarea!['id'], 'descripcion': _desc.text.trim(), 'minutos_estimados': min});
      }
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nueva = widget.tarea == null;
    return AlertDialog(
      title: Text(nueva ? 'Nueva tarea' : 'Editar tarea'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _desc,
              autofocus: true,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Tarea *', hintText: 'Ej. Cambiar balatas traseras'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _min,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Tiempo estimado (opcional)', suffixText: 'min'),
            ),
            if (nueva) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _mecanico,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '¿Quién la hace?'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Sin asignar (se decide después)')),
                  for (final m in widget.mecanicos) DropdownMenuItem<String?>(value: '${m['id']}', child: Text('${m['nombre']}')),
                ],
                onChanged: (v) => setState(() => _mecanico = v),
              ),
              if (_mecanico != null && widget.puedeEmpezar)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Empieza ahora'),
                  subtitle: const Text('Arranca el contador en este momento'),
                  value: _empezar,
                  onChanged: (v) => setState(() => _empezar = v),
                ),
              if (widget.mecanicos.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Aún no hay personal. Agrégalo en "Personal de taller".'),
                ),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _guardando ? null : _guardar, child: Text(_guardando ? 'Guardando…' : 'Guardar')),
      ],
    );
  }
}

/// Terminar la OT: costo final obligatorio (lo que se gastó) y nota.
class _DialogoTerminar extends StatefulWidget {
  final Fila o;
  final num facturado;
  final num refacciones;
  const _DialogoTerminar({required this.o, this.facturado = 0, this.refacciones = 0});

  @override
  State<_DialogoTerminar> createState() => _DialogoTerminarState();
}

class _DialogoTerminarState extends State<_DialogoTerminar> {
  late final _costo = TextEditingController(
      text: widget.o['costo_final'] != null
          ? '${(widget.o['costo_final'] as num).round()}'
          : widget.facturado + widget.refacciones > 0
          ? (widget.facturado + widget.refacciones).toStringAsFixed(2)
          : '');
  final _nota = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _costo.dispose();
    _nota.dispose();
    super.dispose();
  }

  void _aceptar() {
    final c = num.tryParse(_costo.text.replaceAll(',', '').replaceAll(r'$', '').trim());
    if (c == null || c < 0) return setState(() => _error = 'Escribe lo que se gastó (puede ser 0)');
    Navigator.pop(context, (c, _nota.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final autorizado = widget.o['monto_autorizado'] as num?;
    final ayuda = [
      if (widget.facturado > 0) 'Facturado: \$${miles(widget.facturado.round())}',
      if (widget.refacciones > 0) 'Refacciones del almacén: \$${miles(widget.refacciones.round())}',
      if (autorizado != null) 'Autorizado: \$${miles(autorizado)}',
    ].join(' · ');
    return AlertDialog(
      title: Text('Terminar ${widget.o['folio_texto'] ?? 'OT'}'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Revisa la unidad antes de terminar. Si sale algo más, agrega otra tarea en lugar de terminar.'),
          const SizedBox(height: 12),
          TextField(
            controller: _costo,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Costo final (lo que se gastó) *',
              prefixText: r'$ ',
              suffixText: 'MXN',
              helperText: ayuda.isEmpty ? null : ayuda,
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nota,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nota (opcional)'),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _aceptar, child: const Text('Terminar')),
      ],
    );
  }
}

/// Monto a cobrar a la otra línea y si ya se cobró.
class _DialogoCobro extends StatefulWidget {
  final Fila o;
  final num facturado;
  const _DialogoCobro({required this.o, required this.facturado});

  @override
  State<_DialogoCobro> createState() => _DialogoCobroState();
}

class _DialogoCobroState extends State<_DialogoCobro> {
  late final _monto = TextEditingController(
      text: '${widget.o['cobro_monto'] ?? widget.o['costo_final'] ?? (widget.facturado > 0 ? widget.facturado : '')}');
  final _nota = TextEditingController();
  late bool _cobrada = widget.o['cobrada_en'] != null;
  String? _error;

  bool get _puedeCobrar => const {'terminada', 'liberada'}.contains(widget.o['estado']);

  @override
  void dispose() {
    _monto.dispose();
    _nota.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Cobro a ${widget.o['cliente']}'),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _monto,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Monto a cobrar *',
              prefixText: r'$ ',
              suffixText: 'MXN',
              helperText: [
                if (widget.o['costo_final'] != null) 'Costo final: \$${miles(widget.o['costo_final'] as num?)}',
                if (widget.facturado > 0) 'Facturado: \$${miles(widget.facturado.round())}',
              ].join(' · '),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _nota,
            decoration: const InputDecoration(labelText: 'Nota (factura de cobro, acuerdo…)'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ya se cobró'),
            subtitle: _puedeCobrar ? null : const Text('Se marca cuando la OT esté terminada'),
            value: _cobrada,
            onChanged: _puedeCobrar ? (v) => setState(() => _cobrada = v) : null,
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () {
            final m = num.tryParse(_monto.text.replaceAll(',', '').replaceAll(r'$', '').trim());
            if (m == null || m < 0) return setState(() => _error = 'Escribe el monto');
            Navigator.pop(context, (m, _cobrada, _nota.text.trim()));
          },
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Fallas reportadas de la OT: sistema, quién la reportó y si ya es tarea.
class FallasOt extends StatelessWidget {
  final List<Fila> fallas;
  final bool puedePasar;
  final void Function(String? falla) alPasar;
  const FallasOt({super.key, required this.fallas, required this.puedePasar, required this.alPasar});

  static const _origenes = {'operador': 'operador', 'caseta': 'caseta', 'despacho': 'despacho', 'taller': 'taller'};

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final sinTarea = fallas.where((f) => f['tarea_id'] == null).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(fallas.length == 1 ? 'Falla' : 'Fallas reportadas (${fallas.length})', style: tema.textTheme.labelLarge),
        ),
        if (puedePasar && sinTarea > 1)
          TextButton.icon(
            onPressed: () => alPasar(null),
            icon: const Icon(Icons.playlist_add, size: 18),
            label: Text('Todas a tareas ($sinTarea)'),
          ),
      ]),
      for (final (i, f) in fallas.indexed)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
              radius: 11,
              backgroundColor: tema.colorScheme.secondaryContainer,
              child: Text('${i + 1}', style: tema.textTheme.labelSmall),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(TextSpan(children: [
                  if (f['sistema'] != null)
                    TextSpan(text: '${f['sistema']}: ', style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: '${f['falla']}'),
                ])),
                Text(
                  [
                    if (f['reporto'] != null) 'Reportó ${f['reporto']}' else 'Reportó ${_origenes[f['origen']] ?? f['origen']}',
                    fechaHora(f['creado_en'] as String?),
                  ].join(' · '),
                  style: tema.textTheme.bodySmall,
                ),
              ]),
            ),
            if (f['tarea_id'] != null)
              const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Tooltip(message: 'Ya es tarea', child: Icon(Icons.task_alt, size: 20, color: Color(0xFF2E7D32))),
              )
            else if (puedePasar)
              IconButton(
                tooltip: 'Pasar a tarea',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.playlist_add),
                onPressed: () => alPasar(f['id'] as String),
              ),
          ]),
        ),
    ]);
  }
}
