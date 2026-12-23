import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stx_control_patio/taller/analisis_screen.dart';
import 'package:stx_control_patio/taller/ordenes_screen.dart' show PermisosOt;
import 'package:stx_control_patio/theme.dart';

Map<String, dynamic> datosEjemplo() => {
      'rendimiento_minimo': 2.8,
      'kpis': {
        'km': 10927, 'ots': 6, 'cargas': 11, 'fallas': 5, 'litros': 7244.5, 'abiertas': 3, 'costo_mant': 9400,
        'dias_parada': 40.0, 'preventivas': 0, 'rendimiento': 2.59, 'retenciones': 2, 'cargas_bajas': 3,
        'costo_diesel': 157551.85, 'disponibilidad': 86.9, 'dias_promedio_taller': 20.0,
      },
      'rendimiento_unidades': [
        {'numero': '701', 'unidad_id': 'a', 'cargas': 3, 'litros': 908.4, 'km': 2937, 'rendimiento': 3.23, 'bajos': 0,
          'costo_diesel': 22710.0, 'costo_km': 7.73},
        {'numero': 'UNIDAD-LARGA-0702', 'unidad_id': 'b', 'cargas': 8, 'litros': 6336.1, 'km': 7990, 'rendimiento': 1.34,
          'bajos': 3, 'costo_diesel': 134841.85, 'costo_km': 16.88},
        {'numero': '703', 'unidad_id': 'c', 'cargas': 1, 'litros': 300, 'km': null, 'rendimiento': null, 'bajos': 0,
          'costo_diesel': 7000, 'costo_km': null},
      ],
      'rendimiento_operadores': [
        {'operador': 'Fernando Alvarado Hernández de la Garza', 'operador_id': 'x', 'cargas': 1, 'litros': 302.8, 'km': 1000,
          'rendimiento': 3.3, 'bajos': 0},
        {'operador': 'Operador Uno', 'operador_id': 'y', 'cargas': 2, 'litros': 923.5, 'km': 1553, 'rendimiento': 2.1, 'bajos': 2},
      ],
      'fallas_unidades': [
        {'numero': 'OT-T1', 'unidad_id': 'a', 'unidad_tipo': 'tractocamion', 'ots': 3, 'fallas': 3, 'preventivas': 0,
          'costo': 9400, 'dias_parada': 12.5, 'dias_entre_fallas': 20.0, 'ultimo_sistema': 'Frenos y aire',
          'costo_diesel': 1000, 'km': 500, 'costo_total_km': 20.8},
        {'numero': 'C-1', 'unidad_id': 'd', 'unidad_tipo': 'caja', 'ots': 1, 'fallas': 1, 'preventivas': 0, 'costo': 0,
          'dias_parada': 27.5, 'dias_entre_fallas': 61.0},
      ],
      'sin_fallas': ['701', 'ENT-1', 'ENT-2'],
      'sistemas': [
        {'sistema': 'Frenos y aire', 'fallas': 3, 'unidades': 1, 'costo': 9400},
        {'sistema': 'Sin clasificar', 'fallas': 2, 'unidades': 2, 'costo': 0},
      ],
      'meses': [
        for (final (m, r) in [('2026-07', 2.9), ('2026-08', null), ('2026-09', 3.1), ('2026-10', 2.5), ('2026-11', 2.7), ('2026-12', 2.6)])
          {'mes': m, 'rendimiento': r, 'litros': 1000, 'km': 2500, 'costo_diesel': 25000, 'ots': 1, 'fallas': 1, 'costo_mant': 4000},
      ],
    };

void main() {
  for (final (ancho, escala, modo) in [(340.0, 1.3, Brightness.light), (1000.0, 1.0, Brightness.dark)]) {
    testWidgets('Análisis sin desbordes: ancho $ancho', (tester) async {
      tester.view.physicalSize = Size(ancho, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: temaStx(modo),
        home: MediaQuery(
          data: MediaQueryData(size: Size(ancho, 2400), textScaler: TextScaler.linear(escala)),
          child: AnalisisTallerScreen(
            permisos: const PermisosOt(administra: true, autoriza: true),
            cargar: (_, _) async => datosEjemplo(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Hallazgos para mejorar'), findsOneWidget);
      expect(find.textContaining('UNIDAD-LARGA-0702'), findsWidgets);
      for (final vista in ['Rendimiento', 'Fallas', 'Operadores']) {
        await tester.ensureVisible(find.text(vista));
        await tester.pumpAndSettle();
        await tester.tap(find.text(vista));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: vista);
      }
      expect(find.text('Km/L por operador'), findsOneWidget);
    });
  }
}
