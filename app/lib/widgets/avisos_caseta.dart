import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Interruptor de la directora: recibir o no en su teléfono los avisos de
/// caseta (unidades esperando autorización e incidencias). Viene apagado.
class InterruptorAvisosCaseta extends StatefulWidget {
  const InterruptorAvisosCaseta({super.key});

  @override
  State<InterruptorAvisosCaseta> createState() => _InterruptorAvisosCasetaState();
}

class _InterruptorAvisosCasetaState extends State<InterruptorAvisosCaseta> {
  bool? _activo;
  bool _guardando = false;

  @override
  void initState() {
    super.initState();
    _leer();
  }

  Future<void> _leer() async {
    try {
      final r = await Supabase.instance.client.rpc('mis_avisos_caseta');
      if (mounted) setState(() => _activo = r == true);
    } catch (_) {
      if (mounted) setState(() => _activo = false);
    }
  }

  Future<void> _cambiar(bool v) async {
    setState(() {
      _guardando = true;
      _activo = v;
    });
    try {
      await Supabase.instance.client.rpc('cambiar_avisos_caseta', params: {'p_activo': v});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(v ? 'Te llegarán los avisos de caseta' : 'Ya no te llegarán los avisos de caseta')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _activo = !v);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('No se pudo guardar. Revisa tu conexión e intenta de nuevo.')));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activo = _activo ?? false;
    return Card(
      child: SwitchListTile(
        secondary: Icon(activo ? Icons.notifications_active : Icons.notifications_off_outlined,
            color: activo ? const Color(0xFF1E88E5) : null),
        title: const Text('Avisos de caseta en mi teléfono'),
        subtitle: const Text('Unidades esperando autorización e incidencias'),
        value: activo,
        onChanged: (_activo == null || _guardando) ? null : _cambiar,
      ),
    );
  }
}
