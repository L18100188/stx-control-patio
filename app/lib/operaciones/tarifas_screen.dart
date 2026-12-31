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

/// Lee la tabla de tarifas (Excel o pegada): Cliente, Origen, País, Estado y Ciudad del origen,
/// Destino, País, Estado y Ciudad del destino, Carrier (flete), Cruce y Moneda.
/// Reconoce el encabezado (también el formato viejo con "Edo. Origen"); sin encabezado usa ese orden.
List<Fila> leerTarifas(String texto, {String moneda = 'USD'}) {
  final lineas = texto.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
  if (lineas.isEmpty) return const [];
  List<String> partir(String l) => l.contains('\t') ? l.split('\t') : l.split(RegExp(r'\s{2,}|;'));
  final enc = partir(lineas.first).map(normal).toList();
  int col(bool Function(String) f) => enc.indexWhere(f);
  bool esEdo(String h) => h.contains('EDO') || h.contains('ESTADO');
  bool esDato(String h) => esEdo(h) || h.contains('PAIS') || h.contains('CIUDAD');
  var cCliente = col((h) => h.contains('CLIENTE') || h.contains('CUSTOMER'));
  var cOrigen = col((h) => h.contains('ORIGEN') && !esDato(h));
  var cPaisO = col((h) => h.contains('PAIS') && h.contains('ORIGEN'));
  var cEdoO = col((h) => esEdo(h) && h.contains('ORIGEN'));
  var cCiudadO = col((h) => h.contains('CIUDAD') && h.contains('ORIGEN'));
  var cDestino = col((h) => h.contains('DESTINO') && !esDato(h));
  var cPaisD = col((h) => h.contains('PAIS') && h.contains('DESTINO'));
  var cEdoD = col((h) => esEdo(h) && h.contains('DESTINO'));
  var cCiudadD = col((h) => h.contains('CIUDAD') && h.contains('DESTINO'));
  var cFlete = col((h) => h.contains('CARRIER') || h.contains('FLETE') || h.contains('TARIFA'));
  var cCruce = col((h) => h.contains('CRUCE') || h.contains('CROSS'));
  var cMoneda = col((h) => h.contains('MONEDA') || h.contains('CURRENCY'));
  final conEncabezado = cCliente >= 0 && cOrigen >= 0 && cDestino >= 0;
  if (!conEncabezado) {
    (cCliente, cOrigen, cPaisO, cEdoO, cCiudadO, cDestino, cPaisD, cEdoD, cCiudadD, cFlete, cCruce, cMoneda) =
        (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11);
  }
  String celda(List<String> f, int i) => i < 0 || i >= f.length ? '' : f[i].trim();
  return [
    for (final l in lineas.skip(conEncabezado ? 1 : 0))
      if (celda(partir(l), cCliente).isNotEmpty)
        {
          'cliente': celda(partir(l), cCliente),
          'origen': celda(partir(l), cOrigen),
          'pais_origen': celda(partir(l), cPaisO),
          'estado_origen': celda(partir(l), cEdoO),
          'ciudad_origen': celda(partir(l), cCiudadO),
          'destino': celda(partir(l), cDestino),
          'pais_destino': celda(partir(l), cPaisD),
          'estado_destino': celda(partir(l), cEdoD),
          'ciudad_destino': celda(partir(l), cCiudadD),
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
const columnasFormatoTarifas = [
  'Cliente', 'Origen', 'País origen', 'Estado origen', 'Ciudad origen',
  'Destino', 'País destino', 'Estado destino', 'Ciudad destino', 'Carrier', 'Cruce', 'Moneda'
];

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
    h.setColumnWidth(i, i == 0 ? 30 : (i == 11 ? 10 : 18));
  }
  final ins = libro['Instrucciones'];
  for (final r in [
    ['Cómo llenar la hoja "Tarifas"'],
    ['Un renglón por ruta de cada cliente. No cambies los encabezados ni el orden de las columnas.'],
    ['Cliente: como se escribe en los servicios. Si no está en el catálogo, el sistema lo crea.'],
    ['Origen y Destino: nombre del lugar (igual que en Lugares). Si no existe, se da de alta con su país, estado y ciudad.'],
    ['País, Estado y Ciudad: OBLIGATORIOS (País: México o EE.UU.). Los renglones sin ellos no se cargan.'],
    ['Carrier: importe del flete. Cruce: importe del cruce (vacío si no cruza). Solo números, sin texto.'],
    ['Moneda: USD o MXN (vacío = la que elijas al importar).'],
    ['Si la ruta ya existe (mismo cliente, origen y destino) se actualiza el precio.'],
    [''],
    ['Ejemplo (no lo copies a la hoja Tarifas):'],
    columnasFormatoTarifas,
    ['CLIENTE EJEMPLO', 'BODEGA EJEMPLO', 'México', 'NUEVO LEON', 'Monterrey', 'STX', 'México', 'TAMAULIPAS', 'Nuevo Laredo',
      '850', '120', 'USD'],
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
          '${(r['omitidas'] as num? ?? 0) > 0 ? ', ${r['omitidas']} renglones sin datos' : ''}'
          '${(r['sin_lugar'] as num? ?? 0) > 0 ? ', ${r['sin_lugar']} sin país, estado o ciudad (no se cargaron)' : ''}');
      final errores = [for (final e in (r['errores'] as List? ?? const [])) '$e'];
      if (errores.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Renglones que no se cargaron'),
            content: SingleChildScrollView(child: Text(errores.join('\n'))),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
          ),
        );
      }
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
                    subtitle: Text('${textoTarifa(t)}${tarifaSinLugar(t) ? '\nSin país, estado o ciudad: edítala' : ''}'),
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

/// "BODEGA A (NL, Monterrey) → LAREDO TX (TX, Laredo)".
String textoTarifa(Map t) {
  String lado(String k) {
    final extra = [texto(t['estado_$k'] ?? t['edo_$k']), texto(t['ciudad_$k'])].where((x) => x.isNotEmpty).join(', ');
    return '${t[k]}${extra.isEmpty ? '' : ' ($extra)'}';
  }
  return '${lado('origen')} → ${lado('destino')}';
}

/// Tarifas viejas sin lugar ligado (sin país, estado o ciudad): no llenan la ruta.
bool tarifaSinLugar(Map t) => t['origen_lugar_id'] == null || t['destino_lugar_id'] == null;

/// Alta o edición de una tarifa del cliente: origen y destino con país, estado y ciudad.
Future<bool?> editarTarifa(BuildContext context, FuenteOps fuente, {required String clienteId, Fila? inicial}) {
  TextEditingController c0(String k) => TextEditingController(text: texto(inicial?[k]));
  final origen = c0('origen'), destino = c0('destino');
  final edoO = TextEditingController(text: texto(inicial?['estado_origen'] ?? inicial?['edo_origen']));
  final edoD = TextEditingController(text: texto(inicial?['estado_destino'] ?? inicial?['edo_destino']));
  final ciudadO = c0('ciudad_origen'), ciudadD = c0('ciudad_destino');
  var paisO = inicial?['pais_origen'] as String? ?? 'mx';
  var paisD = inicial?['pais_destino'] as String? ?? 'mx';
  final flete = TextEditingController(text: inicial?['flete'] == null ? '' : '${inicial!['flete']}');
  final cruce = TextEditingController(text: inicial?['cruce'] == null ? '' : '${inicial!['cruce']}');
  var moneda = inicial?['moneda'] as String? ?? 'USD';
  Widget lugar(String titulo, TextEditingController nombre, String pais, ValueChanged<String> alPais,
          TextEditingController edo, TextEditingController ciudad) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 8),
        TextField(
            controller: nombre,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(labelText: '$titulo (lugar) *')),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'mx', label: Text('México')), ButtonSegment(value: 'us', label: Text('EE.UU.'))],
          selected: {pais},
          onSelectionChanged: (s) => alPais(s.first),
        ),
        Row(children: [
          Expanded(
              child: TextField(
                  controller: edo,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Estado *'))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: ciudad, decoration: const InputDecoration(labelText: 'Ciudad *'))),
        ]),
      ]);
  return showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(inicial == null ? 'Nueva tarifa' : 'Editar tarifa'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              lugar('Origen', origen, paisO, (v) => set(() => paisO = v), edoO, ciudadO),
              lugar('Destino', destino, paisD, (v) => set(() => paisD = v), edoD, ciudadD),
              const SizedBox(height: 8),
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
              final falta = [origen, edoO, ciudadO, destino, edoD, ciudadD].any((x) => x.text.trim().isEmpty);
              if (falta) {
                avisar(c, 'Escribe lugar, estado y ciudad del origen y del destino');
                return;
              }
              final ok = await intentar(
                c,
                () => fuente.guardarTarifa({
                  if (inicial != null) 'id': inicial['id'],
                  'cliente_id': clienteId,
                  'origen': origen.text,
                  'pais_origen': paisO,
                  'estado_origen': edoO.text,
                  'ciudad_origen': ciudadO.text,
                  'destino': destino.text,
                  'pais_destino': paisD,
                  'estado_destino': edoD.text,
                  'ciudad_destino': ciudadD.text,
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
