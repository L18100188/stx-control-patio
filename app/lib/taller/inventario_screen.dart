import 'package:excel/excel.dart' as xls;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';

/// Unidades de medida del almacén.
const unidadesMedida = <String, String>{
  'pieza': 'Pieza',
  'litro': 'Litro',
  'galon': 'Galón',
  'metro': 'Metro',
  'juego': 'Juego',
  'kit': 'Kit',
  'cubeta': 'Cubeta',
  'tambo': 'Tambo',
};

const categoriasRefaccion = [
  'Filtros',
  'Lubricantes',
  'Frenos',
  'Suspensión',
  'Eléctrico',
  'Motor',
  'Transmisión',
  'Llantas y rines',
  'Carrocería',
  'Caja / remolque',
  'Tornillería',
  'Consumibles',
  'Otro',
];

/// Estados de existencia: texto y color.
const estadosRefaccion = <String, (String, Color)>{
  'agotada': ('Agotada', Color(0xFFC62828)),
  'minimo': ('En mínimo', Color(0xFFEF6C00)),
  'ok': ('Bien', Color(0xFF2E7D32)),
  'exceso': ('Arriba del máximo', Color(0xFF1565C0)),
  'baja': ('Dada de baja', Color(0xFF9E9E9E)),
};

/// Cantidad con hasta 2 decimales y separador de miles.
String cant(num? n) {
  if (n == null) return '—';
  final entero = n.truncate();
  final dec = ((n - entero).abs() * 100).round();
  return dec == 0 ? miles(entero) : '${miles(entero)}.${dec.toString().padLeft(2, '0').replaceFirst(RegExp(r'0$'), '')}';
}

String pesos(num? n) {
  if (n == null) return '—';
  final c = (n * 100).round();
  return '\$${miles(c ~/ 100)}.${(c.abs() % 100).toString().padLeft(2, '0')}';
}

num? _num(String t) => num.tryParse(t.replaceAll(',', '').replaceAll(r'$', '').trim());

// =====================================================================
// Lista del almacén
// =====================================================================
class InventarioScreen extends StatefulWidget {
  final bool puedeEditar;

  /// Filtro inicial: todas, agotada, minimo, exceso, baja.
  final String filtro;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<List<Fila>> Function()? cargar;
  const InventarioScreen({super.key, required this.puedeEditar, this.filtro = 'todas', this.cargar});

  @override
  State<InventarioScreen> createState() => _InventarioScreenState();
}

class _InventarioScreenState extends State<InventarioScreen> {
  late Future<List<Fila>> _datos = _cargar();
  late String _filtro = widget.filtro;
  String _buscar = '';

  Future<List<Fila>> _cargar() => (widget.cargar ?? DatosTaller.inventario)();

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _abrir(Widget w) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => w));
    if (mounted) _recargar();
  }

  Future<void> _nueva() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => const DialogoRefaccion());
    if (ok == true) _recargar();
  }

  bool _pasa(Fila r, String f) => switch (f) {
        'todas' => r['activo'] == true,
        'minimo' => r['estado'] == 'minimo' || r['estado'] == 'agotada',
        _ => r['estado'] == f,
      };

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Inventario';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    final cols = <(String, Object? Function(Fila))>[
      ('Clave', (r) => r['codigo']),
      ('Descripción', (r) => r['descripcion']),
      ('Categoría', (r) => r['categoria']),
      ('Marca', (r) => r['marca']),
      ('Unidad', (r) => unidadesMedida[r['unidad_medida']]),
      ('Ubicación', (r) => r['ubicacion']),
      ('Existencia', (r) => r['existencia']),
      ('Mínimo', (r) => r['minimo']),
      ('Máximo', (r) => r['maximo']),
      ('Costo promedio', (r) => r['costo_promedio']),
      ('Último costo', (r) => r['ultimo_costo']),
      ('Valor', (r) => r['valor']),
      ('Consumo 90 días', (r) => r['consumo_90']),
      ('Proveedor', (r) => r['proveedor']),
      ('Estado', (r) => estadosRefaccion[r['estado']]?.$1),
    ];
    hoja.appendRow([for (final c in cols) xls.TextCellValue(c.$1)]);
    for (final f in filas) {
      hoja.appendRow([
        for (final c in cols)
          switch (c.$2(f)) {
            final num n => xls.DoubleCellValue(n.toDouble()),
            final x => xls.TextCellValue(x == null ? '' : '$x'),
          },
      ]);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Inventario_${fechaIso(DateTime.now())}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inventario de refacciones'),
        actions: [
          IconButton(
            tooltip: 'Reportes',
            icon: const Icon(Icons.insights_outlined),
            onPressed: () => _abrir(const ReporteInventarioScreen()),
          ),
          IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
        ],
      ),
      floatingActionButton: widget.puedeEditar
          ? FloatingActionButton.extended(
              onPressed: _nueva, icon: const Icon(Icons.add), label: const Text('Nueva refacción'))
          : null,
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todas = snap.data!;
          final q = _buscar.trim().toUpperCase();
          final lista = todas.where((r) {
            if (!_pasa(r, _filtro)) return false;
            if (q.isEmpty) return true;
            return [r['codigo'], r['descripcion'], r['marca'], r['categoria'], r['ubicacion']]
                .any((x) => (x ?? '').toString().toUpperCase().contains(q));
          }).toList();
          final activas = todas.where((r) => r['activo'] == true).toList();
          final valor = activas.fold<num>(0, (a, r) => a + ((r['valor'] as num?) ?? 0));
          int cuenta(String f) => todas.where((r) => _pasa(r, f)).length;
          final tema = Theme.of(context);
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: Angosto(
              ancho: 900,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(children: [
                        const Icon(Icons.inventory_2_outlined, size: 32),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(pesos(valor), style: tema.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                            Text('Valor del almacén · ${activas.length} refacciones', style: tema.textTheme.bodySmall),
                          ]),
                        ),
                        if (kIsWeb && lista.isNotEmpty)
                          TextButton.icon(
                              onPressed: () => _excel(lista), icon: const Icon(Icons.download), label: const Text('Excel')),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Clave, descripción, marca o ubicación'),
                    onChanged: (v) => setState(() => _buscar = v),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final (k, t) in [
                      ('todas', 'Todas'),
                      ('minimo', 'Por surtir'),
                      ('agotada', 'Agotadas'),
                      ('exceso', 'Arriba del máximo'),
                      ('baja', 'Dadas de baja'),
                    ])
                      ChoiceChip(
                        label: Text('$t (${cuenta(k)})'),
                        selected: _filtro == k,
                        onSelected: (_) => setState(() => _filtro = k),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  if (todas.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('El almacén está vacío. Da de alta la primera refacción con "Nueva refacción".',
                          textAlign: TextAlign.center),
                    )
                  else if (lista.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('Ninguna refacción coincide.', textAlign: TextAlign.center),
                    ),
                  for (final r in lista)
                    _TarjetaRefaccion(
                      r: r,
                      alTocar: () => _abrir(RefaccionScreen(refaccion: r, puedeEditar: widget.puedeEditar)),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TarjetaRefaccion extends StatelessWidget {
  final Fila r;
  final VoidCallback alTocar;
  const _TarjetaRefaccion({required this.r, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final (estado, color) = estadosRefaccion[r['estado']] ?? ('${r['estado']}', Colors.grey);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: alTocar,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['descripcion']}', style: tema.textTheme.titleSmall),
                Text(
                  [
                    '${r['codigo']}',
                    if (r['marca'] != null) '${r['marca']}',
                    if (r['ubicacion'] != null) '📍 ${r['ubicacion']}',
                  ].join(' · '),
                  style: tema.textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Etiqueta(estado, color),
              ]),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(cant(r['existencia'] as num?),
                  style: tema.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: color)),
              Text((unidadesMedida[r['unidad_medida']] ?? '').toLowerCase(), style: tema.textTheme.bodySmall),
              if (((r['minimo'] as num?) ?? 0) > 0)
                Text('mín. ${cant(r['minimo'] as num?)}', style: tema.textTheme.bodySmall),
            ]),
          ]),
        ),
      ),
    );
  }
}

// =====================================================================
// Ficha de una refacción con su kárdex
// =====================================================================
class RefaccionScreen extends StatefulWidget {
  final Fila refaccion;
  final bool puedeEditar;

  /// Solo para pruebas.
  final Future<List<Fila>> Function()? cargarKardex;
  final Future<List<Fila>> Function()? cargarLista;
  const RefaccionScreen(
      {super.key, required this.refaccion, required this.puedeEditar, this.cargarKardex, this.cargarLista});

  @override
  State<RefaccionScreen> createState() => _RefaccionScreenState();
}

class _RefaccionScreenState extends State<RefaccionScreen> {
  late Fila _r = widget.refaccion;
  late Future<List<Fila>> _kardex = _cargarKardex();

  String get _id => _r['id'] as String;

  Future<List<Fila>> _cargarKardex() => (widget.cargarKardex ?? () => DatosTaller.kardex(_id))();

  Future<void> _recargar() async {
    final lista = await (widget.cargarLista ?? DatosTaller.inventario)();
    if (!mounted) return;
    setState(() {
      _r = lista.firstWhere((x) => x['id'] == _id, orElse: () => _r);
      _kardex = _cargarKardex();
    });
  }

  Future<void> _dialogo(Widget d) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => d);
    if (ok == true) await _recargar();
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final r = _r;
    final (estado, color) = estadosRefaccion[r['estado']] ?? ('${r['estado']}', Colors.grey);
    final activa = r['activo'] == true;
    final um = (unidadesMedida[r['unidad_medida']] ?? '').toLowerCase();
    Widget dato(String t, String v) => SizedBox(
          width: 160,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t, style: tema.textTheme.bodySmall),
              Text(v, style: tema.textTheme.bodyLarge),
            ]),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text('${r['codigo']}'),
        actions: [
          if (widget.puedeEditar)
            IconButton(
              tooltip: 'Editar',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _dialogo(DialogoRefaccion(refaccion: r)),
            ),
        ],
      ),
      body: Angosto(
        ancho: 860,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['descripcion']}', style: tema.textTheme.titleMedium),
                const SizedBox(height: 4),
                Etiqueta(estado, color),
                const SizedBox(height: 8),
                Wrap(children: [
                  dato('Existencia', '${cant(r['existencia'] as num?)} $um'),
                  dato('Mínimo / máximo', '${cant(r['minimo'] as num?)} / ${cant(r['maximo'] as num?)}'),
                  dato('Costo promedio', pesos(r['costo_promedio'] as num?)),
                  dato('Último costo', pesos(r['ultimo_costo'] as num?)),
                  dato('Valor en almacén', pesos(r['valor'] as num?)),
                  dato('Consumo 90 días', '${cant(r['consumo_90'] as num?)} $um'),
                  if (r['ubicacion'] != null) dato('Ubicación', '${r['ubicacion']}'),
                  if (r['marca'] != null) dato('Marca', '${r['marca']}'),
                  if (r['categoria'] != null) dato('Categoría', '${r['categoria']}'),
                  if (r['proveedor'] != null) dato('Proveedor', '${r['proveedor']}'),
                  dato('Aplica a', switch (r['aplica_a']) { 'tractocamion' => 'Tractos', 'caja' => 'Cajas', _ => 'Tractos y cajas' }),
                ]),
                if (r['notas'] != null) ...[const SizedBox(height: 4), Text('${r['notas']}', style: tema.textTheme.bodySmall)],
                const SizedBox(height: 4),
                Text('Costos sin IVA.', style: tema.textTheme.bodySmall),
              ]),
            ),
          ),
          if (widget.puedeEditar && activa)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () => _dialogo(DialogoEntrada(refaccion: r)),
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('Entrada (compra)'),
                ),
                FilledButton.tonalIcon(
                  onPressed: ((r['existencia'] as num?) ?? 0) <= 0 ? null : () => _dialogo(DialogoSalida(refaccion: r)),
                  icon: const Icon(Icons.outbox_outlined),
                  label: const Text('Salida'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _dialogo(DialogoAjuste(refaccion: r)),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Ajuste por conteo'),
                ),
              ]),
            ),
          const SizedBox(height: 8),
          Text('Movimientos (kárdex)', style: tema.textTheme.titleMedium),
          FutureBuilder<List<Fila>>(
            future: _kardex,
            builder: (context, snap) {
              if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
              final k = snap.data!;
              if (k.isEmpty) return const Card(child: ListTile(title: Text('Sin movimientos')));
              return Card(
                child: Column(children: [
                  for (final m in k) _FilaKardex(m: m, um: um),
                ]),
              );
            },
          ),
        ]),
      ),
    );
  }
}

class _FilaKardex extends StatelessWidget {
  final Fila m;
  final String um;
  const _FilaKardex({required this.m, required this.um});

  @override
  Widget build(BuildContext context) {
    final c = (m['cantidad'] as num?) ?? 0;
    final (texto, icono, color) = switch (m['tipo']) {
      'entrada' => ('Entrada', Icons.add_box_outlined, const Color(0xFF2E7D32)),
      'salida' => ('Salida', Icons.outbox_outlined, const Color(0xFFC62828)),
      'devolucion' => ('Devolución', Icons.undo, const Color(0xFF1565C0)),
      _ => ('Ajuste', Icons.fact_check_outlined, const Color(0xFF6A1B9A)),
    };
    return ListTile(
      dense: true,
      leading: Icon(icono, color: color),
      title: Text('$texto ${c > 0 ? '+' : ''}${cant(c)} $um'
          '${m['ot'] != null ? ' · ${m['ot']}${m['unidad'] != null ? ' (${m['unidad']})' : ''}' : ''}'),
      subtitle: Text([
        _fechaHora(m['fecha'] as String?),
        '${pesos(m['costo_unitario'] as num?)} c/u',
        if (m['proveedor'] != null) '${m['proveedor']}',
        if (m['factura'] != null) 'Fact. ${m['factura']}',
        if (m['motivo'] != null) '${m['motivo']}',
        if (m['registro'] != null) '${m['registro']}',
      ].join(' · ')),
      trailing: Text('= ${cant(m['existencia_despues'] as num?)}'),
    );
  }
}

String _fechaHora(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '—';
  return '${fechaCorta(iso)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

// =====================================================================
// Diálogos
// =====================================================================
class DialogoRefaccion extends StatefulWidget {
  final Fila? refaccion;
  const DialogoRefaccion({super.key, this.refaccion});

  @override
  State<DialogoRefaccion> createState() => _DialogoRefaccionState();
}

class _DialogoRefaccionState extends State<DialogoRefaccion> {
  Fila? get _r => widget.refaccion;
  late final _codigo = TextEditingController(text: _r?['codigo'] as String?);
  late final _desc = TextEditingController(text: _r?['descripcion'] as String?);
  late final _marca = TextEditingController(text: _r?['marca'] as String?);
  late final _ubic = TextEditingController(text: _r?['ubicacion'] as String?);
  late final _min = TextEditingController(text: _r == null ? '' : cant(_r!['minimo'] as num?).replaceAll(',', ''));
  late final _max = TextEditingController(text: _r?['maximo'] == null ? '' : cant(_r!['maximo'] as num?).replaceAll(',', ''));
  late final _notas = TextEditingController(text: _r?['notas'] as String?);
  final _ini = TextEditingController();
  final _costo = TextEditingController();
  late String? _categoria = _r?['categoria'] as String?;
  late String _um = _r?['unidad_medida'] as String? ?? 'pieza';
  late String _aplica = _r?['aplica_a'] as String? ?? 'ambos';
  late String? _proveedor = _r?['proveedor_id'] as String?;
  late bool _activo = _r?['activo'] as bool? ?? true;
  late final Future<List<Fila>> _proveedores = DatosTaller.proveedores().catchError((_) => <Fila>[]);
  bool _enviando = false;

  @override
  void dispose() {
    for (final c in [_codigo, _desc, _marca, _ubic, _min, _max, _notas, _ini, _costo]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    final ini = _num(_ini.text) ?? 0;
    if (_r == null && ini > 0 && _num(_costo.text) == null) {
      avisar(context, 'Pon el costo unitario de lo que ya hay');
      return;
    }
    if (_r != null && !_activo && ((_r!['existencia'] as num?) ?? 0) > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('¿Dar de baja con existencia?'),
          content: Text('Todavía hay ${cant(_r!['existencia'] as num?)} en el almacén. '
              'Si ya no existen, primero haz un ajuste por conteo a 0.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Dar de baja')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarRefaccion({
        if (_r != null) 'id': _r!['id'],
        'codigo': _codigo.text,
        'descripcion': _desc.text,
        'categoria': _categoria,
        'unidad_medida': _um,
        'aplica_a': _aplica,
        'marca': _marca.text,
        'ubicacion': _ubic.text,
        'minimo': _num(_min.text) ?? 0,
        'maximo': _num(_max.text),
        'proveedor_id': _proveedor,
        'notas': _notas.text,
        if (_r != null) 'activo': _activo,
        if (_r == null && ini > 0) 'existencia_inicial': ini,
        if (_r == null && ini > 0) 'costo_inicial': _num(_costo.text),
      }),
      exito: _r == null ? 'Refacción dada de alta' : 'Cambios guardados',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nueva = _r == null;
    return AlertDialog(
      title: Text(nueva ? 'Nueva refacción' : 'Editar refacción'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _codigo,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Número de parte o clave *'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _desc,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Descripción *', hintText: 'Ej. Filtro de aceite motor Cummins'),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: categoriasRefaccion.contains(_categoria) ? _categoria : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Categoría'),
                  items: [for (final c in categoriasRefaccion) DropdownMenuItem(value: c, child: Text(c))],
                  onChanged: (v) => setState(() => _categoria = v),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _um,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Se cuenta por'),
                  items: [for (final e in unidadesMedida.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => setState(() => _um = v ?? 'pieza'),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'tractocamion', label: Text('Tracto')),
                ButtonSegment(value: 'caja', label: Text('Caja')),
                ButtonSegment(value: 'ambos', label: Text('Ambos')),
              ],
              selected: {_aplica},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _aplica = s.first),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(controller: _marca, decoration: const InputDecoration(labelText: 'Marca'))),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                    controller: _ubic, decoration: const InputDecoration(labelText: 'Ubicación', hintText: 'Ej. Anaquel 2')),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _min,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Mínimo', helperText: 'Avisa al llegar aquí'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _max,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Máximo', helperText: 'Hasta dónde surtir'),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            FutureBuilder<List<Fila>>(
              future: _proveedores,
              builder: (context, snap) {
                final ps = snap.data ?? const <Fila>[];
                return DropdownButtonFormField<String?>(
                  initialValue: ps.any((p) => p['id'] == _proveedor) ? _proveedor : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Proveedor habitual'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('—')),
                    for (final p in ps) DropdownMenuItem<String?>(value: p['id'] as String, child: Text('${p['nombre']}')),
                  ],
                  onChanged: (v) => setState(() => _proveedor = v),
                );
              },
            ),
            if (nueva) ...[
              const SizedBox(height: 12),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('¿Ya hay en el almacén?', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _ini,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Cantidad que hay'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _costo,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Costo unitario', prefixText: r'$ ', helperText: 'Sin IVA'),
                  ),
                ),
              ]),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _notas,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Notas (equivalencias, modelos que usan esta pieza…)'),
            ),
            if (!nueva)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Activa'),
                subtitle: const Text('Dada de baja: ya no se compra ni se surte'),
                value: _activo,
                onChanged: (v) => setState(() => _activo = v),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}

class DialogoEntrada extends StatefulWidget {
  final Fila refaccion;
  const DialogoEntrada({super.key, required this.refaccion});

  @override
  State<DialogoEntrada> createState() => _DialogoEntradaState();
}

class _DialogoEntradaState extends State<DialogoEntrada> {
  Fila get _r => widget.refaccion;
  final _cant = TextEditingController();
  late final _costo = TextEditingController(
      text: _r['ultimo_costo'] == null ? '' : ((_r['ultimo_costo'] as num).toDouble()).toStringAsFixed(2));
  final _factura = TextEditingController();
  final _nota = TextEditingController();
  late String? _proveedor = _r['proveedor_id'] as String?;
  late final Future<List<Fila>> _proveedores = DatosTaller.proveedores().catchError((_) => <Fila>[]);
  bool _enviando = false;

  @override
  void dispose() {
    for (final c in [_cant, _costo, _factura, _nota]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.entradaRefaccion({
        'refaccion_id': _r['id'],
        'cantidad': _num(_cant.text),
        'costo_unitario': _num(_costo.text),
        'proveedor_id': _proveedor,
        'factura': _factura.text,
        'nota': _nota.text,
      }),
      exito: 'Entrada registrada',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _num(_cant.text);
    final u = _num(_costo.text);
    return AlertDialog(
      title: const Text('Entrada al almacén'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_r['codigo']} · ${_r['descripcion']}'),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _cant,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                      labelText: 'Cantidad *', suffixText: (unidadesMedida[_r['unidad_medida']] ?? '').toLowerCase()),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _costo,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Costo unitario *', prefixText: r'$ ', helperText: 'Sin IVA'),
                ),
              ),
            ]),
            if (c != null && u != null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('Total: ${pesos(c * u)}')),
            const SizedBox(height: 8),
            FutureBuilder<List<Fila>>(
              future: _proveedores,
              builder: (context, snap) {
                final ps = snap.data ?? const <Fila>[];
                return DropdownButtonFormField<String?>(
                  initialValue: ps.any((p) => p['id'] == _proveedor) ? _proveedor : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Proveedor'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('—')),
                    for (final p in ps) DropdownMenuItem<String?>(value: p['id'] as String, child: Text('${p['nombre']}')),
                  ],
                  onChanged: (v) => setState(() => _proveedor = v),
                );
              },
            ),
            const SizedBox(height: 8),
            TextField(controller: _factura, decoration: const InputDecoration(labelText: 'Factura o remisión')),
            const SizedBox(height: 8),
            TextField(controller: _nota, decoration: const InputDecoration(labelText: 'Nota (opcional)')),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando || c == null || u == null ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}

/// Salida del almacén. Desde la refacción se elige la OT; desde la OT se
/// elige la refacción.
class DialogoSalida extends StatefulWidget {
  final Fila? refaccion;
  final String? otId;
  final String? otTexto;
  const DialogoSalida({super.key, this.refaccion, this.otId, this.otTexto});

  @override
  State<DialogoSalida> createState() => _DialogoSalidaState();
}

class _DialogoSalidaState extends State<DialogoSalida> {
  late Fila? _r = widget.refaccion;
  late String? _ot = widget.otId;
  bool _sinOt = false;
  final _cant = TextEditingController();
  final _motivo = TextEditingController();
  late final Future<List<Fila>> _opciones =
      widget.refaccion == null ? DatosTaller.inventario() : DatosTaller.otsParaRefacciones();
  bool _enviando = false;

  @override
  void dispose() {
    _cant.dispose();
    _motivo.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.salidaRefaccion({
        'refaccion_id': _r!['id'],
        'cantidad': _num(_cant.text),
        if (!_sinOt) 'ot_id': _ot,
        if (_sinOt) 'motivo': _motivo.text,
      }),
      exito: 'Salida registrada',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _num(_cant.text);
    final r = _r;
    final hay = (r?['existencia'] as num?) ?? 0;
    final listo = r != null && c != null && c > 0 && c <= hay && (_sinOt ? _motivo.text.trim().isNotEmpty : _ot != null);
    return AlertDialog(
      title: Text(widget.otTexto == null ? 'Salida del almacén' : 'Refacción para la ${widget.otTexto}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: FutureBuilder<List<Fila>>(
            future: _opciones,
            builder: (context, snap) {
              final ops = snap.data ?? const <Fila>[];
              return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (widget.refaccion != null)
                  Text('${widget.refaccion!['codigo']} · ${widget.refaccion!['descripcion']}')
                else if (!snap.hasData)
                  const LinearProgressIndicator()
                else
                  Autocomplete<Fila>(
                    displayStringForOption: (o) => '${o['codigo']} · ${o['descripcion']}',
                    optionsBuilder: (v) {
                      final q = v.text.trim().toUpperCase();
                      return ops.where((o) =>
                          o['activo'] == true &&
                          ((o['existencia'] as num?) ?? 0) > 0 &&
                          (q.isEmpty || '${o['codigo']} ${o['descripcion']} ${o['marca'] ?? ''}'.toUpperCase().contains(q)));
                    },
                    onSelected: (o) => setState(() => _r = o),
                    fieldViewBuilder: (context, ctl, foco, alEnviar) => TextField(
                      controller: ctl,
                      focusNode: foco,
                      decoration: const InputDecoration(
                          labelText: 'Refacción *', hintText: 'Busca por clave o descripción', prefixIcon: Icon(Icons.search)),
                    ),
                  ),
                if (r != null) ...[
                  const SizedBox(height: 4),
                  Text('Hay ${cant(hay)} ${(unidadesMedida[r['unidad_medida']] ?? '').toLowerCase()} · '
                      '${pesos(r['costo_promedio'] as num?)} c/u'),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _cant,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Cantidad *',
                    errorText: c != null && r != null && c > hay ? 'Solo hay ${cant(hay)}' : null,
                    helperText: c != null && r != null && c <= hay
                        ? 'Importe: ${pesos(c * ((r['costo_promedio'] as num?) ?? 0))}'
                        : null,
                  ),
                ),
                if (widget.refaccion != null) ...[
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Sin OT (uso general del taller)'),
                    value: _sinOt,
                    onChanged: (v) => setState(() => _sinOt = v),
                  ),
                  if (_sinOt)
                    TextField(
                      controller: _motivo,
                      onChanged: (_) => setState(() {}),
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: '¿Para qué se usa? *'),
                    )
                  else if (!snap.hasData)
                    const LinearProgressIndicator()
                  else
                    DropdownButtonFormField<String>(
                      initialValue: ops.any((o) => o['id'] == _ot) ? _ot : null,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'OT *'),
                      items: [
                        for (final o in ops)
                          DropdownMenuItem(
                            value: o['id'] as String,
                            child: Text('${o['folio_texto']} · ${o['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${o['unidad_numero']}',
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => setState(() => _ot = v),
                    ),
                ],
              ]);
            },
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando || !listo ? null : _guardar, child: const Text('Sacar')),
      ],
    );
  }
}

class DialogoAjuste extends StatefulWidget {
  final Fila refaccion;
  const DialogoAjuste({super.key, required this.refaccion});

  @override
  State<DialogoAjuste> createState() => _DialogoAjusteState();
}

class _DialogoAjusteState extends State<DialogoAjuste> {
  final _contado = TextEditingController();
  final _motivo = TextEditingController();
  bool _enviando = false;

  @override
  void dispose() {
    _contado.dispose();
    _motivo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.refaccion;
    final sistema = (r['existencia'] as num?) ?? 0;
    final c = _num(_contado.text);
    final dif = c == null ? null : c - sistema;
    return AlertDialog(
      title: const Text('Ajuste por conteo'),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${r['codigo']} · ${r['descripcion']}'),
          const SizedBox(height: 4),
          Text('El sistema dice: ${cant(sistema)}'),
          const SizedBox(height: 12),
          TextField(
            controller: _contado,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: '¿Cuántas contaste? *',
              helperText: dif == null || dif == 0
                  ? null
                  : '${dif > 0 ? 'Sobran' : 'Faltan'} ${cant(dif.abs())} (${pesos(dif.abs() * ((r['costo_promedio'] as num?) ?? 0))})',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _motivo,
            onChanged: (_) => setState(() {}),
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Motivo *', hintText: 'Ej. Conteo mensual, se usó sin registrar'),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          onPressed: _enviando || c == null || c < 0 || dif == 0 || _motivo.text.trim().isEmpty
              ? null
              : () async {
                  setState(() => _enviando = true);
                  final ok = await intentar(context, () => DatosTaller.ajustarRefaccion(r['id'] as String, c, _motivo.text),
                      exito: 'Existencia ajustada');
                  if (!context.mounted) return;
                  if (ok) {
                    Navigator.pop(context, true);
                  } else {
                    setState(() => _enviando = false);
                  }
                },
          child: const Text('Ajustar'),
        ),
      ],
    );
  }
}

// =====================================================================
// Refacciones de una OT (va en el detalle de la OT)
// =====================================================================
class RefaccionesOt extends StatefulWidget {
  final String otId;
  final String? otTexto;
  final String estado;
  final bool administra;
  final VoidCallback? alCambiar;

  /// Solo para pruebas.
  final Future<Fila> Function()? cargar;
  const RefaccionesOt(
      {super.key, required this.otId, this.otTexto, required this.estado, required this.administra, this.alCambiar, this.cargar});

  @override
  State<RefaccionesOt> createState() => _RefaccionesOtState();
}

class _RefaccionesOtState extends State<RefaccionesOt> {
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() => (widget.cargar ?? () => DatosTaller.refaccionesDeOt(widget.otId))();

  void _recargar() {
    setState(() {
      _datos = _cargar();
    });
    widget.alCambiar?.call();
  }

  bool get _admite => !const {'solicitud', 'rechazada', 'cancelada'}.contains(widget.estado);

  Future<void> _sacar() async {
    final ok = await showDialog<bool>(
        context: context, builder: (_) => DialogoSalida(otId: widget.otId, otTexto: widget.otTexto));
    if (ok == true) _recargar();
  }

  Future<void> _devolver(Fila l) async {
    final ctl = TextEditingController(text: cant(l['cantidad'] as num?).replaceAll(',', ''));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Devolver al almacén'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${l['codigo']} · ${l['descripcion']}'),
          Text('Se dieron ${cant(l['cantidad'] as num?)}'),
          const SizedBox(height: 8),
          TextField(
            controller: ctl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Cantidad que regresa'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Devolver')),
        ],
      ),
    );
    final c = _num(ctl.text);
    Future.delayed(const Duration(seconds: 1), ctl.dispose);
    if (ok != true || !mounted) return;
    if (await intentar(
        context,
        () => DatosTaller.devolverRefaccion({'refaccion_id': l['refaccion_id'], 'ot_id': widget.otId, 'cantidad': c}),
        exito: 'Devuelto al almacén')) {
      _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: FutureBuilder<Fila>(
          future: _datos,
          builder: (context, snap) {
            final d = snap.data;
            final lineas = d == null ? const <Fila>[] : [for (final m in d['lineas'] as List) Map<String, dynamic>.from(m as Map)];
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const SizedBox(width: 8),
                Expanded(child: Text('Refacciones del almacén', style: tema.textTheme.titleMedium)),
                if (widget.administra && _admite)
                  TextButton.icon(onPressed: _sacar, icon: const Icon(Icons.add), label: const Text('Sacar')),
              ]),
              if (d == null && snap.hasError)
                const Padding(padding: EdgeInsets.all(12), child: Text('No se pudieron cargar las refacciones'))
              else if (d == null)
                const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
              else if (lineas.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Sin refacciones del almacén. Las compras para esta OT van en Facturas.'),
                )
              else ...[
                for (final l in lineas)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.settings_outlined),
                    title: Text('${l['descripcion']}'),
                    subtitle: Text('${l['codigo']} · ${cant(l['cantidad'] as num?)} '
                        '${(unidadesMedida[l['unidad_medida']] ?? '').toLowerCase()}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(pesos(l['importe'] as num?)),
                      if (widget.administra)
                        IconButton(
                          tooltip: 'Devolver al almacén',
                          icon: const Icon(Icons.undo),
                          onPressed: () => _devolver(l),
                        ),
                    ]),
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Row(children: [
                    const Expanded(child: Text('Total refacciones (sin IVA)')),
                    Text(pesos(d['total'] as num?), style: const TextStyle(fontWeight: FontWeight.bold)),
                  ]),
                ),
              ],
            ]);
          },
        ),
      ),
    );
  }
}

// =====================================================================
// Reportes del inventario
// =====================================================================
class ReporteInventarioScreen extends StatefulWidget {
  /// Solo para pruebas.
  final Future<Fila> Function(DateTime desde, DateTime hasta)? cargar;
  const ReporteInventarioScreen({super.key, this.cargar});

  @override
  State<ReporteInventarioScreen> createState() => _ReporteInventarioScreenState();
}

class _ReporteInventarioScreenState extends State<ReporteInventarioScreen> {
  DateTimeRange _rango = DateTimeRange(
    start: DateUtils.dateOnly(DateTime.now()).subtract(const Duration(days: 29)),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() => (widget.cargar ?? DatosTaller.reporteInventario)(_rango.start, _rango.end);

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _elegirRango() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _rango,
    );
    if (r != null) {
      _rango = r;
      _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reportes de inventario'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final d = snap.data!;
          List<Fila> l(String k) => [for (final m in (d[k] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
          Widget cifra(String t, String v, [Color? c]) => SizedBox(
                width: 165,
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(v, style: tema.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: c)),
                      ),
                      Text(t, style: tema.textTheme.bodySmall),
                    ]),
                  ),
                ),
              );
          Widget seccion(String titulo, List<Fila> filas, Widget Function(Fila) fila, String vacio) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 16),
                  Text(titulo, style: tema.textTheme.titleMedium),
                  Card(
                    child: Column(children: [
                      if (filas.isEmpty) ListTile(title: Text(vacio)),
                      for (final f in filas) fila(f),
                    ]),
                  ),
                ],
              );
          final agotadas = (d['agotadas'] as num?)?.toInt() ?? 0;
          final minimo = (d['en_minimo'] as num?)?.toInt() ?? 0;
          return Angosto(
            ancho: 900,
            child: ListView(padding: const EdgeInsets.all(12), children: [
              Text('Hoy', style: tema.textTheme.titleMedium),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                cifra('Valor del almacén', pesos(d['valor_almacen'] as num?)),
                cifra('Refacciones', '${d['refacciones']}'),
                cifra('Agotadas', '$agotadas', agotadas > 0 ? const Color(0xFFC62828) : null),
                cifra('En mínimo', '$minimo', minimo > 0 ? const Color(0xFFEF6C00) : null),
              ]),
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.date_range),
                  title: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                  trailing: const Icon(Icons.edit_calendar_outlined),
                  onTap: _elegirRango,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                cifra('Compras (entradas)', pesos(d['entradas'] as num?)),
                cifra('Consumo (salidas)', pesos(d['salidas'] as num?)),
                cifra('Ajustes', pesos(d['ajustes'] as num?),
                    ((d['ajustes'] as num?) ?? 0) < 0 ? const Color(0xFFC62828) : null),
              ]),
              seccion(
                'Por comprar',
                l('por_comprar'),
                (f) => ListTile(
                  dense: true,
                  title: Text('${f['descripcion']}'),
                  subtitle: Text([
                    '${f['codigo']}',
                    'hay ${cant(f['existencia'] as num?)} (mín. ${cant(f['minimo'] as num?)})',
                    if (f['proveedor'] != null) '${f['proveedor']}',
                  ].join(' · ')),
                  trailing: Text('Pedir ${cant(f['sugerido'] as num?)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                'Nada por comprar',
              ),
              seccion(
                'Consumo por unidad',
                l('por_unidad'),
                (f) => ListTile(
                  dense: true,
                  title: Text('${f['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${f['unidad']}'),
                  subtitle: Text('${f['ots']} OT'),
                  trailing: Text(pesos(f['importe'] as num?)),
                ),
                'Sin consumo en el periodo',
              ),
              seccion(
                'Las más usadas',
                l('mas_usadas'),
                (f) => ListTile(
                  dense: true,
                  title: Text('${f['descripcion']}'),
                  subtitle: Text('${f['codigo']} · ${cant(f['cantidad'] as num?)} '
                      '${(unidadesMedida[f['unidad_medida']] ?? '').toLowerCase()}'),
                  trailing: Text(pesos(f['importe'] as num?)),
                ),
                'Sin consumo en el periodo',
              ),
              seccion(
                'Sin movimiento en 90 días',
                l('sin_movimiento'),
                (f) => ListTile(
                  dense: true,
                  title: Text('${f['descripcion']}'),
                  subtitle: Text('${f['codigo']} · hay ${cant(f['existencia'] as num?)}'
                      '${f['ultima_salida'] == null ? ' · nunca ha salido' : ' · última salida ${fechaCorta(f['ultima_salida'] as String?)}'}'),
                  trailing: Text(pesos(f['valor'] as num?)),
                ),
                'Todo se ha movido',
              ),
            ]),
          );
        },
      ),
    );
  }
}
