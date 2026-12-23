import 'dart:async';

import 'package:flutter/material.dart';

import '../data/repositorio.dart';
import '../data/tiempo_real.dart';
import '../models/perfil.dart';
import '../util.dart';
import '../widgets/fotos.dart';
import 'incidencias_screen.dart';

/// Movimientos retenidos por anomalía o en conflicto.
class PendientesScreen extends StatefulWidget {
  final Perfil perfil;
  final int pestana; // 0 autorizaciones · 1 incidencias
  const PendientesScreen({super.key, required this.perfil, this.pestana = 0});

  @override
  State<PendientesScreen> createState() => _PendientesScreenState();
}

class _PendientesScreenState extends State<PendientesScreen> {
  final _repo = Repositorio();
  late Future<List<Pendiente>> _lista = _repo.pendientes();
  Timer? _auto;
  EscuchaCambios? _escucha;

  @override
  void initState() {
    super.initState();
    // En vivo: se recarga al llegar un pendiente nuevo o una decisión; respaldo cada 2 minutos
    try {
      _escucha = EscuchaCambios('pendientes', ['movimientos', 'autorizaciones'], () {
        if (mounted) _recargar();
      });
    } catch (_) {}
    _auto = Timer.periodic(const Duration(minutes: 2), (_) => _recargar());
  }

  @override
  void dispose() {
    _auto?.cancel();
    _escucha?.cerrar();
    super.dispose();
  }

  void _recargar() => setState(() {
    _lista = _repo.pendientes();
  });

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.pestana,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Pendientes'),
          actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
          bottom: const TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            tabs: [
              Tab(icon: Icon(Icons.verified_user_outlined), text: 'Autorizaciones'),
              Tab(icon: Icon(Icons.campaign_outlined), text: 'Incidencias'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            RefreshIndicator(
              onRefresh: () async => _recargar(),
              child: FutureBuilder<List<Pendiente>>(
                future: _lista,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) {
                    return ListView(
                      children: [Padding(padding: const EdgeInsets.all(24), child: Text(mensajeDeError(snap.error!)))],
                    );
                  }
                  final lista = snap.data!;
                  if (lista.isEmpty) {
                    return ListView(
                      children: const [
                        SizedBox(height: 120),
                        Icon(Icons.task_alt, size: 64, color: Colors.green),
                        SizedBox(height: 12),
                        Center(child: Text('No hay nada pendiente')),
                      ],
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: lista.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) => _TarjetaPendiente(
                      p: lista[i],
                      onTap: () async {
                        final cambio = await Navigator.push<bool>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => _DetallePendiente(p: lista[i], perfil: widget.perfil),
                          ),
                        );
                        if (cambio == true) _recargar();
                      },
                    ),
                  );
                },
              ),
            ),
            ListaIncidencias(puedeAtender: widget.perfil.puedeSupervisar),
          ],
        ),
      ),
    );
  }
}

class _TarjetaPendiente extends StatelessWidget {
  final Pendiente p;
  final VoidCallback onTap;
  const _TarjetaPendiente({required this.p, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final conflicto = p.estado == 'conflicto';
    final color = conflicto ? Colors.red : Colors.orange;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: color, width: 1.5),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(conflicto ? Icons.report_problem_outlined : Icons.warning_amber, color: color, size: 32),
        title: Text('${p.tipoMovimiento == 'entrada' ? 'Entrada' : 'Salida'} · ${p.unidades}'),
        subtitle: Text(
          [
            conflicto
                ? 'Conflicto: ${p.motivoConflicto ?? ''}'
                : [
                    if (p.motivoRetencion != null) 'Salida de unidad ${p.motivoRetencion}',
                    if (p.anomaliaSello != null) 'Sello: ${p.anomaliaSello}',
                    if (p.tieneAnomalia) 'Anomalía en inspección',
                  ].join(' · '),
            '${fechaHora(p.fecha)} · ${p.registradoPor ?? ''}',
          ].join('\n'),
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}

class _DetallePendiente extends StatefulWidget {
  final Pendiente p;
  final Perfil perfil;
  const _DetallePendiente({required this.p, required this.perfil});

  @override
  State<_DetallePendiente> createState() => _DetallePendienteState();
}

class _DetallePendienteState extends State<_DetallePendiente> {
  final _repo = Repositorio();
  late final Future<List<AnomaliaPunto>> _anomalias = _repo.anomaliasDe(widget.p.id);
  final _motivo = TextEditingController();
  bool _enviando = false;

  @override
  void dispose() {
    _motivo.dispose();
    super.dispose();
  }

  Future<void> _ejecutar(String accion) async {
    if (_motivo.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Escribe el motivo antes de continuar')));
      return;
    }
    final textos = {
      'autorizar': ('¿Autorizar y liberar?', 'La anomalía queda registrada y la unidad se libera.'),
      'rechazar': (
        widget.p.tipoMovimiento == 'entrada' ? '¿Rechazar la entrada?' : '¿Rechazar la salida?',
        widget.p.tipoMovimiento == 'entrada'
            ? 'La unidad NO entra a STX. El registro y la anomalía quedan en el historial.'
            : 'La unidad NO sale y se queda en patio. El registro y la anomalía quedan en el historial.',
      ),
      'aplicar': ('¿Aceptar el registro?', 'El movimiento se aplicará al estado del patio.'),
      'descartar': ('¿Descartar el registro?', 'Quedará en el historial como descartado y no cambia el patio.'),
    };
    final (titulo, detalle) = textos[accion]!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titulo),
        content: Text('$detalle\n\nMotivo: ${_motivo.text.trim()}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirmar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    // Primero se autoriza; si hay fallas, se decide si van a taller
    bool? enviarTaller;
    if (accion == 'autorizar') {
      final fallas = await _repo.fallasDeMovimiento(widget.p.id);
      if (!mounted) return;
      if (fallas != null) {
        enviarTaller = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
            icon: const Icon(Icons.build_circle_outlined, color: Colors.deepOrange, size: 48),
            title: const Text('¿Enviar reporte a taller?'),
            content: SingleChildScrollView(
              child: Text('Fallas anotadas por caseta:\n$fallas\n\n'
                  'Sí: taller recibe una solicitud de OT.\n'
                  'No: solo queda el correo (por ejemplo, si la línea es externa y ella la repara).'),
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(c, false), child: const Text('No, solo correo')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sí, a taller')),
            ],
          ),
        );
        if (enviarTaller == null || !mounted) return;
      }
    }

    setState(() => _enviando = true);
    try {
      String mensaje;
      if (accion == 'autorizar') {
        await _repo.autorizar(widget.p.id, _motivo.text.trim(), enviarTaller: enviarTaller);
        mensaje = enviarTaller == true
            ? 'Autorizado. La unidad quedó liberada y taller recibió la solicitud.'
            : 'Autorizado. La unidad quedó liberada.';
      } else if (accion == 'rechazar') {
        await _repo.rechazar(widget.p.id, _motivo.text.trim());
        mensaje = widget.p.tipoMovimiento == 'entrada'
            ? 'Entrada rechazada. La unidad no entra.'
            : 'Salida rechazada. La unidad se queda en patio.';
      } else {
        final estado = await _repo.resolverConflicto(widget.p.id, accion, _motivo.text.trim());
        mensaje = switch (estado) {
          'pendiente_autorizacion' => 'Registro aceptado. Tiene anomalía: ahora falta autorizarla.',
          'descartado' => 'Registro descartado.',
          _ => 'Registro aceptado y aplicado al patio.',
        };
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensaje)));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final tema = Theme.of(context);
    final conflicto = p.estado == 'conflicto';
    final puedeActuar = conflicto ? widget.perfil.puedeSupervisar : widget.perfil.autorizaAnomalias;

    return Scaffold(
      appBar: AppBar(title: Text(conflicto ? 'Conflicto' : 'Anomalía por autorizar')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${p.tipoMovimiento == 'entrada' ? 'Entrada' : 'Salida'} · ${p.unidades}',
            style: tema.textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text('${fechaHora(p.fecha)} · registró ${p.registradoPor ?? ''}'),
          if (p.motivoRetencion != null) ...[
            const SizedBox(height: 16),
            Card(
              color: Colors.red.withValues(alpha: 0.12),
              child: ListTile(
                leading: const Icon(Icons.lock_clock, color: Colors.red),
                title: Text(p.motivoRetencion!, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text(
                  'El guardia registró la salida de una unidad retenida o en taller. '
                  '"Autorizar" la deja salir (queda disponible); "Rechazar" la mantiene donde está.',
                ),
              ),
            ),
          ],
          if (conflicto) ...[
            const SizedBox(height: 16),
            Card(
              color: Colors.red.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(p.motivoConflicto ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Revisa físicamente la unidad. "Aceptar" aplica el registro al patio; '
              '"Descartar" lo deja solo en el historial (por ejemplo, si fue una doble captura).',
            ),
          ],
          if (widget.p.anomaliaSello != null) ...[
            const SizedBox(height: 16),
            Card(
              color: tema.colorScheme.errorContainer,
              child: ListTile(
                leading: Icon(Icons.gpp_bad, color: tema.colorScheme.onErrorContainer),
                title: Text('Sello no íntegro',
                    style: TextStyle(color: tema.colorScheme.onErrorContainer, fontWeight: FontWeight.bold)),
                subtitle: Text('${widget.p.anomaliaSello}. Caja cargada: revisa la carga antes de autorizar.',
                    style: TextStyle(color: tema.colorScheme.onErrorContainer)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text('Anomalías de la inspección', style: tema.textTheme.titleMedium),
          FutureBuilder<List<AnomaliaPunto>>(
            future: _anomalias,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator());
              }
              if (snap.hasError) return Text(mensajeDeError(snap.error!));
              final lista = snap.data!;
              if (lista.isEmpty) return const Padding(padding: EdgeInsets.all(8), child: Text('Sin anomalías'));
              return Column(
                children: [
                  for (final a in lista)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.warning_amber, color: Colors.orange),
                      title: Text(
                        '${a.elemento == 'caja' ? 'Remolque' : 'Tractocamión'} · '
                        '${a.elemento == 'caja' ? a.orden + 7 : a.orden}. ${a.descripcion}',
                      ),
                      subtitle: a.observaciones == null ? null : Text(a.observaciones!),
                    ),
                ],
              );
            },
          ),
          FotosGuardadas(movimientoId: p.id),
          const SizedBox(height: 16),
          if (!puedeActuar)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  conflicto
                      ? 'Solo el despachador o el administrador pueden resolver conflictos.'
                      : 'Tu usuario no tiene permiso para autorizar anomalías. '
                            'Debe hacerlo el administrador o un despachador autorizado.',
                ),
              ),
            )
          else ...[
            TextField(
              controller: _motivo,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Motivo *',
                hintText: 'Qué se revisó y por qué se decide así',
              ),
            ),
            const SizedBox(height: 16),
            if (conflicto) ...[
              FilledButton.icon(
                onPressed: _enviando ? null : () => _ejecutar('aplicar'),
                icon: const Icon(Icons.check),
                label: const Text('Aceptar el registro'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _enviando ? null : () => _ejecutar('descartar'),
                icon: const Icon(Icons.block),
                label: const Text('Descartar'),
              ),
            ] else ...[
              FilledButton.icon(
                onPressed: _enviando ? null : () => _ejecutar('autorizar'),
                icon: const Icon(Icons.verified_user),
                label: const Text('Autorizar y liberar'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white),
                onPressed: _enviando ? null : () => _ejecutar('rechazar'),
                icon: const Icon(Icons.do_not_disturb_on_outlined),
                label: Text(p.tipoMovimiento == 'entrada' ? 'Rechazar entrada' : 'Rechazar salida'),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
