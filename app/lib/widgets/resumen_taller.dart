import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Panel de taller en la pantalla principal de la sección Taller:
/// cifras del día y lo más urgente. Tocarlo abre el panel completo.
class ResumenTaller extends StatefulWidget {
  final VoidCallback? onAbrir;
  final ValueChanged<String>? onAbrirOt;
  final VoidCallback? onAbrirPreventivo;

  /// Solo para pruebas: reemplaza la consulta al servidor.
  final Future<Map<String, dynamic>> Function()? cargar;
  const ResumenTaller({super.key, this.onAbrir, this.onAbrirOt, this.onAbrirPreventivo, this.cargar});

  @override
  State<ResumenTaller> createState() => _ResumenTallerState();
}

class _ResumenTallerState extends State<ResumenTaller> {
  late final Future<Map<String, dynamic>> _datos = (widget.cargar ?? _cargar)();

  // async: cualquier error queda dentro del Future y se muestra en la tarjeta
  static Future<Map<String, dynamic>> _cargar() async =>
      Map<String, dynamic>.from(await Supabase.instance.client.rpc('panel_taller') as Map);

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      elevation: 6,
      shadowColor: Colors.black26,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: widget.onAbrir,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: FutureBuilder<Map<String, dynamic>>(
            future: _datos,
            builder: (context, snap) {
              final encabezado = Row(children: [
                const Icon(Icons.space_dashboard_outlined, color: Color(0xFFD84315)),
                const SizedBox(width: 8),
                Expanded(child: Text('Panel de taller', style: tema.textTheme.titleMedium)),
                if (widget.onAbrir != null)
                  Text('Ver todo', style: tema.textTheme.labelMedium?.copyWith(color: tema.colorScheme.primary)),
                if (widget.onAbrir != null) Icon(Icons.chevron_right, color: tema.colorScheme.primary),
              ]);
              if (snap.hasError) {
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  encabezado,
                  const SizedBox(height: 8),
                  const Text('No se pudo cargar el panel. Desliza hacia abajo para reintentar.'),
                ]);
              }
              final d = snap.data;
              final c = d == null ? const <String, dynamic>{} : Map<String, dynamic>.from(d['cifras'] as Map);
              int? n(String k) => d == null ? null : (c[k] as num?)?.toInt() ?? 0;
              final tractos = n('tractos');
              final disp = (tractos == null || tractos == 0)
                  ? null
                  : ((tractos - (n('tractos_en_taller') ?? 0)) / tractos * 100).round();
              final cifras = [
                ('En taller', n('en_taller'), const Color(0xFFEF6C00), ''),
                ('Taller externo', n('externo'), const Color(0xFF6D4C41), ''),
                ('Solicitudes', n('solicitudes'), const Color(0xFF607D8B), ''),
                ('Por autorizar', n('por_autorizar'), const Color(0xFF8E24AA), ''),
                ('Por liberar', n('por_liberar'), const Color(0xFF43A047), ''),
                ('Retenidas diésel', n('retenidas'), const Color(0xFFC62828), ''),
                ('Tractos disponibles', disp, const Color(0xFF1565C0), '%'),
              ];
              final urgentes = d == null
                  ? const <Map<String, dynamic>>[]
                  : [for (final m in (d['urgentes'] as List).take(3)) Map<String, dynamic>.from(m as Map)];
              final total = d == null ? 0 : (d['urgentes'] as List).length;
              final prevVencidos = n('prev_vencidos') ?? 0;
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                encabezado,
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, (etiqueta, valor, color, sufijo)) in cifras.indexed)
                      _Cifra(etiqueta: etiqueta, valor: valor, color: color, sufijo: sufijo)
                          .animate()
                          .fadeIn(delay: (50 * i).ms, duration: 300.ms),
                  ],
                ),
                if (prevVencidos > 0) ...[
                  const SizedBox(height: 10),
                  Material(
                    color: const Color(0xFFC62828).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: widget.onAbrirPreventivo,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        child: Row(children: [
                          const Icon(Icons.event_repeat, size: 18, color: Color(0xFFC62828)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$prevVencidos servicio${prevVencidos == 1 ? '' : 's'} preventivo${prevVencidos == 1 ? '' : 's'} '
                              'vencido${prevVencidos == 1 ? '' : 's'} en ${n('prev_unidades')} unidad${n('prev_unidades') == 1 ? '' : 'es'}',
                              style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (widget.onAbrirPreventivo != null) const Icon(Icons.chevron_right, color: Color(0xFFC62828)),
                        ]),
                      ),
                    ),
                  ),
                ],
                if (d != null) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    const Icon(Icons.priority_high, size: 18, color: Color(0xFFC62828)),
                    const SizedBox(width: 4),
                    Text(total == 0 ? 'Nada urgente por ahora' : 'Lo más urgente ($total)',
                        style: tema.textTheme.titleSmall),
                  ]),
                  for (final u in urgentes)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: widget.onAbrirOt == null ? null : () => widget.onAbrirOt!(u['id'] as String),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          Icon(u['unidad_tipo'] == 'caja' ? Icons.rv_hookup : Icons.local_shipping,
                              size: 18, color: tema.colorScheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: [
                                TextSpan(
                                    text: '${u['unidad']} · ${u['folio']}  ',
                                    style: const TextStyle(fontWeight: FontWeight.w600)),
                                TextSpan(
                                  text: [for (final m in (u['motivos'] as List? ?? const [])) '$m'].join(', '),
                                  style: const TextStyle(color: Color(0xFFC62828)),
                                ),
                              ]),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ]),
                      ),
                    ),
                ],
              ]);
            },
          ),
        ),
      ),
    );
  }
}

class _Cifra extends StatelessWidget {
  final String etiqueta;
  final int? valor;
  final Color color;
  final String sufijo;
  const _Cifra({required this.etiqueta, required this.valor, required this.color, this.sufijo = ''});

  @override
  Widget build(BuildContext context) {
    final activo = (valor ?? 0) > 0;
    final c = activo ? color : Colors.grey;
    return Container(
      constraints: const BoxConstraints(minWidth: 96),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(valor == null ? '…' : '$valor$sufijo', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: c)),
        Text(etiqueta, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}
