import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../data/descarga.dart';
import '../data/elegir_archivo.dart';
import '../data/repositorio.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'inventario_ops.dart' show FacturaAlmacenScreen;

const _maxBytes = 5 * 1024 * 1024;

String _pesos(num? n, [String moneda = 'MXN']) {
  if (n == null) return '—';
  final t = n.toStringAsFixed(2).split('.');
  return '\$${miles(int.parse(t[0]))}.${t[1]}${moneda == 'MXN' ? '' : ' $moneda'}';
}

String _tipoArchivo(String nombre) {
  final n = nombre.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}

Future<void> _abrirArchivo(BuildContext context, String ruta) async {
  try {
    final url = await DatosTaller.urlArchivoOt(ruta);
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (e) {
    if (context.mounted) avisar(context, mensajeDeError(e));
  }
}

Future<bool> _confirmar(BuildContext context, String titulo) async =>
    await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(titulo),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Sí, quitar')),
        ],
      ),
    ) ??
    false;

/// Archivo elegido (PDF o imagen) antes de subirlo.
typedef _Archivo = ({String nombre, Uint8List bytes, String tipo});

/// Cotizaciones, facturas y fotos de una OT.
class DocumentosOt extends StatefulWidget {
  final String otId;
  final String? estado;
  final bool administra;
  final List<Fila> tareas;
  final num? costoEstimado;
  final VoidCallback alCambiarOt; // recargar la OT (costo estimado)
  const DocumentosOt({
    super.key,
    required this.otId,
    required this.estado,
    required this.administra,
    required this.tareas,
    required this.costoEstimado,
    required this.alCambiarOt,
  });

  @override
  State<DocumentosOt> createState() => _DocumentosOtState();
}

class _DocumentosOtState extends State<DocumentosOt> {
  late Future<(Fila, Map<String, String>)> _datos = _cargar();

  Future<(Fila, Map<String, String>)> _cargar() async {
    final d = await DatosTaller.documentosOt(widget.otId);
    final fotos = [
      for (final x in d['documentos'] as List)
        if (x['tipo'] == 'foto' && x['archivo'] != null) '${x['archivo']}'
    ];
    Map<String, String> urls = const {};
    try {
      urls = await DatosTaller.urlsMiniaturasOt(fotos);
    } catch (_) {}
    return (d, urls);
  }

  void _recargar() => setState(() {
        _datos = _cargar();
      });

  /// Después de agregar, editar o quitar una factura con la OT terminada, el costo final cambia.
  void _refrescar(String tipo) {
    if (tipo == 'factura' && const {'terminada', 'liberada'}.contains(widget.estado)) {
      widget.alCambiarOt();
    } else {
      _recargar();
    }
  }

  bool get _admiteDocumentos => !const {'rechazada', 'cancelada'}.contains(widget.estado);
  bool get _diagnostico => widget.estado == 'solicitud' || widget.estado == 'diagnostico';

  Future<void> _agregar(String tipo) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DialogoDocumentoOt(otId: widget.otId, tipo: tipo, tareas: widget.tareas),
    );
    if (ok == true) _refrescar(tipo);
  }

  Future<void> _editar(Fila d) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DialogoDocumentoOt(otId: widget.otId, tipo: d['tipo'] as String, tareas: widget.tareas, doc: d),
    );
    if (ok == true) _refrescar(d['tipo'] as String);
  }

  Future<void> _agregarFotos() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogoFotos(otId: widget.otId, tareas: widget.tareas, estado: widget.estado),
    );
    if (ok == true) _recargar();
  }

  Future<void> _quitar(Fila d) async {
    final foto = d['tipo'] == 'foto';
    final String? motivo;
    if (foto) {
      motivo = await _confirmar(context, '¿Quitar esta foto?') ? 'Foto quitada' : null;
    } else {
      motivo = await pedirMotivo(context, d['tipo'] == 'factura' ? 'Quitar factura' : 'Quitar cotización',
          ayuda: 'Por qué se quita');
    }
    if (motivo == null || !mounted) return;
    final m = motivo;
    if (await intentar(context, () => DatosTaller.anularDocumentoOt(d['id'] as String, m),
        exito: foto ? 'Foto quitada' : 'Documento quitado')) {
      _refrescar(d['tipo'] as String);
    }
  }

  Future<void> _elegir(Fila d, bool v) async {
    if (await intentar(context, () => DatosTaller.elegirCotizacion(d['id'] as String, v))) _recargar();
  }

  Future<void> _usarComoEstimado(num monto) async {
    if (await intentar(context, () => DatosTaller.editarOt({'id': widget.otId, 'costo_estimado': monto}),
        exito: 'Costo estimado: ${_pesos(monto)}')) {
      widget.alCambiarOt();
    }
  }

  void _verFactura(Fila d) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _DetalleFactura(
        d: d,
        onAlmacen: widget.administra && _admiteDocumentos && d['con_conceptos'] == true
            ? () async {
                Navigator.pop(context);
                final cambio = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(builder: (_) => FacturaAlmacenScreen(documentoId: d['id'] as String)),
                );
                if (cambio == true && mounted) widget.alCambiarOt();
              }
            : null,
        onEditar: widget.administra && _admiteDocumentos
            ? () {
                Navigator.pop(context);
                _editar(d);
              }
            : null,
        onQuitar: widget.administra && _admiteDocumentos
            ? () {
                Navigator.pop(context);
                _quitar(d);
              }
            : null,
      ),
    );
  }

  /// Abre la foto completa (en la lista solo se descarga la miniatura).
  Future<void> _verFoto(Fila d, String miniatura) async {
    String url = miniatura;
    try {
      url = await DatosTaller.urlArchivoOt('${d['archivo']}');
    } catch (_) {}
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (c) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: InteractiveViewer(
              child: Image.network(url,
                  fit: BoxFit.contain,
                  loadingBuilder: (_, w, p) => p == null
                      ? w
                      : Stack(alignment: Alignment.center, children: [
                          Image.network(miniatura, fit: BoxFit.contain),
                          const CircularProgressIndicator(),
                        ])),
            ),
          ),
          ListTile(
            title: Text([
              if (d['momento'] != null) _momentos[d['momento']] ?? '',
              if (d['tarea'] != null) '${d['tarea']}',
            ].where((e) => e.isNotEmpty).join(' · ').ifEmpty('Foto')),
            subtitle: Text('${d['nota'] ?? ''}${d['nota'] != null ? '\n' : ''}'
                '${fechaCorta(d['creado_en'] as String?)} · ${d['creado_por'] ?? ''}'),
            trailing: widget.administra && _admiteDocumentos
                ? IconButton(
                    tooltip: 'Quitar foto',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      Navigator.pop(c);
                      _quitar(d);
                    },
                  )
                : null,
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return FutureBuilder<(Fila, Map<String, String>)>(
      future: _datos,
      builder: (context, snap) {
        if (snap.hasError) {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(mensajeDeError(snap.error!)),
              trailing: IconButton(icon: const Icon(Icons.refresh), onPressed: _recargar),
            ),
          );
        }
        if (!snap.hasData) {
          return const Card(child: Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()));
        }
        final (d, urls) = snap.data!;
        final docs = [for (final x in d['documentos'] as List) Map<String, dynamic>.from(x as Map)];
        final cotizaciones = docs.where((x) => x['tipo'] == 'cotizacion').toList();
        final facturas = docs.where((x) => x['tipo'] == 'factura').toList();
        final fotos = docs.where((x) => x['tipo'] == 'foto').toList();
        final cotizado = d['cotizado'] as num? ?? 0;
        final facturado = d['facturado'] as num? ?? 0;
        final puede = widget.administra && _admiteDocumentos;

        Widget encabezado(String titulo, IconData icono, VoidCallback? agregar, {String? resumen}) => Row(children: [
              const SizedBox(width: 8),
              Icon(icono, size: 20, color: tema.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(titulo, style: tema.textTheme.titleMedium)),
              if (resumen != null)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(resumen, style: tema.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
              if (agregar != null)
                TextButton.icon(onPressed: agregar, icon: const Icon(Icons.add), label: const Text('Agregar')),
            ]);

        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.administra)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  encabezado('Cotizaciones', Icons.request_quote_outlined, puede ? () => _agregar('cotizacion') : null,
                      resumen: cotizado > 0 ? 'Elegido ${_pesos(cotizado)}' : null),
                  if (cotizaciones.isEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
                      child: Text('Sin cotizaciones. Agrega el PDF o la foto de cada cotización y marca la elegida.'),
                    ),
                  for (final c in cotizaciones)
                    ListTile(
                      contentPadding: const EdgeInsets.only(left: 4, right: 4),
                      leading: Checkbox(
                        value: c['elegida'] == true,
                        onChanged: puede ? (v) => _elegir(c, v ?? false) : null,
                      ),
                      title: Text('${c['proveedor'] ?? '—'} · ${_pesos(c['total'] as num?, '${c['moneda']}')}',
                          style: TextStyle(fontWeight: c['elegida'] == true ? FontWeight.w700 : null)),
                      subtitle: Text([
                        if (c['concepto'] != null) '${c['concepto']}',
                        if (c['tarea'] != null) 'Tarea: ${c['tarea']}',
                        fechaCorta(c['fecha'] as String?),
                      ].join(' · ')),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (c['archivo'] != null)
                          IconButton(
                            tooltip: 'Ver cotización',
                            icon: Icon(c['archivo_tipo'] == 'application/pdf'
                                ? Icons.picture_as_pdf_outlined
                                : Icons.image_outlined),
                            onPressed: () => _abrirArchivo(context, c['archivo'] as String),
                          ),
                        if (puede)
                          IconButton(tooltip: 'Editar', icon: const Icon(Icons.edit_outlined), onPressed: () => _editar(c)),
                        if (puede)
                          IconButton(
                              tooltip: 'Quitar', icon: const Icon(Icons.delete_outline), onPressed: () => _quitar(c)),
                      ]),
                    ),
                  if (cotizado > 0 && _diagnostico && cotizado != widget.costoEstimado && puede)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                      child: OutlinedButton.icon(
                        onPressed: () => _usarComoEstimado(cotizado),
                        icon: const Icon(Icons.price_check),
                        label: Text('Usar ${_pesos(cotizado)} como costo estimado'),
                      ),
                    ),
                ]),
              ),
            ),
          if (widget.administra)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  encabezado('Facturas', Icons.receipt_long_outlined, puede ? () => _agregar('factura') : null,
                      resumen: facturado > 0 ? _pesos(facturado) : null),
                  if (facturas.isEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
                      child: Text('Sin facturas. Con el XML, el sistema llena los datos solo.'),
                    ),
                  for (final f in facturas)
                    ListTile(
                      contentPadding: const EdgeInsets.only(left: 8, right: 4),
                      leading: Icon(f['con_xml'] == true ? Icons.verified_outlined : Icons.receipt_outlined,
                          color: f['con_xml'] == true ? const Color(0xFF2E7D32) : null),
                      title: Text('${f['proveedor'] ?? '—'} · ${_pesos(f['total'] as num?, '${f['moneda']}')}'),
                      subtitle: Text([
                        if (f['folio'] != null) 'Folio ${f['folio']}',
                        fechaCorta(f['fecha'] as String?),
                        if (f['tarea'] != null) 'Tarea: ${f['tarea']}',
                        if (f['concepto'] != null) '${f['concepto']}',
                      ].join(' · ')),
                      trailing: f['archivo'] != null
                          ? IconButton(
                              tooltip: 'Ver factura',
                              icon: Icon(f['archivo_tipo'] == 'application/pdf'
                                  ? Icons.picture_as_pdf_outlined
                                  : Icons.image_outlined),
                              onPressed: () => _abrirArchivo(context, f['archivo'] as String),
                            )
                          : null,
                      onTap: () => _verFactura(f),
                    ),
                ]),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                encabezado('Fotos', Icons.photo_library_outlined, puede ? _agregarFotos : null,
                    resumen: fotos.isEmpty ? null : '${fotos.length}'),
                if (fotos.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: Text('Sin fotos. Toma fotos de la falla y de la reparación terminada.'),
                  ),
                if (fotos.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final f in fotos) _Miniatura(d: f, url: urls['${f['archivo']}'], onTap: _verFoto),
                    ]),
                  ),
              ]),
            ),
          ),
        ]);
      },
    );
  }
}

const _momentos = {'antes': 'Antes', 'durante': 'Durante', 'despues': 'Después'};

extension on String {
  String ifEmpty(String otro) => isEmpty ? otro : this;
}

class _Miniatura extends StatelessWidget {
  final Fila d;
  final String? url;
  final void Function(Fila, String) onTap;
  const _Miniatura({required this.d, required this.url, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final u = url;
    return InkWell(
      onTap: u == null ? null : () => onTap(d, u),
      borderRadius: BorderRadius.circular(8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 96,
          height: 96,
          child: Stack(fit: StackFit.expand, children: [
            if (u == null)
              const ColoredBox(color: Color(0x22000000), child: Icon(Icons.image_not_supported_outlined))
            else
              Image.network(u, fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const ColoredBox(color: Color(0x22000000), child: Icon(Icons.broken_image))),
            if (d['momento'] != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: Colors.black54,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(_momentos[d['momento']] ?? '',
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 11)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Detalle de una factura: datos del CFDI, conceptos y archivos.
class _DetalleFactura extends StatelessWidget {
  final Fila d;
  final VoidCallback? onQuitar;
  final VoidCallback? onEditar;
  final VoidCallback? onAlmacen;
  const _DetalleFactura({required this.d, this.onQuitar, this.onEditar, this.onAlmacen});

  Future<void> _descargarXml(BuildContext context) async {
    try {
      final xml = await DatosTaller.xmlFactura(d['id'] as String);
      if (xml == null) return;
      descargarArchivo('Factura_${d['folio'] ?? d['uuid_cfdi']}.xml', utf8.encode(xml), 'application/xml');
    } catch (e) {
      if (context.mounted) avisar(context, mensajeDeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final conceptos = [for (final c in (d['conceptos'] as List? ?? const [])) Map<String, dynamic>.from(c as Map)];
    final moneda = '${d['moneda']}';
    Widget fila(String a, String? b) => b == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 110, child: Text(a, style: tema.textTheme.bodySmall)),
              Expanded(child: Text(b)),
            ]),
          );
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (_, scroll) => ListView(controller: scroll, padding: const EdgeInsets.all(16), children: [
        Text('${d['proveedor'] ?? '—'}', style: tema.textTheme.titleLarge),
        const SizedBox(height: 8),
        fila('RFC', d['rfc_emisor'] as String?),
        fila('Folio', d['folio'] as String?),
        fila('Fecha', fechaCorta(d['fecha'] as String?)),
        fila('Subtotal', d['subtotal'] == null ? null : _pesos(d['subtotal'] as num, moneda)),
        fila('IVA', d['iva'] == null ? null : _pesos(d['iva'] as num, moneda)),
        fila('Total', _pesos(d['total'] as num?, moneda)),
        if (moneda != 'MXN') fila('En pesos', _pesos(d['total_mxn'] as num?)),
        if (((d['al_almacen'] as num?) ?? 0) != 0)
          fila('Al almacén', '${_pesos(d['al_almacen'] as num?)} (se descuenta del costo de la OT)'),
        fila('Tarea', d['tarea'] as String?),
        fila('Concepto', d['concepto'] as String?),
        fila('Folio fiscal', d['uuid_cfdi'] as String?),
        fila('A nombre de', d['nombre_receptor'] as String?),
        fila('Nota', d['nota'] as String?),
        fila('Registró', '${d['creado_por'] ?? '—'}, ${fechaCorta(d['creado_en'] as String?)}'),
        if (conceptos.isNotEmpty) ...[
          const Divider(height: 24),
          Text('Conceptos', style: tema.textTheme.titleMedium),
          for (final c in conceptos)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${c['descripcion'] ?? ''}'),
              subtitle: Text([
                if (c['cantidad'] != null) '${c['cantidad']} ${c['unidad'] ?? ''}'.trim(),
                if (c['clave'] != null) 'Clave ${c['clave']}',
              ].join(' · ')),
              trailing: Text(_pesos(c['importe'] as num?, moneda)),
            ),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (d['archivo'] != null)
            FilledButton.tonalIcon(
              onPressed: () => _abrirArchivo(context, d['archivo'] as String),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Ver factura'),
            ),
          if (d['con_xml'] == true && kIsWeb)
            OutlinedButton.icon(
              onPressed: () => _descargarXml(context),
              icon: const Icon(Icons.download),
              label: const Text('Descargar XML'),
            ),
          if (onAlmacen != null)
            FilledButton.tonalIcon(
              onPressed: onAlmacen,
              icon: const Icon(Icons.move_to_inbox_outlined),
              label: const Text('Mandar al almacén'),
            ),
          if (onEditar != null)
            OutlinedButton.icon(onPressed: onEditar, icon: const Icon(Icons.edit_outlined), label: const Text('Editar')),
          if (onQuitar != null)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFC62828)),
              onPressed: onQuitar,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Quitar factura'),
            ),
        ]),
      ]),
    );
  }
}

/// Una factura del lote: su XML leído y, si lo hay, su PDF.
class _FacturaLote {
  final String nombre;
  final String xml;
  Fila? cfdi;
  String? error;
  _Archivo? pdf;
  bool guardada = false;
  _FacturaLote(this.nombre, this.xml);
}

String _base(String nombre) {
  final n = nombre.toLowerCase();
  final i = n.lastIndexOf('.');
  return i < 0 ? n : n.substring(0, i);
}

/// Agregar una cotización o una factura.
class DialogoDocumentoOt extends StatefulWidget {
  final String otId;
  final String tipo; // cotizacion | factura
  final List<Fila> tareas;
  final Fila? doc; // para editar
  const DialogoDocumentoOt({super.key, required this.otId, required this.tipo, required this.tareas, this.doc});

  @override
  State<DialogoDocumentoOt> createState() => _DialogoDocumentoOtState();
}

class _DialogoDocumentoOtState extends State<DialogoDocumentoOt> {
  late bool _conXml = widget.tipo == 'factura';
  final List<_FacturaLote> _lote = [];
  List<String> _pdfSueltos = const [];
  _Archivo? _archivo;
  String? _tarea;
  String? _fecha = fechaIso(DateTime.now());
  final _proveedor = TextEditingController();
  final _folio = TextEditingController();
  final _total = TextEditingController();
  final _concepto = TextEditingController();
  final _nota = TextEditingController();
  List<String> _proveedores = const [];
  bool _leyendo = false;
  bool _guardando = false;
  String? _error;

  bool get _factura => widget.tipo == 'factura';
  bool get _editando => widget.doc != null;
  bool get _xmlFijo => widget.doc?['con_xml'] == true;

  @override
  void initState() {
    super.initState();
    final d = widget.doc;
    if (d != null) {
      _conXml = _xmlFijo;
      _proveedor.text = '${d['proveedor'] ?? ''}';
      _total.text = d['total'] == null ? '' : '${d['total']}';
      _folio.text = '${d['folio'] ?? ''}';
      _concepto.text = '${d['concepto'] ?? ''}';
      _nota.text = '${d['nota'] ?? ''}';
      _tarea = d['tarea_id'] as String?;
      _fecha = d['fecha'] as String? ?? _fecha;
    }
    DatosTaller.proveedores().then((l) {
      if (mounted) {
        setState(() {
          _proveedores = [for (final p in l) if (p['activo'] != false) '${p['nombre']}'];
        });
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [_proveedor, _folio, _total, _concepto, _nota]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Elige uno o varios XML (y sus PDF). Cada PDF se junta con el XML del mismo nombre.
  Future<void> _elegirXml() async {
    final archivos = await elegirArchivos(['xml', 'pdf']);
    if (archivos.isEmpty) return;
    final xmls = archivos.where((a) => a.nombre.toLowerCase().endsWith('.xml')).toList();
    final pdfs = archivos.where((a) => a.nombre.toLowerCase().endsWith('.pdf')).toList();
    setState(() {
      _leyendo = true;
      _error = null;
    });
    final nuevos = <_FacturaLote>[];
    for (final x in xmls) {
      final l = _FacturaLote(x.nombre, utf8.decode(x.bytes, allowMalformed: true));
      try {
        l.cfdi = await DatosTaller.leerCfdi(l.xml);
        if (l.cfdi!['duplicada_en'] != null) l.error = 'Ya está registrada en ${l.cfdi!['duplicada_en']}';
        if (_lote.any((o) => o.cfdi?['uuid'] == l.cfdi!['uuid'])) l.error = 'Repetida en esta lista';
      } catch (e) {
        l.error = mensajeDeError(e);
      }
      nuevos.add(l);
    }
    final sueltos = <String>[];
    for (final p in pdfs) {
      if (p.bytes.length > _maxBytes) {
        sueltos.add('${p.nombre} (pesa más de 5 MB)');
        continue;
      }
      final pdf = (nombre: p.nombre, bytes: p.bytes, tipo: 'application/pdf');
      final par = nuevos.where((l) => _base(l.nombre) == _base(p.nombre)).firstOrNull ??
          (xmls.length == 1 && pdfs.length == 1 ? nuevos.firstOrNull : null);
      if (par != null && par.pdf == null) {
        par.pdf = pdf;
      } else {
        sueltos.add(p.nombre);
      }
    }
    if (!mounted) return;
    setState(() {
      _lote.addAll(nuevos);
      _pdfSueltos = sueltos;
      _leyendo = false;
      if (xmls.isEmpty) _error = 'Elige al menos un archivo XML';
    });
  }

  Future<void> _pdfDe(_FacturaLote l) async {
    final f = await elegirArchivo(['pdf', 'jpg', 'jpeg', 'png']);
    if (f == null) return;
    if (f.bytes.length > _maxBytes) return setState(() => _error = 'El archivo pesa más de 5 MB');
    setState(() => l.pdf = (nombre: f.nombre, bytes: f.bytes, tipo: _tipoArchivo(f.nombre)));
  }

  /// Guarda las facturas del lote que se pudieron leer.
  Future<void> _guardarLote() async {
    final validas = _lote.where((l) => l.cfdi != null && l.error == null && !l.guardada).toList();
    if (validas.isEmpty) return setState(() => _error = 'No hay facturas válidas para guardar');
    setState(() {
      _guardando = true;
      _error = null;
    });
    var fallas = 0;
    for (final l in validas) {
      try {
        final id = const Uuid().v4();
        final a = l.pdf;
        final ruta = a == null ? null : await DatosTaller.subirArchivoOt(widget.otId, id, a.bytes, a.tipo);
        await DatosTaller.agregarDocumentoOt({
          'id': id,
          'ot_id': widget.otId,
          'tipo': 'factura',
          'tarea_id': _tarea,
          'concepto': _concepto.text.trim(),
          'nota': _nota.text.trim(),
          'xml': l.xml,
          'archivo': ?ruta,
          if (a != null) 'archivo_tipo': a.tipo,
        });
        l.guardada = true;
      } catch (e) {
        l.error = mensajeDeError(e);
        fallas++;
      }
      if (mounted) setState(() {});
    }
    if (!mounted) return;
    if (fallas == 0) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _guardando = false;
        _error = 'Se guardaron ${validas.length - fallas}; $fallas tuvieron error (están marcadas en rojo)';
      });
    }
  }

  Future<void> _elegirArchivo() async {
    final f = await elegirArchivo(['pdf', 'jpg', 'jpeg', 'png']);
    if (f == null) return;
    if (f.bytes.length > _maxBytes) {
      setState(() => _error = 'El archivo pesa más de 5 MB');
      return;
    }
    setState(() {
      _archivo = (nombre: f.nombre, bytes: f.bytes, tipo: _tipoArchivo(f.nombre));
      _error = null;
    });
  }

  Future<void> _tomarFoto() async {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1800, maxHeight: 1800, imageQuality: 70);
    if (x == null) return;
    final bytes = await x.readAsBytes();
    setState(() => _archivo = (nombre: 'foto.jpg', bytes: bytes, tipo: 'image/jpeg'));
  }

  Future<void> _guardar() async {
    final total = num.tryParse(_total.text.replaceAll(',', '').replaceAll(r'$', '').trim());
    String? error;
    if (_xmlFijo) {
      // factura con XML: solo concepto, tarea, nota y archivo
    } else if (_factura && _conXml) {
      return _guardarLote();
    } else {
      if (_proveedor.text.trim().isEmpty) error = 'Escribe el proveedor';
      if (total == null || total <= 0) error ??= 'Escribe el total';
      if (_factura && _archivo == null && widget.doc?['archivo'] == null && _folio.text.trim().isEmpty) {
        error ??= 'Captura el folio o adjunta la factura (PDF o foto)';
      }
    }
    if (error != null) return setState(() => _error = error);

    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final id = const Uuid().v4();
      String? ruta;
      final a = _archivo;
      if (a != null) ruta = await DatosTaller.subirArchivoOt(widget.otId, id, a.bytes, a.tipo);
      if (_editando) {
        await DatosTaller.editarDocumentoOt({
          'id': widget.doc!['id'],
          'tarea_id': _tarea,
          'concepto': _concepto.text.trim(),
          'nota': _nota.text.trim(),
          'archivo': ?ruta,
          if (a != null) 'archivo_tipo': a.tipo,
          if (!_xmlFijo) ...{
            'proveedor_nombre': _proveedor.text.trim(),
            'total': total,
            'folio': _folio.text.trim(),
            'fecha': _fecha,
          },
        });
        if (mounted) Navigator.pop(context, true);
        return;
      }
      await DatosTaller.agregarDocumentoOt({
        'id': id,
        'ot_id': widget.otId,
        'tipo': widget.tipo,
        'tarea_id': _tarea,
        'concepto': _concepto.text.trim(),
        'nota': _nota.text.trim(),
        'archivo': ?ruta,
        if (a != null) 'archivo_tipo': a.tipo,
        'proveedor_nombre': _proveedor.text.trim(),
        'total': total,
        'folio': _folio.text.trim(),
        'fecha': _fecha,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _guardando = false;
          _error = mensajeDeError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final tareas = widget.tareas.where((t) => t['estado'] != 'cancelada').toList();
    final lote = _factura && _conXml && !_editando;
    final totalLote = _lote
        .where((l) => l.cfdi != null && l.error == null)
        .fold<num>(0, (s, l) => s + (l.cfdi!['total'] as num) * (l.cfdi!['tipo_cambio'] as num? ?? 1));
    return AlertDialog(
      title: Text('${_editando ? 'Editar' : 'Agregar'} ${_factura ? 'factura' : 'cotización'}'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_xmlFijo)
              Card(
                color: tema.colorScheme.surfaceContainerHighest,
                child: ListTile(
                  leading: const Icon(Icons.verified_outlined, color: Color(0xFF2E7D32)),
                  title: Text('${widget.doc!['proveedor'] ?? ''} · ${_pesos(widget.doc!['total'] as num?, '${widget.doc!['moneda']}')}'),
                  subtitle: const Text('Los datos del XML no se cambian. Si están mal, quita la factura y vuelve a subirla.'),
                ),
              ),
            if (_factura && !_editando) ...[
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Con XML'), icon: Icon(Icons.code)),
                  ButtonSegment(value: false, label: Text('Solo PDF o ticket'), icon: Icon(Icons.receipt_outlined)),
                ],
                selected: {_conXml},
                onSelectionChanged: (v) => setState(() {
                  _conXml = v.first;
                  _error = null;
                }),
              ),
              const SizedBox(height: 12),
            ],
            if (_xmlFijo)
              const SizedBox.shrink()
            else if (_factura && _conXml) ...[
              OutlinedButton.icon(
                onPressed: _leyendo || _guardando ? null : _elegirXml,
                icon: _leyendo
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.upload_file),
                label: Text(_lote.isEmpty ? 'Elegir XML y PDF (puedes elegir varios)' : 'Agregar más XML'),
              ),
              const SizedBox(height: 4),
              Text('Cada PDF se junta con el XML del mismo nombre. El PDF es opcional.',
                  style: tema.textTheme.bodySmall),
              for (final l in _lote) _FilaLote(
                l: l,
                onPdf: _guardando || l.guardada ? null : () => _pdfDe(l),
                onQuitar: _guardando || l.guardada ? null : () => setState(() => _lote.remove(l)),
              ),
              if (_pdfSueltos.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('PDF sin su XML: ${_pdfSueltos.join(', ')}. Adjúntalo a mano en la factura o '
                      'agrégalo como "Solo PDF o ticket".',
                      style: const TextStyle(color: Color(0xFFEF6C00))),
                ),
              if (_lote.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Total a registrar: ${_pesos(totalLote)}',
                      style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                ),
            ] else ...[
              Autocomplete<String>(
                initialValue: TextEditingValue(text: _proveedor.text),
                optionsBuilder: (v) {
                  final q = v.text.trim().toLowerCase();
                  if (q.isEmpty) return const Iterable<String>.empty();
                  return _proveedores.where((p) => p.toLowerCase().contains(q)).take(8);
                },
                onSelected: (v) => _proveedor.text = v,
                fieldViewBuilder: (context, ctrl, foco, alEnviar) => TextField(
                  controller: ctrl,
                  focusNode: foco,
                  textCapitalization: TextCapitalization.words,
                  onChanged: (v) => _proveedor.text = v,
                  decoration: const InputDecoration(
                    labelText: 'Proveedor *',
                    helperText: 'Si no existe, se da de alta',
                    prefixIcon: Icon(Icons.storefront_outlined),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _total,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Total con IVA *', prefixText: r'$ ', suffixText: 'MXN'),
                  ),
                ),
                if (_factura) ...[
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _folio, decoration: const InputDecoration(labelText: 'Folio'))),
                ],
              ]),
              const SizedBox(height: 8),
              CampoFecha(etiqueta: 'Fecha', valor: _fecha, alCambiar: (v) => setState(() => _fecha = v)),
            ],
            if (!lote) ...[
            const SizedBox(height: 12),
            Text(_factura ? 'Factura en PDF o foto (opcional)' : 'Cotización en PDF o foto (opcional)',
                style: tema.textTheme.labelLarge),
            const SizedBox(height: 4),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              OutlinedButton.icon(
                onPressed: _guardando ? null : _elegirArchivo,
                icon: const Icon(Icons.attach_file),
                label: const Text('Elegir archivo'),
              ),
              if (!kIsWeb)
                OutlinedButton.icon(
                  onPressed: _guardando ? null : _tomarFoto,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Tomar foto'),
                ),
              if (_archivo != null)
                InputChip(
                  avatar: Icon(_archivo!.tipo == 'application/pdf' ? Icons.picture_as_pdf : Icons.image, size: 18),
                  label: Text(_archivo!.nombre, overflow: TextOverflow.ellipsis),
                  onDeleted: () => setState(() => _archivo = null),
                ),
            ]),
            ],
            const SizedBox(height: 12),
            if (tareas.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue: _tarea,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Tarea (opcional)'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('De toda la OT')),
                  for (final t in tareas)
                    DropdownMenuItem(
                        value: t['id'] as String, child: Text('${t['descripcion']}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _tarea = v),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _concepto,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                  labelText: 'Concepto (opcional)', hintText: _factura ? 'Ej. balatas traseras' : 'Ej. juego de balatas'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nota,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Nota (opcional)'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _guardando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton.icon(
          onPressed: _guardando || _leyendo ? null : _guardar,
          icon: _guardando
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.save),
          label: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Agregar fotos (antes, durante o después) a la OT.
class _DialogoFotos extends StatefulWidget {
  final String otId;
  final List<Fila> tareas;
  final String? estado;
  const _DialogoFotos({required this.otId, required this.tareas, required this.estado});

  @override
  State<_DialogoFotos> createState() => _DialogoFotosState();
}

class _DialogoFotosState extends State<_DialogoFotos> {
  late String _momento = switch (widget.estado) {
    'terminada' || 'liberada' => 'despues',
    'solicitud' || 'diagnostico' || 'por_autorizar' => 'antes',
    _ => 'durante',
  };
  String? _tarea;
  final _nota = TextEditingController();
  int _subidas = 0;
  int _total = 0;
  String? _error;

  bool get _subiendo => _total > 0 && _subidas < _total;

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  Future<void> _tomar(ImageSource origen) async {
    final picker = ImagePicker();
    final List<XFile> fotos;
    if (origen == ImageSource.camera) {
      final x = await picker.pickImage(source: origen, maxWidth: 1600, maxHeight: 1600, imageQuality: 70);
      fotos = [?x];
    } else {
      fotos = await picker.pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 70, limit: 10);
    }
    if (fotos.isEmpty || !mounted) return;
    setState(() {
      _total = fotos.length;
      _subidas = 0;
      _error = null;
    });
    try {
      for (final f in fotos) {
        final bytes = await f.readAsBytes();
        if (bytes.length > _maxBytes) throw 'Una foto pesa más de 5 MB';
        final tipo = _tipoArchivo(f.name);
        final id = const Uuid().v4();
        final ruta = await DatosTaller.subirArchivoOt(widget.otId, id, bytes, tipo, foto: true);
        await DatosTaller.agregarDocumentoOt({
          'id': id,
          'ot_id': widget.otId,
          'tipo': 'foto',
          'momento': _momento,
          'tarea_id': _tarea,
          'nota': _nota.text.trim(),
          'archivo': ruta,
          'archivo_tipo': tipo,
        });
        if (mounted) setState(() => _subidas++);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is String ? e : mensajeDeError(e);
          _total = 0;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tareas = widget.tareas.where((t) => t['estado'] != 'cancelada').toList();
    return AlertDialog(
      title: const Text('Agregar fotos'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SegmentedButton<String>(
              segments: [for (final e in _momentos.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {_momento},
              onSelectionChanged: _subiendo ? null : (v) => setState(() => _momento = v.first),
            ),
            const SizedBox(height: 12),
            if (tareas.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue: _tarea,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Tarea (opcional)'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('De toda la OT')),
                  for (final t in tareas)
                    DropdownMenuItem(
                        value: t['id'] as String, child: Text('${t['descripcion']}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: _subiendo ? null : (v) => setState(() => _tarea = v),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _nota,
              enabled: !_subiendo,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Nota (opcional)', hintText: 'Ej. fuga en la manguera'),
            ),
            const SizedBox(height: 8),
            Text('Las fotos se borran 180 días después de cerrar la OT.', style: Theme.of(context).textTheme.bodySmall),
            if (_subiendo) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _subidas / _total),
              const SizedBox(height: 4),
              Text('Subiendo $_subidas de $_total…'),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _subiendo ? null : () => Navigator.pop(context, _subidas > 0), child: const Text('Cerrar')),
        if (!kIsWeb)
          OutlinedButton.icon(
            onPressed: _subiendo ? null : () => _tomar(ImageSource.camera),
            icon: const Icon(Icons.photo_camera_outlined),
            label: const Text('Cámara'),
          ),
        FilledButton.icon(
          onPressed: _subiendo ? null : () => _tomar(ImageSource.gallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: Text(kIsWeb ? 'Elegir fotos' : 'Galería'),
        ),
      ],
    );
  }
}

class _FilaLote extends StatelessWidget {
  final _FacturaLote l;
  final VoidCallback? onPdf;
  final VoidCallback? onQuitar;
  const _FilaLote({required this.l, this.onPdf, this.onQuitar});

  @override
  Widget build(BuildContext context) {
    final c = l.cfdi;
    final rojo = l.error != null;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      color: rojo ? Colors.red.withValues(alpha: 0.08) : Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(children: [
          Icon(
              l.guardada
                  ? Icons.check_circle
                  : rojo
                  ? Icons.error_outline
                  : Icons.verified_outlined,
              color: l.guardada || !rojo ? const Color(0xFF2E7D32) : const Color(0xFFC62828)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c == null ? l.nombre : '${c['nombre_emisor'] ?? c['rfc_emisor']}',
                  style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
              if (c != null)
                Text('Folio ${c['folio'] ?? '—'} · ${fechaCorta(c['fecha'] as String?)} · '
                    '${_pesos(c['total'] as num?, '${c['moneda']}')}'
                    '${c['proveedor_id'] == null ? ' · proveedor nuevo' : ''}'),
              Text(l.pdf == null ? 'Sin PDF' : 'PDF: ${l.pdf!.nombre}',
                  style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
              if (rojo) Text(l.error!, style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
            ]),
          ),
          if (onPdf != null)
            IconButton(tooltip: 'Adjuntar PDF', icon: const Icon(Icons.attach_file), onPressed: onPdf),
          if (onQuitar != null)
            IconButton(tooltip: 'Quitar de la lista', icon: const Icon(Icons.close), onPressed: onQuitar),
        ]),
      ),
    );
  }
}
