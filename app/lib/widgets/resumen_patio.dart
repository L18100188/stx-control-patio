import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/tiempo_real.dart';
import '../util.dart';
import 'visual.dart';

/// Tarjeta con las cifras reales del patio (vista v_resumen_patio).
class ResumenPatio extends StatefulWidget {
  const ResumenPatio({super.key});

  @override
  State<ResumenPatio> createState() => _ResumenPatioState();
}

class _ResumenPatioState extends State<ResumenPatio> {
  late Future<Map<String, dynamic>> _datos = _cargar();
  EscuchaCambios? _escucha;

  @override
  void initState() {
    super.initState();
    try {
      _escucha = EscuchaCambios('resumen', ['estado_actual', 'movimientos'], () {
        if (mounted) {
          setState(() {
            _datos = _cargar();
          });
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _escucha?.cerrar();
    super.dispose();
  }

  // async: cualquier error queda dentro del Future y se muestra en la tarjeta
  Future<Map<String, dynamic>> _cargar() async =>
      await Supabase.instance.client.from('v_resumen_patio').select().single();

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      elevation: 6,
      shadowColor: Colors.black26,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 16),
        child: FutureBuilder<Map<String, dynamic>>(
          future: _datos,
          builder: (context, snap) {
            final d = snap.data;
            final encabezado = Row(
              children: [
                Icon(Icons.insights, color: tema.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Resumen del patio',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                ),
                if (d != null)
                  Text('Act. ${hora(DateTime.parse(d['actualizado_en'] as String))}', style: tema.textTheme.bodySmall),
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
                const Padding(padding: EdgeInsets.all(20), child: LinearProgressIndicator()),
              ]);
            }
            if (snap.hasError || d == null) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                encabezado,
                Text('No se pudo cargar: ${snap.error}', style: TextStyle(color: tema.colorScheme.error)),
              ]);
            }
            int n(String k) => (d[k] as num?)?.toInt() ?? 0;
            final cifras = [
              _Cifra('Cajas en patio', n('cajas_en_patio'), Icons.inventory_2_outlined, const Color(0xFF1565C0)),
              _Cifra('Cargadas', n('cajas_cargadas'), Icons.all_inbox, const Color(0xFF0277BD)),
              _Cifra('Vacías', n('cajas_vacias'), Icons.check_box_outline_blank, const Color(0xFF607D8B)),
              _Cifra('Tractos', n('tractos_en_patio'), Icons.local_shipping_outlined, const Color(0xFF00897B)),
              _Cifra('En taller', n('en_taller'), Icons.build_outlined, const Color(0xFF8E24AA)),
              _Cifra('Retenidas', n('retenidas'), Icons.lock_outline, const Color(0xFFD0312D), alerta: true),
              _Cifra('Por autorizar', n('pendientes_autorizacion'), Icons.warning_amber_rounded, const Color(0xFFEF6C00), alerta: true),
              _Cifra('Conflictos', n('conflictos'), Icons.report_problem_outlined, const Color(0xFFD0312D), alerta: true),
              if (d.containsKey('con_alerta'))
                _Cifra('Más de ${n('dias_alerta')} días', n('con_alerta'), Icons.schedule, const Color(0xFFC62828), alerta: true),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                encabezado,
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, c) {
                    final columnas = c.maxWidth > 700 ? 5 : (c.maxWidth > 420 ? 3 : 2);
                    final ancho = (c.maxWidth - 8 * (columnas - 1)) / columnas;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (i, x) in cifras.indexed)
                          SizedBox(width: ancho, child: _TarjetaCifra(x))
                              .animate()
                              .fadeIn(delay: (40 * i).ms, duration: 300.ms)
                              .scale(begin: const Offset(0.9, 0.9)),
                      ],
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Cifra {
  final String etiqueta;
  final int valor;
  final IconData icono;
  final Color color;
  final bool alerta;
  const _Cifra(this.etiqueta, this.valor, this.icono, this.color, {this.alerta = false});
}

class _TarjetaCifra extends StatelessWidget {
  final _Cifra c;
  const _TarjetaCifra(this.c);

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final activa = !c.alerta || c.valor > 0;
    final color = activa ? c.color : tema.colorScheme.outline;
    Widget caja = Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: c.alerta && c.valor > 0 ? 0.7 : 0.2)),
      ),
      child: Row(
        children: [
          Icon(c.icono, color: color, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ContadorAnimado(
                  valor: c.valor,
                  estilo: tema.textTheme.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.bold, height: 1.1),
                ),
                Text(c.etiqueta, style: tema.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
    // Las alertas con valor parpadean suavemente para llamar la atención
    if (c.alerta && c.valor > 0) {
      caja = caja
          .animate(onPlay: (ctrl) => ctrl.repeat(reverse: true))
          .tint(color: c.color, end: 0.08, duration: 900.ms);
    }
    return caja;
  }
}
