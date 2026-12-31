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

const estadosMx = [
  'AGUASCALIENTES', 'BAJA CALIFORNIA', 'BAJA CALIFORNIA SUR', 'CAMPECHE', 'CHIAPAS', 'CHIHUAHUA', 'CIUDAD DE MÉXICO',
  'COAHUILA', 'COLIMA', 'DURANGO', 'ESTADO DE MÉXICO', 'GUANAJUATO', 'GUERRERO', 'HIDALGO', 'JALISCO', 'MICHOACÁN',
  'MORELOS', 'NAYARIT', 'NUEVO LEÓN', 'OAXACA', 'PUEBLA', 'QUERÉTARO', 'QUINTANA ROO', 'SAN LUIS POTOSÍ', 'SINALOA',
  'SONORA', 'TABASCO', 'TAMAULIPAS', 'TLAXCALA', 'VERACRUZ', 'YUCATÁN', 'ZACATECAS',
];

const estadosUs = [
  'ALABAMA', 'ALASKA', 'ARIZONA', 'ARKANSAS', 'CALIFORNIA', 'COLORADO', 'CONNECTICUT', 'DELAWARE', 'FLORIDA', 'GEORGIA',
  'HAWAII', 'IDAHO', 'ILLINOIS', 'INDIANA', 'IOWA', 'KANSAS', 'KENTUCKY', 'LOUISIANA', 'MAINE', 'MARYLAND',
  'MASSACHUSETTS', 'MICHIGAN', 'MINNESOTA', 'MISSISSIPPI', 'MISSOURI', 'MONTANA', 'NEBRASKA', 'NEVADA', 'NEW HAMPSHIRE',
  'NEW JERSEY', 'NEW MEXICO', 'NEW YORK', 'NORTH CAROLINA', 'NORTH DAKOTA', 'OHIO', 'OKLAHOMA', 'OREGON', 'PENNSYLVANIA',
  'RHODE ISLAND', 'SOUTH CAROLINA', 'SOUTH DAKOTA', 'TENNESSEE', 'TEXAS', 'UTAH', 'VERMONT', 'VIRGINIA', 'WASHINGTON',
  'WEST VIRGINIA', 'WISCONSIN', 'WYOMING',
];

/// "México · Tamaulipas · Nuevo Laredo" (lo que haya).
String ubicacionLugar(Map l) => [
      l['lado'] == 'us' ? 'EE.UU.' : 'México',
      if (texto(l['estado']).isNotEmpty) texto(l['estado']),
      if (texto(l['ciudad']).isNotEmpty) texto(l['ciudad']),
    ].join(' · ');

/// Elegir un estado de la lista, con buscador.
Future<String?> elegirEstado(BuildContext context, String lado) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ListaEstados(estados: lado == 'us' ? estadosUs : estadosMx),
    );

class _ListaEstados extends StatefulWidget {
  final List<String> estados;
  const _ListaEstados({required this.estados});

  @override
  State<_ListaEstados> createState() => _ListaEstadosState();
}

class _ListaEstadosState extends State<_ListaEstados> {
  String _q = '';

  String _n(String s) =>
      s.toUpperCase().replaceAll('Á', 'A').replaceAll('É', 'E').replaceAll('Í', 'I').replaceAll('Ó', 'O').replaceAll('Ú', 'U');

  @override
  Widget build(BuildContext context) {
    final q = _n(_q.trim());
    final lista = [for (final e in widget.estados) if (q.isEmpty || _n(e).contains(q)) e];
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar estado'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: ListView(children: [for (final e in lista) ListTile(title: Text(e), onTap: () => Navigator.pop(context, e))]),
        ),
      ]),
    );
  }
}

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
  String? _pais; // mx | us
  String? _tipo; // patio_stx, bodega…
  bool _inactivos = false;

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
          final todos = [for (final x in (snap.data!['lugares'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
          final lista = [
            for (final x in todos)
              if ((_inactivos || x['activo'] != false) &&
                  (_pais == null || x['lado'] == _pais) &&
                  (_tipo == null || x['tipo'] == _tipo) &&
                  (q.isEmpty ||
                      '${x['nombre']} ${x['estado'] ?? ''} ${x['ciudad'] ?? ''} ${x['direccion'] ?? ''}'.toUpperCase().contains(q)))
                x
          ];
          int cuenta(bool Function(Fila) f) => todos.where((x) => (_inactivos || x['activo'] != false) && f(x)).length;
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
              TextField(
                decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Buscar por nombre, estado, ciudad o dirección',
                    suffixText: '${lista.length} de ${todos.length}'),
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 8),
              // Filtros: país y tipo de lugar (patios, bodegas, aduanas, clientes…)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final p in const [('mx', 'México'), ('us', 'EE.UU.')])
                  FilterChip(
                    label: Text('${p.$2} (${cuenta((x) => x['lado'] == p.$1)})'),
                    selected: _pais == p.$1,
                    onSelected: (v) => setState(() => _pais = v ? p.$1 : null),
                  ),
                const SizedBox(width: 8),
                for (final t in tiposLugar.entries)
                  if (cuenta((x) => x['tipo'] == t.key) > 0)
                    FilterChip(
                      label: Text('${t.value} (${cuenta((x) => x['tipo'] == t.key)})'),
                      selected: _tipo == t.key,
                      onSelected: (v) => setState(() => _tipo = v ? t.key : null),
                    ),
                if (todos.any((x) => x['activo'] == false))
                  FilterChip(
                    label: const Text('Inactivos'),
                    selected: _inactivos,
                    onSelected: (v) => setState(() => _inactivos = v),
                  ),
              ]),
              const SizedBox(height: 8),
              if (lista.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin lugares con esos filtros'))),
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
                    ubicacionLugar(l),
                    if (texto(l['direccion']).isNotEmpty) texto(l['direccion']),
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
  late String? _estado = widget.lugar?['estado'] as String?;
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
            decoration: const InputDecoration(labelText: 'País'),
            items: const [
              DropdownMenuItem(value: 'mx', child: Text('México')),
              DropdownMenuItem(value: 'us', child: Text('EE.UU.')),
            ],
            onChanged: (v) => setState(() {
              if (v != _lado) _estado = null;
              _lado = v ?? 'mx';
            }),
          ),
          InkWell(
            onTap: () async {
              final e = await elegirEstado(context, _lado);
              if (e != null) setState(() => _estado = e);
            },
            child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Estado', suffixIcon: Icon(Icons.arrow_drop_down)),
              child: Text(_estado ?? 'Elegir'),
            ),
          ),
          TextField(
              controller: _ciudad,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Ciudad')),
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
                'estado': _estado,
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
