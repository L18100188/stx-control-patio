import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stx_control_patio/models/perfil.dart';
import 'package:stx_control_patio/screens/home_screen.dart';
import 'package:stx_control_patio/taller/unidades_screen.dart';
import 'package:stx_control_patio/theme.dart';

Widget _app(double ancho, double escala, Widget hijo) => MaterialApp(
      theme: temaStx(Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(size: Size(ancho, 900), textScaler: TextScaler.linear(escala)),
        child: hijo,
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('Permisos de taller por rol', () {
    Perfil p(Rol r, [List<String> m = const []]) =>
        Perfil(id: 'x', nombre: 'X', rol: r, puedeAutorizar: false, activo: true, modulos: m);
    expect(p(Rol.taller, ['taller']).administraTaller, isTrue);
    expect(p(Rol.mecanico, ['taller']).administraTaller, isFalse);
    expect(p(Rol.mecanico, ['taller']).tieneTaller, isTrue);
    expect(p(Rol.direccion, ['taller']).puedeVerReportes, isTrue);
    expect(p(Rol.despachador).tieneTaller, isFalse);
    expect(p(Rol.despachador, ['taller']).tieneTaller, isTrue);
    expect(p(Rol.admin).administraTaller, isTrue);
    expect(p(Rol.mecanico, ['taller']).puedeOperar, isFalse);
    final dir = p(Rol.direccion, ['taller']);
    expect(dir.esAdmin && dir.administraTaller && dir.autorizaAnomalias && dir.puedeSupervisar, isTrue);
    expect(dir.rolTexto, 'Director(a)');
    expect(p(Rol.taller, ['taller']).esAdmin, isFalse);
    expect(() => Perfil.desdeMapa({'id': 'x', 'nombre': 'X', 'rol': 'rol_futuro'}),
        throwsA(isA<RolDesconocido>()));
    expect(Perfil.desdeMapa({'id': 'x', 'nombre': 'X', 'rol': 'mecanico'}).rol, Rol.mecanico);
    // Diésel: taller y admin cargan; el guardia solo con el módulo; el mecánico nunca
    expect(p(Rol.taller, ['taller', 'diesel']).cargaDiesel, isTrue);
    expect(p(Rol.admin).cargaDiesel, isTrue);
    expect(p(Rol.caseta).cargaDiesel, isFalse);
    expect(p(Rol.caseta, ['diesel']).cargaDiesel, isTrue);
    expect(p(Rol.caseta, ['diesel']).administraTaller, isFalse);
    expect(p(Rol.mecanico, ['taller', 'diesel']).cargaDiesel, isFalse);
  });

  for (final (ancho, escala) in [(320.0, 1.25), (412.0, 1.0)]) {
    testWidgets('Menú de taller sin desbordes: ancho $ancho', (tester) async {
      tester.view.physicalSize = Size(ancho, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const perfil =
          Perfil(id: 'x', nombre: 'Jefe de taller', rol: Rol.taller, puedeAutorizar: false, activo: true, modulos: ['taller']);
      await tester.pumpWidget(_app(ancho, escala, const HomeScreen(perfil: perfil)));
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      expect(find.text('Unidades de STX'), findsOneWidget);
      expect(find.text('Personal de taller'), findsOneWidget);
      expect(find.text('Entrada de unidad'), findsNothing);
    });

    testWidgets('Alta de unidad sin desbordes: ancho $ancho', (tester) async {
      tester.view.physicalSize = Size(ancho, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(ancho, escala, const UnidadFormScreen()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Capacidad del tanque (litros)'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Capacidad del tanque (litros)'), findsOneWidget);
      expect(find.text('B1 / Transfer'), findsOneWidget);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Caja'));
      await tester.pump();
      expect(find.text('Capacidad del tanque (litros)'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Admin: secciones Caseta, Taller y Admin abajo en el teléfono', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const perfil = Perfil(id: 'x', nombre: 'Admin', rol: Rol.admin, puedeAutorizar: true, activo: true);
    await tester.pumpWidget(_app(412, 1.25, const HomeScreen(perfil: perfil)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Entrada de unidad'), findsOneWidget);
    expect(find.text('Unidades de STX'), findsNothing);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Taller')));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Unidades de STX'), findsOneWidget);
    expect(find.text('Entrada de unidad'), findsNothing);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Admin')));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Usuarios'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Admin en PC: menú lateral', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const perfil = Perfil(id: 'x', nombre: 'Admin', rol: Rol.admin, puedeAutorizar: true, activo: true);
    await tester.pumpWidget(_app(1280, 1.0, const HomeScreen(perfil: perfil)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Taller'), findsWidgets);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Caseta'), findsOneWidget);
    // Encoger el menú: quedan solo los íconos, sin desbordes durante la animación
    await tester.tap(find.byTooltip('Encoger menú'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(find.text('Caseta'), findsNothing);
    expect(find.byTooltip('Taller'), findsOneWidget);
    await tester.tap(find.byTooltip('Mostrar menú'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(find.text('Caseta'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Guardia: sin barra de secciones', (tester) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const perfil = Perfil(id: 'x', nombre: 'Guardia', rol: Rol.caseta, puedeAutorizar: false, activo: true);
    await tester.pumpWidget(_app(360, 1.25, const HomeScreen(perfil: perfil)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Entrada de unidad'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Directora: interruptor de avisos de caseta, solo para ella', (tester) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const dir = Perfil(id: 'x', nombre: 'Directora', rol: Rol.direccion, puedeAutorizar: false, activo: true,
        modulos: ['taller']);
    await tester.pumpWidget(_app(360, 1.25, const HomeScreen(perfil: dir)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Admin'), findsWidgets); // tiene la sección de administración
    await tester.scrollUntilVisible(find.text('Avisos de caseta en mi teléfono'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(tester.takeException(), isNull);

    const admin = Perfil(id: 'y', nombre: 'Jefe', rol: Rol.admin, puedeAutorizar: false, activo: true);
    await tester.pumpWidget(_app(360, 1.25, const HomeScreen(perfil: admin)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Avisos de caseta en mi teléfono'), findsNothing);
  });

  testWidgets('Mecánico: solo Mis tareas y Órdenes abiertas, sin desbordes', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const mec = Perfil(id: 'm', nombre: 'Mecánico', rol: Rol.mecanico, puedeAutorizar: false, activo: true,
        modulos: ['taller']);
    await tester.pumpWidget(_app(320, 1.25, const HomeScreen(perfil: mec)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Mis tareas'), findsOneWidget);
    expect(find.text('Órdenes abiertas'), findsOneWidget);
    expect(find.text('Unidades de STX'), findsNothing);
    expect(find.text('Patio'), findsNothing);
    expect(find.text('Tablero de taller'), findsNothing);
    expect(find.text('Por autorizar'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Jefe de taller: órdenes y tablero; directora: por autorizar', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const jefe = Perfil(id: 'j', nombre: 'Jefe', rol: Rol.taller, puedeAutorizar: false, activo: true,
        modulos: ['taller']);
    await tester.pumpWidget(_app(412, 1.0, const HomeScreen(perfil: jefe)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Órdenes de trabajo'), findsOneWidget);
    expect(find.text('Tablero de taller'), findsOneWidget);
    expect(find.text('Por autorizar'), findsNothing);
    expect(tester.takeException(), isNull);

    const dir = Perfil(id: 'd', nombre: 'Directora', rol: Rol.direccion, puedeAutorizar: false, activo: true,
        modulos: ['taller']);
    await tester.pumpWidget(_app(412, 1.0, const HomeScreen(perfil: dir)));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Taller')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Por autorizar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
