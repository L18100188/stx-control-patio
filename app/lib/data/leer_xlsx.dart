import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Lector sencillo de .xlsx: la primera hoja como texto separado por
/// tabuladores. Sirve de respaldo cuando el paquete excel no puede abrir el
/// archivo (p. ej. hojas con formato aplicado a columnas enteras hasta XFD).
String leerXlsxComoTexto(List<int> bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  String? leer(String nombre) {
    final f = zip.findFile(nombre);
    if (f == null) return null;
    return _utf8(f.content as List<int>);
  }

  // Textos compartidos
  final compartidos = <String>[];
  final ss = leer('xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in XmlDocument.parse(ss).findAllElements('si')) {
      compartidos.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  // Primera hoja según el libro (si no, sheet1.xml)
  var ruta = 'xl/worksheets/sheet1.xml';
  final libro = leer('xl/workbook.xml');
  final rels = leer('xl/_rels/workbook.xml.rels');
  if (libro != null && rels != null) {
    final hoja = XmlDocument.parse(libro).findAllElements('sheet').firstOrNull;
    final id = hoja?.attributes.where((a) => a.name.local == 'id').firstOrNull?.value;
    final rel = XmlDocument.parse(rels).findAllElements('Relationship').where((r) => r.getAttribute('Id') == id).firstOrNull;
    final destino = rel?.getAttribute('Target');
    if (destino != null) ruta = destino.startsWith('/') ? destino.substring(1) : 'xl/$destino';
  }
  final hojaXml = leer(ruta);
  if (hojaXml == null) return '';

  int columna(String ref) {
    var n = 0;
    for (final c in ref.codeUnits) {
      if (c < 65 || c > 90) break;
      n = n * 26 + (c - 64);
    }
    return n - 1;
  }

  String valor(XmlElement c) {
    final t = c.getAttribute('t');
    if (t == 'inlineStr') return c.findAllElements('t').map((x) => x.innerText).join();
    final v = c.getElement('v')?.innerText ?? '';
    if (t == 's') return compartidos.elementAtOrNull(int.tryParse(v) ?? -1) ?? '';
    if (t == 'b') return v == '1' ? 'VERDADERO' : 'FALSO';
    final n = double.tryParse(v);
    if (t == null && n != null && n == n.roundToDouble() && n.abs() < 1e15) return n.toInt().toString();
    return v;
  }

  final lineas = <String>[];
  for (final fila in XmlDocument.parse(hojaXml).findAllElements('row')) {
    final celdas = <int, String>{};
    var i = 0;
    for (final c in fila.findElements('c')) {
      final r = c.getAttribute('r');
      final col = r == null ? i : columna(r);
      i = col + 1;
      final v = valor(c).replaceAll(RegExp(r'[\t\r\n]+'), ' ').trim();
      if (v.isNotEmpty) celdas[col] = v;
    }
    if (celdas.isEmpty) continue;
    final max = celdas.keys.reduce((a, b) => a > b ? a : b);
    lineas.add([for (var k = 0; k <= max; k++) celdas[k] ?? ''].join('\t'));
  }
  return lineas.join('\n');
}

String _utf8(List<int> b) {
  try {
    return const Utf8Decoder().convert(b);
  } catch (_) {
    return String.fromCharCodes(b);
  }
}
