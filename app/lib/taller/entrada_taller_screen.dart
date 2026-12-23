import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'comun.dart';
import 'datos_taller.dart';
import 'ot_comun.dart';

/// Después de dar de alta una unidad: ¿ya está en el patio?
/// Sí → pantalla de entrada (queda en el inventario en vivo).
/// No → queda en el catálogo; cuando caseta le dé entrada se relaciona sola.
Future<void> preguntarSiEstaEnPatio(BuildContext context, String unidadId) async {
  final enPatio = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      icon: const Icon(Icons.local_parking, size: 40),
      title: const Text('¿La unidad está en el patio?'),
      content: const Text('Sí: registras su entrada ahora y aparece en el inventario en vivo.\n\n'
          'No: queda guardada; cuando llegue y el guardia le dé entrada, caseta la reconoce con estos datos.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('No, todavía no')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sí, está en patio')),
      ],
    ),
  );
  if (enPatio == true && context.mounted) {
    await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => EntradaTallerScreen(unidadId: unidadId)));
  }
}

/// Entrada al patio registrada por taller (versión corta de la del guardia).
class EntradaTallerScreen extends StatefulWidget {
  final String? unidadId;
  const EntradaTallerScreen({super.key, this.unidadId});

  @override
  State<EntradaTallerScreen> createState() => _EntradaTallerScreenState();
}

class _EntradaTallerScreenState extends State<EntradaTallerScreen> {
  late Future<(List<Fila>, List<Fila>, List<Fila>)> _datos = _cargar();
  final _id = const Uuid().v4();
  final _km = TextEditingController();
  final _posicion = TextEditingController();
  final _obs = TextEditingController();
  final _falla = TextEditingController();
  Fila? _unidad;
  String? _operador;
  String? _condicion;
  String? _cliente;
  bool _enTaller = false;
  DateTime? _fecha; // null = ahora
  String _prioridad = 'normal';
  bool? _puedeRodar;
  String? _sistema;
  bool _enviando = false;

  Future<(List<Fila>, List<Fila>, List<Fila>)> _cargar() async {
    final r = (
      await DatosTaller.unidadesFueraDePatio(),
      await DatosTaller.operadoresActivos(),
      await DatosTaller.clientes().catchError((_) => <Fila>[]),
    );
    if (_unidad == null && widget.unidadId != null) {
      final u = r.$1.where((u) => u['id'] == widget.unidadId).firstOrNull;
      if (u != null) _elegir(u);
    }
    return r;
  }

  void _elegir(Fila u) {
    _unidad = u;
    _operador = u['operador_id'] as String?;
    _km.text = u['km_actual'] == null ? '' : '${(u['km_actual'] as num).round()}';
    _condicion = null;
    _cliente = null;
    if (_sistema != null && u['tipo'] == 'caja' && !sistemasCaja.contains(_sistema)) _sistema = null;
  }

  @override
  void dispose() {
    for (final c in [_km, _posicion, _obs, _falla]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    final u = _unidad;
    if (u == null) return avisar(context, 'Elige la unidad');
    final caja = u['tipo'] == 'caja';
    if (caja && _condicion == null) return avisar(context, 'Indica si la caja viene vacía o cargada');
    if (caja && _condicion == 'cargada' && _cliente == null) return avisar(context, 'Elige el cliente de la carga');
    if (_enTaller && _falla.text.trim().isEmpty) return avisar(context, 'Describe las fallas con las que entró');
    setState(() => _enviando = true);
    try {
      final r = await DatosTaller.entradaTaller({
        'id': _id,
        'unidad_id': u['id'],
        if (!caja) 'km': num.tryParse(_km.text.replaceAll(',', '').trim()),
        if (!caja) 'operador_id': _operador,
        if (caja) 'condicion_caja': _condicion,
        if (caja && _condicion == 'cargada') 'cliente_id': _cliente,
        'posicion': _posicion.text.trim(),
        'observaciones': _obs.text.trim(),
        'en_taller': _enTaller,
        if (_fecha != null) 'fecha': _fecha!.toUtc().toIso8601String(),
        if (_enTaller) ...{
          'falla': _falla.text.trim(),
          'prioridad': _prioridad,
          'puede_rodar': _puedeRodar,
          'sistema': _sistema,
        },
      });
      if (!mounted) return;
      avisar(context, r['ot_id'] != null ? 'Entrada registrada y OT abierta: la unidad está en taller' : 'Entrada registrada: la unidad está en patio');
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      await intentar(context, () => Future.error(e));
    }
  }

  Future<void> _elegirFecha() async {
    final ahora = DateTime.now();
    final actual = _fecha ?? ahora;
    final dia = await showDatePicker(
      context: context,
      initialDate: actual,
      firstDate: ahora.subtract(const Duration(days: 365)),
      lastDate: ahora,
      helpText: '¿Qué día entró?',
    );
    if (dia == null || !mounted) return;
    final hora = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(actual),
      helpText: '¿A qué hora entró?',
    );
    if (!mounted) return;
    var f = DateTime(dia.year, dia.month, dia.day, hora?.hour ?? 8, hora?.minute ?? 0);
    if (f.isAfter(ahora)) f = ahora;
    setState(() => _fecha = ahora.difference(f).inMinutes < 5 ? null : f);
  }

  static String _textoFecha(DateTime d) {
    const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
    return '${d.day} ${meses[d.month - 1]} ${d.year}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Entrada al patio (taller)')),
      body: FutureBuilder<(List<Fila>, List<Fila>, List<Fila>)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: () => setState(() { _datos = _cargar(); }));
          final (unidades, operadores, clientes) = snap.data!;
          final u = _unidad;
          final caja = u?['tipo'] == 'caja';
          return Angosto(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                Text('Unidades del grupo que están fuera o que nunca han pasado por caseta.',
                    style: tema.textTheme.bodySmall),
                const SizedBox(height: 12),
                if (unidades.isEmpty)
                  const Card(
                    child: ListTile(
                      leading: Icon(Icons.check_circle_outline, color: Color(0xFF2E7D32)),
                      title: Text('Todas las unidades de STX ya están dentro'),
                    ),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: u?['id'] as String?,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Unidad *',
                      prefixIcon: Icon(iconoUnidad(u?['tipo'] as String?), color: colorUnidad(u?['tipo'] as String?)),
                    ),
                    items: [
                      for (final x in unidades)
                        DropdownMenuItem(
                          value: x['id'] as String,
                          child: Text('${x['tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${x['numero']}'
                              '${x['ubicacion'] == 'sin_registro' ? '  (nueva)' : ''}'),
                        ),
                    ],
                    onChanged: (v) => setState(() => _elegir(unidades.firstWhere((x) => x['id'] == v))),
                  ),
                if (u != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: const Icon(Icons.event),
                      title: Text(_fecha == null ? 'Entró ahora' : 'Entró el ${_textoFecha(_fecha!)}'),
                      subtitle: Text(_fecha == null
                          ? 'Si entró antes, cambia la fecha: los días en patio cuentan desde ahí'
                          : 'Hace ${DateTime.now().difference(_fecha!).inDays} días · los días en patio cuentan desde ahí'),
                      trailing: _fecha == null
                          ? const Icon(Icons.edit_calendar)
                          : IconButton(
                              tooltip: 'Ahora',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() => _fecha = null)),
                      onTap: _elegirFecha,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (!caja) ...[
                    TextField(
                      controller: _km,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Kilometraje', suffixText: 'km', prefixIcon: Icon(Icons.speed)),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: operadores.any((o) => o['id'] == _operador) ? _operador : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                          labelText: 'Operador', prefixIcon: Icon(Icons.person_outline),
                          helperText: 'Por omisión, el asignado a la unidad'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('Sin operador')),
                        for (final o in operadores)
                          DropdownMenuItem<String?>(value: o['id'] as String, child: Text('${o['nombre']}')),
                      ],
                      onChanged: (v) => setState(() => _operador = v),
                    ),
                  ] else ...[
                    const Text('¿Cómo viene la caja? *'),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      emptySelectionAllowed: true,
                      segments: const [
                        ButtonSegment(value: 'vacia', label: Text('Vacía'), icon: Icon(Icons.inbox_outlined)),
                        ButtonSegment(value: 'cargada', label: Text('Cargada'), icon: Icon(Icons.inventory_2_outlined)),
                      ],
                      selected: {?_condicion},
                      onSelectionChanged: (v) => setState(() => _condicion = v.firstOrNull),
                    ),
                    if (_condicion == 'cargada') ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _cliente,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Cliente de la carga *'),
                        items: [
                          for (final c in clientes) DropdownMenuItem(value: c['id'] as String, child: Text('${c['nombre']}')),
                        ],
                        onChanged: (v) => setState(() => _cliente = v),
                      ),
                    ],
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: _posicion,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                        labelText: 'Ubicación en patio (fila/cajón)', prefixIcon: Icon(Icons.place_outlined)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _obs,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(labelText: 'Observaciones (opcional)'),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    color: _enTaller ? Colors.orange.withValues(alpha: 0.08) : null,
                    child: Column(children: [
                      SwitchListTile(
                        secondary: const Icon(Icons.report_problem_outlined),
                        title: const Text('Entró con fallas'),
                        subtitle: const Text('Se abre su OT y queda "En taller" en el inventario'),
                        value: _enTaller,
                        onChanged: (v) => setState(() => _enTaller = v),
                      ),
                      if (_enTaller)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            TextField(
                              controller: _falla,
                              minLines: 2,
                              maxLines: 4,
                              textCapitalization: TextCapitalization.sentences,
                              decoration: const InputDecoration(labelText: '¿Con qué fallas entró? *'),
                            ),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<String>(
                              initialValue: _sistema,
                              decoration: const InputDecoration(labelText: 'Sistema'),
                              items: [
                                for (final s in caja ? sistemasCaja : sistemas) DropdownMenuItem(value: s, child: Text(s)),
                              ],
                              onChanged: (v) => setState(() => _sistema = v),
                            ),
                            const SizedBox(height: 12),
                            SegmentedButton<String>(
                              segments: [for (final e in prioridades.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                              selected: {_prioridad},
                              onSelectionChanged: (v) => setState(() => _prioridad = v.first),
                            ),
                            const SizedBox(height: 12),
                            const Text('¿Puede rodar?'),
                            const SizedBox(height: 4),
                            SegmentedButton<bool?>(
                              segments: const [
                                ButtonSegment(value: true, label: Text('Sí')),
                                ButtonSegment(value: false, label: Text('No')),
                                ButtonSegment(value: null, label: Text('No sé')),
                              ],
                              selected: {_puedeRodar},
                              onSelectionChanged: (v) => setState(() => _puedeRodar = v.first),
                            ),
                          ]),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: _enviando ? null : _guardar,
                    icon: _enviando
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.login),
                    label: const Text('Registrar entrada'),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
