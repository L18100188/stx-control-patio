import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `setState(() => _x = algoQueDevuelveFuture())` rompe la recarga de pantallas
/// ("setState() callback argument returned a Future"). Se debe usar llaves.
void main() {
  test('Ningún setState asigna directamente una consulta (Future)', () {
    final patron = RegExp(r'setState\(\(\) => _\w+ = (_cargar|_repo|DatosTaller)');
    final malos = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final lineas = f.readAsLinesSync();
      for (final (i, l) in lineas.indexed) {
        if (patron.hasMatch(l)) malos.add('${f.path}:${i + 1}');
      }
    }
    expect(malos, isEmpty, reason: 'Usar setState(() { _x = ...; })');
  });
}
