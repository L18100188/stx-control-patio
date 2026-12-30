import 'package:flutter/material.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaCorta;
import '../util.dart';
import 'datos_ops.dart';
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

  void _recargar() => setState(() => _datos = _f.movimiento(widget.id));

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
      if (m['estado_op'] == 'pendiente' && activo)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: FilledButton.icon(
            onPressed: () => _abrir(MovimientoOpsScreen(fuente: _f, inicial: m)),
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Asignar tracto y operador'),
          ),
        ),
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
      ],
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
        'marca' => 'Marcas actualizadas',
        _ => '${h['campo']}',
      };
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
