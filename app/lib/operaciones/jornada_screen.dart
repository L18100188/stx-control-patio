import 'package:flutter/material.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaIso;
import 'datos_ops.dart';

/// Estado del día de cada operador. De aquí sale la asistencia y la
/// disponibilidad: un operador en descanso, falta o vacaciones no se asigna.
class JornadaScreen extends StatefulWidget {
  final FuenteOps fuente;
  final String? area; // null = operadores de las dos áreas
  const JornadaScreen({super.key, this.fuente = const FuenteOps(), this.area});

  @override
  State<JornadaScreen> createState() => _JornadaScreenState();
}

class _JornadaScreenState extends State<JornadaScreen> {
  late DateTime _fecha;
  late Future<Fila> _datos;
  String _q = '';

  @override
  void initState() {
    super.initState();
    final h = DateTime.now();
    _fecha = DateTime(h.year, h.month, h.day);
    _cargar();
  }

  void _cargar() => _datos = widget.fuente.recursos(_fecha, widget.area);
  void _recargar() => setState(_cargar);

  Future<void> _cambiar(Fila o, String? estado) async {
    String? nota;
    if (estado != null && estado != 'trabajando' && estado != 'guardia') {
      nota = await _pedirNota(estadosJornada[estado]!);
      if (nota == null) return;
    }
    if (!mounted) return;
    if (await intentar(context, () => widget.fuente.guardarJornada('${o['id']}', _fecha, estado, nota: nota))) _recargar();
  }

  Future<String?> _pedirNota(String titulo) async {
    final c = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(titulo),
        content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(labelText: 'Nota (opcional)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Guardar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    return r;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Jornada de operadores')),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final q = _q.trim().toUpperCase();
          final todos = [for (final x in (snap.data!['operadores'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
          final lista = [for (final o in todos) if (q.isEmpty || '${o['nombre']} ${o['linea'] ?? ''}'.toUpperCase().contains(q)) o];
          final cuenta = <String, int>{};
          for (final o in todos) {
            final e = o['jornada'] as String? ?? 'sin_marcar';
            cuenta[e] = (cuenta[e] ?? 0) + 1;
          }
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
              CampoFecha(
                etiqueta: 'Día',
                valor: fechaIso(_fecha),
                alCambiar: (v) {
                  if (v == null) return;
                  setState(() {
                    _fecha = DateTime.parse(v);
                    _cargar();
                  });
                },
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in [...estadosJornada.keys, 'sin_marcar'])
                  if ((cuenta[e] ?? 0) > 0)
                    Etiqueta('${estadosJornada[e] ?? 'Sin marcar'}: ${cuenta[e]}', colorJornada(e == 'sin_marcar' ? null : e)),
              ]),
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar operador'),
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 4),
              for (final o in lista) _fila(o),
            ]),
          );
        },
      ),
    );
  }

  Widget _fila(Fila o) {
    final e = o['jornada'] as String?;
    final bloqueos = ((o['revision'] as Map?)?['bloqueos'] as List? ?? const []).where((b) => !'$b'.contains(' ese día')).toList();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: ListTile(
        title: Text('${o['nombre']}'),
        subtitle: Text([
          if (o['linea'] != null) '${o['linea']}',
          if ((o['movimientos'] as num? ?? 0) > 0) '${o['movimientos']} movimiento(s)',
          if (o['jornada_nota'] != null) '${o['jornada_nota']}',
          ...bloqueos.map((b) => '$b'),
        ].join(' · ')),
        trailing: PopupMenuButton<String>(
          tooltip: 'Cambiar estado del día',
          onSelected: (v) => _cambiar(o, v == 'quitar' ? null : v),
          itemBuilder: (_) => [
            for (final x in estadosJornada.entries) PopupMenuItem(value: x.key, child: Text(x.value)),
            if (e != null) const PopupMenuItem(value: 'quitar', child: Text('Quitar marca')),
          ],
          child: Etiqueta(estadosJornada[e] ?? 'Disponible', colorJornada(e)),
        ),
      ),
    );
  }
}
