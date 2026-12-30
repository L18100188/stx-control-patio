import 'package:flutter/material.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import 'datos_ops.dart';

const tiposLugar = {
  'patio_stx': 'Patio STX',
  'patio': 'Patio de otra línea (enganche)',
  'bodega': 'Bodega',
  'aduana': 'Aduana',
  'cliente': 'Cliente',
  'otro': 'Otro',
};

/// Catálogo de lugares (bodegas, patios, aduanas) con su alias.
class LugaresScreen extends StatefulWidget {
  final FuenteOps fuente;
  const LugaresScreen({super.key, this.fuente = const FuenteOps()});

  @override
  State<LugaresScreen> createState() => _LugaresScreenState();
}

class _LugaresScreenState extends State<LugaresScreen> {
  late Future<Fila> _datos;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _datos = widget.fuente.recursos(DateTime.now(), 'americano');
  }

  void _recargar() => setState(() {
        _datos = widget.fuente.recursos(DateTime.now(), 'americano');
      });

  Future<void> _editar([Fila? l]) async {
    final guardado = await showDialog<bool>(context: context, builder: (_) => _DialogoLugar(fuente: widget.fuente, lugar: l));
    if (guardado == true) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Lugares')),
      floatingActionButton: FloatingActionButton.extended(onPressed: _editar, icon: const Icon(Icons.add), label: const Text('Lugar')),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final q = _q.trim().toUpperCase();
          final lista = [
            for (final x in (snap.data!['lugares'] as List? ?? const []))
              if (q.isEmpty || '${(x as Map)['nombre']} ${x['ciudad'] ?? ''}'.toUpperCase().contains(q)) Map<String, dynamic>.from(x as Map)
          ];
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar lugar'),
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 8),
              for (final l in lista)
                ListTile(
                  leading: Icon(switch (l['tipo']) {
                    'patio_stx' => Icons.home_work_outlined,
                    'aduana' => Icons.account_balance_outlined,
                    'cliente' => Icons.storefront_outlined,
                    _ => Icons.warehouse_outlined,
                  }, color: l['activo'] == false ? Colors.grey : null),
                  title: Text('${l['nombre']}', style: TextStyle(color: l['activo'] == false ? Colors.grey : null)),
                  subtitle: Text([
                    tiposLugar[l['tipo']] ?? '',
                    l['lado'] == 'us' ? 'EE.UU.' : 'México',
                    if (l['ciudad'] != null) '${l['ciudad']}',
                    if (l['activo'] == false) 'Inactivo',
                  ].join(' · ')),
                  onTap: () => _editar(l),
                ),
            ]),
          );
        },
      ),
    );
  }
}

class _DialogoLugar extends StatefulWidget {
  final FuenteOps fuente;
  final Fila? lugar;
  const _DialogoLugar({required this.fuente, this.lugar});

  @override
  State<_DialogoLugar> createState() => _DialogoLugarState();
}

class _DialogoLugarState extends State<_DialogoLugar> {
  late final _nombre = TextEditingController(text: texto(widget.lugar?['nombre']));
  late final _ciudad = TextEditingController(text: texto(widget.lugar?['ciudad']));
  late final _direccion = TextEditingController(text: texto(widget.lugar?['direccion']));
  late final _notas = TextEditingController(text: texto(widget.lugar?['notas']));
  late final _horas = TextEditingController(text: texto(widget.lugar?['horas_traslado']));
  late String _tipo = widget.lugar?['tipo'] as String? ?? 'bodega';
  late String _lado = widget.lugar?['lado'] as String? ?? 'mx';
  late bool _activo = widget.lugar?['activo'] as bool? ?? true;

  @override
  void dispose() {
    for (final c in [_nombre, _ciudad, _direccion, _notas, _horas]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.lugar == null ? 'Nuevo lugar' : 'Editar lugar'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _nombre,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Nombre o alias *', helperText: 'Como lo dicen en la oficina'),
          ),
          DropdownButtonFormField<String>(
            initialValue: _tipo,
            decoration: const InputDecoration(labelText: 'Tipo'),
            items: [for (final e in tiposLugar.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _tipo = v ?? 'bodega'),
          ),
          DropdownButtonFormField<String>(
            initialValue: _lado,
            decoration: const InputDecoration(labelText: 'Lado'),
            items: const [
              DropdownMenuItem(value: 'mx', child: Text('México')),
              DropdownMenuItem(value: 'us', child: Text('EE.UU.')),
            ],
            onChanged: (v) => setState(() => _lado = v ?? 'mx'),
          ),
          TextField(controller: _ciudad, decoration: const InputDecoration(labelText: 'Ciudad')),
          const SizedBox(height: 8),
          TextField(
            controller: _horas,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Horas de traslado desde Nuevo Laredo',
              helperText: 'Para avisar cuando una cita está en riesgo',
            ),
          ),
          TextField(controller: _direccion, decoration: const InputDecoration(labelText: 'Dirección')),
          TextField(controller: _notas, decoration: const InputDecoration(labelText: 'Notas (horario, contacto…)')),
          if (widget.lugar != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Activo'),
              value: _activo,
              onChanged: (v) => setState(() => _activo = v),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () async {
            final ok = await intentar(
              context,
              () => widget.fuente.guardarLugar({
                if (widget.lugar != null) 'id': widget.lugar!['id'],
                'nombre': _nombre.text,
                'tipo': _tipo,
                'lado': _lado,
                'ciudad': _ciudad.text,
                'direccion': _direccion.text,
                'notas': _notas.text,
                'horas_traslado': _horas.text.trim().replaceAll(',', '.'),
                'activo': _activo,
              }),
            );
            if (ok && context.mounted) Navigator.pop(context, true);
          },
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
