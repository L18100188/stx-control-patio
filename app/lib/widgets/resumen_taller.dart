import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Tarjeta con las cifras de la flota propia (sección Taller del menú).
class ResumenTaller extends StatefulWidget {
  final VoidCallback? onAbrir;
  const ResumenTaller({super.key, this.onAbrir});

  @override
  State<ResumenTaller> createState() => _ResumenTallerState();
}

class _ResumenTallerState extends State<ResumenTaller> {
  late final Future<List<Map<String, dynamic>>> _datos = _cargar();

  // async: cualquier error queda dentro del Future y se muestra en la tarjeta
  Future<List<Map<String, dynamic>>> _cargar() async {
    final r = await Supabase.instance.client
        .from('v_unidades_propias')
        .select('tipo, activa, ubicacion, documentos_vencidos, documentos_por_vencer');
    return [for (final m in r as List) Map<String, dynamic>.from(m as Map)];
  }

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
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _datos,
            builder: (context, snap) {
              final encabezado = Row(children: [
                const Icon(Icons.local_shipping, color: Color(0xFFEF6C00)),
                const SizedBox(width: 8),
                Expanded(child: Text('Flota de STX', style: tema.textTheme.titleMedium)),
                if (widget.onAbrir != null) const Icon(Icons.chevron_right),
              ]);
              if (snap.hasError) {
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  encabezado,
                  const SizedBox(height: 8),
                  const Text('No se pudo cargar el resumen. Desliza hacia abajo para reintentar.'),
                ]);
              }
              final filas = snap.data;
              final activas = filas?.where((u) => u['activa'] == true).toList() ?? const [];
              int suma(String k) => activas.fold(0, (a, u) => a + ((u[k] as num?)?.toInt() ?? 0));
              final cifras = [
                ('Tractos', filas == null ? null : activas.where((u) => u['tipo'] == 'tractocamion').length,
                    const Color(0xFF1565C0)),
                ('Cajas', filas == null ? null : activas.where((u) => u['tipo'] == 'caja').length,
                    const Color(0xFF6D4C41)),
                ('Docs. vencidos', filas == null ? null : suma('documentos_vencidos'), const Color(0xFFC62828)),
                ('Por vencer', filas == null ? null : suma('documentos_por_vencer'), const Color(0xFFEF6C00)),
              ];
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                encabezado,
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, (etiqueta, valor, color)) in cifras.indexed)
                      _Cifra(etiqueta: etiqueta, valor: valor, color: color)
                          .animate()
                          .fadeIn(delay: (60 * i).ms, duration: 300.ms),
                  ],
                ),
                if (filas != null && filas.isEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Aún no hay unidades de STX. Empieza en "Unidades de STX".',
                      style: tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurfaceVariant)),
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
  const _Cifra({required this.etiqueta, required this.valor, required this.color});

  @override
  Widget build(BuildContext context) {
    final alerta = (etiqueta.startsWith('Docs') || etiqueta == 'Por vencer') && (valor ?? 0) > 0;
    final c = alerta || !etiqueta.contains(' ') ? color : Colors.grey;
    return Container(
      constraints: const BoxConstraints(minWidth: 120),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(valor == null ? '…' : '$valor',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: c)),
        Text(etiqueta, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}
