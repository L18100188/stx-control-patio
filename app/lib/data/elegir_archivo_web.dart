import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

typedef ArchivoElegido = ({String nombre, Uint8List bytes});

/// Abre el selector de archivos del navegador y lee el archivo elegido.
Future<ArchivoElegido?> elegirArchivo(List<String> extensiones) async {
  final r = await _elegir(extensiones, false);
  return r.isEmpty ? null : r.first;
}

/// Igual, pero se pueden elegir varios archivos.
Future<List<ArchivoElegido>> elegirArchivos(List<String> extensiones) => _elegir(extensiones, true);

Future<List<ArchivoElegido>> _elegir(List<String> extensiones, bool varios) {
  final c = Completer<List<ArchivoElegido>>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = varios
    ..accept = extensiones.map((e) => '.$e').join(',')
    ..style.display = 'none';
  void terminar(List<ArchivoElegido> r) {
    if (!c.isCompleted) c.complete(r);
    input.remove();
  }

  input.addEventListener(
      'change',
      ((web.Event _) {
        final lista = input.files;
        if (lista == null || lista.length == 0) return terminar(const []);
        Future.wait([
          for (var i = 0; i < lista.length; i++)
            if (lista.item(i) case final f?)
              f.arrayBuffer().toDart.then((b) => (nombre: f.name, bytes: b.toDart.asUint8List())),
        ]).then(terminar, onError: (Object _) => terminar(const []));
      }).toJS);
  input.addEventListener('cancel', ((web.Event _) => terminar(const [])).toJS);
  web.document.body!.append(input);
  input.click();
  return c.future;
}
