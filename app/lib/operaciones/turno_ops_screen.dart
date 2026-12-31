import 'dart:async';

import 'package:flutter/material.dart';

import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import '../util.dart';
import 'datos_ops.dart';

/// Entrega de turno de despacho (nacional o internacional): resumen
/// automático de lo pendiente, notas y confirmación de quien recibe.
class TurnoOpsScreen extends StatefulWidget {
  final FuenteOps fuente;
  final String area;
  const TurnoOpsScreen({super.key, this.fuente = const FuenteOps(), required this.area});

  @override
  State<TurnoOpsScreen> createState() => _TurnoOpsScreenState();
}

class _TurnoOpsScreenState extends State<TurnoOpsScreen> {
  late Future<Fila> _datos;
  final _notas = TextEditingController();
  String? _recibe;
  bool _enviando = false;

  FuenteOps get _f => widget.fuente;

  @override
  void initState() {
    super.initState();
    _datos = _f.resumenTurno(widget.area);
  }

  @override
  void dispose() {
    _notas.dispose();
    super.dispose();
  }

  void _recargar() => setState(() {
        _datos = _f.resumenTurno(widget.area);
      });

  Future<void> _entregar() async {
    if (_recibe == null) {
      avisar(context, 'Elige quién recibe el turno');
      return;
    }
    setState(() => _enviando = true);
    try {
      await _f.entregarTurno(widget.area, _recibe!, _notas.text.trim());
      if (!mounted) return;
      avisar(context, 'Turno entregado');
      _notas.clear();
      _recibe = null;
      _recargar();
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  List<Fila> _lista(Fila r, String k) => [for (final x in (r[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('Entrega de turno · ${widget.area == 'nacional' ? 'Nacional' : 'Internacional'}'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final r = snap.data!;
          final pendiente = r['pendiente_recibir'] as Map?;
          final porAsignar = _lista(r, 'por_asignar');
          final enRuta = _lista(r, 'en_ruta');
          final citas = _lista(r, 'citas');
          final docs = _lista(r, 'docs');
          final imprevistos = _lista(r, 'imprevistos');
          final recibe = _lista(r, 'recibe');
          final ultimas = _lista(r, 'ultimas');
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
              if (pendiente != null)
                Card(
                  color: const Color(0xFF1565C0).withValues(alpha: 0.08),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${pendiente['entrega']} te entregó el turno', style: tema.textTheme.titleSmall),
                      Text(fechaHora(DateTime.parse('${pendiente['en']}').toLocal()), style: tema.textTheme.bodySmall),
                      if (pendiente['notas'] != null) ...[const SizedBox(height: 6), Text('${pendiente['notas']}')],
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: () async {
                          if (await intentar(context, () => _f.recibirTurno('${pendiente['id']}'), exito: 'Turno recibido')) {
                            _recargar();
                          }
                        },
                        icon: const Icon(Icons.how_to_reg),
                        label: const Text('Recibir turno'),
                      ),
                    ]),
                  ),
                ),
              _Seccion(
                titulo: 'Por asignar',
                icono: Icons.assignment_late_outlined,
                color: colorOp('pendiente'),
                renglones: [for (final m in porAsignar) '${_renglon(m)} · ${_cuando(m)}'],
              ),
              if (docs.isNotEmpty || r.containsKey('docs'))
                _Seccion(
                  titulo: 'Asignados con documentos pendientes',
                  icono: Icons.description_outlined,
                  color: const Color(0xFF6A1B9A),
                  renglones: [for (final m in docs) '${_renglon(m)} · ${estadosDocs[m['estado_docs']] ?? m['estado_docs']}'],
                ),
              _Seccion(
                titulo: 'Citas en las próximas 48 horas',
                icono: Icons.alarm,
                color: const Color(0xFFEF6C00),
                renglones: [
                  for (final m in citas)
                    '${_renglon(m)} · ${_cuando(m)}'
                        '${citaEtiqueta(m) != null ? ' · ${citaEtiqueta(m)!.texto}' : ''}'
                ],
              ),
              _Seccion(
                titulo: 'En ruta',
                icono: Icons.local_shipping_outlined,
                color: colorOp('en_camino'),
                renglones: [
                  for (final m in enRuta)
                    '${_renglon(m)} · ${estadosOp[m['estado_op']] ?? ''}'
                        '${m['ultimo_seguimiento'] is Map ? ' · ${horaCorta((m['ultimo_seguimiento'] as Map)['en'])} '
                            '${tiposSeguimiento[(m['ultimo_seguimiento'] as Map)['tipo']]?.$1 ?? ''}' : ''}'
                ],
              ),
              _Seccion(
                titulo: 'Imprevistos y rojos (12 horas)',
                icono: Icons.warning_amber_rounded,
                color: const Color(0xFFC62828),
                renglones: [
                  for (final h in imprevistos)
                    '${h['folio']} · ${horaCorta(h['en'])} ${tiposSeguimiento[h['tipo']]?.$1 ?? ''}${h['nota'] != null ? ': ${h['nota']}' : ''}'
                ],
              ),
              const SizedBox(height: 8),
              Text('Entregar el turno', style: tema.textTheme.titleMedium),
              const SizedBox(height: 6),
              DropdownButtonFormField<String?>(
                isExpanded: true,
                initialValue: _recibe,
                decoration: const InputDecoration(labelText: 'Recibe'),
                items: [
                  for (final p in recibe) DropdownMenuItem(value: '${p['id']}', child: Text('${p['nombre']}')),
                ],
                onChanged: (v) => setState(() => _recibe = v),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _notas,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Notas para el siguiente turno', alignLabelWithHint: true),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _enviando ? null : _entregar,
                icon: const Icon(Icons.send_outlined),
                label: const Text('Entregar turno'),
              ),
              if (ultimas.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Últimas entregas', style: tema.textTheme.titleMedium),
                Card(
                  child: Column(children: [
                    for (final e in ultimas)
                      ListTile(
                        dense: true,
                        leading: Icon(e['recibido_en'] == null ? Icons.hourglass_top : Icons.check_circle_outline,
                            color: e['recibido_en'] == null ? const Color(0xFFEF6C00) : const Color(0xFF2E7D32)),
                        title: Text('${e['entrega']} → ${e['recibe']}'),
                        subtitle: Text([
                          fechaHora(DateTime.parse('${e['en']}').toLocal()),
                          if (e['recibido_en'] == null) 'sin recibir',
                          if (e['notas'] != null) '${e['notas']}',
                        ].join(' · ')),
                      ),
                  ]),
                ),
              ],
            ]),
          );
        },
      ),
    );
  }

  /// "cita 02/01 08:00" o "02/01" si no tiene hora.
  String _cuando(Fila m) {
    final f = DateTime.tryParse(texto(m['fecha']));
    final d = f == null ? '' : '${dosDigitos(f.day)}/${dosDigitos(f.month)}';
    return m['hora_cita'] != null ? 'cita $d ${texto(m['hora_cita']).substring(0, 5)}' : d;
  }

  String _renglon(Fila m) => [
        '${m['folio']}',
        if (m['carga'] != 'trompo' && m['caja'] != null) 'caja ${m['caja']}',
        if (rutaTexto(m).isNotEmpty) rutaTexto(m),
        if (m['unidad'] != null) asignacionTexto(m),
      ].join(' · ');
}

class _Seccion extends StatelessWidget {
  final String titulo;
  final IconData icono;
  final Color color;
  final List<String> renglones;
  const _Seccion({required this.titulo, required this.icono, required this.color, required this.renglones});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ExpansionTile(
        leading: Icon(icono, color: color),
        title: Text(titulo),
        trailing: CircleAvatar(
          radius: 14,
          backgroundColor: color.withValues(alpha: 0.12),
          child: Text('${renglones.length}', style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13)),
        ),
        initiallyExpanded: renglones.isNotEmpty && renglones.length <= 5,
        children: [
          if (renglones.isEmpty) const ListTile(dense: true, title: Text('Nada')),
          for (final t in renglones) ListTile(dense: true, title: Text(t)),
        ],
      ),
    );
  }
}

/// Al iniciar sesión: entregas de turno que me faltan por recibir. Ventana que no se cierra
/// hasta tocar "Enterado" (se habilita a los 3 segundos, para que se lea).
Future<void> avisarTurnoPendiente(BuildContext context, {FuenteOps fuente = const FuenteOps()}) async {
  List<Fila> lista;
  try {
    lista = await fuente.turnoPendiente();
  } catch (_) {
    return;
  }
  for (final e in lista) {
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AvisoTurno(entrega: e),
    );
    if (ok == true) {
      try {
        await fuente.recibirTurno('${e['id']}');
      } catch (err) {
        if (context.mounted) avisar(context, mensajeDeError(err));
      }
    }
  }
}

class AvisoTurno extends StatefulWidget {
  final Fila entrega;
  final int segundos;
  const AvisoTurno({super.key, required this.entrega, this.segundos = 3});

  @override
  State<AvisoTurno> createState() => _AvisoTurnoState();
}

class _AvisoTurnoState extends State<AvisoTurno> {
  late int _faltan = widget.segundos;
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _faltan--);
      if (_faltan <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  int _cuantos(String k) {
    final v = (widget.entrega['resumen'] as Map?)?[k];
    return v is num ? v.toInt() : (v is List ? v.length : 0);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entrega;
    final en = DateTime.tryParse('${e['en']}');
    return PopScope(
      canPop: false,
      child: AlertDialog(
        icon: const Icon(Icons.swap_horiz, size: 36),
        title: Text('${e['entrega']} te entregó el turno'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text([
              e['area'] == 'nacional' ? 'Nacional' : 'Internacional',
              if (en != null) fechaHora(en),
            ].join(' · ')),
            const SizedBox(height: 8),
            Text('Por asignar: ${_cuantos('por_asignar')} · Docs pendientes: ${_cuantos('docs')} · '
                'En ruta: ${_cuantos('en_ruta')} · Citas: ${_cuantos('citas')} · Imprevistos: ${_cuantos('imprevistos')}'),
            if (texto(e['notas']).isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Notas', style: Theme.of(context).textTheme.titleSmall),
              Text('${e['notas']}'),
            ],
          ]),
        ),
        actions: [
          FilledButton.icon(
            onPressed: _faltan > 0 ? null : () => Navigator.pop(context, true),
            icon: const Icon(Icons.how_to_reg),
            label: Text(_faltan > 0 ? 'Enterado ($_faltan)' : 'Enterado'),
          ),
        ],
      ),
    );
  }
}
