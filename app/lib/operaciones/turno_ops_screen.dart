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
                renglones: [for (final m in porAsignar) _renglon(m)],
              ),
              _Seccion(
                titulo: 'Citas en las próximas 12 horas',
                icono: Icons.alarm,
                color: const Color(0xFFEF6C00),
                renglones: [
                  for (final m in citas)
                    '${_renglon(m)}${m['hora_cita'] != null ? ' · cita ${texto(m['hora_cita']).substring(0, 5)}' : ''}'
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
