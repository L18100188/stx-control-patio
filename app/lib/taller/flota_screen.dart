import 'package:excel/excel.dart' as xls;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/descarga.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart';
import 'ot_comun.dart';
import 'unidades_screen.dart';

/// Todas las unidades registradas: a quién están asignadas y si están en
/// taller, en taller externo o libres (fuera de taller).
class FlotaScreen extends StatefulWidget {
  final PermisosOt permisos;

  /// Filtro inicial: todas, taller, externo, libre o sin_operador.
  final String filtro;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<List<Fila>> Function()? cargar;
  const FlotaScreen({super.key, required this.permisos, this.filtro = 'todas', this.cargar});

  @override
  State<FlotaScreen> createState() => _FlotaScreenState();
}

const _estados = <String, (String, Color, IconData)>{
  'taller': ('En taller', Color(0xFFEF6C00), Icons.build_outlined),
  'externo': ('Taller externo', Color(0xFF6D4C41), Icons.storefront_outlined),
  'libre': ('Libre', Color(0xFF2E7D32), Icons.check_circle_outline),
};

class _FlotaScreenState extends State<FlotaScreen> {
  late Future<List<Fila>> _datos = _cargar();

  Future<List<Fila>> _cargar() => (widget.cargar ?? DatosTaller.flotaTaller)();
  late String _filtro = widget.filtro;
  String _tipo = 'todas';
  String _buscar = '';

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  Future<void> _abrir(Fila u) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ExpedienteScreen(
            id: u['id'] as String, puedeEditar: widget.permisos.administra, autoriza: widget.permisos.autoriza),
      ),
    );
    if (mounted) _recargar();
  }

  bool _pasa(Fila u, String filtro) => switch (filtro) {
        'todas' => true,
        'sin_operador' => u['tipo'] == 'tractocamion' && u['operador'] == null,
        'docs' => ((u['documentos_pendientes'] as num?) ?? 0) > 0,
        'preventivo' => ((u['servicios_vencidos'] as num?) ?? 0) > 0,
        _ => u['estado'] == filtro,
      };

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Flota';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    final cols = <(String, Object? Function(Fila))>[
      ('Tipo', (u) => u['tipo'] == 'caja' ? 'Caja' : 'Tracto'),
      ('Número', (u) => u['numero']),
      ('Línea', (u) => u['linea']),
      ('Placas', (u) => u['placas']),
      ('Marca / modelo', (u) => [u['marca'], u['modelo'], u['anio']].where((x) => x != null).join(' ')),
      ('Operador', (u) => u['operador']),
      ('Asignado desde', (u) => fechaCorta(u['operador_desde'] as String?)),
      ('Estado', (u) => _estados[u['estado']]?.$1),
      ('OT', (u) => u['ot_folio']),
      ('Estado OT', (u) => u['ot_folio'] == null ? null : estadoOt(u['ot_estado'] as String?).$1),
      ('Taller externo', (u) => u['proveedor']),
      ('Días en taller', (u) => u['estado'] == 'libre' ? null : u['dias_en_taller']),
      ('Ubicación', (u) => _ubicacion(u['ubicacion'] as String?)),
      ('Km', (u) => u['km_actual']),
      ('Docs. pendientes', (u) => u['documentos_pendientes']),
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
      descargarArchivo('STX_Flota_${fechaIso(DateTime.now())}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Unidades y asignaciones'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final q = _buscar.trim().toUpperCase();
          final porTipo = snap.data!.where((u) => _tipo == 'todas' || u['tipo'] == _tipo).toList();
          final lista = porTipo.where((u) {
            if (!_pasa(u, _filtro)) return false;
            if (q.isEmpty) return true;
            return [u['numero'], u['placas'], u['operador'], u['linea'], u['ot_folio'], u['proveedor']]
                .any((x) => (x ?? '').toString().toUpperCase().contains(q));
          }).toList();
          int cuenta(String f) => porTipo.where((u) => _pasa(u, f)).length;
          final tractos = snap.data!.where((u) => u['tipo'] == 'tractocamion').length;
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: Angosto(
              ancho: 1000,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  Row(children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Número, placas, operador, OT o taller externo',
                        ),
                        onChanged: (v) => setState(() => _buscar = v),
                      ),
                    ),
                    if (kIsWeb) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                          onPressed: () => _excel(lista), icon: const Icon(Icons.download), label: const Text('Excel')),
                    ],
                  ]),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'todas', label: Text('Todas (${snap.data!.length})')),
                      ButtonSegment(value: 'tractocamion', label: Text('Tractos ($tractos)')),
                      ButtonSegment(value: 'caja', label: Text('Cajas (${snap.data!.length - tractos})')),
                    ],
                    selected: {_tipo},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => _tipo = s.first),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final (k, t) in [
                      ('todas', 'Todas'),
                      ('taller', 'En taller'),
                      ('externo', 'Taller externo'),
                      ('libre', 'Libres'),
                      ('sin_operador', 'Tractos sin operador'),
                      ('docs', 'Con documentos pendientes'),
                      ('preventivo', 'Con servicio vencido'),
                    ])
                      ChoiceChip(
                        label: Text('$t (${cuenta(k)})'),
                        selected: _filtro == k,
                        onSelected: (_) => setState(() => _filtro = k),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  if (lista.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('Ninguna unidad coincide.', textAlign: TextAlign.center),
                    ),
                  for (final u in lista) _TarjetaFlota(u: u, alTocar: () => _abrir(u)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

String _ubicacion(String? u) => switch (u) {
      'patio' => 'En patio',
      'taller' => 'En patio (taller)',
      'fuera' => 'Fuera',
      _ => 'Sin registro en caseta',
    };

class _TarjetaFlota extends StatelessWidget {
  final Fila u;
  final VoidCallback alTocar;
  const _TarjetaFlota({required this.u, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final (estado, color, icono) = _estados[u['estado']] ?? ('—', Colors.grey, Icons.help_outline);
    final tipo = u['tipo'] as String?;
    final caja = tipo == 'caja';
    final operador = u['operador'] as String?;
    final enTaller = u['estado'] != 'libre';
    final detalle = [
      if (u['linea'] != null) '${u['linea']}',
      if (u['placas'] != null) 'Placas ${u['placas']}',
      _ubicacion(u['ubicacion'] as String?),
    ].join(' · ');
    final otTexto = u['ot_folio'] == null
        ? null
        : [
            '${u['ot_folio']} · ${estadoOt(u['ot_estado'] as String?).$1}',
            if (u['proveedor'] != null) '${u['proveedor']}',
            if (enTaller) '${u['dias_en_taller']} d',
            if (u['ot_estado'] == 'solicitud') 'sin aceptar',
          ].join(' · ');
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: alTocar,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
              backgroundColor: colorUnidad(tipo).withValues(alpha: 0.12),
              child: Icon(iconoUnidad(tipo), color: colorUnidad(tipo)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${caja ? 'Caja' : 'Tracto'} ${u['numero']}', style: tema.textTheme.titleMedium),
                Text(detalle, style: tema.textTheme.bodySmall),
                const SizedBox(height: 4),
                Row(children: [
                  Icon(operador == null ? Icons.person_off_outlined : Icons.person_outline,
                      size: 16, color: operador == null && !caja ? const Color(0xFFC62828) : null),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      operador ?? (caja ? 'Sin operador (caja)' : 'Sin operador asignado'),
                      style: TextStyle(
                          color: operador == null && !caja ? const Color(0xFFC62828) : null,
                          fontWeight: operador == null ? null : FontWeight.w600),
                    ),
                  ),
                ]),
                if (otTexto != null) ...[
                  const SizedBox(height: 2),
                  Text(otTexto, style: tema.textTheme.bodySmall?.copyWith(color: color)),
                ],
                if (u['retenida'] == true ||
                    ((u['documentos_pendientes'] as num?) ?? 0) > 0 ||
                    ((u['servicios_vencidos'] as num?) ?? 0) > 0) ...[
                  const SizedBox(height: 4),
                  Wrap(spacing: 4, children: [
                    if (u['retenida'] == true)
                      const Etiqueta('Retenida por diésel', Color(0xFFC62828), icono: Icons.lock_outline),
                    if (((u['servicios_vencidos'] as num?) ?? 0) > 0)
                      Etiqueta('${u['servicios_vencidos']} servicio vencido', const Color(0xFFAD1457),
                          icono: Icons.event_repeat),
                    if (((u['documentos_pendientes'] as num?) ?? 0) > 0)
                      Etiqueta('${u['documentos_pendientes']} doc. pendientes',
                          const Color(0xFFF9A825), icono: Icons.description_outlined),
                  ]),
                ],
              ]),
            ),
            const SizedBox(width: 8),
            Column(children: [
              Icon(icono, color: color),
              Text(estado, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          ]),
        ),
      ),
    );
  }
}
