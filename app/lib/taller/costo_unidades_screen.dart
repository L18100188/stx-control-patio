import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'inventario_screen.dart' show pesos;
import 'ot_comun.dart';

/// Periodos rápidos.
const _periodos = <String, String>{
  'mes': 'Este mes',
  'mes_pasado': 'Mes pasado',
  '3m': 'Últimos 3 meses',
  'anio': 'Este año',
};

(DateTime, DateTime) rangoPeriodo(String p, DateTime hoy) {
  final h = DateTime(hoy.year, hoy.month, hoy.day);
  return switch (p) {
    'mes_pasado' => (DateTime(h.year, h.month - 1, 1), DateTime(h.year, h.month, 0)),
    '3m' => (DateTime(h.year, h.month - 2, 1), h),
    'anio' => (DateTime(h.year, 1, 1), h),
    _ => (DateTime(h.year, h.month, 1), h),
  };
}

/// Costo variable por unidad (admin y directora): diésel del sistema +
/// mantenimiento de las OT terminadas en el periodo.
class CostoUnidadesScreen extends StatefulWidget {
  final Future<Fila> Function(DateTime desde, DateTime hasta)? cargar; // pruebas
  const CostoUnidadesScreen({super.key, this.cargar});

  @override
  State<CostoUnidadesScreen> createState() => _CostoUnidadesScreenState();
}

class _CostoUnidadesScreenState extends State<CostoUnidadesScreen> {
  String _periodo = 'mes';
  String _tipo = 'tractocamion';
  String _orden = 'costo_total';
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() {
    final (d, h) = rangoPeriodo(_periodo, DateTime.now());
    return (widget.cargar ?? DatosTaller.costoPorUnidad)(d, h);
  }

  void _cambiarPeriodo(String p) => setState(() {
        _periodo = p;
        _datos = _cargar();
      });

  void _excel(Fila d) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Costo por unidad';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    final cols = <(String, Object? Function(Fila))>[
      ('Tipo', (u) => u['tipo'] == 'caja' ? 'Caja' : 'Tracto'),
      ('Número', (u) => u['numero']),
      ('Operador', (u) => u['operador']),
      ('Km', (u) => u['km']),
      ('Litros', (u) => u['litros']),
      ('Km/L', (u) => u['rendimiento']),
      ('Diésel \$', (u) => u['costo_diesel']),
      ('OT terminadas', (u) => u['ots']),
      ('Correctivo \$', (u) => u['costo_correctivo']),
      ('Preventivo \$', (u) => u['costo_preventivo']),
      ('Mantenimiento \$', (u) => u['costo_mant']),
      ('Costo total \$', (u) => u['costo_total']),
      ('Costo por km \$', (u) => u['costo_km']),
      ('Cargas sin precio', (u) => u['cargas_sin_precio']),
    ];
    hoja.appendRow([xls.TextCellValue('Del ${d['desde']} al ${d['hasta']}')]);
    hoja.appendRow([for (final c in cols) xls.TextCellValue(c.$1)]);
    for (final f in [for (final u in d['unidades'] as List) Map<String, dynamic>.from(u as Map)]) {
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
      descargarArchivo('STX_Costo_por_unidad_${d['desde']}_${d['hasta']}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return FutureBuilder<Fila>(
      future: _datos,
      builder: (context, snap) {
        final d = snap.data;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Costo por unidad'),
            actions: [
              if (d != null)
                IconButton(tooltip: 'Descargar Excel', onPressed: () => _excel(d), icon: const Icon(Icons.download)),
            ],
          ),
          body: Angosto(
            ancho: 1000,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in _periodos.entries)
                  ChoiceChip(label: Text(e.value), selected: _periodo == e.key, onSelected: (_) => _cambiarPeriodo(e.key)),
              ]),
              const SizedBox(height: 8),
              if (d == null)
                Padding(padding: const EdgeInsets.only(top: 40), child: EstadoCarga(snap: snap, reintentar: () => _cambiarPeriodo(_periodo)))
              else
                ..._contenido(d, tema),
            ]),
          ),
        );
      },
    );
  }

  List<Widget> _contenido(Fila d, ThemeData tema) {
    final t = Map<String, dynamic>.from(d['totales'] as Map);
    final todas = [for (final u in d['unidades'] as List) Map<String, dynamic>.from(u as Map)];
    final lista = todas.where((u) => u['tipo'] == _tipo).toList()
      ..sort((a, b) {
        final x = (a[_orden] as num?) ?? -1;
        final y = (b[_orden] as num?) ?? -1;
        return y.compareTo(x);
      });
    final conCosto = lista.where((u) => ((u['costo_total'] as num?) ?? 0) > 0).toList();
    final maximo = conCosto.isEmpty ? 1.0 : (conCosto.first['costo_total'] as num).toDouble().clamp(1, double.infinity);
    final meses = [for (final m in d['meses'] as List) Map<String, dynamic>.from(m as Map)];
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Costo variable: ${pesos(t['costo_total'] as num?)}', style: tema.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('Diésel ${pesos(t['costo_diesel'] as num?)} · Mantenimiento ${pesos(t['costo_mant'] as num?)}'),
            Text('${miles(t['km'] as num?)} km · ${miles(t['litros'] as num?)} L'
                '${t['costo_km'] != null ? ' · ${pesos(t['costo_km'] as num?)} por km (tractos)' : ''}'),
            if (((t['cargas_sin_precio'] as num?) ?? 0) > 0) ...[
              const SizedBox(height: 6),
              Etiqueta('${t['cargas_sin_precio']} cargas sin precio de pipa: su diésel no suma',
                  const Color(0xFFEF6C00), icono: Icons.info_outline),
            ],
            const SizedBox(height: 6),
            Text('Diésel: litros cargados en el patio × precio de la pipa. Mantenimiento: costo final de las OT '
                'terminadas en el periodo. No incluye viajes, nómina ni gastos fijos.',
                style: tema.textTheme.bodySmall),
          ]),
        ),
      ),
      if (meses.length > 1)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Por mes', style: tema.textTheme.titleSmall),
              for (final m in meses)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${m['mes']}'),
                  subtitle: Text('Diésel ${pesos(m['costo_diesel'] as num?)} · Mant. ${pesos(m['costo_mant'] as num?)}'),
                  trailing: Text(pesos(m['costo_total'] as num?), style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
            ]),
          ),
        ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'tractocamion', label: Text('Tractos'), icon: Icon(Icons.local_shipping)),
            ButtonSegment(value: 'caja', label: Text('Cajas'), icon: Icon(Icons.rv_hookup)),
          ],
          selected: {_tipo},
          onSelectionChanged: (s) => setState(() {
            _tipo = s.first;
            if (_tipo == 'caja' && _orden != 'costo_mant') _orden = 'costo_total';
          }),
        ),
        DropdownButton<String>(
          value: _orden,
          items: [
            const DropdownMenuItem(value: 'costo_total', child: Text('Mayor costo')),
            if (_tipo == 'tractocamion') const DropdownMenuItem(value: 'costo_km', child: Text('Mayor costo por km')),
            const DropdownMenuItem(value: 'costo_mant', child: Text('Más mantenimiento')),
            if (_tipo == 'tractocamion') const DropdownMenuItem(value: 'km', child: Text('Más km')),
          ],
          onChanged: (v) => setState(() => _orden = v ?? 'costo_total'),
        ),
      ]),
      const SizedBox(height: 8),
      if (lista.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('Sin unidades.'))),
      for (final u in lista)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(iconoUnidad(u['tipo'] as String?), color: colorUnidad(u['tipo'] as String?), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${u['tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${u['numero']}'
                      '${u['operador'] != null ? ' · ${u['operador']}' : ''}',
                      style: tema.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
                ),
                Text(pesos(u['costo_total'] as num?), style: tema.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: (((u['costo_total'] as num?) ?? 0) / maximo).clamp(0, 1).toDouble(),
                minHeight: 6,
                borderRadius: BorderRadius.circular(3),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  if (u['tipo'] != 'caja') ...[
                    'Diésel ${pesos(u['costo_diesel'] as num?)}',
                    if (u['km'] != null) '${miles(u['km'] as num?)} km',
                    if (u['rendimiento'] != null) '${u['rendimiento']} km/L',
                    if (u['costo_km'] != null) '${pesos(u['costo_km'] as num?)}/km',
                  ],
                  'Mant. ${pesos(u['costo_mant'] as num?)} (${u['ots']} OT)',
                ].join(' · '),
                style: tema.textTheme.bodySmall,
              ),
            ]),
          ),
        ),
    ];
  }
}
