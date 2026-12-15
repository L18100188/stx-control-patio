import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Recordatorio del conteo diario en el menú. No bloquea nada: solo avisa,
/// y se pone en rojo cuando ya pasó la hora límite.
class AvisoConteoDiario extends StatefulWidget {
  final VoidCallback onAbrir;
  const AvisoConteoDiario({super.key, required this.onAbrir});

  @override
  State<AvisoConteoDiario> createState() => _AvisoConteoDiarioState();
}

class _AvisoConteoDiarioState extends State<AvisoConteoDiario> {
  Map<String, dynamic>? _estado;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final r = await Supabase.instance.client.rpc('estado_conteo_hoy');
      if (mounted && r != null) setState(() => _estado = Map<String, dynamic>.from(r as Map));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final e = _estado;
    if (e == null || e['activo'] != true || e['hecho'] == true) return const SizedBox.shrink();
    final vencido = e['vencido'] == true;
    final color = vencido ? Colors.red : Colors.orange;
    final card = Card(
      color: color.withValues(alpha: 0.12),
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: color)),
      child: ListTile(
        onTap: widget.onAbrir,
        leading: Icon(Icons.fact_check_outlined, color: color, size: 30),
        title: Text(vencido ? 'Conteo de hoy ATRASADO' : 'Falta el conteo de patio de hoy',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(e['abierto'] == true
            ? 'Hay un conteo en curso: termínalo'
            : 'Hora límite: ${e['hora_limite']}${vencido ? ' · ya se avisó al despachador' : ''}'),
        trailing: FilledButton.tonal(onPressed: widget.onAbrir, child: const Text('Hacer')),
      ),
    );
    return vencido
        ? card.animate(onPlay: (c) => c.repeat(reverse: true)).tint(color: Colors.red, end: 0.06, duration: 900.ms)
        : card;
  }
}
