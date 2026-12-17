import 'package:flutter/material.dart';

import '../data/repositorio.dart';
import 'datos_taller.dart';

void avisar(BuildContext context, String texto) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));

/// Ejecuta una acción del servidor mostrando el error en pantalla.
Future<bool> intentar(BuildContext context, Future<void> Function() accion, {String? exito}) async {
  try {
    await accion();
    if (context.mounted && exito != null) avisar(context, exito);
    return true;
  } catch (e) {
    if (context.mounted) avisar(context, mensajeDeError(e));
    return false;
  }
}

/// Pide un motivo obligatorio (bajas).
Future<String?> pedirMotivo(BuildContext context, String titulo, {String ayuda = 'Motivo'}) async {
  final c = TextEditingController();
  final r = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(titulo),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: '$ayuda *'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () {
            if (c.text.trim().isNotEmpty) Navigator.pop(d, c.text.trim());
          },
          child: const Text('Aceptar'),
        ),
      ],
    ),
  );
  Future.delayed(const Duration(seconds: 1), c.dispose);
  return r;
}

/// Campo de fecha (toca para elegir; se puede borrar).
class CampoFecha extends StatelessWidget {
  final String etiqueta;
  final String? valor; // yyyy-mm-dd
  final ValueChanged<String?> alCambiar;
  const CampoFecha({super.key, required this.etiqueta, required this.valor, required this.alCambiar});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () async {
        final hoy = DateTime.now();
        final d = await showDatePicker(
          context: context,
          initialDate: DateTime.tryParse(valor ?? '') ?? hoy,
          firstDate: DateTime(1990),
          lastDate: DateTime(hoy.year + 15),
        );
        if (d != null) alCambiar(fechaIso(d));
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: etiqueta,
          suffixIcon: valor == null
              ? const Icon(Icons.calendar_today_outlined)
              : IconButton(tooltip: 'Quitar fecha', icon: const Icon(Icons.clear), onPressed: () => alCambiar(null)),
        ),
        child: Text(valor == null ? 'Sin fecha' : fechaCorta(valor)),
      ),
    );
  }
}

/// Etiqueta de color pequeña.
class Etiqueta extends StatelessWidget {
  final String texto;
  final Color color;
  final IconData? icono;
  const Etiqueta(this.texto, this.color, {super.key, this.icono});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icono != null) ...[Icon(icono, size: 14, color: color), const SizedBox(width: 4)],
          Flexible(
            child: Text(texto,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

Color colorEstadoDocumento(String? estado) => switch (estado) {
      'vencido' || 'vencida' => const Color(0xFFC62828),
      'por_vencer' => const Color(0xFFEF6C00),
      'vigente' => const Color(0xFF2E7D32),
      _ => Colors.grey,
    };

String textoEstadoDocumento(String? estado, int? dias) => switch (estado) {
      'vencido' || 'vencida' => 'Vencido${dias == null ? '' : ' hace ${-dias} d'}',
      'por_vencer' => 'Vence en ${dias ?? '?'} d',
      'vigente' => 'Vigente',
      _ => 'Sin fecha',
    };

/// Lista con búsqueda, carga y error, para los catálogos de taller.
class EstadoCarga extends StatelessWidget {
  final AsyncSnapshot<Object?> snap;
  final VoidCallback reintentar;
  const EstadoCarga({super.key, required this.snap, required this.reintentar});

  @override
  Widget build(BuildContext context) {
    if (snap.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(mensajeDeError(snap.error!), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(onPressed: reintentar, icon: const Icon(Icons.refresh), label: const Text('Reintentar')),
          ]),
        ),
      );
    }
    return const Center(child: CircularProgressIndicator());
  }
}

/// Ancho máximo para que en la web los formularios no se estiren.
class Angosto extends StatelessWidget {
  final Widget child;
  final double ancho;
  const Angosto({super.key, required this.child, this.ancho = 720});

  @override
  Widget build(BuildContext context) =>
      Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: ancho), child: child));
}
