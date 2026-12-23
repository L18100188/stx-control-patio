import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stx_control_patio/data/imagenes.dart';

void main() {
  // Foto "de teléfono": 4000×3000 con ruido para que pese.
  Uint8List foto() {
    final i = img.Image(width: 4000, height: 3000);
    for (var y = 0; y < 3000; y += 3) {
      for (var x = 0; x < 4000; x += 3) {
        i.setPixelRgb(x, y, (x * 7 + y) % 256, (x + y * 5) % 256, (x * y) % 256);
      }
    }
    return img.encodePng(i);
  }

  test('La foto se reduce a 1600 px en JPG y pesa mucho menos', () {
    final original = foto();
    final r = optimizarImagen(original);
    final d = img.decodeImage(r)!;
    expect(d.width, 1600);
    expect(d.height, 1200);
    expect(r[0], 0xFF); // JPG
    expect(r.length, lessThan(original.length ~/ 3));
  });

  test('La miniatura mide 360 px', () {
    final m = miniatura(foto())!;
    expect(img.decodeImage(m)!.width, 360);
  });

  test('Lo que no es imagen se queda igual', () {
    final pdf = Uint8List.fromList(List.filled(300 * 1024, 37));
    expect(identical(optimizarImagen(pdf), pdf), isTrue);
    expect(esImagen(pdf), isFalse);
  });

  test('Ruta de la miniatura', () {
    expect(rutaMiniatura('ot/1/fotos/abc.jpg'), 'ot/1/fotos/abc_m.jpg');
    expect(rutaMiniatura('ot/1/fotos/abc.png'), 'ot/1/fotos/abc_m.jpg');
  });
}
