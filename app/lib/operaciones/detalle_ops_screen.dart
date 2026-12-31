import 'package:flutter/material.dart';

import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaCorta;
import '../util.dart';
import 'cierre_ops.dart';
import 'datos_ops.dart';
import 'docs_salida_ops.dart';
import 'mensajes_ops.dart';
import 'movimiento_ops_screen.dart';

/// Detalle de un movimiento: estatus de documentos y de operación, marcas,
/// horas e historial.
class DetalleOpsScreen extends StatefulWidget {
  final String id;
  final FuenteOps fuente;
  final bool opera;
  final bool servicio; // servicio a cliente: corrige o cancela mientras está por asignar
  const DetalleOpsScreen(
      {super.key, required this.id, this.fuente = const FuenteOps(), this.opera = true, this.servicio = false});

  @override
  State<DetalleOpsScreen> createState() => _DetalleOpsScreenState();
}

class _DetalleOpsScreenState extends State<DetalleOpsScreen> {
  late Future<Fila> _datos;
  FuenteOps get _f => widget.fuente;

  @override
  void initState() {
    super.initState();
    _datos = _f.movimiento(widget.id);
  }

  void _recargar() => setState(() {
        _datos = _f.movimiento(widget.id);
      });

  Future<void> _accion(Future<void> Function() a, {String? exito}) async {
    if (await intentar(context, a, exito: exito)) _recargar();
  }

  Future<void> _abrir(Widget w) async {
    final r = await Navigator.push<Object?>(context, MaterialPageRoute(builder: (_) => w));
    if (!mounted) return;
    if (r is String && r != widget.id) {
      // Copia guardada: se abre la nueva
      await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => DetalleOpsScreen(id: r, fuente: _f)));
    } else {
      _recargar();
    }
  }

  Widget _filaAduana(Fila m, String lado, String titulo, bool activo) {
    final a = m['aduana_$lado'] as Map?;
    final r = a?['resultado'] as String?;
    final liberado = DateTime.tryParse('${a?['liberado']}')?.toLocal();
    final color = switch (r) { null => Colors.grey, 'verde' => Colors.green, _ => Colors.red };
    return ListTile(
      leading: Icon(r == null ? Icons.radio_button_unchecked : Icons.circle, color: color),
      title: Text('$titulo: ${r == null ? 'sin dato' : resultadosAduana[r] ?? r}'),
      subtitle: Text([
        if (liberado != null) 'Liberado ${fechaHora(liberado)}',
        if (texto(a?['nota']).isNotEmpty) '${a!['nota']}',
        if (r == null) 'Lo reporta el operador o despacho',
      ].join(' · ')),
      trailing: activo ? const Icon(Icons.edit_outlined) : null,
      onTap: activo ? () => _editarAduana(lado, titulo, a) : null,
    );
  }

  Future<void> _editarAduana(String lado, String titulo, Map? actual) async {
    final r = await showDialog<(String?, DateTime?, String?)>(
      context: context,
      builder: (_) => DialogoAduana(titulo: titulo, actual: actual),
    );
    if (r == null || !mounted) return;
    await _accion(() => _f.aduana(widget.id, lado, r.$1, liberado: r.$2, nota: r.$3), exito: '$titulo guardada');
  }

  /// Stops que pidió despacho: servicio a cliente o el supervisor los autoriza.
  List<Widget> _solicitudes(Fila m) {
    final l = [for (final x in (m['solicitudes'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    if (l.isEmpty) return const [];
    return [
      const SizedBox(height: 8),
      Text('Stops por autorizar', style: Theme.of(context).textTheme.titleMedium),
      Card(
        color: Colors.amber.shade50,
        child: Column(children: [
          for (final x in l)
            ListTile(
              leading: const Icon(Icons.add_location_alt_outlined, color: Colors.orange),
              title: Text('${x['lugar']}'),
              subtitle: Text([if (texto(x['nota']).isNotEmpty) '${x['nota']}', 'Pidió ${x['por'] ?? '—'}'].join(' · ')),
              trailing: FuenteOps.comercial
                  ? Wrap(children: [
                      IconButton(
                        tooltip: 'Rechazar',
                        icon: const Icon(Icons.close, color: Colors.red),
                        onPressed: () async {
                          final motivo = await pedirMotivo(context, 'Rechazar stop en ${x['lugar']}');
                          if (motivo == null) return;
                          await _accion(() => _f.resolverSolicitud('${x['id']}', false, motivo: motivo),
                              exito: 'Stop rechazado');
                        },
                      ),
                      IconButton(
                        tooltip: 'Autorizar',
                        icon: const Icon(Icons.check, color: Colors.green),
                        onPressed: () => _accion(() => _f.resolverSolicitud('${x['id']}', true), exito: 'Stop autorizado'),
                      ),
                    ])
                  : const Text('Pendiente'),
            ),
        ]),
      ),
    ];
  }

  Future<void> _seguimiento(String tipo) async {
    String? nota;
    if (seguimientoConNota.contains(tipo)) {
      nota = await pedirMotivo(context, tiposSeguimiento[tipo]!.$1, ayuda: tipo == 'reporte' ? 'Dónde va' : 'Qué pasó');
      if (nota == null) return;
    }
    await _accion(() => _f.seguimiento(widget.id, tipo, nota: nota), exito: tiposSeguimiento[tipo]!.$1);
  }

  Future<void> _ofrecer() async {
    final List<Fila> permis;
    try {
      final r = await _f.recursos(DateTime.now(), 'nacional');
      permis = [
        for (final o in (r['operadores'] as List? ?? const []))
          if ((o as Map)['tipo'] == 'permisionario') Map<String, dynamic>.from(o)
      ];
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
      return;
    }
    if (!mounted) return;
    if (permis.isEmpty) {
      avisar(context, 'No hay permisionarios activos');
      return;
    }
    final elegido = await showModalBottomSheet<Fila>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('Ofrecer el viaje a…'), subtitle: Text('Fuera de su ruta contratada: puede rechazarlo')),
        for (final o in permis)
          ListTile(
            leading: const Icon(Icons.handshake_outlined),
            title: Text('${o['nombre']}'),
            subtitle: Text([if (o['linea'] != null) '${o['linea']}', if ((o['movimientos'] ?? 0) > 0) '${o['movimientos']} mov. hoy'].join(' · ')),
            onTap: () => Navigator.pop(ctx, o),
          ),
      ]),
    );
    if (elegido == null) return;
    await _accion(() => _f.ofrecer(widget.id, '${elegido['id']}'), exito: 'Ofrecido a ${elegido['nombre']}');
  }

  Future<void> _responder(Map oferta, bool acepto) async {
    String? motivo;
    if (!acepto) {
      motivo = await pedirMotivo(context, 'Rechazó el viaje', ayuda: 'Por qué lo rechazó');
      if (motivo == null) return;
    }
    try {
      final r = await _f.responderOferta('${oferta['id']}', acepto, motivo: motivo);
      if (!mounted) return;
      avisar(context, r['aviso'] as String? ?? (acepto ? 'Aceptó: queda asignado' : 'Rechazo registrado'));
      _recargar();
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  Future<void> _ponerDocs(Fila m, String estado) async {
    final orden = estadosDocs.keys.toList();
    final atras = orden.indexOf(estado) < orden.indexOf('${m['estado_docs']}');
    String? nota;
    if (atras) {
      nota = await pedirMotivo(context, 'Regresar a ${estadosDocs[estado]}', ayuda: 'Por qué regresa');
      if (nota == null) return;
    }
    await _accion(() => _f.cambiarEstado(widget.id, 'docs', estado, nota: nota), exito: estadosDocs[estado]);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Fila>(
      future: _datos,
      builder: (context, snap) {
        final m = snap.data;
        final activo = widget.opera && m != null && m['estado_op'] != 'entregado' && m['estado_op'] != 'cancelado';
        final corrige = activo || (widget.servicio && m != null && m['estado_op'] == 'pendiente');
        return Scaffold(
          appBar: AppBar(
            title: Text(m == null ? 'Movimiento' : '${m['folio']}'),
            actions: [
              if (m != null) ...[
                IconButton(
                  tooltip: 'Mensaje para WhatsApp o correo',
                  icon: const Icon(Icons.forum_outlined),
                  onPressed: () => mostrarMensajes(context, [m]),
                ),
                if (corrige)
                  IconButton(
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f, inicial: m, servicio: !widget.opera)),
                  ),
                if (widget.opera || corrige)
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'copiar') {
                      await _abrir(MovimientoOpsScreen(fuente: _f, inicial: m, copiar: true, servicio: !widget.opera));
                    } else if (v == 'cancelar') {
                      final motivo = await pedirMotivo(context, 'Cancelar ${m['folio']}');
                      if (motivo != null) await _accion(() => _f.cancelar(widget.id, motivo), exito: 'Cancelado');
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'copiar', child: ListTile(leading: Icon(Icons.copy_all), title: Text('Copiar (otra caja u operador)'))),
                    if (corrige)
                      const PopupMenuItem(value: 'cancelar', child: ListTile(leading: Icon(Icons.cancel_outlined), title: Text('Cancelar'))),
                  ],
                ),
              ],
            ],
          ),
          body: m == null
              ? EstadoCarga(snap: snap, reintentar: _recargar)
              : RefreshIndicator(
                  onRefresh: () async {
                    _recargar();
                    await _datos;
                  },
                  child: Angosto(child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: _contenido(m, activo))),
                ),
        );
      },
    );
  }

  List<Widget> _contenido(Fila m, bool activo) {
    final tema = Theme.of(context);
    final historial = [for (final h in (m['historial'] as List? ?? const [])) Map<String, dynamic>.from(h as Map)];
    final disp = m['disponibilidad'] as Map?;
    final bloqueos = [for (final x in (disp?['bloqueos'] as List? ?? const [])) '$x'];
    final avisos = [for (final x in (disp?['avisos'] as List? ?? const [])) '$x'];
    final avc = avcEtiqueta(m);
    final docs = m['estado_docs'] as String?;

    // Hora en que entró a cada estatus de documentos (la última vez)
    final horaDocs = <String, DateTime>{};
    for (final h in historial) {
      if (h['campo'] == 'docs' && h['a'] != null) horaDocs['${h['a']}'] = DateTime.parse('${h['en']}');
      if (h['campo'] == 'alta' && docs != null && horaDocs.isEmpty) horaDocs['layout_pending'] = DateTime.parse('${h['en']}');
    }

    Widget dato(String t, Object? v) => v == null || '$v'.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 110, child: Text(t, style: tema.textTheme.bodySmall)),
              Expanded(child: Text('$v')),
            ]),
          );

    String? horaDe(String k) {
      final d = DateTime.tryParse(texto(m[k]));
      return d == null ? null : fechaHora(d);
    }

    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(iconoTipo(m['tipo'] as String?)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${tiposMovimiento[m['tipo']] ?? ''}${m['sentido'] != null ? ' · ${texto(m['sentido']).toUpperCase()}' : ''}'
                  '${m['carga'] == 'vacia' ? ' · Vacía' : m['carga'] == 'cargada' ? ' · Cargada' : ''}',
                  style: tema.textTheme.titleMedium,
                ),
              ),
              Etiqueta(estadosOp[m['estado_op']] ?? '', colorOp(m['estado_op'] as String?)),
            ]),
            const Divider(),
            dato('Caja', m['caja'] == null ? null : [m['caja'], if (m['placas'] != null) 'placas ${m['placas']}'].join(' · ')),
            dato('VIN', m['vin']),
            dato('Línea', m['linea']),
            dato('Cliente', m['cliente']),
            dato('Guía / ref.', m['guia']),
            dato('Equipo de amarre', textoAmarre(m['amarre'])),
            dato('Orden', m['orden'] == null ? null : '${m['orden']} · tramo ${m['orden_paso']} de ${m['orden_tramos']}'),
            dato('Viaje TSI/cliente', m['ref_externa']),
            if (m['tipo'] == 'viaje_nacional')
              dato('Viaje', [if (m['corto'] == true) 'Corto (mismo día)', if (m['redondo'] == true) 'Redondo', if (m['regreso_de'] != null) 'Regreso']
                  .join(' · ')),
            dato('Ruta', rutaTexto(m)),
            dato('Fecha', '${fechaCorta(texto(m['fecha']))}${m['hora_cita'] != null ? ' · cita ${texto(m['hora_cita']).substring(0, 5)}' : ''}'),
            dato('Tracto', m['unidad']),
            dato('Operador', [m['operador'], m['operador2']].whereType<String>().join(' / ')),
            dato('Despachador', m['despachador']),
            dato('Autorizó', m['autorizo'] == null ? null : [m['autorizo'], if (m['autorizo_medio'] != null) 'por ${m['autorizo_medio']}'].join(' ')),
            if (m['forzado_motivo'] != null) dato('Forzado', m['forzado_motivo']),
            if (m['cancelado_motivo'] != null) dato('Cancelado', m['cancelado_motivo']),
            dato('Notas', m['notas']),
          ]),
        ),
      ),
      if (bloqueos.isNotEmpty || avisos.isNotEmpty)
        Card(
          color: (bloqueos.isNotEmpty ? const Color(0xFFC62828) : const Color(0xFFEF6C00)).withValues(alpha: 0.07),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(bloqueos.isNotEmpty ? 'No puede salir así' : 'Revisar', style: tema.textTheme.titleSmall),
              for (final b in bloqueos) Text('• $b', style: const TextStyle(color: Color(0xFFC62828))),
              for (final a in avisos) Text('• $a', style: const TextStyle(color: Color(0xFFEF6C00))),
            ]),
          ),
        ),
      if (activo && siguientesOp(m['estado_op'] as String?, m['tipo'] as String?).isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in siguientesOp(m['estado_op'] as String?, m['tipo'] as String?))
              FilledButton.tonalIcon(
                onPressed: () => _accion(() => _f.cambiarEstado(widget.id, 'op', s), exito: estadosOp[s]),
                icon: Icon(switch (s) {
                  'en_camino' => Icons.play_arrow,
                  'en_aduana' => Icons.account_balance_outlined,
                  'cruzando' => Icons.swap_horiz,
                  _ => Icons.flag,
                }),
                label: Text(estadosOp[s]!),
              ),
          ]),
        ),
      if (m['espera_tramo'] == true && m['estado_op'] == 'pendiente')
        const Card(
          child: ListTile(
            leading: Icon(Icons.hourglass_empty),
            title: Text('Espera el tramo anterior'),
            subtitle: Text('Se puede asignar desde ya, pero el tramo anterior de la orden no ha terminado'),
          ),
        ),
      if (m['estado_op'] == 'pendiente' && activo && !esExterno(m['tipo']))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: FilledButton.icon(
            onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f, inicial: m)),
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Asignar tracto y operador'),
          ),
        ),
      ..._ofertas(m, activo),
      if (activo && const {'asignado', 'en_camino', 'en_aduana', 'cruzando'}.contains(m['estado_op'])) ...[
        const SizedBox(height: 8),
        Text('Seguimiento', style: tema.textTheme.titleMedium),
        Text('Lo que reporta el operador; guarda la hora', style: tema.textTheme.bodySmall),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final e in tiposSeguimiento.entries)
            if (m['tipo'] == 'viaje_nacional' ? !const {'verde', 'rojo'}.contains(e.key) : true)
              ActionChip(
                avatar: Icon(e.value.$2, size: 18, color: colorSeguimiento(e.key)),
                label: Text(e.value.$1),
                onPressed: () => _seguimiento(e.key),
              ),
        ]),
      ],
      if (m['tipo'] == 'viaje_nacional') ..._viaje(m, activo),
      ..._tramos(m),
      if (docs != null) ...[
        const SizedBox(height: 8),
        Text('Documentos', style: tema.textTheme.titleMedium),
        Card(
          child: Column(children: [
            for (final e in estadosDocs.entries)
              _PasoDocs(
                clave: e.key,
                actual: docs,
                hora: horaDocs[e.key],
                alTocar: activo && e.key != docs ? () => _ponerDocs(m, e.key) : null,
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(children: [
            ListTile(
              leading: const Icon(Icons.event_outlined),
              title: Text(avc?.texto ?? 'Sin AVC registrado'),
              subtitle: Text(m['avc_tipo'] == null
                  ? 'Se captura al editar'
                  : '${m['avc_tipo'] == 'normal' ? 'Pedimento normal' : 'Remesa o consolidado'} del ${fechaCorta(texto(m['avc_fecha']))}'
                      ' · vence ${fechaCorta(texto(m['avc_vence']))}'),
              trailing: avc == null ? null : Icon(Icons.circle, color: avc.color, size: 14),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.build_circle_outlined),
              title: const Text('AVC en rectificación'),
              value: m['avc_rectificacion'] == true,
              onChanged: activo ? (v) => _accion(() => _f.marcar(widget.id, {'avc_rectificacion': v})) : null,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.verified_outlined),
              title: const Text('Inspeccionada'),
              subtitle: const Text('El patiero ya la revisó'),
              value: m['inspeccionada'] == true,
              onChanged: activo ? (v) => _accion(() => _f.marcar(widget.id, {'inspeccionada': v})) : null,
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Text('Aduanas (CROSSING)', style: tema.textTheme.titleMedium),
        Text('Cómo cruzó en cada aduana y a qué hora quedó liberado', style: tema.textTheme.bodySmall),
        Card(
          child: Column(children: [
            _filaAduana(m, 'mx', 'Aduana mexicana', activo),
            _filaAduana(m, 'us', 'Aduana americana', activo),
          ]),
        ),
      ],
      ..._solicitudes(m),
      if (m['revision_requerida'] == true) DocsSalidaOps(fuente: _f, m: m, opera: widget.opera, alCambiar: _recargar),
      if (m['estado_op'] != 'cancelado' && (FuenteOps.comercial || FuenteOps.factura || widget.opera))
        CierreOps(fuente: _f, m: m, opera: widget.opera, alCambiar: _recargar),
      const SizedBox(height: 8),
      Text('Horas', style: tema.textTheme.titleMedium),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            dato('Salida', horaDe('hora_salida') ?? '—'),
            if (m['tipo'] != 'viaje_nacional') dato('Aduana MX', horaDe('hora_aduana_mx') ?? '—'),
            if (m['tipo'] != 'viaje_nacional') dato('Aduana US', horaDe('hora_aduana_us') ?? '—'),
            dato('Llegada', horaDe('hora_llegada') ?? '—'),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Text('Historial', style: tema.textTheme.titleMedium),
      Card(
        child: Column(children: [
          for (final h in historial.reversed)
            ListTile(
              dense: true,
              leading: Icon(switch (h['campo']) {
                'docs' => Icons.description_outlined,
                'asignacion' => Icons.person_outline,
                'marca' => Icons.flag_outlined,
                'alta' => Icons.add_circle_outline,
                'seguimiento' => tiposSeguimiento[h['a']]?.$2 ?? Icons.chat_outlined,
                'oferta' => Icons.handshake_outlined,
                'hito' => Icons.place_outlined,
                _ => Icons.local_shipping_outlined,
              }),
              title: Text(_textoHistorial(h)),
              subtitle: Text([
                fechaHora(DateTime.parse('${h['en']}')),
                if (h['por'] != null) '${h['por']}',
                if (h['nota'] != null) '${h['nota']}',
              ].join(' · ')),
            ),
        ]),
      ),
    ];
  }

  String _textoHistorial(Fila h) => switch (h['campo']) {
        'alta' => 'Alta del movimiento',
        'docs' => 'Documentos: ${estadosDocs[h['de']] ?? '—'} → ${estadosDocs[h['a']] ?? h['a']}',
        'op' => '${estadosOp[h['de']] ?? '—'} → ${estadosOp[h['a']] ?? h['a']}',
        'asignacion' => 'Asignación: ${h['de'] ?? 'sin asignar'} → ${h['a'] ?? 'sin asignar'}',
        'marca' => switch (h['a']) {
            'listo' => 'Listo para facturar',
            'facturado' => 'Facturado',
            'quitar_listo' => 'Se quitó "listo para facturar"',
            'quitar_facturado' => 'Se quitó "facturado"',
            final String a when tiposDocumentoOps.containsKey(a) => 'Documento ${tiposDocumentoOps[a]}',
            _ when '${h['nota']}'.startsWith('Precio') => 'Precio: ${h['de'] ?? '—'} → ${h['a'] ?? '—'}',
            _ => 'Marcas actualizadas',
          },
        'seguimiento' => tiposSeguimiento[h['a']]?.$1 ?? '${h['a']}',
        'oferta' => switch (h['a']) {
            'ofrecido' => 'Ofrecido',
            'acepto' => 'Aceptó el viaje',
            _ => 'Rechazó el viaje',
          },
        'hito' => switch (h['a']) {
            'llega_parada' => 'Llegó a la parada',
            'sale_parada' => 'Salió de la parada',
            _ => hitosViaje[h['a']] ?? '${h['a']}',
          },
        _ => '${h['campo']}',
      };

  List<Widget> _ofertas(Fila m, bool activo) {
    final ofertas = [for (final o in (m['ofertas'] as List? ?? const [])) Map<String, dynamic>.from(o as Map)];
    final pendiente = ofertas.where((o) => o['respuesta'] == 'pendiente').firstOrNull;
    final puedeOfrecer = activo && m['estado_op'] == 'pendiente' && m['area'] == 'nacional' && m['tipo'] == 'viaje_nacional';
    if (ofertas.isEmpty && !puedeOfrecer) return const [];
    return [
      const SizedBox(height: 8),
      Text('Permisionarios', style: Theme.of(context).textTheme.titleMedium),
      Card(
        child: Column(children: [
          for (final o in ofertas)
            ListTile(
              dense: true,
              leading: Icon(switch (o['respuesta']) {
                'acepto' => Icons.check_circle_outline,
                'rechazo' => Icons.cancel_outlined,
                _ => Icons.hourglass_top,
              }, color: switch (o['respuesta']) {
                'acepto' => const Color(0xFF2E7D32),
                'rechazo' => const Color(0xFFC62828),
                _ => const Color(0xFFEF6C00),
              }),
              title: Text('${o['operador']} · ${switch (o['respuesta']) {
                'acepto' => 'aceptó',
                'rechazo' => 'rechazó',
                _ => 'esperando respuesta',
              }}'),
              subtitle: Text([fechaHora(DateTime.parse('${o['en']}')), if (o['motivo'] != null) '${o['motivo']}'].join(' · ')),
            ),
          if (pendiente != null && activo)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _responder(pendiente, false),
                    icon: const Icon(Icons.close),
                    label: const Text('Rechazó'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _responder(pendiente, true),
                    icon: const Icon(Icons.check),
                    label: const Text('Aceptó'),
                  ),
                ),
              ]),
            )
          else if (puedeOfrecer)
            ListTile(
              leading: const Icon(Icons.handshake_outlined),
              title: const Text('Ofrecer a un permisionario'),
              subtitle: const Text('Para viajes fuera de su ruta contratada'),
              onTap: _ofrecer,
            ),
        ]),
      ),
    ];
  }

  List<Widget> _viaje(Fila m, bool activo) {
    final hitos = m['hitos'] as Map? ?? const {};
    final paradas = [for (final p in (m['paradas'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
    final enRuta = activo && m['estado_op'] != 'pendiente';
    String? hora(Object? v) => DateTime.tryParse(texto(v)) == null ? null : fechaHora(DateTime.parse(texto(v)));
    return [
      const SizedBox(height: 8),
      Text('Hitos del viaje', style: Theme.of(context).textTheme.titleMedium),
      Card(
        child: Column(children: [
          for (final e in hitosViaje.entries) ...[
            ListTile(
              dense: true,
              leading: Icon(hitos[e.key] != null ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: hitos[e.key] != null ? const Color(0xFF2E7D32) : Colors.grey),
              title: Text(e.value),
              trailing: hitos[e.key] != null
                  ? Text(hora(hitos[e.key])!, style: Theme.of(context).textTheme.bodySmall)
                  : (enRuta
                      ? TextButton(onPressed: () => _accion(() => _f.hito(widget.id, e.key), exito: e.value), child: const Text('Marcar'))
                      : null),
            ),
            // Las paradas van después de salir cargado
            if (e.key == 'sale_carga')
              for (final p in paradas)
                ListTile(
                  dense: true,
                  leading: Icon(p['salida'] != null ? Icons.check_circle : (p['llegada'] != null ? Icons.place : Icons.place_outlined),
                      color: p['llegada'] != null ? const Color(0xFF2E7D32) : Colors.grey),
                  title: Text('Parada ${p['orden']}: ${p['lugar']}'),
                  subtitle: Text([
                    if (p['llegada'] != null) 'llegó ${hora(p['llegada'])}',
                    if (p['salida'] != null) 'salió ${hora(p['salida'])}',
                  ].join(' · ')),
                  trailing: !enRuta || p['salida'] != null
                      ? null
                      : TextButton(
                          onPressed: () => _accion(
                              () => _f.hito(widget.id, p['llegada'] == null ? 'llega_parada' : 'sale_parada', parada: '${p['id']}'),
                              exito: p['llegada'] == null ? 'Llegó a ${p['lugar']}' : 'Salió de ${p['lugar']}'),
                          child: Text(p['llegada'] == null ? 'Llegó' : 'Salió'),
                        ),
                ),
          ],
          SwitchListTile(
            secondary: const Icon(Icons.receipt_long_outlined),
            title: const Text('Carta porte lista'),
            subtitle: Text(m['carta_porte_folio'] == null ? 'Sin folio' : 'Folio ${m['carta_porte_folio']}'),
            value: m['carta_porte_lista'] == true,
            onChanged: activo ? (v) => _accion(() => _f.marcar(widget.id, {'carta_porte_lista': v})) : null,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.task_outlined),
            title: const Text('POD recibido'),
            subtitle: Text(hitos['pod_en'] == null ? 'Prueba de entrega firmada' : 'Recibido ${hora(hitos['pod_en'])}'),
            value: hitos['pod_recibido'] == true,
            onChanged: widget.opera ? (v) => _accion(() => _f.marcar(widget.id, {'pod_recibido': v})) : null,
          ),
        ]),
      ),
    ];
  }

  List<Widget> _tramos(Fila m) {
    final tramos = [for (final t in (m['tramos'] as List? ?? const [])) Map<String, dynamic>.from(t as Map)];
    if (tramos.length < 2) return const [];
    return [
      const SizedBox(height: 8),
      Text('Tramos de ${m['orden']}', style: Theme.of(context).textTheme.titleMedium),
      Card(
        child: Column(children: [
          for (final t in tramos)
            ListTile(
              dense: true,
              selected: t['id'] == widget.id,
              leading: CircleAvatar(radius: 12, child: Text('${t['paso']}', style: const TextStyle(fontSize: 12))),
              title: Text('${t['folio']} · ${tiposMovimiento[t['tipo']] ?? t['tipo']}'),
              subtitle: Text([if (t['destino'] != null) '→ ${t['destino']}', t['area'] == 'nacional' ? 'Nacional' : 'Internacional']
                  .join(' · ')),
              trailing: Etiqueta(estadosOp[t['estado_op']] ?? '', colorOp(t['estado_op'] as String?)),
              onTap: t['id'] == widget.id
                  ? null
                  : () => Navigator.push(context,
                      MaterialPageRoute<void>(builder: (_) => DetalleOpsScreen(id: '${t['id']}', fuente: _f, opera: widget.opera))),
            ),
        ]),
      ),
    ];
  }
}

class _PasoDocs extends StatelessWidget {
  final String clave;
  final String actual;
  final DateTime? hora;
  final VoidCallback? alTocar;
  const _PasoDocs({required this.clave, required this.actual, required this.hora, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final orden = estadosDocs.keys.toList();
    final i = orden.indexOf(clave), a = orden.indexOf(actual);
    final hecho = i < a, esActual = i == a;
    final c = colorDocs(clave);
    return ListTile(
      dense: true,
      onTap: alTocar,
      leading: Icon(
        hecho ? Icons.check_circle : (esActual ? Icons.radio_button_checked : Icons.radio_button_unchecked),
        color: hecho || esActual ? c : Colors.grey,
      ),
      title: Text(estadosDocs[clave]!,
          style: TextStyle(fontWeight: esActual ? FontWeight.w700 : null, color: esActual ? c : (hecho ? null : Colors.grey))),
      subtitle: Text(ayudaDocs[clave]!),
      trailing: hora == null || !(hecho || esActual) ? null : Text(fechaHora(hora!), style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

/// Resultado de una aduana, hora de liberación y nota.
class DialogoAduana extends StatefulWidget {
  final String titulo;
  final Map? actual;
  const DialogoAduana({super.key, required this.titulo, this.actual});

  @override
  State<DialogoAduana> createState() => _DialogoAduanaState();
}

class _DialogoAduanaState extends State<DialogoAduana> {
  String? _resultado;
  late DateTime _liberado;
  final _nota = TextEditingController();

  @override
  void initState() {
    super.initState();
    _resultado = widget.actual?['resultado'] as String?;
    _liberado = DateTime.tryParse('${widget.actual?['liberado']}')?.toLocal() ?? DateTime.now();
    _nota.text = texto(widget.actual?['nota']);
  }

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pideNota = _resultado == 'otra' && _nota.text.trim().isEmpty;
    return AlertDialog(
      title: Text(widget.titulo),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in resultadosAduana.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: _resultado == e.key,
                selectedColor: e.key == 'verde' ? Colors.green.shade100 : Colors.red.shade100,
                onSelected: (_) => setState(() => _resultado = e.key),
              ),
          ]),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule),
            title: Text('Liberado: ${fechaHora(_liberado)}'),
            subtitle: const Text('Toca para cambiar la hora'),
            onTap: () async {
              final h = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_liberado));
              if (h == null) return;
              setState(() => _liberado = DateTime(_liberado.year, _liberado.month, _liberado.day, h.hour, h.minute));
            },
          ),
          TextField(
            controller: _nota,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                labelText: _resultado == 'otra' ? 'Qué inspección fue *' : 'Nota (opcional)',
                helperText: _resultado != null && _resultado != 'verde' ? 'Ej. revisión de 2 h, papeles' : null),
          ),
        ]),
      ),
      actions: [
        if (widget.actual != null)
          TextButton(onPressed: () => Navigator.pop(context, (null, null, null)), child: const Text('Borrar')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: _resultado == null || pideNota
              ? null
              : () => Navigator.pop(context, (_resultado, _liberado, _nota.text.trim().isEmpty ? null : _nota.text.trim())),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
