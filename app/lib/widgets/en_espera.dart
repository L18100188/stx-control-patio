import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/tiempo_real.dart';
import '../screens/pase_screen.dart';
import '../util.dart';

/// Unidades esperando autorización y las decididas en las últimas 3 horas.
/// Para la caseta: tocar una abre su pase (verde o rojo).
class UnidadesEnEspera extends StatefulWidget {
  const UnidadesEnEspera({super.key});

  @override
  State<UnidadesEnEspera> createState() => _UnidadesEnEsperaState();
}

class _UnidadesEnEsperaState extends State<UnidadesEnEspera> {
  List<Map<String, dynamic>> _lista = [];
  EscuchaCambios? _escucha;

  @override
  void initState() {
    super.initState();
    _cargar();
    try {
      _escucha = EscuchaCambios('espera', ['movimientos', 'autorizaciones'], _cargar);
    } catch (_) {}
  }

  @override
  void dispose() {
    _escucha?.cerrar();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final r = await Supabase.instance.client.rpc('unidades_en_espera');
      if (!mounted) return;
      setState(() {
        _lista = [for (final m in r as List) Map<String, dynamic>.from(m as Map)];
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_lista.isEmpty) return const SizedBox.shrink();
    final tema = Theme.of(context);
    final esperando = _lista.where((p) => p['estado'] == 'pendiente_autorizacion' || p['estado'] == 'conflicto').length;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.hourglass_top, color: Colors.deepOrange),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  esperando > 0 ? '$esperando unidad(es) esperando autorización' : 'Decisiones recientes',
                  style: tema.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ]),
            const SizedBox(height: 4),
            for (final p in _lista.take(6)) _Fila(p: p),
          ],
        ),
      ),
    ).animate().fadeIn().slideY(begin: -0.1);
  }
}

class _Fila extends StatelessWidget {
  final Map<String, dynamic> p;
  const _Fila({required this.p});

  @override
  Widget build(BuildContext context) {
    final salida = p['tipo_movimiento'] == 'salida';
    final (color, texto) = switch (p['estado']) {
      'confirmado' => (Colors.green.shade700, salida ? 'PUEDE SALIR' : 'PUEDE ENTRAR'),
      'rechazado' => (Colors.red.shade900, salida ? 'RECHAZADA · NO SALE' : 'RECHAZADA · NO ENTRA'),
      'conflicto' => (Colors.deepOrange, 'EN REVISIÓN · NO LIBERAR'),
      _ => (Colors.red, 'ESPERANDO · NO LIBERAR'),
    };
    final unidad = [p['caja'], p['tractocamion']].whereType<String>().join(' / ');
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      onTap: () => Navigator.push(
          context, MaterialPageRoute<void>(builder: (_) => PaseScreen(movimientoId: p['id'] as String))),
      leading: Icon(salida ? Icons.logout_rounded : Icons.login_rounded, color: color),
      title: Text(unidad, style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text('${salida ? 'Salida' : 'Entrada'} · ${hora(DateTime.parse(p['fecha'] as String))}'),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
        child: Text(texto, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
      ),
    );
  }
}
