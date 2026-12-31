import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/elegir_archivo.dart';
import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import '../util.dart';
import 'datos_ops.dart';

/// Cierre del servicio en el detalle: precio, documentos (POD, carta porte,
/// factura, evidencias), listo para facturar y facturado con folio.
class CierreOps extends StatefulWidget {
  final FuenteOps fuente;
  final Fila m;
  final bool opera; // el despachador del área también sube el POD
  final VoidCallback alCambiar;
  const CierreOps({super.key, required this.fuente, required this.m, required this.opera, required this.alCambiar});

  @override
  State<CierreOps> createState() => _CierreOpsState();
}

class _CierreOpsState extends State<CierreOps> {
  late Future<List<Fila>> _docs = _cargar();
  bool _subiendo = false;

  // Los documentos de salida van en su propia sección
  Future<List<Fila>> _cargar() async => (widget.m['documentos'] as num? ?? 0) == 0
      ? const []
      : [for (final d in await widget.fuente.documentos('${widget.m['id']}')) if (d['tipo'] != 'salida') d];

  @override
  void didUpdateWidget(CierreOps old) {
    super.didUpdateWidget(old);
    if (old.m != widget.m) _docs = _cargar();
  }

  Fila get m => widget.m;
  String get _id => '${m['id']}';
  bool get _facturado => m['facturado'] == true;
  bool get _sube => (FuenteOps.comercial || widget.opera) && !_facturado;

  Future<void> _accion(Future<void> Function() a, {String? exito}) async {
    if (await intentar(context, a, exito: exito)) widget.alCambiar();
  }

  Future<void> _subir() async {
    final tipo = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('¿Qué documento subes?')),
        for (final e in tiposDocumentoOps.entries)
          ListTile(
            leading: Icon(e.key == 'pod' ? Icons.verified_outlined : Icons.description_outlined),
            title: Text(e.value),
            onTap: () => Navigator.pop(ctx, e.key),
          ),
      ]),
    );
    if (tipo == null || !mounted) return;
    final a = await elegirArchivo(const ['pdf', 'jpg', 'jpeg', 'png', 'webp']);
    if (a == null || !mounted) return;
    if (a.bytes.length > 5 * 1024 * 1024) {
      avisar(context, 'El archivo pesa más de 5 MB');
      return;
    }
    setState(() => _subiendo = true);
    try {
      await widget.fuente.subirDocumento(_id, tipo, a.nombre, a.bytes);
      if (mounted) avisar(context, '${tiposDocumentoOps[tipo]} subido');
      widget.alCambiar();
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _subiendo = false);
    }
  }

  Future<void> _ver(Fila d) async {
    try {
      final url = await widget.fuente.urlDocumento('${d['ruta']}');
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  Future<void> _precio() async {
    final c = TextEditingController(text: m['precio'] == null ? '' : '${m['precio']}');
    var moneda = m['moneda'] as String? ?? 'USD';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Precio al cliente'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(prefixText: '\$ ', labelText: 'Importe'),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'USD', label: Text('USD')), ButtonSegment(value: 'MXN', label: Text('MXN'))],
              selected: {moneda},
              onSelectionChanged: (s) => set(() => moneda = s.first),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok == true) await _accion(() => widget.fuente.precio(_id, leerDinero(c.text), moneda), exito: 'Precio guardado');
  }

  Future<void> _facturar() async {
    final folio = await pedirMotivo(context, 'Facturado', ayuda: 'Folio de la factura');
    if (folio != null) await _accion(() => widget.fuente.facturacion(_id, 'facturado', folio: folio), exito: 'Marcado como facturado');
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final s = semaforoDe(m);
    final entregado = m['estado_op'] == 'entregado';
    final podOk = m['pod_recibido'] == true || sinPodRequerido(m);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Text('Cierre y facturación', style: tema.textTheme.titleMedium)),
        if (s != null) Etiqueta(s.titulo, s.color),
      ]),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.attach_money),
              title: Text(m['precio'] == null ? 'Sin precio' : dinero(m['precio'], '${m['moneda'] ?? 'USD'}')),
              subtitle: const Text('Precio al cliente'),
              trailing: FuenteOps.comercial && !_facturado
                  ? IconButton(tooltip: 'Cambiar precio', icon: const Icon(Icons.edit_outlined), onPressed: _precio)
                  : null,
            ),
            const Divider(height: 1),
            Row(children: [
              Expanded(child: Text('Documentos', style: tema.textTheme.titleSmall)),
              if (_sube)
                TextButton.icon(
                  onPressed: _subiendo ? null : _subir,
                  icon: _subiendo
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.upload_file),
                  label: const Text('Subir'),
                ),
            ]),
            FutureBuilder<List<Fila>>(
              future: _docs,
              builder: (context, snap) {
                final docs = snap.data ?? const <Fila>[];
                if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                if (docs.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(entregado && !podOk ? 'Falta el POD firmado' : 'Sin documentos',
                        style: TextStyle(color: entregado && !podOk ? const Color(0xFF6A1B9A) : null)),
                  );
                }
                return Column(children: [
                  for (final d in docs)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon('${d['ruta']}'.endsWith('.pdf') ? Icons.picture_as_pdf_outlined : Icons.image_outlined),
                      title: Text('${tiposDocumentoOps[d['tipo']] ?? d['tipo']} · ${d['nombre'] ?? ''}', overflow: TextOverflow.ellipsis),
                      subtitle: Text([
                        if (DateTime.tryParse(texto(d['en'])) != null) fechaHora(DateTime.parse(texto(d['en'])).toLocal()),
                        if (d['por_nombre'] != null) '${d['por_nombre']}',
                      ].join(' · ')),
                      onTap: () => _ver(d),
                      trailing: _sube
                          ? IconButton(
                              tooltip: 'Borrar documento',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _accion(() => widget.fuente.borrarDocumento('${d['id']}'), exito: 'Documento borrado'),
                            )
                          : null,
                    ),
                ]);
              },
            ),
            const Divider(height: 1),
            const SizedBox(height: 8),
            if (m['facturado'] == true)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.receipt_long, color: Color(0xFF546E7A)),
                title: Text('Facturado · ${m['factura_folio'] ?? ''}'),
                subtitle: Text(m['facturado_en'] == null ? '' : fechaHora(DateTime.parse(texto(m['facturado_en'])).toLocal())),
                trailing: FuenteOps.factura
                    ? TextButton(
                        onPressed: () => _accion(() => widget.fuente.facturacion(_id, 'quitar_facturado')),
                        child: const Text('Quitar'))
                    : null,
              )
            else if (m['listo_facturar'] == true) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.task_alt, color: Color(0xFF2E7D32)),
                title: const Text('Listo para facturar'),
                subtitle: Text(m['listo_facturar_en'] == null ? '' : fechaHora(DateTime.parse(texto(m['listo_facturar_en'])).toLocal())),
                trailing: FuenteOps.comercial
                    ? TextButton(onPressed: () => _accion(() => widget.fuente.facturacion(_id, 'quitar_listo')), child: const Text('Quitar'))
                    : null,
              ),
              if (FuenteOps.factura)
                FilledButton.icon(onPressed: _facturar, icon: const Icon(Icons.receipt_long), label: const Text('Marcar facturado')),
            ] else if (FuenteOps.comercial)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton.icon(
                  onPressed: entregado && podOk
                      ? () => _accion(() => widget.fuente.facturacion(_id, 'listo'), exito: 'Listo para facturar')
                      : null,
                  icon: const Icon(Icons.task_alt),
                  label: Text(!entregado ? 'Listo para facturar (al entregar)' : (podOk ? 'Listo para facturar' : 'Listo para facturar (falta POD)')),
                ),
              ),
          ]),
        ),
      ),
    ]);
  }
}
