import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Tarjeta con las cifras reales del patio (vista v_resumen_patio).
class ResumenPatio extends StatefulWidget {
  const ResumenPatio({super.key});

  @override
  State<ResumenPatio> createState() => _ResumenPatioState();
}

class _ResumenPatioState extends State<ResumenPatio> {
  late Future<Map<String, dynamic>> _datos = _cargar();

  Future<Map<String, dynamic>> _cargar() =>
      Supabase.instance.client.from('v_resumen_patio').select().single();

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FutureBuilder<Map<String, dynamic>>(
          future: _datos,
          builder: (context, snap) {
            final encabezado = Row(
              children: [
                Text('Resumen del patio', style: tema.textTheme.titleMedium),
                const Spacer(),
                IconButton(
                  tooltip: 'Actualizar',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => setState(() {
                    _datos = _cargar();
                  }),
                ),
              ],
            );
            if (snap.connectionState != ConnectionState.done) {
              return Column(children: [
                encabezado,
                const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()),
              ]);
            }
            if (snap.hasError) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                encabezado,
                Text('No se pudo cargar: ${snap.error}', style: TextStyle(color: tema.colorScheme.error)),
              ]);
            }
            final d = snap.data!;
            final hora = DateTime.parse(d['actualizado_en'] as String).toLocal();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                encabezado,
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _Cifra('Cajas en patio', d['cajas_en_patio']),
                    _Cifra('Cargadas', d['cajas_cargadas']),
                    _Cifra('Vacías', d['cajas_vacias']),
                    _Cifra('Tractos', d['tractos_en_patio']),
                    _Cifra('En taller', d['en_taller']),
                    _Cifra('Retenidas', d['retenidas'], alerta: true),
                    _Cifra('Por autorizar', d['pendientes_autorizacion'], alerta: true),
                    _Cifra('Conflictos', d['conflictos'], alerta: true),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Actualizado ${hora.hour.toString().padLeft(2, '0')}:'
                  '${hora.minute.toString().padLeft(2, '0')}',
                  style: tema.textTheme.bodySmall,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Cifra extends StatelessWidget {
  final String etiqueta;
  final Object? valor;
  final bool alerta;

  const _Cifra(this.etiqueta, this.valor, {this.alerta = false});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final n = (valor as num?) ?? 0;
    final color = alerta && n > 0 ? tema.colorScheme.error : tema.colorScheme.onSurface;
    return SizedBox(
      width: 96,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$n', style: tema.textTheme.headlineSmall?.copyWith(color: color)),
          Text(etiqueta, style: tema.textTheme.bodySmall),
        ],
      ),
    );
  }
}
