import 'package:excel/excel.dart' as xls;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'inventario_screen.dart';

num? _num(String t) => num.tryParse(t.replaceAll(',', '').replaceAll(r'$', '').trim());

String _um(Fila r) => (unidadesMedida[r['unidad_medida']] ?? '').toLowerCase();

/// Busca y elige una refacción del almacén.
Future<Fila?> elegirRefaccion(BuildContext context, List<Fila> refacciones,
    {bool soloConExistencia = false, Set<String> yaElegidas = const {}}) {
  return showModalBottomSheet<Fila>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _BuscadorRefaccion(
      refacciones: refacciones
          .where((r) => r['activo'] == true && (!soloConExistencia || ((r['existencia'] as num?) ?? 0) > 0))
          .toList(),
      yaElegidas: yaElegidas,
    ),
  );
}

class _BuscadorRefaccion extends StatefulWidget {
  final List<Fila> refacciones;
  final Set<String> yaElegidas;
  const _BuscadorRefaccion({required this.refacciones, required this.yaElegidas});

  @override
  State<_BuscadorRefaccion> createState() => _BuscadorRefaccionState();
}

class _BuscadorRefaccionState extends State<_BuscadorRefaccion> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toUpperCase();
    final lista = widget.refacciones
        .where((r) => q.isEmpty ||
            '${r['codigo']} ${r['descripcion']} ${r['marca'] ?? ''} ${r['categoria'] ?? ''} ${r['ubicacion'] ?? ''}'
                .toUpperCase()
                .contains(q))
        .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Clave, descripción, marca o ubicación'),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          if (widget.refacciones.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No hay refacciones. Dalas de alta en Existencias › Nueva refacción.', textAlign: TextAlign.center),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: lista.length,
              itemBuilder: (_, i) {
                final r = lista[i];
                final ya = widget.yaElegidas.contains(r['id']);
                return ListTile(
                  enabled: !ya,
                  title: Text('${r['descripcion']}'),
                  subtitle: Text([
                    '${r['codigo']}',
                    if (r['ubicacion'] != null) '📍 ${r['ubicacion']}',
                    if (ya) 'ya está en la lista',
                  ].join(' · ')),
                  trailing: Text('${cant(r['existencia'] as num?)} ${_um(r)}'),
                  onTap: () => Navigator.pop(context, r),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _Renglon {
  final Fila r;
  final cantidad = TextEditingController();
  final costo = TextEditingController();
  _Renglon(this.r, {num? costoInicial}) {
    if (costoInicial != null) costo.text = costoInicial.toDouble().toStringAsFixed(2);
  }
  void dispose() {
    cantidad.dispose();
    costo.dispose();
  }
}

// =====================================================================
// Compra: una factura con varias refacciones
// =====================================================================
class CompraScreen extends StatefulWidget {
  const CompraScreen({super.key});

  @override
  State<CompraScreen> createState() => _CompraScreenState();
}

class _CompraScreenState extends State<CompraScreen> {
  late final Future<List<Fila>> _refacciones = DatosTaller.inventario();
  late final Future<List<Fila>> _proveedores = DatosTaller.proveedores().catchError((_) => <Fila>[]);
  final _factura = TextEditingController();
  final _nota = TextEditingController();
  String? _proveedor;
  final List<_Renglon> _renglones = [];
  bool _enviando = false;

  @override
  void dispose() {
    _factura.dispose();
    _nota.dispose();
    for (final r in _renglones) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _agregar() async {
    final todas = await _refacciones;
    if (!mounted) return;
    final r = await elegirRefaccion(context, todas, yaElegidas: {for (final x in _renglones) x.r['id'] as String});
    if (r == null) return;
    setState(() => _renglones.add(_Renglon(r, costoInicial: r['ultimo_costo'] as num?)));
  }

  num get _total => _renglones.fold<num>(0, (a, x) => a + (_num(x.cantidad.text) ?? 0) * (_num(x.costo.text) ?? 0));

  bool get _listo =>
      _renglones.isNotEmpty &&
      _renglones.every((x) => (_num(x.cantidad.text) ?? 0) > 0 && (_num(x.costo.text) ?? -1) >= 0);

  Future<void> _guardar() async {
    setState(() => _enviando = true);
    String? folio;
    final ok = await intentar(context, () async {
      folio = await DatosTaller.entradaCompra({
        'proveedor_id': _proveedor,
        'factura': _factura.text,
        'nota': _nota.text,
        'lineas': [
          for (final x in _renglones)
            {'refaccion_id': x.r['id'], 'cantidad': _num(x.cantidad.text), 'costo_unitario': _num(x.costo.text)},
        ],
      });
    });
    if (!mounted) return;
    if (!ok) {
      setState(() => _enviando = false);
      return;
    }
    avisar(context, 'Entrada $folio registrada');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Entrada de compra')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(children: [
            Expanded(
              child: Text('Total ${pesos(_total)}',
                  style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            ),
            FilledButton.icon(
              onPressed: _enviando || !_listo ? null : _guardar,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Guardar entrada'),
            ),
          ]),
        ),
      ),
      body: Angosto(
        ancho: 860,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                FutureBuilder<List<Fila>>(
                  future: _proveedores,
                  builder: (context, snap) {
                    final ps = snap.data ?? const <Fila>[];
                    return DropdownButtonFormField<String?>(
                      initialValue: _proveedor,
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
                Row(children: [
                  Expanded(child: TextField(controller: _factura, decoration: const InputDecoration(labelText: 'Factura o remisión'))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _nota, decoration: const InputDecoration(labelText: 'Nota'))),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text('Refacciones (${_renglones.length})', style: tema.textTheme.titleMedium)),
            FilledButton.tonalIcon(onPressed: _agregar, icon: const Icon(Icons.add), label: const Text('Agregar')),
          ]),
          const SizedBox(height: 4),
          const Text('Costos sin IVA. El costo se llena con el último que se pagó.', style: TextStyle(fontSize: 12, color: Colors.grey)),
          if (_renglones.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('Agrega las refacciones de la factura.'))),
          for (final (i, x) in _renglones.indexed)
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text('${i + 1}. ${x.r['descripcion']}', style: tema.textTheme.titleSmall),
                    ),
                    IconButton(
                      tooltip: 'Quitar',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _renglones.removeAt(i).dispose()),
                    ),
                  ]),
                  Text('${x.r['codigo']} · hay ${cant(x.r['existencia'] as num?)} ${_um(x.r)}', style: tema.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Row(children: [
                      Expanded(
                        child: TextField(
                          controller: x.cantidad,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(labelText: 'Cantidad', suffixText: _um(x.r)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: x.costo,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(labelText: 'Costo c/u', prefixText: r'$ '),
                        ),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// Vale de salida: varias refacciones a una OT o de uso general
// =====================================================================
class ValeSalidaScreen extends StatefulWidget {
  final String? otId;
  final String? otTexto;
  const ValeSalidaScreen({super.key, this.otId, this.otTexto});

  @override
  State<ValeSalidaScreen> createState() => _ValeSalidaScreenState();
}

class _ValeSalidaScreenState extends State<ValeSalidaScreen> {
  late final Future<List<Fila>> _refacciones = DatosTaller.inventario();
  late final Future<List<Fila>> _ots = DatosTaller.otsParaRefacciones().catchError((_) => <Fila>[]);
  late final Future<List<Fila>> _personal = DatosTaller.personal().catchError((_) => <Fila>[]);
  late String? _ot = widget.otId;
  bool _sinOt = false;
  String? _recibe;
  final _motivo = TextEditingController();
  final List<_Renglon> _renglones = [];
  bool _enviando = false;

  @override
  void dispose() {
    _motivo.dispose();
    for (final r in _renglones) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _agregar() async {
    final todas = await _refacciones;
    if (!mounted) return;
    final r = await elegirRefaccion(context, todas,
        soloConExistencia: true, yaElegidas: {for (final x in _renglones) x.r['id'] as String});
    if (r == null) return;
    setState(() => _renglones.add(_Renglon(r)..cantidad.text = '1'));
  }

  bool _cabe(_Renglon x) {
    final c = _num(x.cantidad.text);
    return c != null && c > 0 && c <= ((x.r['existencia'] as num?) ?? 0);
  }

  num get _total =>
      _renglones.fold<num>(0, (a, x) => a + (_num(x.cantidad.text) ?? 0) * ((x.r['costo_promedio'] as num?) ?? 0));

  bool get _listo =>
      _renglones.isNotEmpty &&
      _renglones.every(_cabe) &&
      (_sinOt ? _motivo.text.trim().isNotEmpty : _ot != null);

  Future<void> _guardar() async {
    setState(() => _enviando = true);
    String? folio;
    final ok = await intentar(context, () async {
      folio = await DatosTaller.salidaVale({
        if (!_sinOt) 'ot_id': _ot,
        if (_sinOt) 'motivo': _motivo.text,
        'recibe': _recibe,
        'lineas': [
          for (final x in _renglones) {'refaccion_id': x.r['id'], 'cantidad': _num(x.cantidad.text)},
        ],
      });
    });
    if (!mounted) return;
    if (!ok) {
      setState(() => _enviando = false);
      return;
    }
    avisar(context, 'Vale $folio registrado');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.otTexto == null ? 'Vale de salida' : 'Vale para la ${widget.otTexto}')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(children: [
            Expanded(
              child: Text('Importe ${pesos(_total)}',
                  style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            ),
            FilledButton.icon(
              onPressed: _enviando || !_listo ? null : _guardar,
              icon: const Icon(Icons.outbox_outlined),
              label: const Text('Sacar del almacén'),
            ),
          ]),
        ),
      ),
      body: Angosto(
        ancho: 860,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                if (widget.otId == null) ...[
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
                      decoration: const InputDecoration(labelText: '¿Para qué se usa? *', hintText: 'Ej. Limpieza del taller'),
                    )
                  else
                    FutureBuilder<List<Fila>>(
                      future: _ots,
                      builder: (context, snap) {
                        final ops = snap.data ?? const <Fila>[];
                        return DropdownButtonFormField<String>(
                          initialValue: ops.any((o) => o['id'] == _ot) ? _ot : null,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'OT *',
                            helperText: snap.hasData && ops.isEmpty ? 'No hay OT abiertas' : null,
                          ),
                          items: [
                            for (final o in ops)
                              DropdownMenuItem(
                                value: o['id'] as String,
                                child: Text(
                                    '${o['folio_texto']} · ${o['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${o['unidad_numero']}',
                                    overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (v) => setState(() => _ot = v),
                        );
                      },
                    ),
                  const SizedBox(height: 8),
                ],
                FutureBuilder<List<Fila>>(
                  future: _personal,
                  builder: (context, snap) {
                    final ps = (snap.data ?? const <Fila>[]).where((p) => p['activo'] != false).toList();
                    return DropdownButtonFormField<String?>(
                      initialValue: _recibe,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Quién recibe', helperText: 'El mecánico que se lleva las piezas'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('—')),
                        for (final p in ps)
                          DropdownMenuItem<String?>(value: '${p['nombre']}', child: Text('${p['nombre']}')),
                      ],
                      onChanged: (v) => setState(() => _recibe = v),
                    );
                  },
                ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text('Refacciones (${_renglones.length})', style: tema.textTheme.titleMedium)),
            FilledButton.tonalIcon(onPressed: _agregar, icon: const Icon(Icons.add), label: const Text('Agregar')),
          ]),
          if (_renglones.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('Agrega lo que sale del almacén.'))),
          for (final (i, x) in _renglones.indexed)
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text('${i + 1}. ${x.r['descripcion']}', style: tema.textTheme.titleSmall)),
                    IconButton(
                      tooltip: 'Quitar',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _renglones.removeAt(i).dispose()),
                    ),
                  ]),
                  Text('${x.r['codigo']}${x.r['ubicacion'] == null ? '' : ' · 📍 ${x.r['ubicacion']}'}',
                      style: tema.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextField(
                      controller: x.cantidad,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'Cantidad',
                        suffixText: _um(x.r),
                        errorText: _num(x.cantidad.text) != null && !_cabe(x)
                            ? 'Solo hay ${cant(x.r['existencia'] as num?)}'
                            : null,
                        helperText: _cabe(x)
                            ? 'Hay ${cant(x.r['existencia'] as num?)} · '
                                '${pesos((_num(x.cantidad.text) ?? 0) * ((x.r['costo_promedio'] as num?) ?? 0))}'
                            : null,
                      ),
                    ),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// Conteo físico
// =====================================================================
class ConteoInventarioScreen extends StatefulWidget {
  /// Solo para pruebas.
  final Future<List<Fila>> Function()? cargar;
  const ConteoInventarioScreen({super.key, this.cargar});

  @override
  State<ConteoInventarioScreen> createState() => _ConteoInventarioScreenState();
}

class _ConteoInventarioScreenState extends State<ConteoInventarioScreen> {
  late final Future<List<Fila>> _datos = (widget.cargar ?? DatosTaller.inventario)();
  final Map<String, TextEditingController> _contado = {};
  String _ubicacion = 'todas';
  bool _soloPendientes = false;
  bool _enviando = false;

  @override
  void dispose() {
    for (final c in _contado.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String id) => _contado.putIfAbsent(id, TextEditingController.new);

  bool _viejo(Fila r) {
    final f = DateTime.tryParse('${r['ultimo_conteo'] ?? ''}');
    return f == null || DateTime.now().difference(f).inDays >= 30;
  }

  Future<void> _guardar(List<Fila> todas) async {
    final lineas = [
      for (final r in todas)
        if (_num(_contado[r['id']]?.text ?? '') != null) {'refaccion_id': r['id'], 'contado': _num(_contado[r['id']]!.text)},
    ];
    if (lineas.isEmpty) {
      avisar(context, 'Escribe lo que contaste en al menos una refacción');
      return;
    }
    final difs = todas.where((r) {
      final c = _num(_contado[r['id']]?.text ?? '');
      return c != null && c != r['existencia'];
    }).toList();
    final motivo = TextEditingController(text: 'Conteo físico');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Guardar el conteo?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${lineas.length} contadas · ${difs.length} con diferencia'),
          for (final r in difs.take(6))
            Text('• ${r['codigo']}: sistema ${cant(r['existencia'] as num?)}, contado ${cant(_num(_contado[r['id']]!.text))}',
                style: const TextStyle(fontSize: 13)),
          if (difs.length > 6) Text('… y ${difs.length - 6} más', style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          TextField(controller: motivo, decoration: const InputDecoration(labelText: 'Motivo')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Seguir contando')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Guardar')),
        ],
      ),
    );
    final m = motivo.text;
    Future.delayed(const Duration(seconds: 1), motivo.dispose);
    if (ok != true || !mounted) return;
    setState(() => _enviando = true);
    Fila? r;
    final hecho = await intentar(context, () async {
      r = await DatosTaller.conteoInventario({'motivo': m, 'lineas': lineas});
    });
    if (!mounted) return;
    if (!hecho) {
      setState(() => _enviando = false);
      return;
    }
    final v = (r?['valor_diferencia'] as num?) ?? 0;
    avisar(
        context,
        (r?['ajustadas'] as num? ?? 0) == 0
            ? 'Conteo guardado: todo cuadra'
            : 'Conteo ${r?['folio']}: ${r?['ajustadas']} ajustadas (${v < 0 ? 'faltante' : 'sobrante'} ${pesos(v.abs())})');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return FutureBuilder<List<Fila>>(
      future: _datos,
      builder: (context, snap) {
        final todas = (snap.data ?? const <Fila>[]).where((r) => r['activo'] == true).toList();
        final ubicaciones = {for (final r in todas) (r['ubicacion'] as String?) ?? 'Sin ubicación'}.toList()..sort();
        final lista = todas
            .where((r) => _ubicacion == 'todas' || ((r['ubicacion'] as String?) ?? 'Sin ubicación') == _ubicacion)
            .where((r) => !_soloPendientes || _viejo(r))
            .toList()
          ..sort((a, b) => '${a['ubicacion'] ?? 'zzz'} ${a['descripcion']}'.compareTo('${b['ubicacion'] ?? 'zzz'} ${b['descripcion']}'));
        final contadas = _contado.values.where((c) => _num(c.text) != null).length;
        return Scaffold(
          appBar: AppBar(title: const Text('Conteo físico')),
          bottomNavigationBar: snap.hasData
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Row(children: [
                      Expanded(child: Text('$contadas contadas')),
                      FilledButton.icon(
                        onPressed: _enviando ? null : () => _guardar(todas),
                        icon: const Icon(Icons.fact_check_outlined),
                        label: const Text('Guardar conteo'),
                      ),
                    ]),
                  ),
                )
              : null,
          body: !snap.hasData
              ? EstadoCarga(snap: snap, reintentar: () {})
              : Angosto(
                  ancho: 860,
                  child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
                    const Text('Cuenta lo que hay en el anaquel y escríbelo. Solo se ajusta lo que tenga diferencia; '
                        'lo que dejes vacío no cambia.'),
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      ChoiceChip(
                        label: const Text('Todas las ubicaciones'),
                        selected: _ubicacion == 'todas',
                        onSelected: (_) => setState(() => _ubicacion = 'todas'),
                      ),
                      for (final u in ubicaciones)
                        ChoiceChip(label: Text(u), selected: _ubicacion == u, onSelected: (_) => setState(() => _ubicacion = u)),
                    ]),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Solo las que no se cuentan hace 30 días'),
                      value: _soloPendientes,
                      onChanged: (v) => setState(() => _soloPendientes = v),
                    ),
                    if (lista.isEmpty) const Card(child: ListTile(title: Text('Nada que contar con este filtro'))),
                    for (final r in lista)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${r['descripcion']}', style: tema.textTheme.titleSmall),
                                Text(
                                  [
                                    '${r['codigo']}',
                                    if (r['ubicacion'] != null) '📍 ${r['ubicacion']}',
                                    'sistema: ${cant(r['existencia'] as num?)} ${_um(r)}',
                                  ].join(' · '),
                                  style: tema.textTheme.bodySmall,
                                ),
                                Builder(builder: (_) {
                                  final c = _num(_ctl(r['id'] as String).text);
                                  if (c == null || c == r['existencia']) return const SizedBox.shrink();
                                  final d = c - ((r['existencia'] as num?) ?? 0);
                                  return Text('${d > 0 ? 'Sobran' : 'Faltan'} ${cant(d.abs())}',
                                      style: TextStyle(
                                          color: d > 0 ? const Color(0xFF1565C0) : const Color(0xFFC62828),
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12));
                                }),
                              ]),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 96,
                              child: TextField(
                                controller: _ctl(r['id'] as String),
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                textAlign: TextAlign.center,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(labelText: 'Contado', isDense: true),
                              ),
                            ),
                          ]),
                        ),
                      ),
                  ]),
                ),
        );
      },
    );
  }
}

// =====================================================================
// Movimientos
// =====================================================================
const tiposMovimiento = <String, (String, IconData, Color)>{
  'entrada': ('Entrada', Icons.add_box_outlined, Color(0xFF2E7D32)),
  'salida': ('Salida', Icons.outbox_outlined, Color(0xFFC62828)),
  'devolucion': ('Devolución', Icons.undo, Color(0xFF1565C0)),
  'ajuste': ('Ajuste', Icons.fact_check_outlined, Color(0xFF6A1B9A)),
};

class MovimientosInventarioScreen extends StatefulWidget {
  /// Solo para pruebas.
  final Future<List<Fila>> Function(DateTime desde, DateTime hasta)? cargar;
  const MovimientosInventarioScreen({super.key, this.cargar});

  @override
  State<MovimientosInventarioScreen> createState() => _MovimientosInventarioScreenState();
}

class _MovimientosInventarioScreenState extends State<MovimientosInventarioScreen> {
  DateTimeRange _rango = DateTimeRange(
    start: DateUtils.dateOnly(DateTime.now()).subtract(const Duration(days: 29)),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  late Future<List<Fila>> _datos = _cargar();
  String _tipo = 'todos';
  String _buscar = '';

  Future<List<Fila>> _cargar() => (widget.cargar ?? DatosTaller.movimientosInventario)(_rango.start, _rango.end);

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

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Movimientos';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    final cols = <(String, Object? Function(Fila))>[
      ('Folio', (m) => m['folio']),
      ('Fecha', (m) => fechaCorta(m['fecha'] as String?)),
      ('Tipo', (m) => tiposMovimiento[m['tipo']]?.$1),
      ('Clave', (m) => m['codigo']),
      ('Descripción', (m) => m['descripcion']),
      ('Categoría', (m) => m['categoria']),
      ('Cantidad', (m) => m['cantidad']),
      ('Costo unitario', (m) => m['costo_unitario']),
      ('Importe', (m) => m['importe']),
      ('Existencia después', (m) => m['existencia_despues']),
      ('OT', (m) => m['ot']),
      ('Unidad', (m) => m['unidad']),
      ('Proveedor', (m) => m['proveedor']),
      ('Factura', (m) => m['factura']),
      ('Recibió', (m) => m['recibe']),
      ('Motivo', (m) => m['motivo']),
      ('Registró', (m) => m['registro']),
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
      descargarArchivo('STX_Movimientos_inventario_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return FutureBuilder<List<Fila>>(
      future: _datos,
      builder: (context, snap) {
        final todos = snap.data ?? const <Fila>[];
        final q = _buscar.trim().toUpperCase();
        final lista = todos.where((m) {
          if (_tipo != 'todos' && m['tipo'] != _tipo) return false;
          if (q.isEmpty) return true;
          return [m['folio'], m['codigo'], m['descripcion'], m['ot'], m['unidad'], m['proveedor'], m['factura'], m['recibe']]
              .any((x) => (x ?? '').toString().toUpperCase().contains(q));
        }).toList();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Movimientos'),
            actions: [
              if (kIsWeb && lista.isNotEmpty)
                IconButton(tooltip: 'Excel', onPressed: () => _excel(lista), icon: const Icon(Icons.download)),
              IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
            ],
          ),
          body: Angosto(
            ancho: 900,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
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
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Folio, refacción, OT, unidad o factura'),
                onChanged: (v) => setState(() => _buscar = v),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                ChoiceChip(label: Text('Todos (${todos.length})'), selected: _tipo == 'todos', onSelected: (_) => setState(() => _tipo = 'todos')),
                for (final e in tiposMovimiento.entries)
                  ChoiceChip(
                    label: Text('${e.value.$1} (${todos.where((m) => m['tipo'] == e.key).length})'),
                    selected: _tipo == e.key,
                    onSelected: (_) => setState(() => _tipo = e.key),
                  ),
              ]),
              const SizedBox(height: 8),
              if (!snap.hasData)
                EstadoCarga(snap: snap, reintentar: _recargar)
              else if (lista.isEmpty)
                const Card(child: ListTile(title: Text('Sin movimientos con este filtro')))
              else
                Card(
                  child: Column(children: [
                    for (final m in lista)
                      Builder(builder: (_) {
                        final (t, ic, col) = tiposMovimiento[m['tipo']] ?? ('${m['tipo']}', Icons.circle, Colors.grey);
                        final c = (m['cantidad'] as num?) ?? 0;
                        return ListTile(
                          dense: true,
                          leading: Icon(ic, color: col),
                          title: Text('${m['descripcion']}  ${c > 0 ? '+' : ''}${cant(c)}'),
                          subtitle: Text([
                            '${m['folio']} · $t',
                            fechaCorta(m['fecha'] as String?),
                            if (m['ot'] != null) '${m['ot']}${m['unidad'] != null ? ' (${m['unidad']})' : ''}',
                            if (m['proveedor'] != null) '${m['proveedor']}',
                            if (m['factura'] != null) 'Fact. ${m['factura']}',
                            if (m['recibe'] != null) 'Recibió ${m['recibe']}',
                            if (m['motivo'] != null) '${m['motivo']}',
                          ].join(' · ')),
                          trailing: Text(pesos(((m['importe'] as num?) ?? 0).abs()), style: tema.textTheme.bodySmall),
                        );
                      }),
                  ]),
                ),
            ]),
          ),
        );
      },
    );
  }
}

// =====================================================================
// Por comprar
// =====================================================================
class PorComprarScreen extends StatefulWidget {
  /// Solo para pruebas.
  final Future<List<Fila>> Function()? cargar;
  const PorComprarScreen({super.key, this.cargar});

  @override
  State<PorComprarScreen> createState() => _PorComprarScreenState();
}

class _PorComprarScreenState extends State<PorComprarScreen> {
  late Future<List<Fila>> _datos = _cargar();

  Future<List<Fila>> _cargar() => (widget.cargar ?? DatosTaller.inventario)();

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Por comprar';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    hoja.appendRow([
      for (final t in ['Proveedor', 'Clave', 'Descripción', 'Unidad', 'Hay', 'Mínimo', 'Máximo', 'Pedir', 'Último costo', 'Estimado'])
        xls.TextCellValue(t),
    ]);
    for (final r in filas) {
      final costo = (r['ultimo_costo'] as num?) ?? (r['costo_promedio'] as num?) ?? 0;
      hoja.appendRow([
        xls.TextCellValue('${r['proveedor'] ?? 'Sin proveedor'}'),
        xls.TextCellValue('${r['codigo']}'),
        xls.TextCellValue('${r['descripcion']}'),
        xls.TextCellValue(unidadesMedida[r['unidad_medida']] ?? ''),
        xls.DoubleCellValue(((r['existencia'] as num?) ?? 0).toDouble()),
        xls.DoubleCellValue(((r['minimo'] as num?) ?? 0).toDouble()),
        xls.TextCellValue(r['maximo'] == null ? '' : cant(r['maximo'] as num?)),
        xls.DoubleCellValue(((r['sugerido_comprar'] as num?) ?? 0).toDouble()),
        xls.DoubleCellValue(costo.toDouble()),
        xls.DoubleCellValue((((r['sugerido_comprar'] as num?) ?? 0) * costo).toDouble()),
      ]);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Por_comprar_${fechaIso(DateTime.now())}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return FutureBuilder<List<Fila>>(
      future: _datos,
      builder: (context, snap) {
        final lista = (snap.data ?? const <Fila>[])
            .where((r) => r['activo'] == true && ((r['minimo'] as num?) ?? 0) > 0 && r['existencia'] as num <= (r['minimo'] as num))
            .toList();
        final grupos = <String, List<Fila>>{};
        for (final r in lista) {
          grupos.putIfAbsent('${r['proveedor'] ?? 'Sin proveedor'}', () => []).add(r);
        }
        num estimado(List<Fila> fs) => fs.fold<num>(
            0, (a, r) => a + ((r['sugerido_comprar'] as num?) ?? 0) * ((r['ultimo_costo'] as num?) ?? (r['costo_promedio'] as num?) ?? 0));
        return Scaffold(
          appBar: AppBar(
            title: const Text('Por comprar'),
            actions: [
              if (kIsWeb && lista.isNotEmpty)
                IconButton(tooltip: 'Excel', onPressed: () => _excel(lista), icon: const Icon(Icons.download)),
              IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh)),
            ],
          ),
          body: !snap.hasData
              ? EstadoCarga(snap: snap, reintentar: _recargar)
              : Angosto(
                  ancho: 860,
                  child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.shopping_cart_outlined),
                        title: Text('${lista.length} refacciones por surtir'),
                        subtitle: Text('Estimado ${pesos(estimado(lista))} al último costo, para llegar al máximo'),
                      ),
                    ),
                    if (lista.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('Nada por comprar: todo está arriba del mínimo.', textAlign: TextAlign.center),
                      ),
                    for (final g in grupos.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                        child: Row(children: [
                          Expanded(child: Text(g.key, style: tema.textTheme.titleMedium)),
                          Text(pesos(estimado(g.value)), style: tema.textTheme.bodySmall),
                        ]),
                      ),
                      Card(
                        child: Column(children: [
                          for (final r in g.value)
                            ListTile(
                              dense: true,
                              leading: Icon(Icons.circle,
                                  size: 12,
                                  color: ((r['existencia'] as num?) ?? 0) == 0 ? const Color(0xFFC62828) : const Color(0xFFEF6C00)),
                              title: Text('${r['descripcion']}'),
                              subtitle: Text('${r['codigo']} · hay ${cant(r['existencia'] as num?)} · mín. ${cant(r['minimo'] as num?)}'
                                  '${r['maximo'] == null ? '' : ' · máx. ${cant(r['maximo'] as num?)}'}'),
                              trailing: Text('Pedir ${cant(r['sugerido_comprar'] as num?)} ${_um(r)}',
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                        ]),
                      ),
                    ],
                  ]),
                ),
        );
      },
    );
  }
}
