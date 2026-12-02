import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/theme.dart';

void main() {
  testWidgets('Un botón dentro de una fila de lista se puede dibujar', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: temaStx(Brightness.light),
      home: Scaffold(
        body: ListView(children: [
          Card(
            child: ListTile(
              title: const Text('Ana Oficina'),
              trailing: FilledButton(onPressed: () {}, child: const Text('Entrada')),
            ),
          ),
        ]),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('Ana Oficina'), findsOneWidget);
    expect(tester.getSize(find.byType(FilledButton)).width, lessThan(200));
  });
}
