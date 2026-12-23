import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:uuid/uuid.dart';

import '../data/repositorio.dart';
import '../data/tiempo_real.dart';
import '../models/perfil.dart';
import '../util.dart';
import '../widgets/fallas_entrada.dart';
import 'historial_screen.dart';

/// Inventario en vivo: cajas y tractocamiones dentro de STX.
class PatioScreen extends StatefulWidget {
  final Perfil perfil;
  const PatioScreen({super.key, required this.perfil});

  @override
  State<PatioScreen> createState() => _PatioScreenState();
}

const _filtros = {
  'cajas': 'Cajas',
  'cargadas': 'Cargadas',
  'vacias': 'Vacías',
  'tractos': 'Tractos',
  'taller': 'Taller',
  'ot': 'Con OT o anomalía',
  'retenidas': 'Retenidas',
  'alerta': 'Muchos días', // la etiqueta real dice "Más de N días"
};

class _PatioScreenState extends State<PatioScreen> {
  final _repo = Repositorio();
  final _busqueda = TextEditingController();
  late Future<List<UnidadDentro>> _unidades = _repo.unidadesDentro();
  String _filtro = 'cajas';
  bool _soloNumeros = false;
  String _orden = 'mas_tiempo'; // mas_tiempo | menos_tiempo | numero
  DateTime _actualizado = DateTime.now();
  Timer? _auto;
  EscuchaCambios? _escucha;
  int _diasAlerta = 7;

  @override
  void initState() {
    super.initState();
    _repo.diasAlerta().then((d) {
      if (mounted) setState(() => _diasAlerta = d);
    }).catchError((_) {});
    // En vivo: se recarga cuando alguien registra algo; respaldo cada 5 minutos
    try {
      _escucha = EscuchaCambios('patio', ['estado_actual', 'movimientos'], () {
        if (mounted) _recargar();
      });
    } catch (_) {}
    _auto = Timer.periodic(const Duration(minutes: 5), (_) => _recargar());
  }

  bool _conAlerta(UnidadDentro u) =>
      u.fechaIngreso != null && DateTime.now().difference(u.fechaIngreso!).inDays >= _diasAlerta;

  Future<void> _buscarHistorial() async {
    final c = TextEditingController();
    final numero = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Historial de una unidad'),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Número de caja o económico'),
          onSubmitted: (t) => Navigator.pop(d, t),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Buscar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (numero == null || numero.trim().isEmpty || !mounted) return;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => HistorialScreen(numero: numero.trim().toUpperCase())));
  }

  Future<void> _cambiarDias() async {
    final c = TextEditingController(text: '$_diasAlerta');
    final dias = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Alerta de días en patio'),
        content: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Resaltar unidades con más de… días', suffixText: 'días'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, int.tryParse(c.text.trim())), child: const Text('Guardar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (dias == null || dias < 1 || !mounted) return;
    try {
      await _repo.cambiarDiasAlerta(dias);
      setState(() => _diasAlerta = dias);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    }
  }

  Future<void> _abrirDetalle(UnidadDentro u) async {
    final cambio = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _DetalleUnidad(u: u, perfil: widget.perfil),
    );
    if (cambio == true) _recargar();
  }

  void _recargar() => setState(() {
        _unidades = _repo.unidadesDentro();
        _actualizado = DateTime.now();
      });

  @override
  void dispose() {
    _auto?.cancel();
    _escucha?.cerrar();
    _busqueda.dispose();
    super.dispose();
  }

  bool _pasaFiltro(UnidadDentro u) => switch (_filtro) {
        'cajas' => u.tipo == 'caja',
        'cargadas' => u.tipo == 'caja' && u.condicion == 'cargada',
        'vacias' => u.tipo == 'caja' && u.condicion == 'vacia',
        'tractos' => u.tipo == 'tractocamion',
        'taller' => u.ubicacion == 'taller',
        'ot' => u.otEstado != null || u.tieneFallas,
        'retenidas' => u.situacion == 'retenida',
        'alerta' => _conAlerta(u),
        _ => true,
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patio'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Ordenar',
            icon: const Icon(Icons.sort),
            initialValue: _orden,
            onSelected: (v) => setState(() => _orden = v),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'mas_tiempo', child: Text('Más tiempo en patio primero')),
              PopupMenuItem(value: 'menos_tiempo', child: Text('Menos tiempo en patio primero')),
              PopupMenuItem(value: 'numero', child: Text('Por número')),
              PopupMenuItem(value: 'ubicacion', child: Text('Por ubicación (fila/cajón)')),
            ],
          ),
          IconButton(tooltip: 'Historial de una unidad', icon: const Icon(Icons.history), onPressed: _buscarHistorial),
          if (widget.perfil.esAdmin)
            IconButton(tooltip: 'Días de alerta', icon: const Icon(Icons.timer_outlined), onPressed: _cambiarDias),
          IconButton(
            tooltip: _soloNumeros ? 'Ver con detalle' : 'Ver solo números',
            icon: Icon(_soloNumeros ? Icons.view_agenda_outlined : Icons.apps),
            onPressed: () => setState(() => _soloNumeros = !_soloNumeros),
          ),
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar),
        ],
      ),
      body: FutureBuilder<List<UnidadDentro>>(
        future: _unidades,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(mensajeDeError(snap.error!))));
          }
          final todas = snap.data!;
          final q = _busqueda.text.trim().toLowerCase();
          final lista = todas
              .where(_pasaFiltro)
              .where((u) => q.isEmpty ||
                  u.numero.toLowerCase().contains(q) ||
                  (u.cliente ?? '').toLowerCase().contains(q) ||
                  (u.empresa ?? '').toLowerCase().contains(q) ||
                  (u.posicion ?? '').toLowerCase().contains(q))
              .toList()
            ..sort((a, b) => switch (_orden) {
                  'menos_tiempo' => (b.fechaIngreso ?? DateTime(1900)).compareTo(a.fechaIngreso ?? DateTime(1900)),
                  'numero' => a.numero.compareTo(b.numero),
                  // Por ubicación: A-1, A-2 … A-10 (los números en orden natural); sin ubicación al final
                  'ubicacion' => _ordenUbicacion(a).compareTo(_ordenUbicacion(b)),
                  _ => (a.fechaIngreso ?? DateTime(2100)).compareTo(b.fechaIngreso ?? DateTime(2100)),
                });

          int cuenta(String f) {
            final antes = _filtro;
            _filtro = f;
            final n = todas.where(_pasaFiltro).length;
            _filtro = antes;
            return n;
          }

          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                TextField(
                  controller: _busqueda,
                  decoration: const InputDecoration(
                    labelText: 'Buscar por número, cliente, empresa o ubicación',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final e in _filtros.entries)
                      ChoiceChip(
                        label: Text('${e.key == 'alerta' ? 'Más de $_diasAlerta días' : e.value} (${cuenta(e.key)})'),
                        selected: _filtro == e.key,
                        onSelected: (_) => setState(() => _filtro = e.key),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('Actualizado ${hora(_actualizado)} · ${switch (_orden) {
                      'menos_tiempo' => 'menos tiempo en patio primero',
                      'numero' => 'por número',
                      'ubicacion' => 'por ubicación',
                      _ => 'más tiempo en patio primero',
                    }}',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                if (lista.isEmpty)
                  const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Sin unidades'))),
                if (_soloNumeros) ...[
                  const _Leyenda(),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final u in lista) _ChipNumero(u: u, alerta: _conAlerta(u), onTap: () => _abrirDetalle(u)),
                    ],
                  ),
                ] else
                  for (final (i, u) in lista.indexed)
                    _TarjetaUnidad(u: u, alerta: _conAlerta(u), onTap: () => _abrirDetalle(u))
                        .animate()
                        .fadeIn(delay: (25 * i.clamp(0, 20)).ms, duration: 250.ms)
                        .slideX(begin: 0.04),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TarjetaUnidad extends StatelessWidget {
  final UnidadDentro u;
  final bool alerta;
  final VoidCallback onTap;
  const _TarjetaUnidad({required this.u, required this.onTap, this.alerta = false});

  @override
  Widget build(BuildContext context) {
    final esCaja = u.tipo == 'caja';
    final retenida = u.situacion == 'retenida';
    final card = Card(
      shape: retenida || alerta
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: retenida ? Colors.red : Colors.deepOrange, width: 1.5))
          : null,
      child: ListTile(
        onTap: onTap,
        leading: Icon(esCaja ? Icons.inventory_2_outlined : Icons.local_shipping_outlined, size: 30),
        // Wrap: si las etiquetas no caben en una línea, bajan a la siguiente
        title: Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(u.numero, style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            if (esCaja && u.condicion != null)
              _Etiqueta(u.condicion == 'cargada' ? 'Cargada' : 'Vacía',
                  u.condicion == 'cargada' ? Colors.blue : Colors.grey),
            if (u.ubicacion == 'taller') const _Etiqueta('Taller', Colors.purple),
            if (u.posicion != null) _Etiqueta('📍 ${u.posicion}', Colors.indigo),
            if (retenida) const _Etiqueta('Retenida', Colors.red),
            if (u.tieneFallas) const _Etiqueta('⚠ Fallas', Colors.deepOrange),
            if (u.otPendiente) _Etiqueta('🔧 ${u.otFolio}: solicitud a taller', Colors.orange.shade800),
            if (u.otEnTaller) _Etiqueta('🔧 ${u.otFolio} en taller', Colors.purple),
            if (u.otRechazada)
              _Etiqueta('🔧 ${u.otFolio} ${u.otEstado == 'rechazada' ? 'rechazada' : 'cancelada'} por taller', Colors.blueGrey),
            if (alerta)
              _Etiqueta('${DateTime.now().difference(u.fechaIngreso!).inDays} días', Colors.deepOrange)
                  .animate(onPlay: (c) => c.repeat(reverse: true))
                  .fade(begin: 1, end: 0.45, duration: 900.ms),
          ],
        ),
        subtitle: Text([
          if (u.cliente != null) u.cliente!,
          if (u.empresa != null) u.empresa!,
          if (u.fechaIngreso != null) 'Entró ${fechaHora(u.fechaIngreso!)} · ${duracionDesde(u.fechaIngreso!)} en patio',
        ].join('\n')),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
    return card;
  }
}

/// Clave para ordenar por ubicación con los números en orden natural (A-2 antes que A-10).
String _ordenUbicacion(UnidadDentro u) {
  final p = u.posicion;
  if (p == null || p.isEmpty) return '\uffff${u.numero}';
  return p.replaceAllMapped(RegExp(r'\d+'), (m) => m[0]!.padLeft(6, '0'));
}

/// Vista compacta: solo el número, con color según su estado.
Color _colorUnidad(UnidadDentro u) {
  if (u.situacion == 'retenida') return Colors.red;
  if (u.ubicacion == 'taller') return Colors.purple;
  if (u.tipo == 'tractocamion') return Colors.teal;
  return u.condicion == 'cargada' ? Colors.blue : Colors.grey;
}

class _ChipNumero extends StatelessWidget {
  final UnidadDentro u;
  final bool alerta;
  final VoidCallback onTap;
  const _ChipNumero({required this.u, required this.onTap, this.alerta = false});

  @override
  Widget build(BuildContext context) {
    final color = _colorUnidad(u);
    final chip = Material(
      color: color.withValues(alpha: 0.22),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: color)),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (alerta) const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.schedule, size: 15, color: Colors.deepOrange),
            ),
            if (u.tieneFallas || u.otEstado != null) Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(u.otEstado != null ? Icons.build_circle : Icons.warning_amber_rounded,
                  size: 15, color: u.otRechazada ? Colors.blueGrey : Colors.deepOrange),
            ),
            Text(u.numero, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            if (u.posicion != null)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(u.posicion!, style: TextStyle(fontSize: 11, color: Colors.indigo.shade400)),
              ),
          ]),
        ),
      ),
    );
    return alerta
        ? chip.animate(onPlay: (c) => c.repeat(reverse: true)).scaleXY(end: 1.06, duration: 900.ms)
        : chip;
  }
}

class _Leyenda extends StatelessWidget {
  const _Leyenda();

  @override
  Widget build(BuildContext context) {
    Widget item(String t, Color c) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 4),
          Text(t, style: const TextStyle(fontSize: 12)),
        ]);
    return Wrap(spacing: 12, runSpacing: 4, children: [
      item('Cargada', Colors.blue),
      item('Vacía', Colors.grey),
      item('Tracto', Colors.teal),
      item('Taller', Colors.purple),
      item('Retenida', Colors.red),
      const Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.warning_amber_rounded, size: 14, color: Colors.deepOrange),
        SizedBox(width: 4),
        Text('Entró con fallas', style: TextStyle(fontSize: 12)),
      ]),
      const Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.build_circle, size: 14, color: Colors.deepOrange),
        SizedBox(width: 4),
        Text('OT de taller', style: TextStyle(fontSize: 12)),
      ]),
    ]);
  }
}

class _Etiqueta extends StatelessWidget {
  final String texto;
  final Color color;
  const _Etiqueta(this.texto, this.color);

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(6)),
        child: Text(texto, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold)),
      );
}

class _DetalleUnidad extends StatefulWidget {
  final UnidadDentro u;
  final Perfil perfil;
  const _DetalleUnidad({required this.u, required this.perfil});

  @override
  State<_DetalleUnidad> createState() => _DetalleUnidadState();
}

class _DetalleUnidadState extends State<_DetalleUnidad> {
  final _repo = Repositorio();
  late final _intercambio = widget.u.tipo == 'caja' ? _repo.intercambioAbierto(widget.u.numero) : null;
  late final Future<Map<String, dynamic>> _taller = _repo.tallerDeUnidad(widget.u.id).catchError((_) => <String, dynamic>{});
  bool _enviando = false;

  /// Cualquier unidad: se pide la OT y taller decide si la acepta.
  Future<void> _solicitarOt(Map<String, dynamic> t) async {
    final p = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => DialogoSolicitudOt(numero: widget.u.numero, otAbierta: t['ot'] as String?),
    );
    if (p == null || !mounted) return;
    setState(() => _enviando = true);
    try {
      final r = await _repo.solicitarOt({'unidad_id': widget.u.id, ...p});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r['nueva'] == true
            ? 'Solicitud ${r['folio_texto']} enviada. La unidad pasa a taller cuando taller la acepte.'
            : 'Falla agregada a la ${r['folio_texto']} y se avisó a taller.'),
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    }
  }

  Widget _botonTaller(UnidadDentro u, Map<String, dynamic> t) {
    final ot = t['ot'] as String?;
    // Quedó en taller a mano (antes de las OT): se puede regresar
    if (u.ubicacion == 'taller' && ot == null) {
      return OutlinedButton.icon(
        onPressed: _enviando
            ? null
            : () => _cambio({'tipo': 'cambio_ubicacion', 'ubicacion_destino': 'patio'},
                '¿Regresar ${u.numero} al patio?', 'Regresó al patio'),
        icon: const Icon(Icons.u_turn_left),
        label: const Text('Regresar al patio'),
      );
    }
    final estado = t['ot_estado'] as String?;
    final ultima = t['ultima'] as String?;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (ot == null && ultima != null)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          color: Colors.blueGrey.withValues(alpha: 0.10),
          child: ListTile(
            leading: const Icon(Icons.block, color: Colors.blueGrey),
            title: Text('$ultima ${t['ultima_estado'] == 'rechazada' ? 'rechazada' : 'cancelada'} por taller'),
            subtitle: Text([
              if (t['ultima_falla'] != null) 'Falla: ${t['ultima_falla']}',
              if (t['ultima_motivo'] != null) 'Motivo: ${t['ultima_motivo']}',
            ].join('\n')),
          ),
        ),
      if (ot != null)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          color: (estado == 'solicitud' ? Colors.orange : Colors.blue).withValues(alpha: 0.10),
          child: ListTile(
            leading: Icon(estado == 'solicitud' ? Icons.hourglass_top : Icons.build_circle_outlined,
                color: estado == 'solicitud' ? Colors.orange.shade800 : Colors.blue.shade700),
            title: Text(estado == 'solicitud' ? '$ot: esperando respuesta de taller' : '$ot en taller'),
            subtitle: Text([
              if (t['ot_falla'] != null) '${t['ot_falla']}',
              if (estado != 'solicitud' && t['permite_salida'] != true) 'No puede salir hasta que taller la libere.',
            ].join('\n')),
          ),
        ),
      OutlinedButton.icon(
        onPressed: _enviando ? null : () => _solicitarOt(t),
        icon: const Icon(Icons.build_outlined),
        label: Text(ot == null ? 'Solicitar OT a taller' : 'Reportar otra falla a taller'),
      ),
    ]);
  }

  Future<void> _cambio(Map<String, dynamic> datos, String pregunta, String exito) async {
    final obs = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(pregunta),
        content: TextField(controller: obs, decoration: const InputDecoration(labelText: 'Observaciones (opcional)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirmar')),
        ],
      ),
    );
    final observaciones = obs.text.trim();
    Future.delayed(const Duration(seconds: 1), obs.dispose);
    if (ok != true || !mounted) return;
    setState(() => _enviando = true);
    try {
      final r = await _repo.registrarCambio({
        'id': const Uuid().v4(),
        'unidad_id': widget.u.id,
        'fecha_local': DateTime.now().toUtc().toIso8601String(),
        if (observaciones.isNotEmpty) 'observaciones': observaciones,
        ...datos,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.estado == 'conflicto' ? 'Guardado con conflicto: ${r.motivoConflicto}' : exito),
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    }
  }

  Future<void> _cambiarPosicion() async {
    final c = TextEditingController(text: widget.u.posicion ?? '');
    final valor = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Ubicación de ${widget.u.numero}'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 20,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Fila / cajón', hintText: 'Ej. A-12 (vacío = sin ubicación)'),
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Guardar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (valor == null || !mounted) return;
    setState(() => _enviando = true);
    try {
      await _repo.asignarPosicion(widget.u.id, valor.trim().toUpperCase());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(valor.trim().isEmpty ? 'Ubicación borrada' : 'Ubicación: ${valor.trim().toUpperCase()}')),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    final tema = Theme.of(context);
    final p = widget.perfil;

    Widget dato(String k, String? v) => v == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 130, child: Text(k, style: tema.textTheme.bodySmall)),
              Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
          );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${u.tipo == 'caja' ? 'Caja' : 'Tractocamión'} ${u.numero}', style: tema.textTheme.titleLarge),
          const SizedBox(height: 12),
          dato('Ubicación', u.ubicacion == 'taller' ? 'Taller' : 'Patio${u.posicion != null ? ' · ${u.posicion}' : ''}'),
          dato('Condición', u.condicion == null ? null : (u.condicion == 'cargada' ? 'Cargada' : 'Vacía')),
          dato('Situación', switch (u.situacion) {
            'retenida' => 'Retenida',
            'en_operacion' => 'En operación',
            _ => 'Disponible',
          }),
          dato('Cliente', u.cliente),
          dato('Empresa', u.empresa),
          dato('Entró', u.fechaIngreso == null ? null : fechaHora(u.fechaIngreso!)),
          dato('Tiempo en patio', u.fechaIngreso == null ? null : duracionDesde(u.fechaIngreso!)),
          dato('Último registro', u.registradoPor),
          if (_intercambio != null)
            FutureBuilder(
              future: _intercambio,
              builder: (context, snap) => dato(
                'Intercambio',
                snap.connectionState != ConnectionState.done
                    ? '…'
                    : snap.data == null
                        ? 'Sin intercambio abierto'
                        : 'Folio ${snap.data!.folio} (abierto)',
              ),
            ),
          if (u.tieneFallas) ...[const SizedBox(height: 12), FallasEntrada(u: u)],
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(
                context, MaterialPageRoute<void>(builder: (_) => HistorialScreen(numero: u.numero))),
            icon: const Icon(Icons.history),
            label: const Text('Ver historial'),
          ),
          const SizedBox(height: 8),
          if (u.ubicacion == 'patio' && (p.puedeOperar || p.puedeSupervisar)) ...[
            OutlinedButton.icon(
              onPressed: _enviando ? null : _cambiarPosicion,
              icon: const Icon(Icons.place_outlined),
              label: Text(u.posicion == null ? 'Poner ubicación (fila/cajón)' : 'Cambiar ubicación (${u.posicion})'),
            ),
            const SizedBox(height: 8),
          ],
          // Guardia, admin y despachador: las unidades de STX pasan a taller con una solicitud de OT
          if (p.puedeOperar || p.puedeSupervisar)
            FutureBuilder<Map<String, dynamic>>(
              future: _taller,
              builder: (context, snap) => snap.connectionState != ConnectionState.done
                  ? const LinearProgressIndicator()
                  : _botonTaller(u, snap.data ?? const {}),
            ),
          if (p.puedeSupervisar) ...[
            const SizedBox(height: 8),
            u.situacion == 'retenida'
                ? FilledButton.icon(
                    onPressed: _enviando
                        ? null
                        : () => _cambio({'tipo': 'actualizacion', 'situacion': 'disponible'},
                            '¿Liberar ${u.numero}?', 'Unidad liberada'),
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Liberar'),
                  )
                : OutlinedButton.icon(
                    onPressed: _enviando
                        ? null
                        : () => _cambio({'tipo': 'actualizacion', 'situacion': 'retenida'},
                            '¿Retener ${u.numero}?', 'Unidad retenida'),
                    icon: const Icon(Icons.lock_outline),
                    label: const Text('Retener'),
                  ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Solicitud de OT: qué tiene la unidad, prioridad y si puede rodar.
class DialogoSolicitudOt extends StatefulWidget {
  final String numero;
  final String? otAbierta;
  final String? falla; // texto inicial (ej. lo que reportó el guardia)
  const DialogoSolicitudOt({super.key, required this.numero, this.otAbierta, this.falla});

  @override
  State<DialogoSolicitudOt> createState() => DialogoSolicitudOtState();
}

class DialogoSolicitudOtState extends State<DialogoSolicitudOt> {
  late final _falla = TextEditingController(text: widget.falla);
  String _prioridad = 'normal';
  bool? _puedeRodar;
  bool _intento = false;

  @override
  void dispose() {
    _falla.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.build_circle_outlined, size: 40),
      title: Text(widget.otAbierta == null ? 'Solicitar OT para ${widget.numero}' : 'Otra falla en ${widget.numero}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            widget.otAbierta == null
                ? 'Taller revisa la solicitud. Si la acepta, la unidad pasa a taller en el inventario y no sale hasta que taller la libere.'
                : 'La unidad ya tiene la ${widget.otAbierta}. Lo que escribas se agrega a esa OT y se avisa a taller.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _falla,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: '¿Qué tiene la unidad? *',
              errorText: _intento && _falla.text.trim().isEmpty ? 'Describe la falla' : null,
            ),
          ),
          if (widget.otAbierta == null) ...[
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'normal', label: Text('Normal')),
                ButtonSegment(value: 'urgente', label: Text('Urgente'), icon: Icon(Icons.priority_high)),
              ],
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
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () {
            if (_falla.text.trim().isEmpty) {
              setState(() => _intento = true);
              return;
            }
            Navigator.pop(context, <String, dynamic>{
              'falla': _falla.text.trim(),
              'prioridad': _prioridad,
              'puede_rodar': _puedeRodar,
            });
          },
          child: Text(widget.otAbierta == null ? 'Enviar solicitud' : 'Avisar a taller'),
        ),
      ],
    );
  }
}
