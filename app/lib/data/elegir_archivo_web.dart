import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

typedef ArchivoElegido = ({String nombre, Uint8List bytes});

/// Abre el selector de archivos del navegador y lee el archivo elegido.
Future<ArchivoElegido?> elegirArchivo(List<String> extensiones) {
  final c = Completer<ArchivoElegido?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = extensiones.map((e) => '.$e').join(',')
    ..style.display = 'none';
  void terminar(ArchivoElegido? r) {
    if (!c.isCompleted) c.complete(r);
    input.remove();
  }

  input.addEventListener(
      'change',
      ((web.Event _) {
        final f = input.files?.item(0);
        if (f == null) return terminar(null);
        f.arrayBuffer().toDart.then(
              (b) => terminar((nombre: f.name, bytes: b.toDart.asUint8List())),
              onError: (Object _) => terminar(null),
            );
      }).toJS);
  input.addEventListener('cancel', ((web.Event _) => terminar(null)).toJS);
  web.document.body!.append(input);
  input.click();
  return c.future;
}
