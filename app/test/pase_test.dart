import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/screens/pase_screen.dart';

Map<String, dynamic> _datos(String estado) => {
      'id': 'x', 'tipo_movimiento': 'salida', 'tipo_operacion': 'caja', 'estado': estado, 'caja': 'A11',
      'tractocamion': null, 'operador': 'Juan', 'empresa': null, 'fecha': DateTime.now().toIso8601String(),
      'registro': 'Guardia', 'motivo_retencion': 'A11: RETENIDA', 'tiene_anomalia': false,
    };

void main() {
  testWidgets('El pase rojo (esperando) no se puede cerrar', (tester) async {
    await tester.pumpWidget(MaterialApp(home: PaseScreen(movimientoId: 'x', datosPrueba: _datos('pendiente_autorizacion'))));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('NO LIBERAR'), findsOneWidget);
    expect(find.text('Listo'), findsNothing);
    expect(find.textContaining('Esperando:'), findsOneWidget);
  });

  testWidgets('El pase verde sí se puede cerrar', (tester) async {
    await tester.pumpWidget(MaterialApp(home: PaseScreen(movimientoId: 'x', datosPrueba: _datos('confirmado'))));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('PUEDE SALIR'), findsOneWidget);
    expect(find.text('Listo'), findsOneWidget);
  });
}
