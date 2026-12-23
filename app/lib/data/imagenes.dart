import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Optimización de imágenes antes de subirlas (plan gratis de Supabase:
/// 1 GB de archivos y 5 GB de descarga al mes).

/// Reduce la imagen a [lado] px por el lado mayor y la guarda en JPG [calidad].
/// Si no se puede leer, o si la original ya pesa menos, regresa la original.
Uint8List optimizarImagen(Uint8List bytes, {int lado = 1600, int calidad = 70}) {
  if (bytes.length < 250 * 1024) return bytes; // ya es ligera: no se vuelve a comprimir
  try {
    final original = img.decodeImage(bytes);
    if (original == null) return bytes;
    final mayor = original.width > original.height ? original.width : original.height;
    final reducida = mayor > lado
        ? img.copyResize(original,
            width: original.width >= original.height ? lado : null,
            height: original.height > original.width ? lado : null,
            interpolation: img.Interpolation.average)
        : original;
    final jpg = img.encodeJpg(reducida, quality: calidad);
    return jpg.length < bytes.length ? jpg : bytes;
  } catch (_) {
    return bytes;
  }
}

/// Miniatura para listas (pesa ~15–30 KB): se descarga en lugar de la foto completa.
Uint8List? miniatura(Uint8List bytes, {int lado = 360}) {
  try {
    final original = img.decodeImage(bytes);
    if (original == null) return null;
    final m = img.copyResize(original,
        width: original.width >= original.height ? lado : null,
        height: original.height > original.width ? lado : null,
        interpolation: img.Interpolation.average);
    return img.encodeJpg(m, quality: 60);
  } catch (_) {
    return null;
  }
}

/// ¿Los bytes son una imagen JPG o PNG?
bool esImagen(Uint8List b) =>
    b.length > 4 &&
    ((b[0] == 0xFF && b[1] == 0xD8) || (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47));

/// Ruta de la miniatura de una foto: ot/x/fotos/id.jpg → ot/x/fotos/id_m.jpg
String rutaMiniatura(String ruta) {
  final punto = ruta.lastIndexOf('.');
  return '${punto < 0 ? ruta : ruta.substring(0, punto)}_m.jpg';
}
