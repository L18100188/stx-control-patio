import 'package:flutter/material.dart';

import '../data/repositorio.dart';

/// Recuadro con las fallas con las que entró una unidad.
class FallasEntrada extends StatelessWidget {
  final UnidadDentro u;
  final String titulo;
  const FallasEntrada({super.key, required this.u, this.titulo = 'Entró con fallas'});

  @override
  Widget build(BuildContext context) {
    if (!u.tieneFallas) return const SizedBox.shrink();
    final tema = Theme.of(context);
    Widget linea(IconData i, String t, {bool negrita = false}) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 18, color: Colors.deepOrange),
            const SizedBox(width: 8),
            Expanded(child: Text(t, style: TextStyle(fontWeight: negrita ? FontWeight.w600 : null))),
          ]),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.deepOrange.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.warning_amber_rounded, color: Colors.deepOrange),
          const SizedBox(width: 8),
          Expanded(
            child: Text(titulo,
                style: tema.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold, color: Colors.deepOrange)),
          ),
        ]),
        if (u.anomaliasEntrada > 0)
          linea(Icons.fact_check_outlined, 'Inspección CTPAT: ${u.detalleAnomalias ?? '${u.anomaliasEntrada} punto(s)'}'),
        if (u.autorizoEntrada != null)
          linea(Icons.verified_user_outlined,
              'Autorizó ${u.autorizoEntrada}${u.motivoAutorizacion == null ? '' : ': ${u.motivoAutorizacion}'}'),
        if (u.danosEntrada?.isNotEmpty ?? false) linea(Icons.car_crash_outlined, 'Intercambio: ${u.danosEntrada}'),
      ]),
    );
  }
}
