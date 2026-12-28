import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../data/repositorio.dart';
import '../data/tiempo_real.dart';
import '../util.dart';
import '../widgets/fotos.dart';
import 'patio_screen.dart' show DialogoSolicitudOt;

const tiposIncidencia = {
  'unidad_sin_registro': ('Unidad sin registro', Icons.help_outline),
  'falla_mecanica': ('Falla mecánica', Icons.build_circle_outlined),
  'dano': ('Daño', Icons.car_crash_outlined),
  'otro': ('Otro', Icons.report_outlined),
};

/// Formulario para que la caseta reporte algo al despachador.
/// Devuelve true si se envió.
Future<bool> reportarIncidencia(
  BuildContext context, {
  String tipo = 'otro',
  String? unidadId,
  String? numero,
  String? linea,
  String origen = 'menu',
}) async {
  final r = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (_) => _FormularioIncidencia(tipo: tipo, unidadId: unidadId, numero: numero, linea: linea, origen: origen),
    ),
  );
  return r == true;
}

class _FormularioIncidencia extends StatefulWidget {
  final String tipo;
  final String? unidadId;
  final String? numero;
  final String? linea;
  final String origen;
  const _FormularioIncidencia({required this.tipo, this.unidadId, this.numero, this.linea, required this.origen});

  @override
  State<_FormularioIncidencia> createState() => _FormularioIncidenciaState();
}

class _FormularioIncidenciaState extends State<_FormularioIncidencia> {
  final _id = const Uuid().v4(); // reintentar no duplica
  late String _tipo = widget.tipo;
  late final _numero = TextEditingController(text: widget.numero ?? '');
  late final _linea = TextEditingController(text: widget.linea ?? '');
  final _descripcion = TextEditingController();
  final _fotos = FotosCtrl(maximo: 4);
  bool _enviando = false;
  bool _mostrarErrores = false;

  bool get _fotoObligatoria => _tipo == 'dano';

  @override
  void dispose() {
    for (final c in [_numero, _linea, _descripcion]) {
      c.dispose();
    }
    _fotos.dispose();
    super.dispose();
  }

  Future<void> _enviar() async {
    if (_descripcion.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Describe qué está pasando')));
      return;
    }
    if (_fotoObligatoria && _fotos.vacia) {
      setState(() => _mostrarErrores = true);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Toma al menos una foto del daño')));
      return;
    }
    // Falla mecánica: el guardia decide si además se pide OT a taller
    // (hay líneas externas que vienen a reparar sus unidades: a esas solo va el correo)
    Map<String, dynamic>? solicitud;
    if (_tipo == 'falla_mecanica') {
      final aTaller = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.build_circle_outlined, color: Colors.deepOrange, size: 48),
          title: const Text('¿Enviar reporte a taller?'),
          content: const Text('Sí: además del correo al despachador, taller recibe una solicitud de OT.\n\n'
              'No: solo se manda el correo, como siempre (por ejemplo, si la línea es externa y viene a repararla).'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Regresar')),
            OutlinedButton(onPressed: () => Navigator.pop(c, false), child: const Text('No, solo correo')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sí, a taller')),
          ],
        ),
      );
      if (aTaller == null || !mounted) return;
      if (aTaller) {
        final u = await _unidadParaTaller();
        if (u == null || !mounted) return;
        final datos = await showDialog<Map<String, dynamic>>(
          context: context,
          builder: (_) => DialogoSolicitudOt(numero: u.numero, falla: _descripcion.text.trim(), tipo: u.tipo),
        );
        if (datos == null || !mounted) return;
        solicitud = {'unidad_id': u.id, ...datos};
      }
    }
    setState(() => _enviando = true);
    try {
      final fotos = await subirFotos('inc/$_id', _fotos.fotos, const Uuid().v4);
      await Supabase.instance.client.rpc('reportar_incidencia', params: {
        'p': {
          'id': _id,
          'tipo': _tipo,
          'unidad_id': widget.unidadId,
          'numero': _numero.text.trim(),
          'linea': _linea.text.trim(),
          'descripcion': _descripcion.text.trim(),
          'origen': widget.origen,
          'fotos': fotos,
        },
      });
      String? folio;
      if (solicitud != null) {
        final r = await Repositorio().solicitarOt(solicitud);
        folio = r['folio_texto'] as String?;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(folio != null
            ? 'Reporte enviado por correo y solicitud $folio a taller'
            : 'Reporte enviado: el despachador recibe un aviso por correo y en Pendientes'),
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo enviar: ${mensajeDeError(e)}')));
    }
  }

  /// La unidad de la solicitud: la del reporte o una de las que están en patio.
  Future<UnidadDentro?> _unidadParaTaller() async {
    List<UnidadDentro> dentro;
    try {
      dentro = await Repositorio().unidadesDentro();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
      return null;
    }
    if (widget.unidadId != null) {
      final u = dentro.where((u) => u.id == widget.unidadId).firstOrNull;
      if (u != null) return u;
    }
    final num = _numero.text.trim().toUpperCase();
    final coinciden = dentro.where((u) => num.isNotEmpty && u.numero.toUpperCase() == num).toList();
    if (coinciden.length == 1) return coinciden.first;
    if (!mounted) return null;
    final lista = coinciden.isNotEmpty ? coinciden : dentro;
    return showModalBottomSheet<UnidadDentro>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * 0.7,
        child: Column(children: [
          const ListTile(title: Text('¿Qué unidad va a taller?'), subtitle: Text('Solo las que están dentro del patio')),
          const Divider(height: 1),
          Expanded(
            child: ListView(children: [
              for (final u in lista)
                ListTile(
                  leading: Icon(u.tipo == 'caja' ? Icons.inventory_2_outlined : Icons.local_shipping_outlined),
                  title: Text(u.numero, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: u.empresa == null ? null : Text(u.empresa!),
                  onTap: () => Navigator.pop(c, u),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final conUnidad = widget.unidadId != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Reportar al despachador')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('¿Qué pasa?'),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in tiposIncidencia.entries)
                  ChoiceChip(
                    avatar: Icon(e.value.$2, size: 18),
                    label: Text(e.value.$1),
                    selected: _tipo == e.key,
                    onSelected: (_) => setState(() => _tipo = e.key),
                  ),
              ]),
              const SizedBox(height: 16),
              TextField(
                controller: _numero,
                enabled: !conUnidad,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Número de caja o tracto (si aplica)'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _linea,
                enabled: !conUnidad,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Línea (si se sabe)'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descripcion,
                maxLines: 4,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Descripción *',
                  hintText: 'Ej. La caja está saliendo físicamente y no aparece en el sistema',
                ),
              ),
              const SizedBox(height: 12),
              CampoFotos(
                ctrl: _fotos,
                obligatoria: _fotoObligatoria,
                mostrarError: _mostrarErrores,
                ayuda: 'Las fotos van en el correo al despachador.',
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white),
                onPressed: _enviando ? null : _enviar,
                icon: const Icon(Icons.campaign),
                label: Text(_enviando ? 'Enviando…' : 'Enviar reporte'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lista de incidencias para despachador y admin (dentro de Pendientes).
class ListaIncidencias extends StatefulWidget {
  final bool puedeAtender;
  const ListaIncidencias({super.key, required this.puedeAtender});

  @override
  State<ListaIncidencias> createState() => _ListaIncidenciasState();
}

class _ListaIncidenciasState extends State<ListaIncidencias> {
  late Future<List<Map<String, dynamic>>> _datos = _cargar();
  EscuchaCambios? _escucha;

  Future<List<Map<String, dynamic>>> _cargar() async =>
      await Supabase.instance.client.from('v_incidencias').select().order('fecha', ascending: false).limit(50);

  @override
  void initState() {
    super.initState();
    try {
      _escucha = EscuchaCambios('incidencias', ['incidencias'], () {
        if (mounted) {
          setState(() {
            _datos = _cargar();
          });
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _escucha?.cerrar();
    super.dispose();
  }

  Future<void> _atender(Map<String, dynamic> i) async {
    final c = TextEditingController();
    final texto = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Marcar como atendida'),
        content: TextField(
          controller: c,
          maxLines: 3,
          decoration: const InputDecoration(labelText: '¿Qué se hizo? *', hintText: 'Ej. Se revisó con cámaras y…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Guardar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (texto == null || texto.isEmpty) return;
    try {
      await Supabase.instance.client.rpc('atender_incidencia', params: {'p_id': i['id'], 'p_resolucion': texto});
      setState(() {
        _datos = _cargar();
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _datos,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snap.hasError) return Center(child: Text(mensajeDeError(snap.error!)));
        final lista = snap.data!;
        if (lista.isEmpty) return const Center(child: Text('No hay incidencias reportadas'));
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            for (final i in lista)
              Card(
                shape: i['atendida_en'] == null
                    ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Colors.red))
                    : null,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(tiposIncidencia[i['tipo']]?.$2 ?? Icons.report, color: i['atendida_en'] == null ? Colors.red : Colors.grey),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${tiposIncidencia[i['tipo']]?.$1 ?? i['tipo']}'
                          '${i['numero'] != null ? ' · ${i['numero']}${i['linea'] != null ? ' (${i['linea']})' : ''}' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Text(i['descripcion'] as String),
                    if ((i['fotos'] as int? ?? 0) > 0)
                      TextButton.icon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (d) => AlertDialog(
                            content: SizedBox(width: 420, child: FotosGuardadas(incidenciaId: i['id'] as String)),
                            actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cerrar'))],
                          ),
                        ),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: Text('Ver fotos (${i['fotos']})'),
                      ),
                    const SizedBox(height: 4),
                    Text('${fechaHora(DateTime.parse(i['fecha'] as String))} · ${i['reportado_por'] ?? ''}',
                        style: Theme.of(context).textTheme.bodySmall),
                    if (i['atendida_en'] != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('✓ Atendida por ${i['atendida_por']}: ${i['resolucion']}',
                            style: TextStyle(color: Colors.green.shade700)),
                      )
                    else if (widget.puedeAtender)
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.tonal(onPressed: () => _atender(i), child: const Text('Marcar atendida')),
                      ),
                  ]),
                ),
              ),
          ],
        );
      },
    );
  }
}
