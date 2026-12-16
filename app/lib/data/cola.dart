import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../widgets/fotos.dart';

/// ¿El error es por falta de conexión (y vale la pena reintentar)?
/// Los errores del servidor (datos inválidos, permisos) NO son de red.
bool esErrorDeRed(Object e) {
  if (e is PostgrestException) return false;
  if (e is AuthApiException) return false;
  if (e is StorageException) {
    final codigo = int.tryParse('${e.statusCode}');
    return codigo == null || codigo >= 500;
  }
  return true; // SocketException, ClientException, TimeoutException…
}

// =============================================================================
// Copia local de datos para trabajar sin señal
// =============================================================================
class CacheLocal {
  static Future<void> guardar(String clave, Object datos) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('cache_$clave', jsonEncode(datos));
    } catch (_) {}
  }

  static Future<dynamic> leer(String clave) async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getString('cache_$clave');
      return t == null ? null : jsonDecode(t);
    } catch (_) {
      return null;
    }
  }

  /// Intenta consultar en línea; si no hay señal, devuelve la última copia guardada.
  static Future<T> enLineaOLocal<T>(String clave, Future<T> Function() consulta,
      {required Object Function(T) aJson, required T Function(dynamic) desdeJson}) async {
    try {
      final r = await consulta();
      unawaited(guardar(clave, aJson(r)));
      return r;
    } catch (e) {
      if (!esErrorDeRed(e)) rethrow;
      final local = await leer(clave);
      if (local == null) rethrow;
      return desdeJson(local);
    }
  }
}

// =============================================================================
// Cola de registros pendientes de enviar
// =============================================================================
class RegistroPendiente {
  final String id;
  final String tipo; // movimiento | acceso
  final String descripcion;
  final Map<String, dynamic> payload;
  final Map<String, String> firmas; // firmante -> PNG en base64 (solo movimientos)
  final List<String> fotos; // fotos de evidencia en base64 (solo movimientos)
  final DateTime creado;
  int intentos;
  String? error; // último error del servidor (no de red)

  RegistroPendiente({
    required this.id,
    required this.tipo,
    required this.descripcion,
    required this.payload,
    this.firmas = const {},
    this.fotos = const [],
    DateTime? creado,
    this.intentos = 0,
    this.error,
  }) : creado = creado ?? DateTime.now();

  Map<String, dynamic> aJson() => {
        'id': id,
        'tipo': tipo,
        'descripcion': descripcion,
        'payload': payload,
        'firmas': firmas,
        'fotos': fotos,
        'creado': creado.toIso8601String(),
        'intentos': intentos,
        'error': error,
      };

  factory RegistroPendiente.desdeJson(Map<String, dynamic> m) => RegistroPendiente(
        id: m['id'] as String,
        tipo: m['tipo'] as String,
        descripcion: m['descripcion'] as String? ?? '',
        payload: Map<String, dynamic>.from(m['payload'] as Map),
        firmas: Map<String, String>.from((m['firmas'] as Map?) ?? const {}),
        fotos: List<String>.from((m['fotos'] as List?) ?? const []),
        creado: DateTime.parse(m['creado'] as String),
        intentos: (m['intentos'] as num?)?.toInt() ?? 0,
        error: m['error'] as String?,
      );
}

/// Guarda en el teléfono los registros que no se pudieron enviar y los
/// reenvía solos. Como cada registro tiene su id fijo, reenviar nunca duplica.
class ColaEnvios extends ChangeNotifier {
  ColaEnvios._();
  static final instancia = ColaEnvios._();

  static const _clave = 'cola_envios';
  final List<RegistroPendiente> _items = [];
  bool _cargada = false;
  bool _enviando = false;
  Timer? _reintento;

  List<RegistroPendiente> get pendientes => List.unmodifiable(_items);
  int get cantidad => _items.length;
  bool get enviando => _enviando;

  Future<void> iniciar() async {
    if (_cargada) return;
    _cargada = true;
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getString(_clave);
      if (t != null) {
        _items.addAll((jsonDecode(t) as List).map((m) => RegistroPendiente.desdeJson(Map<String, dynamic>.from(m as Map))));
      }
    } catch (_) {}
    notifyListeners();
    // Reintento automático cada 30 segundos mientras haya pendientes
    _reintento = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_items.isNotEmpty) enviar();
    });
    if (_items.isNotEmpty) unawaited(enviar());
  }

  Future<void> _guardar() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_clave, jsonEncode([for (final i in _items) i.aJson()]));
    } catch (_) {}
  }

  Future<void> agregar(RegistroPendiente r) async {
    if (_items.any((x) => x.id == r.id)) return;
    _items.add(r);
    await _guardar();
    notifyListeners();
  }

  Future<void> descartar(String id) async {
    _items.removeWhere((x) => x.id == id);
    await _guardar();
    notifyListeners();
  }

  /// Envía en orden. Se detiene al primer error de red (sigue sin señal).
  Future<int> enviar() async {
    if (_enviando || _items.isEmpty) return 0;
    _enviando = true;
    notifyListeners();
    var enviados = 0;
    try {
      for (final r in List.of(_items)) {
        try {
          await _enviarUno(r);
          _items.remove(r);
          enviados++;
        } catch (e) {
          r.intentos++;
          if (esErrorDeRed(e)) break;
          // El servidor lo rechazó: se queda en la lista con el motivo para revisarlo
          r.error = e is PostgrestException ? e.message : e.toString();
        }
      }
    } finally {
      await _guardar();
      _enviando = false;
      notifyListeners();
    }
    return enviados;
  }

  Future<void> _enviarUno(RegistroPendiente r) async {
    final db = Supabase.instance.client;
    if (r.tipo == 'movimiento') {
      final payload = Map<String, dynamic>.from(r.payload);
      final firmas = Map<String, dynamic>.from(payload['firmas'] as Map);
      for (final e in r.firmas.entries) {
        final ruta = 'firmas/${r.id}/${e.key}.png';
        await db.storage.from('evidencias').uploadBinary(
              ruta,
              Uint8List.fromList(base64Decode(e.value)),
              fileOptions: const FileOptions(contentType: 'image/png', upsert: true),
            );
        firmas[e.key] = {...Map<String, dynamic>.from(firmas[e.key] as Map), 'ruta': ruta};
      }
      payload['firmas'] = firmas;
      if (r.fotos.isNotEmpty) {
        payload['fotos'] = await subirFotos(
          r.id,
          [for (final f in r.fotos) Uint8List.fromList(base64Decode(f))],
          const Uuid().v4,
        );
      }
      await db.rpc('registrar_movimiento', params: {'p': payload});
    } else {
      await db.rpc('registrar_acceso', params: {'p': r.payload});
    }
  }

  @override
  void dispose() {
    _reintento?.cancel();
    super.dispose();
  }
}
