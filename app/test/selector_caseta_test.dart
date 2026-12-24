import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/data/repositorio.dart';
import 'package:stx_control_patio/screens/movimiento_screen.dart';
import 'package:stx_control_patio/widgets/selector_caseta.dart';

void main() {
  testWidgets('Selector de caseta: elige de la lista o escribe OTRA a mano', (tester) async {
    ItemCatalogo? valor;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, set) => SelectorCaseta(
            etiqueta: 'Línea',
            opciones: const [OpcionCaseta('1', 'STX'), OpcionCaseta('2', 'MILLENNIAL')],
            textoOtro: 'OTRA línea (escribir el nombre)',
            valor: valor,
            onCambio: (v) => set(() => valor = v),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Línea'));
    await tester.pumpAndSettle();
    expect(find.text('MILLENNIAL'), findsOneWidget);
    expect(find.text('OTRA línea (escribir el nombre)'), findsOneWidget);
    await tester.tap(find.text('MILLENNIAL'));
    await tester.pumpAndSettle();
    expect(valor?.id, '2');

    await tester.tap(find.text('MILLENNIAL'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'kirchoff');
    await tester.pump();
    expect(find.text('OTRO: usar «KIRCHOFF»'), findsOneWidget);
    await tester.tap(find.text('OTRO: usar «KIRCHOFF»'));
    await tester.pumpAndSettle();
    expect(valor?.nombre, 'KIRCHOFF');
    expect(esEscritoAMano(valor), isTrue);
    expect(find.text('Escrito a mano (no está en la lista)'), findsOneWidget);
  });

  testWidgets('Selector de caseta: agrupa propias/excepciones, permisionarios y otros', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SelectorCaseta(
          etiqueta: 'Empresa transportista',
          opciones: const [
            OpcionCaseta('1', 'STX', seccion: 'Propias y excepciones'),
            OpcionCaseta('2', 'JUAN PEREZ', seccion: 'Permisionarios'),
          ],
          textoOtro: 'OTRA empresa (escribir el nombre)',
          valor: null,
          onCambio: (_) {},
        ),
      ),
    ));
    await tester.tap(find.text('Empresa transportista'));
    await tester.pumpAndSettle();
    expect(find.text('Propias y excepciones'), findsOneWidget);
    expect(find.text('Permisionarios'), findsOneWidget);
    expect(find.text('Otros'), findsOneWidget);
  });

  testWidgets('Selector de caseta bloqueado: no abre la lista', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SelectorCaseta(
          etiqueta: 'Línea (dueña) de la caja',
          opciones: [OpcionCaseta('1', 'STX'), OpcionCaseta('2', 'PURE')],
          textoOtro: 'OTRA',
          valor: ItemCatalogo('1', 'STX'),
          onCambio: _nada,
          bloqueadoPor: 'Fija: es la caja registrada por taller',
        ),
      ),
    ));
    expect(find.text('Fija: es la caja registrada por taller'), findsOneWidget);
    await tester.tap(find.text('STX'));
    await tester.pumpAndSettle();
    expect(find.text('PURE'), findsNothing);
  });

  for (final tipo in TipoMovimiento.values) {
    testWidgets('Pantalla de ${tipo.name} se dibuja sin errores', (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: MovimientoScreen(tipo: tipo)));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Operador'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Empresa transportista'), findsOneWidget);
      if (tipo == TipoMovimiento.entrada) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Línea (dueña) de la caja *'), findsOneWidget);
        expect(find.byTooltip('Elegir de las registradas por taller'), findsWidgets);
      }
      expect(tester.takeException(), isNull);
    });
  }
}

void _nada(ItemCatalogo? _) {}
