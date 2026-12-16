import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositorio.dart';
import '../data/sesion.dart';
import '../data/tiempo_real.dart';
import '../util.dart';

/// Pase en pantalla completa: "PUEDE SALIR" (verde) o "NO LIBERAR" (rojo).
/// Regla de caseta: sin pase verde, la unidad no sale ni entra.
/// Se actualiza solo cuando el despachador autoriza o rechaza.
class PaseScreen extends StatefulWidget {
  final String movimientoId;

  /// Solo para vistas previas y pruebas: datos fijos en lugar de consultar Supabase.
  final Map<String, dynamic>? datosPrueba;
  const PaseScreen({super.key, required this.movimientoId, this.datosPrueba});

  @override
  State<PaseScreen> createState() => _PaseScreenState();
}

class _PaseScreenState extends State<PaseScreen> {
  Map<String, dynamic>? _p;
  String? _error;
  EscuchaCambios? _escucha;
  Timer? _reloj; // contador de espera y respaldo por si falla el tiempo real

  bool get _esperando => _p?['estado'] == 'pendiente_autorizacion';

  /// Solo el guardia queda bloqueado; admin y despachador pueden salir del pase.
  bool get _bloqueado => _esperando && Sesion.esGuardia;

  @override
  void initState() {
    super.initState();
    if (widget.datosPrueba != null) {
      _p = widget.datosPrueba;
      return;
    }
    _cargar();
    try {
      _escucha = EscuchaCambios('pase', ['movimientos', 'autorizaciones'], _cargar);
    } catch (_) {}
    var segundos = 0;
    _reloj = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_esperando) return;
      segundos++;
      if (segundos % 15 == 0) _cargar(); // respaldo cada 15 s
      setState(() {}); // actualiza el contador
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    _escucha?.cerrar();
    super.dispose();
  }

  String _tiempoEsperando() {
    final f = DateTime.tryParse('${_p?['fecha']}');
    if (f == null) return '';
    final d = DateTime.now().difference(f);
    final m = d.inMinutes, s = d.inSeconds % 60;
    return m >= 60 ? '${m ~/ 60} h ${m % 60} min' : '$m min ${dosDigitos(s)} s';
  }

  Future<void> _cargar() async {
    try {
      final r = await Supabase.instance.client.rpc('pase_movimiento', params: {'p_id': widget.movimientoId});
      if (!mounted) return;
      setState(() {
        _p = r == null ? null : Map<String, dynamic>.from(r as Map);
        _error = r == null ? 'No se encontró el movimiento' : null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Pase')),
        body: Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!)),
      );
    }
    final salida = p['tipo_movimiento'] == 'salida';
    final estado = p['estado'] as String;
    final (color, icono, titulo, subtitulo) = switch (estado) {
      'confirmado' => (
        const Color(0xFF1B7F3B),
        Icons.check_circle,
        salida ? 'PUEDE SALIR' : 'PUEDE ENTRAR',
        p['decision'] == 'autorizado' ? 'Autorizado por ${p['decidio']}' : 'Registro confirmado',
      ),
      'pendiente_autorizacion' => (
        const Color(0xFFC62828),
        Icons.do_not_disturb_on,
        'NO LIBERAR',
        'Esperando autorización',
      ),
      'rechazado' => (
        const Color(0xFF8E0000),
        Icons.block,
        salida ? 'RECHAZADA: NO SALE' : 'RECHAZADA: NO ENTRA',
        'Rechazó ${p['decidio'] ?? ''}',
      ),
      'conflicto' => (const Color(0xFFE65100), Icons.report_problem, 'NO LIBERAR', 'En revisión por el despachador'),
      _ => (Colors.blueGrey, Icons.info, 'DESCARTADO', 'Registro descartado'),
    };
    final unidades = [
      if (p['caja'] != null) ('Caja', p['caja'] as String),
      if (p['tractocamion'] != null) ('Tracto', p['tractocamion'] as String),
    ];
    final motivo = [
      if (estado == 'pendiente_autorizacion' && p['motivo_retencion'] != null) p['motivo_retencion'],
      if (estado == 'pendiente_autorizacion' && p['anomalia_sello'] != null) 'Sello: ${p['anomalia_sello']}',
      if (estado == 'pendiente_autorizacion' && p['tiene_anomalia'] == true) 'Anomalía en la inspección',
      if (estado == 'conflicto') p['motivo_conflicto'],
      if (p['motivo_decision'] != null) 'Motivo: ${p['motivo_decision']}',
    ].whereType<String>().join('\n');
    const blanco = TextStyle(color: Colors.white);

    // Mientras espera autorización, el pase no se puede cerrar
    return PopScope(
      canPop: !_bloqueado,
      onPopInvokedWithResult: (cerrado, _) {
        if (!cerrado) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('La unidad espera autorización. Esta pantalla se libera cuando el despachador decida.'),
            ),
          );
        }
      },
      child: Scaffold(
        backgroundColor: color,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 12),
                  Icon(icono, color: Colors.white, size: 110)
                      .animate(key: ValueKey(estado))
                      .scale(begin: const Offset(0.4, 0.4), curve: Curves.elasticOut, duration: 900.ms),
                  const SizedBox(height: 12),
                  Text(
                    titulo,
                    textAlign: TextAlign.center,
                    style: blanco.copyWith(fontSize: 40, fontWeight: FontWeight.w900, letterSpacing: 1),
                  ).animate(key: ValueKey('t$estado')).fadeIn(duration: 300.ms),
                  Text(subtitulo, textAlign: TextAlign.center, style: blanco.copyWith(fontSize: 18)),
                  if (estado == 'pendiente_autorizacion') ...[
                    const SizedBox(height: 14),
                    Text(
                      'Esperando: ${_tiempoEsperando()}',
                      textAlign: TextAlign.center,
                      style: blanco.copyWith(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Caseta en espera: no se registran otras entradas ni salidas de unidades hasta que el '
                      'despachador autorice o rechace. Si no responde, avísale por radio o teléfono.',
                      textAlign: TextAlign.center,
                      style: blanco.copyWith(fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white38),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (k, v) in unidades)
                          Text('$k  $v', style: blanco.copyWith(fontSize: 30, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        if (p['operador'] != null)
                          Text('Operador: ${p['operador']}', style: blanco.copyWith(fontSize: 16)),
                        if (p['empresa'] != null)
                          Text('Empresa: ${p['empresa']}', style: blanco.copyWith(fontSize: 16)),
                        Text(
                          '${salida ? 'Salida' : 'Entrada'} registrada ${fechaHora(DateTime.parse(p['fecha'] as String))}'
                          ' por ${p['registro'] ?? ''}',
                          style: blanco.copyWith(fontSize: 14),
                        ),
                        if (p['folio_intercambio'] != null)
                          Text('Intercambio folio ${p['folio_intercambio']}', style: blanco.copyWith(fontSize: 14)),
                        if (motivo.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(motivo, style: blanco.copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  if (!_bloqueado)
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: color),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Listo'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
