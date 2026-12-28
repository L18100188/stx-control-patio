import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';
import '../data/repositorio.dart' show mensajeDeError;

/// Ejes que se revisan por tipo de unidad.
List<String> ejesDe(String? tipo) =>
    tipo == 'caja' ? const ['Eje 1', 'Eje 2'] : const ['Dirección', 'Tracción 1', 'Tracción 2'];

const estadosLlanta = <String, (String, Color)>{
  'bien': ('Bien', Color(0xFF2E7D32)),
  'regular': ('Regular', Color(0xFFEF6C00)),
  'cambiar': ('Cambiar', Color(0xFFC62828)),
};

class _Eje {
  final String nombre;
  String? estado;
  final presion = TextEditingController();
  final dibujo = TextEditingController();
  _Eje(this.nombre);
}

/// Revisión de llantas (cada 30 días): estado de cada eje y, si hay que
/// cambiar, una OT con la tarea.
class RevisionLlantasScreen extends StatefulWidget {
  final Fila unidad; // id, tipo, numero, km_actual, ot_abierta
  final Future<Fila> Function(Fila p)? guardar; // pruebas
  const RevisionLlantasScreen({super.key, required this.unidad, this.guardar});

  @override
  State<RevisionLlantasScreen> createState() => _RevisionLlantasScreenState();
}

class _RevisionLlantasScreenState extends State<RevisionLlantasScreen> {
  late final List<_Eje> _ejes = [for (final e in ejesDe(widget.unidad['tipo'] as String?)) _Eje(e)];
  late final _km = TextEditingController(
      text: widget.unidad['km_actual'] == null ? '' : '${(widget.unidad['km_actual'] as num).round()}');
  final _nota = TextEditingController();
  bool _crearOt = true;
  bool _guardando = false;
  String? _error;

  bool get _caja => widget.unidad['tipo'] == 'caja';
  bool get _hayCambiar => _ejes.any((e) => e.estado == 'cambiar');

  @override
  void dispose() {
    for (final e in _ejes) {
      e.presion.dispose();
      e.dibujo.dispose();
    }
    _km.dispose();
    _nota.dispose();
    super.dispose();
  }

  num? _num(TextEditingController c) => num.tryParse(c.text.replaceAll(',', '').trim());

  Future<void> _guardar() async {
    final falta = _ejes.where((e) => e.estado == null).map((e) => e.nombre).toList();
    if (falta.isNotEmpty) {
      setState(() => _error = 'Marca cómo está: ${falta.join(', ')}');
      return;
    }
    setState(() {
      _error = null;
      _guardando = true;
    });
    final p = <String, dynamic>{
      'unidad_id': widget.unidad['id'],
      if (!_caja) 'km': _num(_km),
      'nota': _nota.text.trim(),
      'crear_ot': _hayCambiar && _crearOt,
      'ejes': [
        for (final e in _ejes)
          {
            'eje': e.nombre,
            'estado': e.estado,
            if (_num(e.presion) != null) 'presion': _num(e.presion),
            if (_num(e.dibujo) != null) 'profundidad': _num(e.dibujo),
          },
      ],
    };
    try {
      final r = await (widget.guardar ?? DatosTaller.registrarRevisionLlantas)(p);
      if (!mounted) return;
      avisar(context, r['folio_texto'] != null ? 'Revisión guardada · ${r['folio_texto']}' : 'Revisión guardada');
      Navigator.pop(context, r);
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final u = widget.unidad;
    return Scaffold(
      appBar: AppBar(title: Text('Llantas · ${_caja ? 'Caja' : 'Tracto'} ${u['numero']}')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: FilledButton.icon(
            onPressed: _guardando ? null : _guardar,
            icon: const Icon(Icons.save_outlined),
            label: Text(_hayCambiar && _crearOt ? 'Guardar y mandar a OT' : 'Guardar revisión'),
          ),
        ),
      ),
      body: Angosto(
        ancho: 720,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
          Text('Revisa cada eje. Presión (PSI) y dibujo (mm) son opcionales.', style: tema.textTheme.bodySmall),
          const SizedBox(height: 8),
          for (final e in _ejes)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.nombre, style: tema.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    emptySelectionAllowed: true,
                    showSelectedIcon: false,
                    segments: [
                      for (final MapEntry(key: k, value: (t, c)) in estadosLlanta.entries)
                        ButtonSegment(value: k, label: Text(t, style: TextStyle(color: e.estado == k ? c : null))),
                    ],
                    selected: {?e.estado},
                    onSelectionChanged: (s) => setState(() => e.estado = s.isEmpty ? null : s.first),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: e.presion,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Presión', suffixText: 'PSI', isDense: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: e.dibujo,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Dibujo', suffixText: 'mm', isDense: true),
                      ),
                    ),
                  ]),
                ]),
              ),
            ),
          const SizedBox(height: 8),
          if (!_caja)
            TextField(
              controller: _km,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Kilometraje (opcional)'),
            ),
          const SizedBox(height: 8),
          TextField(controller: _nota, maxLines: 2, decoration: const InputDecoration(labelText: 'Nota (opcional)')),
          if (_hayCambiar)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _crearOt,
              onChanged: (v) => setState(() => _crearOt = v),
              title: Text(u['ot_abierta'] == null ? 'Abrir OT para cambiarlas' : 'Agregar a la ${u['ot_abierta']}'),
              subtitle: const Text('Una tarea por cada eje marcado "Cambiar"'),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: tema.colorScheme.error, fontWeight: FontWeight.w600)),
            ),
        ]),
      ),
    );
  }
}

/// Una revisión en el historial del preventivo.
class TarjetaRevisionLlantas extends StatelessWidget {
  final Fila r;
  const TarjetaRevisionLlantas({super.key, required this.r});

  @override
  Widget build(BuildContext context) {
    final ejes = [for (final e in r['ejes'] as List? ?? const []) Map<String, dynamic>.from(e as Map)];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              [
                fechaCorta(r['fecha'] as String?),
                if (r['km'] != null) '${miles(r['km'] as num?)} km',
                if (r['registro'] != null) '${r['registro']}',
                if (r['ot'] != null) '${r['ot']}',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in ejes)
              Etiqueta(
                [
                  '${e['eje']}: ${estadosLlanta[e['estado']]?.$1 ?? e['estado']}',
                  if (e['presion'] != null) '${e['presion']} PSI',
                  if (e['profundidad'] != null) '${e['profundidad']} mm',
                ].join(' · '),
                estadosLlanta[e['estado']]?.$2 ?? Colors.grey,
              ),
          ]),
          if ((r['nota'] as String?)?.isNotEmpty == true) ...[
            const SizedBox(height: 6),
            Text('${r['nota']}'),
          ],
        ]),
      ),
    );
  }
}
