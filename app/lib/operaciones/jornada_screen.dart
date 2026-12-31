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

  void _cargar() {
    _datos = widget.fuente.recursos(_fecha, widget.area);
  }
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

  /// Varios días seguidos (vacaciones, incapacidad) o quitar un rango.
  Future<void> _rango(Fila o) async {
    final r = await showDialog<_Rango>(context: context, builder: (_) => _DialogoRango(nombre: '${o['nombre']}', desde: _fecha));
    if (r == null || !mounted) return;
    if (await intentar(context, () => widget.fuente.guardarJornadaRango('${o['id']}', r.desde, r.hasta, r.estado, nota: r.nota),
        exito: r.estado == null ? 'Rango quitado' : '${estadosJornada[r.estado]} del ${_diaMes(r.desde)} al ${_diaMes(r.hasta)}')) {
      _recargar();
    }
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
            final e = _mostrado(o) ?? 'sin_marcar';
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
                for (final e in [...estadosAuto.keys, ...estadosJornada.keys, 'sin_marcar'])
                  if ((cuenta[e] ?? 0) > 0)
                    Etiqueta('${estadosAuto[e]?.$1 ?? estadosJornada[e] ?? 'Sin marcar'}: ${cuenta[e]}',
                        estadosAuto[e]?.$2 ?? colorJornada(e == 'sin_marcar' ? null : e)),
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

  /// Lo que se ve: lo marcado a mano manda; sin marca se ve lo automático (en viaje, unidad en taller).
  String? _mostrado(Fila o) {
    final e = o['jornada'] as String?;
    final auto = o['jornada_auto'] as String?;
    if (auto == 'en_viaje' && (e == null || e == 'trabajando')) return auto;
    // Unidad en taller: si ya se reportó (Trabajando) se ve eso, con el dato del taller abajo
    return auto != null && e == null ? auto : e;
  }

  Widget _fila(Fila o) {
    final e = o['jornada'] as String?;
    final m = _mostrado(o);
    final auto = o['jornada_auto'] as String?;
    final bloqueos = ((o['revision'] as Map?)?['bloqueos'] as List? ?? const []).where((b) => !'$b'.contains(' ese día')).toList();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: ListTile(
        title: Text('${o['nombre']}'),
        subtitle: Text([
          if (o['linea'] != null) '${o['linea']}',
          if (o['unidad_asignada'] != null) 'Unidad ${o['unidad_asignada']}',
          if (auto != null && m != auto) '${estadosAuto[auto]!.$1} (automático)',
          if ((o['movimientos'] as num? ?? 0) > 0) '${o['movimientos']} movimiento(s)',
          if (_textoRango(o) != null) _textoRango(o)!,
          if (o['jornada_nota'] != null) '${o['jornada_nota']}',
          ...bloqueos.map((b) => '$b'),
        ].join(' · ')),
        trailing: PopupMenuButton<String>(
          tooltip: 'Cambiar estado del día',
          onSelected: (v) => v == 'rango' ? _rango(o) : _cambiar(o, v == 'quitar' ? null : v),
          itemBuilder: (_) => [
            for (final x in estadosJornada.entries) PopupMenuItem(value: x.key, child: Text(x.value)),
            if (e != null) const PopupMenuItem(value: 'quitar', child: Text('Quitar marca')),
            const PopupMenuDivider(),
            const PopupMenuItem(value: 'rango', child: Text('Varios días (vacaciones…)')),
          ],
          child: Etiqueta(estadosAuto[m]?.$1 ?? estadosJornada[m] ?? 'Disponible', estadosAuto[m]?.$2 ?? colorJornada(m)),
        ),
      ),
    );
  }
}

/// Estados que el sistema pone solo (el despachador puede marcar otro, p. ej. "Se reportó" = Trabajando
/// aunque su unidad siga en taller: se ve el automático como dato).
const estadosAuto = <String, (String, Color)>{
  'en_viaje': ('En viaje', Color(0xFF1565C0)),
  'unidad_taller': ('Unidad en taller', Color(0xFFEF6C00)),
};

/// "Del 3 ene al 10 ene" cuando el estado dura más de un día.
String? _textoRango(Fila o) {
  final d = DateTime.tryParse('${o['jornada_desde'] ?? ''}');
  final h = DateTime.tryParse('${o['jornada_hasta'] ?? ''}');
  if (o['jornada'] == null || d == null || h == null || d == h) return null;
  return 'Del ${_diaMes(d)} al ${_diaMes(h)}';
}

const _meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
String _diaMes(DateTime d) => '${d.day} ${_meses[d.month - 1]}';

class _Rango {
  final DateTime desde, hasta;
  final String? estado;
  final String? nota;
  const _Rango(this.desde, this.hasta, this.estado, this.nota);
}

class _DialogoRango extends StatefulWidget {
  final String nombre;
  final DateTime desde;
  const _DialogoRango({required this.nombre, required this.desde});
  @override
  State<_DialogoRango> createState() => _DialogoRangoState();
}

class _DialogoRangoState extends State<_DialogoRango> {
  late DateTime _desde = widget.desde;
  late DateTime _hasta = widget.desde.add(const Duration(days: 6));
  String? _estado = 'vacaciones';
  final _nota = TextEditingController();

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dias = _hasta.difference(_desde).inDays + 1;
    final error = dias < 1 ? '"Hasta" va después de "desde"' : dias > 93 ? 'Máximo 93 días' : null;
    return AlertDialog(
      title: Text(widget.nombre),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: _estado,
            decoration: const InputDecoration(labelText: 'Estado'),
            items: [
              for (final x in estadosJornada.entries) DropdownMenuItem(value: x.key, child: Text(x.value)),
              const DropdownMenuItem(value: null, child: Text('Quitar marca de esos días')),
            ],
            onChanged: (v) => setState(() => _estado = v),
          ),
          const SizedBox(height: 8),
          CampoFecha(etiqueta: 'Desde', valor: fechaIso(_desde),
              alCambiar: (v) {
                if (v != null) setState(() => _desde = DateTime.parse(v));
              }),
          const SizedBox(height: 8),
          CampoFecha(etiqueta: 'Hasta', valor: fechaIso(_hasta),
              alCambiar: (v) {
                if (v != null) setState(() => _hasta = DateTime.parse(v));
              }),
          const SizedBox(height: 8),
          if (_estado != null)
            TextField(controller: _nota, decoration: const InputDecoration(labelText: 'Nota (opcional)')),
          const SizedBox(height: 8),
          Text(error ?? '$dias día(s)', style: TextStyle(color: error != null ? Colors.red : null)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: error != null
              ? null
              : () => Navigator.pop(context, _Rango(_desde, _hasta, _estado, _estado == null ? null : _nota.text.trim())),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
