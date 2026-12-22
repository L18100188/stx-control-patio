import 'package:excel/excel.dart' as xls;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/descarga.dart';
import '../data/repositorio.dart' show mensajeDeError;
import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';

/// Facturas (o cotizaciones) de todas las OT en un periodo, con totales y Excel.
class GastosTallerScreen extends StatefulWidget {
  final PermisosOt permisos;
  const GastosTallerScreen({super.key, required this.permisos});

  @override
  State<GastosTallerScreen> createState() => _GastosTallerScreenState();
}

class _GastosTallerScreenState extends State<GastosTallerScreen> {
  String _tipo = 'factura';
  DateTimeRange _rango = DateTimeRange(
    start: DateTime(DateTime.now().year, DateTime.now().month),
    end: DateUtils.dateOnly(DateTime.now()),
  );
  String _buscar = '';
  late Future<List<Fila>> _datos = _cargar();

  Future<List<Fila>> _cargar() => DatosTaller.gastosTaller(fechaIso(_rango.start), fechaIso(_rango.end), _tipo);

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

  Future<void> _abrir(String ruta) async {
    try {
      await launchUrl(Uri.parse(await DatosTaller.urlArchivoOt(ruta)), mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    final nombre = _tipo == 'factura' ? 'Facturas' : 'Cotizaciones';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    final columnas = [
      'Fecha', 'OT', 'Unidad', 'Proveedor', 'RFC', 'Folio', 'Concepto', 'Tarea', 'Subtotal', 'IVA', 'Total', 'Moneda',
      'Total MXN', if (_tipo == 'factura') 'Folio fiscal (UUID)' else 'Elegida',
    ];
    hoja.appendRow([for (final c in columnas) xls.TextCellValue(c)]);
    xls.CellValue v(Object? x) =>
        x is num ? xls.DoubleCellValue(x.toDouble()) : xls.TextCellValue(x == null ? '' : '$x');
    for (final f in filas) {
      hoja.appendRow([
        v(f['fecha']), v(f['ot']), v(f['unidad']), v(f['proveedor']), v(f['rfc']), v(f['folio']), v(f['concepto']),
        v(f['tarea']), v(f['subtotal']), v(f['iva']), v(f['total']), v(f['moneda']), v(f['total_mxn']),
        if (_tipo == 'factura') v(f['uuid_cfdi']) else v(f['elegida'] == true ? 'Sí' : ''),
      ]);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Taller_${nombre}_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Facturas y gastos'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      body: Angosto(
        ancho: 900,
        child: FutureBuilder<List<Fila>>(
          future: _datos,
          builder: (context, snap) {
            final todas = snap.data ?? const <Fila>[];
            final q = _buscar.toLowerCase();
            final filas = todas
                .where((f) => q.isEmpty ||
                    [f['proveedor'], f['unidad'], f['ot'], f['folio'], f['concepto'], f['tarea']]
                        .any((x) => '${x ?? ''}'.toLowerCase().contains(q)))
                .toList();
            final total = filas.fold<num>(0, (s, f) => s + (f['total_mxn'] as num? ?? 0));
            final porProveedor = <String, num>{};
            for (final f in filas) {
              final p = '${f['proveedor'] ?? '—'}';
              porProveedor[p] = (porProveedor[p] ?? 0) + (f['total_mxn'] as num? ?? 0);
            }
            final top = porProveedor.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
            return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'factura', label: Text('Facturas'), icon: Icon(Icons.receipt_long_outlined)),
                    ButtonSegment(value: 'cotizacion', label: Text('Cotizaciones'), icon: Icon(Icons.request_quote_outlined)),
                  ],
                  selected: {_tipo},
                  onSelectionChanged: (v) {
                    _tipo = v.first;
                    _recargar();
                  },
                ),
                OutlinedButton.icon(
                  onPressed: _elegirRango,
                  icon: const Icon(Icons.date_range),
                  label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                ),
                if (kIsWeb && filas.isNotEmpty)
                  OutlinedButton.icon(
                      onPressed: () => _excel(filas), icon: const Icon(Icons.download), label: const Text('Excel')),
              ]),
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search), labelText: 'Buscar proveedor, unidad, OT, folio o concepto'),
                onChanged: (v) => setState(() => _buscar = v.trim()),
              ),
              const SizedBox(height: 8),
              if (snap.hasError || !snap.hasData)
                SizedBox(height: 200, child: EstadoCarga(snap: snap, reintentar: _recargar))
              else ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${filas.length} ${_tipo == 'factura' ? 'facturas' : 'cotizaciones'}',
                          style: tema.textTheme.bodySmall),
                      Text('\$${miles(total.round())} MXN',
                          style: tema.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                      if (top.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        for (final e in top.take(5))
                          Row(children: [
                            Expanded(child: Text(e.key, overflow: TextOverflow.ellipsis)),
                            Text('\$${miles(e.value.round())}'),
                          ]),
                      ],
                    ]),
                  ),
                ),
                if (filas.isEmpty)
                  const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin registros en el periodo'))),
                for (final f in filas)
                  Card(
                    child: ListTile(
                      leading: Icon(f['con_xml'] == true ? Icons.verified_outlined : Icons.receipt_outlined,
                          color: f['con_xml'] == true ? const Color(0xFF2E7D32) : null),
                      title: Text('${f['proveedor'] ?? '—'} · \$${miles((f['total_mxn'] as num? ?? 0).round())}'),
                      subtitle: Text([
                        '${f['ot']} · unidad ${f['unidad']}',
                        fechaCorta(f['fecha'] as String?),
                        if (f['folio'] != null) 'Folio ${f['folio']}',
                        if (f['concepto'] != null) '${f['concepto']}',
                        if (f['elegida'] == true) 'Elegida',
                      ].join(' · ')),
                      trailing: f['archivo'] != null
                          ? IconButton(
                              tooltip: 'Ver archivo',
                              icon: const Icon(Icons.open_in_new),
                              onPressed: () => _abrir(f['archivo'] as String))
                          : null,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                            builder: (_) => OtDetalleScreen(id: f['ot_id'] as String, permisos: widget.permisos)),
                      ),
                    ),
                  ),
              ],
            ]);
          },
        ),
      ),
    );
  }
}
