import 'package:flutter/material.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import 'datos_ops.dart';

/// Supervisor: qué operadores trabajan para STX en operaciones. Solo esos salen
/// en la jornada y para asignar; los demás son los que pasan por caseta.
class OperadoresStxScreen extends StatefulWidget {
  final FuenteOps fuente;
  const OperadoresStxScreen({super.key, this.fuente = const FuenteOps()});

  @override
  State<OperadoresStxScreen> createState() => _OperadoresStxScreenState();
}

class _OperadoresStxScreenState extends State<OperadoresStxScreen> {
  late Future<List<Fila>> _datos = widget.fuente.operadoresStx();
  final _marcas = <String, bool>{};
  String _q = '';
  bool _soloStx = false;

  void _recargar() => setState(() {
        _marcas.clear();
        _datos = widget.fuente.operadoresStx();
      });

  Future<void> _cambiar(Fila o, bool v) async {
    final id = '${o['id']}';
    setState(() => _marcas[id] = v);
    final ok = await intentar(context, () => widget.fuente.marcarOperaStx(id, v));
    if (!ok && mounted) setState(() => _marcas.remove(id));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Operadores de operaciones')),
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          bool marca(Fila o) => _marcas['${o['id']}'] ?? (o['opera_stx'] == true);
          final q = _q.trim().toUpperCase();
          final todos = snap.data!;
          final lista = [
            for (final o in todos)
              if ((!_soloStx || marca(o)) &&
                  (q.isEmpty || '${o['nombre']} ${o['linea'] ?? ''} ${o['numero_empleado'] ?? ''}'.toUpperCase().contains(q)))
                o
          ];
          final n = todos.where(marca).length;
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
              const Text('Solo los marcados salen en la jornada y para asignar en los tableros. '
                  'Los que pasan por caseta de otras líneas quedan sin marcar.',
                  style: TextStyle(color: Colors.grey)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar operador'),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                ),
                const SizedBox(width: 8),
                FilterChip(label: Text('Operan para STX ($n)'), selected: _soloStx, onSelected: (v) => setState(() => _soloStx = v)),
              ]),
              const SizedBox(height: 4),
              for (final o in lista)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  child: SwitchListTile(
                    title: Text('${o['nombre']}'),
                    subtitle: Text([
                      if (o['linea'] != null) '${o['linea']}',
                      if (o['tipo'] != null) '${o['tipo']}',
                      if (o['numero_empleado'] != null) 'No. ${o['numero_empleado']}',
                    ].join(' · ')),
                    value: marca(o),
                    onChanged: (v) => _cambiar(o, v),
                  ),
                ),
              if (lista.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin operadores'))),
            ]),
          );
        },
      ),
    );
  }
}
