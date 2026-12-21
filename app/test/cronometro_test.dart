import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/ot_comun.dart';

Widget _app(Widget w) => MaterialApp(home: Scaffold(body: Center(child: w)));
Future<void> _esperar(WidgetTester t, int ms) => t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));

void main() {
  testWidgets('Cronómetro: al empezar corre desde lo trabajado y al pausar se detiene', (tester) async {
    // Tarea en cola: no corre
    await tester.pumpWidget(_app(const Cronometro(minutosBase: 0, corriendo: false)));
    expect(find.text('0 min'), findsOneWidget);

    // Pasa un rato y se empieza: arranca en 0:00:00, no desde que se abrió la pantalla
    await _esperar(tester, 2100);
    await tester.pumpWidget(_app(const Cronometro(minutosBase: 0.0001, corriendo: true)));
    expect(find.text('0:00:00'), findsOneWidget);

    // Y avanza
    await _esperar(tester, 1200);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0:00:01'), findsOneWidget);

    // Se pausa con 12 minutos trabajados: se queda quieto
    await tester.pumpWidget(_app(const Cronometro(minutosBase: 12, corriendo: false)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('12 min'), findsOneWidget);
  });
}
