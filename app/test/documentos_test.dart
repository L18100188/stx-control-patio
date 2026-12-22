import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/documentos_ot.dart';

void main() {
  for (final tipo in ['cotizacion', 'factura']) {
    testWidgets('El diálogo de $tipo se abre sin errores', (t) async {
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => showDialog<bool>(
              context: c,
              builder: (_) => DialogoDocumentoOt(otId: 'x', tipo: tipo, tareas: const []),
            ),
            child: const Text('abrir'),
          ),
        ),
      ));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Guardar'), findsOneWidget);
    });
  }
}
