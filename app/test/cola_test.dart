import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stx_control_patio/data/cola.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('Distingue falta de señal de un rechazo del servidor', () {
    expect(esErrorDeRed(const SocketException('sin red')), isTrue);
    expect(esErrorDeRed(const PostgrestException(message: 'Una caja cargada requiere cliente')), isFalse);
    expect(esErrorDeRed(StorageException('fallo', statusCode: '403')), isFalse);
    expect(esErrorDeRed(StorageException('fallo de red')), isTrue);
  });

  test('Los pendientes se guardan en el teléfono y no se duplican', () async {
    SharedPreferences.setMockInitialValues({});
    final r = RegistroPendiente(
      id: 'abc',
      tipo: 'movimiento',
      descripcion: 'Entrada de caja C-1',
      payload: {'id': 'abc', 'firmas': {'guardia': {}, 'operador': {'nombre': 'Juan'}}},
      firmas: {'guardia': 'AAAA', 'operador': 'BBBB'},
    );
    final cola = ColaEnvios.instancia;
    await cola.agregar(r);
    await cola.agregar(r); // mismo id: no se duplica
    expect(cola.cantidad, 1);

    final guardado = (await SharedPreferences.getInstance()).getString('cola_envios')!;
    expect(guardado, contains('Entrada de caja C-1'));
    final leido = RegistroPendiente.desdeJson(r.aJson());
    expect(leido.id, 'abc');
    expect(leido.firmas['operador'], 'BBBB');

    await cola.descartar('abc');
    expect(cola.cantidad, 0);
  });

  test('Sin señal se usa la última copia local', () async {
    SharedPreferences.setMockInitialValues({});
    final enLinea = await CacheLocal.enLineaOLocal<List<int>>('lista', () async => [1, 2, 3],
        aJson: (r) => r, desdeJson: (j) => (j as List).cast<int>());
    expect(enLinea, [1, 2, 3]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final sinSenal = await CacheLocal.enLineaOLocal<List<int>>('lista', () async => throw const SocketException('x'),
        aJson: (r) => r, desdeJson: (j) => (j as List).cast<int>());
    expect(sinSenal, [1, 2, 3]);
  });
}
