import 'package:excel/excel.dart' as xls;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Se genera un Excel con una sola hoja y acentos', () {
    final libro = xls.Excel.createExcel();
    final hoja = libro['Movimientos'];
    libro.setDefaultSheet('Movimientos');
    for (final n in libro.tables.keys.toList()) {
      if (n != 'Movimientos') libro.delete(n);
    }
    hoja.appendRow([xls.TextCellValue('Condición'), xls.TextCellValue('Vacía')]);
    final bytes = libro.encode()!;
    final leido = xls.Excel.decodeBytes(bytes);
    expect(leido.tables.keys, ['Movimientos']);
    expect(leido.tables['Movimientos']!.rows.first.last!.value.toString(), 'Vacía');
  });
}
