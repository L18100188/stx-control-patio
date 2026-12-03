import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../data/cola.dart';
import '../util.dart';

/// Aviso de registros guardados sin señal que aún no se envían.
class AvisoCola extends StatelessWidget {
  const AvisoCola({super.key});

  @override
  Widget build(BuildContext context) {
    final cola = ColaEnvios.instancia;
    return ListenableBuilder(
      listenable: cola,
      builder: (context, _) {
        if (cola.cantidad == 0) return const SizedBox.shrink();
        final conError = cola.pendientes.where((r) => r.error != null).length;
        final color = conError > 0 ? Colors.red : Colors.orange;
        return Card(
          color: color.withValues(alpha: 0.12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: color)),
          margin: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            onTap: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => const _ListaPendientes(),
            ),
            leading: cola.enviando
                ? const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3))
                : Icon(Icons.cloud_upload_outlined, color: color, size: 30)
                    .animate(onPlay: (c) => c.repeat(reverse: true))
                    .moveY(begin: 0, end: -3, duration: 700.ms),
            title: Text('${cola.cantidad} registro(s) sin enviar', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(conError > 0
                ? '$conError con error: tócalo para revisar'
                : cola.enviando
                    ? 'Enviando…'
                    : 'Se enviarán solos al volver la señal'),
            trailing: TextButton(onPressed: cola.enviando ? null : cola.enviar, child: const Text('Enviar')),
          ),
        ).animate().fadeIn().slideY(begin: -0.2);
      },
    );
  }
}

class _ListaPendientes extends StatelessWidget {
  const _ListaPendientes();

  @override
  Widget build(BuildContext context) {
    final cola = ColaEnvios.instancia;
    return ListenableBuilder(
      listenable: cola,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Pendientes de enviar', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            const Text('Se guardaron sin señal. Cada uno se envía una sola vez, aunque se reintente.'),
            const SizedBox(height: 12),
            if (cola.cantidad == 0) const Padding(padding: EdgeInsets.all(16), child: Text('Todo enviado ✓')),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final r in cola.pendientes)
                    Card(
                      child: ListTile(
                        leading: Icon(r.error != null ? Icons.error_outline : Icons.schedule,
                            color: r.error != null ? Colors.red : Colors.orange),
                        title: Text(r.descripcion),
                        subtitle: Text([
                          'Capturado ${fechaHora(r.creado)}',
                          if (r.intentos > 0) '${r.intentos} intento(s)',
                          if (r.error != null) 'El servidor lo rechazó: ${r.error}',
                        ].join('\n')),
                        isThreeLine: r.error != null,
                        trailing: r.error == null
                            ? null
                            : IconButton(
                                tooltip: 'Descartar',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (d) => AlertDialog(
                                      title: const Text('¿Descartar este registro?'),
                                      content: const Text('No se enviará. Tendrás que capturarlo de nuevo si es necesario.'),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
                                        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Descartar')),
                                      ],
                                    ),
                                  );
                                  if (ok == true) await cola.descartar(r.id);
                                },
                              ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: cola.enviando || cola.cantidad == 0 ? null : cola.enviar,
              icon: const Icon(Icons.send),
              label: Text(cola.enviando ? 'Enviando…' : 'Enviar ahora'),
            ),
          ],
        ),
      ),
    );
  }
}
