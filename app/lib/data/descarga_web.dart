import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

bool get puedeDescargar => true;

void descargarArchivo(String nombre, List<int> bytes, String tipo) {
  final blob = web.Blob([Uint8List.fromList(bytes).toJS].toJS, web.BlobPropertyBag(type: tipo));
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = nombre;
  web.document.body!.append(a);
  a.click();
  a.remove();
  web.URL.revokeObjectURL(url);
}
