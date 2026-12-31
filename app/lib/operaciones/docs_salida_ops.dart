import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/elegir_archivo.dart';
import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import 'datos_ops.dart';

/// Estado de la revisión de documentos en la salida (lo que ve operaciones).
const estadosRevisionOps = {
  'pendiente': ('Caseta debe revisarlos', Color(0xFFEF6C00)),
  'ok': ('Revisados en caseta', Color(0xFF2E7D32)),
  'autorizada': ('Salida autorizada', Color(0xFF2E7D32)),
  'detenida': ('Salida detenida', Color(0xFFC62828)),
};

/// Documentos de salida (3.8.0): operaciones sube las fotos de lo que se le da al operador
/// y caseta compara cliente, línea de la caja, número de caja y placas antes de dejarlo salir.
class DocsSalidaOps extends StatefulWidget {
  final FuenteOps fuente;
  final Fila m;
  final bool opera;
  final VoidCallback alCambiar;
  const DocsSalidaOps({super.key, required this.fuente, required this.m, required this.opera, required this.alCambiar});

  @override
  State<DocsSalidaOps> createState() => _DocsSalidaOpsState();
}

class _DocsSalidaOpsState extends State<DocsSalidaOps> {
  late Future<List<Fila>> _docs = _cargar();
  bool _subiendo = false;

  Fila get m => widget.m;
  String get _id => '${m['id']}';
  bool get _espera => m['estado_op'] == 'pendiente' || m['estado_op'] == 'asignado';
  bool get _puede => (widget.opera || FuenteOps.comercial) && _espera;

  Future<List<Fila>> _cargar() async => (m['docs_salida'] as num? ?? 0) == 0
      ? const []
      : [for (final d in await widget.fuente.documentos(_id)) if (d['tipo'] == 'salida') d];

  @override
  void didUpdateWidget(DocsSalidaOps old) {
    super.didUpdateWidget(old);
    if (old.m != widget.m) _docs = _cargar();
  }

  Future<void> _subir({required bool camara}) async {
    String nombre;
    List<int> bytes;
    if (camara) {
      final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1800, maxHeight: 1800, imageQuality: 70);
      if (x == null) return;
      nombre = 'Documentos ${DateTime.now().millisecondsSinceEpoch}.jpg';
      bytes = await x.readAsBytes();
    } else {
      final a = await elegirArchivo(const ['pdf', 'jpg', 'jpeg', 'png', 'webp']);
      if (a == null) return;
      nombre = a.nombre;
      bytes = a.bytes;
    }
    if (!mounted) return;
    if (bytes.length > 5 * 1024 * 1024) {
      avisar(context, 'El archivo pesa más de 5 MB');
      return;
    }
    setState(() => _subiendo = true);
    try {
      await widget.fuente.subirDocumento(_id, 'salida', nombre, Uint8List.fromList(bytes));
      if (mounted) avisar(context, 'Foto subida');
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

  Future<void> _autorizar() async {
    final motivo = await pedirMotivo(context, 'Autorizar la salida', ayuda: 'Por qué sale aunque no coincida (queda registrado)');
    if (motivo == null || !mounted) return;
    if (await intentar(context, () => widget.fuente.resolverSalida(_id, 'autorizar', motivo), exito: 'Salida autorizada: se avisó a caseta')) {
      widget.alCambiar();
    }
  }

  Future<void> _revisarDeNuevo() async {
    if (await intentar(context, () => widget.fuente.resolverSalida(_id, 'revisar', 'Operaciones corrigió: revisa de nuevo'),
        exito: 'Se avisó a caseta para que revise de nuevo')) {
      widget.alCambiar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final estado = m['revision_salida'] as String? ?? 'pendiente';
    final e = estadosRevisionOps[estado]!;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 8),
      Text('Documentos de salida', style: tema.textTheme.titleMedium),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Etiqueta(e.$1, e.$2),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Caseta compara cliente, línea, caja y placas con estas fotos antes de la salida',
                    style: tema.textTheme.bodySmall),
              ),
            ]),
            if (m['revision_nota'] != null && estado != 'ok') ...[
              const SizedBox(height: 6),
              Text('${m['revision_nota']}', style: TextStyle(color: estado == 'detenida' ? e.$2 : null)),
            ],
            if (m['revision_motivo'] != null) Text('Motivo: ${m['revision_motivo']}'),
            if (m['revision_por'] != null) Text('${m['revision_por']}', style: tema.textTheme.bodySmall),
            FutureBuilder<List<Fila>>(
              future: _docs,
              builder: (context, snap) {
                final l = snap.data ?? const [];
                if (l.isEmpty) {
                  return const Padding(padding: EdgeInsets.only(top: 8), child: Text('Sin fotos todavía: caseta no lo deja salir'));
                }
                return Column(children: [
                  for (final d in l)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon('${d['ruta']}'.endsWith('.pdf') ? Icons.picture_as_pdf_outlined : Icons.photo_outlined),
                      title: Text('${d['nombre']}'),
                      subtitle: d['por_nombre'] == null ? null : Text('${d['por_nombre']}'),
                      onTap: () => _ver(d),
                      trailing: _puede
                          ? IconButton(
                              tooltip: 'Quitar',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                if (await intentar(context, () => widget.fuente.borrarDocumento('${d['id']}'))) widget.alCambiar();
                              },
                            )
                          : null,
                    ),
                ]);
              },
            ),
            if (_puede) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (!kIsWeb)
                  FilledButton.tonalIcon(
                    onPressed: _subiendo ? null : () => _subir(camara: true),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('Tomar foto'),
                  ),
                OutlinedButton.icon(
                  onPressed: _subiendo ? null : () => _subir(camara: false),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Subir archivo'),
                ),
                if (estado == 'detenida') ...[
                  FilledButton.icon(
                    onPressed: _revisarDeNuevo,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Ya corregí: revisar de nuevo'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _autorizar,
                    icon: const Icon(Icons.verified_user_outlined),
                    label: const Text('Autorizar salida'),
                  ),
                ],
              ]),
            ],
          ]),
        ),
      ),
    ]);
  }
}
