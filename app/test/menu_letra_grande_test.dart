import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stx_control_patio/models/perfil.dart';
import 'package:stx_control_patio/screens/home_screen.dart';
import 'package:stx_control_patio/theme.dart';
import 'package:stx_control_patio/widgets/fallas_entrada.dart';
import 'package:stx_control_patio/data/repositorio.dart';

/// El menú y los avisos no deben desbordarse en teléfonos chicos con letra grande.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final (ancho, escala) in [(320.0, 1.25), (360.0, 1.25), (412.0, 1.0), (1100.0, 1.25)]) {
    testWidgets('Menú sin desbordes: ancho $ancho, letra x$escala', (tester) async {
      tester.view.physicalSize = Size(ancho, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const perfil = Perfil(id: 'x', nombre: 'Guardia Matutino', rol: Rol.admin, puedeAutorizar: true, activo: true);
      await tester.pumpWidget(MaterialApp(
        theme: temaStx(Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(size: Size(ancho, 900), textScaler: TextScaler.linear(escala)),
          child: const HomeScreen(perfil: perfil),
        ),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      expect(find.text('Entrada de unidad'), findsOneWidget);
    });
  }

  testWidgets('El aviso de fallas no se sale de la pantalla', (tester) async {
    tester.view.physicalSize = const Size(340, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const u = UnidadDentro(id: 'x', tipo: 'caja', numero: 'A11', ubicacion: 'patio', anomaliasEntrada: 1,
        detalleAnomalias: '14. Piso (roto)', autorizoEntrada: 'Despachador2', motivoAutorizacion: 'Es propia');
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(340, 600), textScaler: TextScaler.linear(1.25)),
        child: const Scaffold(body: Padding(padding: EdgeInsets.all(16),
            child: FallasEntrada(u: u, titulo: 'Esta caja entró con fallas: revisa si sale igual'))),
      ),
    ));
    expect(tester.takeException(), isNull);
  });
}
