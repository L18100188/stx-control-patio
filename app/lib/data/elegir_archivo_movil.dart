import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

typedef ArchivoElegido = ({String nombre, Uint8List bytes});

Future<ArchivoElegido?> elegirArchivo(List<String> extensiones) async {
  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: extensiones, withData: true);
  final f = r?.files.firstOrNull;
  if (f == null || f.bytes == null) return null;
  return (nombre: f.name, bytes: f.bytes!);
}
