import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Escucha cambios en tablas de Supabase y llama a [alCambiar] (agrupando
/// varios cambios seguidos en uno solo). Llamar a [cerrar] al salir.
class EscuchaCambios {
  final RealtimeChannel _canal;
  Timer? _espera;

  EscuchaCambios(String nombre, List<String> tablas, VoidCallback alCambiar)
      : _canal = Supabase.instance.client.channel('$nombre-${DateTime.now().microsecondsSinceEpoch}') {
    for (final t in tablas) {
      _canal.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: t,
        callback: (_) {
          _espera?.cancel();
          _espera = Timer(const Duration(milliseconds: 800), alCambiar);
        },
      );
    }
    _canal.subscribe();
  }

  void cerrar() {
    _espera?.cancel();
    Supabase.instance.client.removeChannel(_canal);
  }
}
