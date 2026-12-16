import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Fotos tomadas en pantalla, antes de enviarlas.
class FotosCtrl extends ChangeNotifier {
  final int maximo;
  FotosCtrl({this.maximo = 6});

  final List<Uint8List> fotos = [];

  bool get vacia => fotos.isEmpty;
  bool get llena => fotos.length >= maximo;

  void agregar(Uint8List f) {
    if (llena) return;
    fotos.add(f);
    notifyListeners();
  }

  void quitar(int i) {
    fotos.removeAt(i);
    notifyListeners();
  }
}

/// Extensión según el contenido (la cámara da JPG; en la PC puede ser PNG).
String extensionFoto(Uint8List b) =>
    b.length > 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 ? 'png' : 'jpg';
String tipoFoto(Uint8List b) => extensionFoto(b) == 'png' ? 'image/png' : 'image/jpeg';

/// Sube las fotos a Storage y devuelve lo que va en el registro: [{"id", "ruta"}].
Future<List<Map<String, String>>> subirFotos(String carpeta, List<Uint8List> fotos, String Function() nuevoId) async {
  final st = Supabase.instance.client.storage.from('evidencias');
  final salida = <Map<String, String>>[];
  for (final (i, f) in fotos.indexed) {
    final ruta = 'fotos/$carpeta/${i + 1}.${extensionFoto(f)}';
    await st.uploadBinary(ruta, f, fileOptions: FileOptions(contentType: tipoFoto(f), upsert: true));
    salida.add({'id': nuevoId(), 'ruta': ruta});
  }
  return salida;
}

/// Botones para tomar fotos y miniaturas de las tomadas.
class CampoFotos extends StatelessWidget {
  final FotosCtrl ctrl;
  final String titulo;
  final String? ayuda;
  final bool obligatoria;
  final bool mostrarError;

  const CampoFotos({
    super.key,
    required this.ctrl,
    this.titulo = 'Fotos de evidencia',
    this.ayuda,
    this.obligatoria = false,
    this.mostrarError = false,
  });

  Future<void> _tomar(BuildContext context, ImageSource origen) async {
    try {
      final x = await ImagePicker().pickImage(source: origen, maxWidth: 1280, maxHeight: 1280, imageQuality: 65);
      if (x == null) return;
      final bytes = await x.readAsBytes();
      if (bytes.length > 2 * 1024 * 1024) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('La foto es muy pesada (máximo 2 MB)')));
        }
        return;
      }
      ctrl.agregar(bytes);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo tomar la foto: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final error = mostrarError && obligatoria && ctrl.vacia;
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: error ? tema.colorScheme.error : tema.colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.photo_camera_outlined, color: tema.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$titulo${obligatoria ? ' *' : ''} (${ctrl.fotos.length}/${ctrl.maximo})',
                      style: tema.textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              if (ayuda != null) ...[
                const SizedBox(height: 4),
                Text(ayuda!, style: tema.textTheme.bodySmall?.copyWith(color: obligatoria ? Colors.orange.shade800 : null)),
              ],
              if (ctrl.fotos.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, f) in ctrl.fotos.indexed)
                      Stack(
                        children: [
                          GestureDetector(
                            onTap: () => verFoto(context, Image.memory(f)),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.memory(f, width: 84, height: 84, fit: BoxFit.cover),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: InkWell(
                              onTap: () => ctrl.quitar(i),
                              child: Container(
                                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                                padding: const EdgeInsets.all(2),
                                child: const Icon(Icons.close, color: Colors.white, size: 18),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: ctrl.llena ? null : () => _tomar(context, kIsWeb ? ImageSource.gallery : ImageSource.camera),
                    icon: Icon(kIsWeb ? Icons.upload_file : Icons.photo_camera),
                    label: Text(kIsWeb ? 'Agregar foto' : 'Tomar foto'),
                  ),
                  if (!kIsWeb)
                    OutlinedButton.icon(
                      onPressed: ctrl.llena ? null : () => _tomar(context, ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Galería'),
                    ),
                ],
              ),
              if (error)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Toma al menos una foto', style: TextStyle(color: tema.colorScheme.error, fontSize: 12)),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Foto en pantalla completa, con zoom.
void verFoto(BuildContext context, Widget imagen) {
  showDialog<void>(
    context: context,
    builder: (c) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(child: InteractiveViewer(maxScale: 5, child: Center(child: imagen))),
          Positioned(
            right: 8,
            top: 8,
            child: IconButton.filledTonal(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
          ),
        ],
      ),
    ),
  );
}

/// Fotos ya guardadas de un movimiento o una incidencia.
class FotosGuardadas extends StatefulWidget {
  final String? movimientoId;
  final String? incidenciaId;
  const FotosGuardadas({super.key, this.movimientoId, this.incidenciaId});

  @override
  State<FotosGuardadas> createState() => _FotosGuardadasState();
}

class _FotosGuardadasState extends State<FotosGuardadas> {
  late final Future<List<(Uint8List?, bool)>> _fotos = _cargar();

  Future<List<(Uint8List?, bool)>> _cargar() async {
    final db = Supabase.instance.client;
    final lista = await db.rpc(
      'fotos_de',
      params: {'p_movimiento': widget.movimientoId, 'p_incidencia': widget.incidenciaId},
    ) as List;
    final salida = <(Uint8List?, bool)>[];
    for (final f in lista.cast<Map<String, dynamic>>()) {
      if (f['borrada'] == true || f['ruta'] == null) {
        salida.add((null, true));
        continue;
      }
      try {
        salida.add((await db.storage.from('evidencias').download(f['ruta'] as String), false));
      } catch (_) {
        salida.add((null, false));
      }
    }
    return salida;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<(Uint8List?, bool)>>(
      future: _fotos,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator());
        }
        final fotos = snap.data ?? const [];
        if (fotos.isEmpty) return const SizedBox.shrink();
        final borradas = fotos.where((f) => f.$2).length;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('📷 Fotos de evidencia (${fotos.length})', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final bytes in fotos.map((f) => f.$1).nonNulls)
                    GestureDetector(
                      onTap: () => verFoto(context, Image.memory(bytes)),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(bytes, width: 96, height: 96, fit: BoxFit.cover),
                      ),
                    ),
                ],
              ),
              if (borradas > 0)
                Text(
                  '$borradas foto(s) ya se enviaron por correo y se borraron del sistema.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        );
      },
    );
  }
}
