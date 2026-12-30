import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaIso, fechaCorta;
import 'datos_ops.dart';

/// Columnas de los indicadores por cliente (pantalla y Excel).
final columnasIndicadores = <(String, Object? Function(Fila))>[
  ('Cliente', (f) => f['cliente']),
  ('Servicios', (f) => f['servicios']),
  ('Entregados', (f) => f['entregados']),
  ('Cancelados', (f) => f['cancelados']),
  ('Con cita', (f) => f['con_cita']),
  ('A tiempo', (f) => f['a_tiempo']),
  ('% a tiempo', (f) => pctATiempo(f)),
  ('Rojos', (f) => f['rojos']),
  ('Imprevistos', (f) => f['imprevistos']),
  ('Espera prom. (h)', (f) => f['espera_horas']),
  ('Sin POD', (f) => f['sin_pod']),
  ('Por cerrar', (f) => f['por_cerrar']),
  ('Listos p/facturar', (f) => f['listos']),
  ('Facturados', (f) => f['facturados']),
  ('Importe USD', (f) => f['importe_usd']),
  ('Importe MXN', (f) => f['importe_mxn']),
  ('Llamadas', (f) => f['llamadas']),
  ('Reclamos', (f) => f['reclamos']),
];

num? pctATiempo(Fila f) {
  final c = (f['con_cita'] as num?) ?? 0;
  return c == 0 ? null : (((f['a_tiempo'] as num? ?? 0) * 1000 / c).round() / 10);
}

/// Indicadores por cliente: servicios, puntualidad contra cita, incidencias,
/// cierre y facturación, con Excel para la junta con el cliente.
class IndicadoresClientesScreen extends StatefulWidget {
  final FuenteOps fuente;
  const IndicadoresClientesScreen({super.key, this.fuente = const FuenteOps()});

  @override
  State<IndicadoresClientesScreen> createState() => _IndicadoresClientesScreenState();
}

class _IndicadoresClientesScreenState extends State<IndicadoresClientesScreen> {
  late DateTimeRange _rango = () {
    final h = DateTime.now();
    final hoy = DateTime(h.year, h.month, h.day);
    return DateTimeRange(start: DateTime(h.year, h.month, 1), end: hoy);
  }();
  late Future<List<Fila>> _datos = _cargar();

  Future<List<Fila>> _cargar() => widget.fuente.indicadoresClientes(_rango.start, _rango.end);

  void _recargar() {
    setState(() {
      _datos = _cargar();
    });
  }

  Future<void> _elegirRango() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2025),
      lastDate: DateTime.now().add(const Duration(days: 60)),
      initialDateRange: _rango,
    );
    if (r != null) {
      _rango = r;
      _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Indicadores por cliente'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          final datos = snap.data;
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _elegirRango,
                    icon: const Icon(Icons.date_range),
                    label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                  ),
                ),
                const SizedBox(width: 8),
                if (puedeDescargar)
                  OutlinedButton.icon(
                    onPressed: datos == null || datos.isEmpty ? null : () => _excel(datos),
                    icon: const Icon(Icons.download),
                    label: const Text('Excel'),
                  ),
              ]),
              const SizedBox(height: 8),
              if (datos == null) SizedBox(height: 300, child: EstadoCarga(snap: snap, reintentar: _recargar)),
              if (datos != null && datos.isEmpty)
                const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Sin servicios con cliente en el periodo'))),
              for (final f in datos ?? const <Fila>[]) _Tarjeta(f: f),
            ]),
          );
        },
      ),
    );
  }

  void _excel(List<Fila> datos) {
    final libro = xls.Excel.createExcel();
    final h = libro['Indicadores'];
    final enc = xls.CellStyle(
      bold: true,
      backgroundColorHex: xls.ExcelColor.fromHexString('FF1F3864'),
      fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
    );
    h.appendRow([for (final c in columnasIndicadores) xls.TextCellValue(c.$1)]);
    for (var i = 0; i < columnasIndicadores.length; i++) {
      h.cell(xls.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).cellStyle = enc;
      h.setColumnWidth(i, i == 0 ? 28 : 13);
    }
    for (final f in datos) {
      h.appendRow([
        for (final c in columnasIndicadores)
          switch (c.$2(f)) {
            final num n => xls.DoubleCellValue(n.toDouble()),
            final v => xls.TextCellValue(v == null ? '' : '$v'),
          }
      ]);
    }
    // Servicios por semana
    final s = libro['Por semana'];
    s.appendRow([xls.TextCellValue('Cliente'), xls.TextCellValue('Semana (año-sem)'), xls.TextCellValue('Servicios')]);
    for (final f in datos) {
      final semanas = Map<String, dynamic>.from(f['semanas'] as Map? ?? const {});
      for (final w in semanas.keys.toList()..sort()) {
        s.appendRow([xls.TextCellValue('${f['cliente']}'), xls.TextCellValue(w),
          xls.DoubleCellValue((semanas[w] as num? ?? 0).toDouble())]);
      }
    }
    if (libro.tables.containsKey('Sheet1')) libro.delete('Sheet1');
    libro.setDefaultSheet('Indicadores');
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Indicadores_clientes_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }
}

class _Tarjeta extends StatelessWidget {
  final Fila f;
  const _Tarjeta({required this.f});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final pct = pctATiempo(f);
    final color = pct == null ? tema.colorScheme.outline : (pct >= 95 ? const Color(0xFF2E7D32) : (pct >= 85 ? const Color(0xFFEF6C00) : const Color(0xFFC62828)));
    Widget dato(String t, Object? v, {Color? c}) => SizedBox(
          width: 104,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${v ?? 0}', style: tema.textTheme.titleMedium?.copyWith(color: c)),
            Text(t, style: tema.textTheme.bodySmall),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${f['cliente']}', style: tema.textTheme.titleMedium)),
            if (pct != null) Etiqueta('$pct% a tiempo', color),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            dato('Servicios', f['servicios']),
            dato('Entregados', f['entregados']),
            dato('Rojos', f['rojos'], c: (f['rojos'] as num? ?? 0) > 0 ? const Color(0xFFC62828) : null),
            dato('Imprevistos', f['imprevistos']),
            dato('Espera prom. h', f['espera_horas']),
            dato('Sin POD', f['sin_pod'], c: (f['sin_pod'] as num? ?? 0) > 0 ? const Color(0xFF6A1B9A) : null),
            dato('Por facturar', (f['por_cerrar'] as num? ?? 0) + (f['listos'] as num? ?? 0)),
            dato('Facturados', f['facturados']),
            if ((f['importe_usd'] as num? ?? 0) > 0) dato('USD', dinero(f['importe_usd'])),
            if ((f['importe_mxn'] as num? ?? 0) > 0) dato('MXN', dinero(f['importe_mxn'])),
            dato('Reclamos', f['reclamos'], c: (f['reclamos'] as num? ?? 0) > 0 ? const Color(0xFFC62828) : null),
          ]),
        ]),
      ),
    );
  }
}
