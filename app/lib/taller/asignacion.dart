import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';
import 'ot_comun.dart' show colorUnidad, iconoUnidad;

/// Asignación operador ⇄ tracto: "Unidad 017 - Fernando Alvarado".
/// Un tracto tiene a lo más un operador y un operador a lo más un tracto.

/// Desde la unidad: elige el operador (o lo quita). Regresa true si cambió.
Future<bool> cambiarOperadorDeUnidad(BuildContext context, Fila unidad) async {
  final operadores = await _cargar(context, DatosTaller.operadoresActivos);
  if (operadores == null || !context.mounted) return false;
  final actual = unidad['operador_id'] as String?;
  final elegido = await _elegir(
    context,
    titulo: 'Operador de la unidad ${unidad['numero']}',
    filas: operadores,
    texto: (o) => '${o['nombre']}',
    detalle: (o) => o['unidad_asignada'] == null
        ? 'Sin unidad'
        : (o['unidad_id'] == unidad['id'] ? 'Asignado a esta unidad' : 'Tiene la unidad ${o['unidad_asignada']}'),
    icono: (_) => Icons.person,
    color: (o) => o['unidad_asignada'] == null ? const Color(0xFF2E7D32) : const Color(0xFF00838F),
    marcado: (o) => o['id'] == actual,
    quitar: actual == null ? null : 'Dejar la unidad sin operador',
  );
  if (elegido == null || !context.mounted) return false;
  final quitar = elegido.isEmpty;
  if (!quitar && elegido['id'] == actual) return false;
  final otra = quitar ? null : elegido['unidad_asignada'] as String?;
  final nota = await _confirmar(
    context,
    quitar
        ? '¿Dejar la unidad ${unidad['numero']} sin operador?'
        : 'Unidad ${unidad['numero']} - ${elegido['nombre']}',
    [
      if (unidad['operador_asignado'] != null && !quitar) '${unidad['operador_asignado']} queda sin unidad.',
      if (otra != null) '${elegido['nombre']} deja la unidad $otra (queda sin operador).',
    ],
  );
  if (nota == null || !context.mounted) return false;
  return intentar(context, () => DatosTaller.asignarOperador(unidad['id'] as String, quitar ? null : elegido['id'] as String, nota),
      exito: quitar ? 'Unidad sin operador' : 'Unidad ${unidad['numero']} - ${elegido['nombre']}');
}

/// Desde el operador: elige el tracto (o lo deja sin unidad). Regresa true si cambió.
Future<bool> cambiarUnidadDeOperador(BuildContext context, Fila operador) async {
  final tractos = await _cargar(context, DatosTaller.tractos);
  if (tractos == null || !context.mounted) return false;
  final actual = operador['unidad_id'] as String?;
  final elegido = await _elegir(
    context,
    titulo: 'Unidad de ${operador['nombre']}',
    filas: tractos,
    texto: (u) => 'Unidad ${u['numero']}',
    detalle: (u) => [
      u['operador_asignado'] == null ? 'Sin operador' : '${u['operador_asignado']}',
      if (u['ubicacion'] == 'taller' || u['ot_abierta'] != null) 'En taller${u['ot_abierta'] != null ? ' (${u['ot_abierta']})' : ''}',
    ].join(' · '),
    icono: (_) => iconoUnidad('tractocamion'),
    color: (u) => u['ubicacion'] == 'taller' || u['ot_abierta'] != null ? const Color(0xFFE65100) : colorUnidad('tractocamion'),
    marcado: (u) => u['id'] == actual,
    quitar: actual == null ? null : 'Dejar a ${operador['nombre']} sin unidad',
  );
  if (elegido == null || !context.mounted) return false;
  if (elegido.isEmpty) {
    final nota = await _confirmar(context, '¿Dejar a ${operador['nombre']} sin unidad?',
        ['La unidad ${operador['unidad_asignada']} queda sin operador.']);
    if (nota == null || !context.mounted) return false;
    return intentar(context, () => DatosTaller.asignarOperador(actual!, null, nota), exito: 'Operador sin unidad');
  }
  if (elegido['id'] == actual) return false;
  final nota = await _confirmar(context, 'Unidad ${elegido['numero']} - ${operador['nombre']}', [
    if (operador['unidad_asignada'] != null) 'La unidad ${operador['unidad_asignada']} queda sin operador.',
    if (elegido['operador_asignado'] != null) '${elegido['operador_asignado']} queda sin unidad.',
    if (elegido['ubicacion'] == 'taller' || elegido['ot_abierta'] != null) 'Ojo: esta unidad está en taller.',
  ]);
  if (nota == null || !context.mounted) return false;
  return intentar(context, () => DatosTaller.asignarOperador(elegido['id'] as String, operador['id'] as String, nota),
      exito: 'Unidad ${elegido['numero']} - ${operador['nombre']}');
}

/// Historial de asignaciones de una unidad o de un operador.
Future<void> verHistorialAsignaciones(BuildContext context, {String? unidadId, String? operadorId, required String titulo}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: FutureBuilder<List<Fila>>(
          future: DatosTaller.historialAsignaciones(unidadId: unidadId, operadorId: operadorId),
          builder: (context, snap) {
            if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: () {});
            final filas = snap.data!;
            return ListView(padding: const EdgeInsets.all(16), children: [
              Text(titulo, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (filas.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Sin asignaciones todavía.')),
              for (final f in filas)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(f['hasta'] == null ? Icons.link : Icons.link_off,
                      color: f['hasta'] == null ? const Color(0xFF2E7D32) : Colors.grey),
                  title: Text('Unidad ${f['unidad']} - ${f['operador']}'),
                  subtitle: Text([
                    '${fechaCorta(f['desde'] as String?)} → ${f['hasta'] == null ? 'hoy' : fechaCorta(f['hasta'] as String?)}',
                    if (f['nota'] != null) '${f['nota']}',
                  ].join('\n')),
                ),
            ]);
          },
        ),
      ),
    );

Future<List<Fila>?> _cargar(BuildContext context, Future<List<Fila>> Function() f) async {
  try {
    return await f();
  } catch (e) {
    if (context.mounted) await intentar(context, () => Future.error(e));
    return null;
  }
}

/// Confirma y pide una nota opcional. Regresa null si se cancela.
Future<String?> _confirmar(BuildContext context, String titulo, List<String> avisos) async {
  final nota = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      icon: const Icon(Icons.swap_horiz, size: 36),
      title: Text(titulo),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final a in avisos) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $a')),
        TextField(
          controller: nota,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nota (opcional)', hintText: 'Ej. la 702 entró a taller'),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Asignar')),
      ],
    ),
  );
  final t = nota.text.trim();
  Future.delayed(const Duration(seconds: 1), nota.dispose);
  return ok == true ? t : null;
}

/// Lista con buscador. Regresa la fila elegida, {} para "quitar" o null si se cierra.
Future<Fila?> _elegir(
  BuildContext context, {
  required String titulo,
  required List<Fila> filas,
  required String Function(Fila) texto,
  required String Function(Fila) detalle,
  required IconData Function(Fila) icono,
  required Color Function(Fila) color,
  required bool Function(Fila) marcado,
  String? quitar,
}) =>
    showModalBottomSheet<Fila>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _Lista(
          titulo: titulo, filas: filas, texto: texto, detalle: detalle, icono: icono, color: color, marcado: marcado, quitar: quitar),
    );

class _Lista extends StatefulWidget {
  final String titulo;
  final List<Fila> filas;
  final String Function(Fila) texto;
  final String Function(Fila) detalle;
  final IconData Function(Fila) icono;
  final Color Function(Fila) color;
  final bool Function(Fila) marcado;
  final String? quitar;
  const _Lista({
    required this.titulo,
    required this.filas,
    required this.texto,
    required this.detalle,
    required this.icono,
    required this.color,
    required this.marcado,
    this.quitar,
  });

  @override
  State<_Lista> createState() => _ListaState();
}

class _ListaState extends State<_Lista> {
  String _buscar = '';

  @override
  Widget build(BuildContext context) {
    final q = _buscar.toLowerCase();
    final lista = widget.filas.where((f) => widget.texto(f).toLowerCase().contains(q)).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(widget.titulo, style: Theme.of(context).textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              decoration: const InputDecoration(labelText: 'Buscar', prefixIcon: Icon(Icons.search)),
              onChanged: (v) => setState(() => _buscar = v),
            ),
          ),
          if (widget.quitar != null)
            ListTile(
              leading: const Icon(Icons.link_off, color: Colors.red),
              title: Text(widget.quitar!),
              onTap: () => Navigator.pop(context, <String, dynamic>{}),
            ),
          Expanded(
            child: lista.isEmpty
                ? const Center(child: Text('Sin resultados'))
                : ListView.builder(
                    itemCount: lista.length,
                    itemBuilder: (_, i) {
                      final f = lista[i];
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: widget.color(f).withValues(alpha: 0.15),
                          child: Icon(widget.icono(f), color: widget.color(f)),
                        ),
                        title: Text(widget.texto(f)),
                        subtitle: Text(widget.detalle(f)),
                        trailing: widget.marcado(f) ? const Icon(Icons.check_circle, color: Color(0xFF2E7D32)) : null,
                        onTap: () => Navigator.pop(context, f),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
