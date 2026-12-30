import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';

import '../data/descarga.dart';

import '../data/elegir_archivo.dart';
import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import 'datos_ops.dart';
import 'lista_pegada.dart' show normal;
import 'pegar_lista_screen.dart' show textoDeExcel;

/// Lee la tabla de tarifas de facturación (Excel o pegada): Cliente, Origen,
/// Edo. Origen, Destino, Edo. Destino, Carrier (flete) y Cruce.
/// Reconoce el encabezado; sin encabezado usa ese orden.
List<Fila> leerTarifas(String texto, {String moneda = 'USD'}) {
  final lineas = texto.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
  if (lineas.isEmpty) return const [];
  List<String> partir(String l) => l.contains('\t') ? l.split('\t') : l.split(RegExp(r'\s{2,}|;'));
  final enc = partir(lineas.first).map(normal).toList();
  int col(bool Function(String) f) => enc.indexWhere(f);
  var cCliente = col((h) => h.contains('CLIENTE') || h.contains('CUSTOMER'));
  var cEdoOrigen = col((h) => h.contains('EDO') && h.contains('ORIGEN'));
  var cOrigen = col((h) => h.contains('ORIGEN') && !h.contains('EDO'));
  var cEdoDestino = col((h) => h.contains('EDO') && h.contains('DESTINO'));
  var cDestino = col((h) => h.contains('DESTINO') && !h.contains('EDO'));
  var cFlete = col((h) => h.contains('CARRIER') || h.contains('FLETE') || h.contains('TARIFA'));
  var cCruce = col((h) => h.contains('CRUCE') || h.contains('CROSS'));
  var cMoneda = col((h) => h.contains('MONEDA') || h.contains('CURRENCY'));
  final conEncabezado = cCliente >= 0 && cOrigen >= 0 && cDestino >= 0;
  if (!conEncabezado) {
    (cCliente, cOrigen, cEdoOrigen, cDestino, cEdoDestino, cFlete, cCruce, cMoneda) = (0, 1, 2, 3, 4, 5, 6, 7);
  }
  String celda(List<String> f, int i) => i < 0 || i >= f.length ? '' : f[i].trim();
  return [
    for (final l in lineas.skip(conEncabezado ? 1 : 0))
      if (celda(partir(l), cCliente).isNotEmpty)
        {
          'cliente': celda(partir(l), cCliente),
          'origen': celda(partir(l), cOrigen),
          'edo_origen': celda(partir(l), cEdoOrigen),
          'destino': celda(partir(l), cDestino),
          'edo_destino': celda(partir(l), cEdoDestino),
          'flete': leerDinero(celda(partir(l), cFlete)),
          'cruce': leerDinero(celda(partir(l), cCruce)),
          'moneda': switch (normal(celda(partir(l), cMoneda))) {
            final m when m.contains('MXN') || m.contains('PESO') => 'MXN',
            final m when m.contains('USD') || m.contains('DLL') || m.contains('DOLAR') => 'USD',
            _ => moneda,
          },
        }
  ];
}

/// Columnas del formato de tarifas (el mismo orden que lee [leerTarifas]).
const columnasFormatoTarifas = ['Cliente', 'Origen', 'Edo. Origen', 'Destino', 'Edo. Destino', 'Carrier', 'Cruce', 'Moneda'];

/// Formato de Excel para llenar las tarifas: hoja "Tarifas" con los
/// encabezados e "Instrucciones" con un ejemplo.
List<int>? formatoTarifas() {
  final libro = xls.Excel.createExcel();
  libro.rename('Sheet1', 'Tarifas');
  final h = libro['Tarifas'];
  final enc = xls.CellStyle(
    bold: true,
    backgroundColorHex: xls.ExcelColor.fromHexString('FF1F3864'),
    fontColorHex: xls.ExcelColor.fromHexString('FFFFFFFF'),
  );
  h.appendRow([for (final c in columnasFormatoTarifas) xls.TextCellValue(c)]);
  for (var i = 0; i < columnasFormatoTarifas.length; i++) {
    h.cell(xls.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: 0)).cellStyle = enc;
    h.setColumnWidth(i, i == 0 ? 30 : (i == 7 ? 10 : 18));
  }
  final ins = libro['Instrucciones'];
  for (final r in [
    ['Cómo llenar la hoja "Tarifas"'],
    ['Un renglón por ruta de cada cliente. No cambies los encabezados ni el orden de las columnas.'],
    ['Cliente: como se escribe en los servicios. Si no está en el catálogo, el sistema lo crea.'],
    ['Origen y Destino: nombre del lugar (igual que en Lugares, para que el precio se sugiera solo).'],
    ['Edo. Origen / Edo. Destino: estado (opcional).'],
    ['Carrier: importe del flete. Cruce: importe del cruce (vacío si no cruza). Solo números, sin texto.'],
    ['Moneda: USD o MXN (vacío = la que elijas al importar).'],
    ['Si la ruta ya existe (mismo cliente, origen y destino) se actualiza el precio.'],
    [''],
    ['Ejemplo (no lo copies a la hoja Tarifas):'],
    columnasFormatoTarifas,
    ['CLIENTE EJEMPLO', 'BODEGA EJEMPLO', 'NUEVO LEON', 'STX', 'TAMAULIPAS', '850', '120', 'USD'],
  ]) {
    ins.appendRow([for (final c in r) xls.TextCellValue(c)]);
  }
  ins.setColumnWidth(0, 30);
  libro.setDefaultSheet('Tarifas');
  return libro.encode();
}

/// Tarifas de todos los clientes, con búsqueda e importación del Excel de facturación.
class TarifasScreen extends StatefulWidget {
  final FuenteOps fuente;
  const TarifasScreen({super.key, this.fuente = const FuenteOps()});

  @override
  State<TarifasScreen> createState() => _TarifasScreenState();
}

class _TarifasScreenState extends State<TarifasScreen> {
  late Future<List<Fila>> _datos = widget.fuente.tarifas();
  String _q = '';

  void _recargar() {
    setState(() {
      _datos = widget.fuente.tarifas();
    });
  }

  void _descargarFormato() {
    if (!puedeDescargar) {
      avisar(context, 'Descarga el formato desde el panel web (PC) y súbelo lleno desde ahí');
      return;
    }
    final bytes = formatoTarifas();
    if (bytes != null) {
      descargarArchivo('Formato_tarifas_STX.xlsx', bytes, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  Future<void> _importar() async {
    final a = await elegirArchivo(const ['xlsx', 'xls', 'csv', 'txt']);
    if (a == null || !mounted) return;
    String texto;
    try {
      final n = a.nombre.toLowerCase();
      texto = n.endsWith('.xlsx') || n.endsWith('.xls') ? textoDeExcel(a.bytes) : String.fromCharCodes(a.bytes);
    } catch (e) {
      avisar(context, 'No se pudo leer el archivo. Descarga el formato (menú de Excel), llénalo y súbelo.');
      return;
    }
    var moneda = 'USD';
    var filas = leerTarifas(texto, moneda: moneda);
    if (filas.isEmpty) {
      avisar(context, 'No se encontraron tarifas. Descarga el formato (menú de Excel), llénalo y súbelo.');
      return;
    }
    final clientes = {for (final f in filas) normal('${f['cliente']}')}.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Importar tarifas'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${filas.length} tarifas de $clientes clientes. Las que ya existen (mismo cliente, origen y destino) se actualizan; '
                  'los clientes que no estén en el catálogo se crean.'),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'USD', label: Text('USD')), ButtonSegment(value: 'MXN', label: Text('MXN'))],
                selected: {moneda},
                onSelectionChanged: (s) => set(() => moneda = s.first),
              ),
              const SizedBox(height: 8),
              for (final f in filas.take(3))
                Text('${f['cliente']} · ${f['origen']} → ${f['destino']} · ${dinero(f['flete'])} + cruce ${dinero(f['cruce'])}',
                    style: Theme.of(c).textTheme.bodySmall),
              if (filas.length > 3) Text('…', style: Theme.of(c).textTheme.bodySmall),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Importar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    filas = leerTarifas(texto, moneda: moneda); // la moneda elegida aplica a los renglones sin moneda
    try {
      final r = await widget.fuente.importarTarifas(filas);
      if (!mounted) return;
      avisar(context,
          '${r['nuevas']} nuevas, ${r['actualizadas']} actualizadas${(r['clientes_nuevos'] as num? ?? 0) > 0 ? ', ${r['clientes_nuevos']} clientes nuevos' : ''}'
          '${(r['omitidas'] as num? ?? 0) > 0 ? ', ${r['omitidas']} renglones sin datos' : ''}');
      _recargar();
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tarifas'),
        actions: [
          if (FuenteOps.comercial)
            PopupMenuButton<String>(
              tooltip: 'Excel de tarifas',
              icon: const Icon(Icons.table_view_outlined),
              onSelected: (v) => v == 'formato' ? _descargarFormato() : _importar(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'formato', child: ListTile(leading: Icon(Icons.download), title: Text('Descargar formato'))),
                PopupMenuItem(value: 'importar', child: ListTile(leading: Icon(Icons.upload_file), title: Text('Subir formato lleno'))),
              ],
            ),
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar),
        ],
      ),
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final q = normal(_q);
          final lista = [
            for (final t in snap.data!)
              if (q.isEmpty ||
                  normal('${t['cliente']} ${t['origen']} ${t['edo_origen'] ?? ''} ${t['destino']} ${t['edo_destino'] ?? ''}').contains(q))
                t
          ];
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar cliente, origen, destino o estado'),
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 4),
              Text('${lista.length} tarifas', style: Theme.of(context).textTheme.bodySmall),
              if (snap.data!.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Sin tarifas. En el menú de Excel (arriba) descarga el formato, llénalo con las tarifas de '
                      'Facturación y súbelo.', textAlign: TextAlign.center),
                ),
              for (final t in lista)
                Card(
                  child: ListTile(
                    title: Text('${t['cliente']}'),
                    subtitle: Text('${t['origen']}${texto(t['edo_origen']).isEmpty ? '' : ' (${t['edo_origen']})'} → '
                        '${t['destino']}${texto(t['edo_destino']).isEmpty ? '' : ' (${t['edo_destino']})'}'),
                    trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      if (t['flete'] != null) Text(dinero(t['flete'], '${t['moneda']}')),
                      if (t['cruce'] != null) Text('Cruce ${dinero(t['cruce'])}', style: Theme.of(context).textTheme.bodySmall),
                    ]),
                    onTap: !FuenteOps.comercial
                        ? null
                        : () async {
                            if (await editarTarifa(context, widget.fuente, clienteId: '${t['cliente_id']}', inicial: t) == true) {
                              _recargar();
                            }
                          },
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }
}

/// Alta o edición de una tarifa del cliente.
Future<bool?> editarTarifa(BuildContext context, FuenteOps fuente, {required String clienteId, Fila? inicial}) {
  final origen = TextEditingController(text: texto(inicial?['origen']));
  final edoOrigen = TextEditingController(text: texto(inicial?['edo_origen']));
  final destino = TextEditingController(text: texto(inicial?['destino']));
  final edoDestino = TextEditingController(text: texto(inicial?['edo_destino']));
  final flete = TextEditingController(text: inicial?['flete'] == null ? '' : '${inicial!['flete']}');
  final cruce = TextEditingController(text: inicial?['cruce'] == null ? '' : '${inicial!['cruce']}');
  var moneda = inicial?['moneda'] as String? ?? 'USD';
  return showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(inicial == null ? 'Nueva tarifa' : 'Editar tarifa'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: origen, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Origen *')),
            TextField(controller: edoOrigen, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Edo. origen')),
            TextField(controller: destino, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Destino *')),
            TextField(controller: edoDestino, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Edo. destino')),
            TextField(
                controller: flete,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Carrier (flete)')),
            TextField(
                controller: cruce,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Cruce')),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'USD', label: Text('USD')), ButtonSegment(value: 'MXN', label: Text('MXN'))],
              selected: {moneda},
              onSelectionChanged: (s) => set(() => moneda = s.first),
            ),
          ]),
        ),
        actions: [
          if (inicial != null)
            TextButton(
              onPressed: () async {
                final ok = await intentar(c, () => fuente.guardarTarifa({...inicial, 'activo': false}), exito: 'Tarifa quitada');
                if (ok && c.mounted) Navigator.pop(c, true);
              },
              child: const Text('Quitar'),
            ),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () async {
              final ok = await intentar(
                c,
                () => fuente.guardarTarifa({
                  if (inicial != null) 'id': inicial['id'],
                  'cliente_id': clienteId,
                  'origen': origen.text,
                  'edo_origen': edoOrigen.text,
                  'destino': destino.text,
                  'edo_destino': edoDestino.text,
                  'flete': leerDinero(flete.text),
                  'cruce': leerDinero(cruce.text),
                  'moneda': moneda,
                }),
                exito: 'Tarifa guardada',
              );
              if (ok && c.mounted) Navigator.pop(c, true);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}

/// Tarifa del cliente para la ruta (por nombre del lugar, sin acentos).
Fila? tarifaPara(List<Fila> tarifas, String? origen, String? destino) {
  if (origen == null || destino == null) return null;
  final o = normal(origen), d = normal(destino);
  return tarifas.where((t) => normal('${t['origen']}') == o && normal('${t['destino']}') == d).firstOrNull ??
      tarifas.where((t) => normal('${t['origen']}').contains(o) || o.contains(normal('${t['origen']}')))
          .where((t) => normal('${t['destino']}').contains(d) || d.contains(normal('${t['destino']}')))
          .firstOrNull;
}
