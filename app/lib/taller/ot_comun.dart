import 'dart:async';

import 'package:flutter/material.dart';

import 'datos_taller.dart';

/// Estados de la orden de trabajo: texto, color e ícono.
const estadosOt = <String, (String, Color, IconData)>{
  'solicitud': ('Solicitud', Color(0xFF607D8B), Icons.inbox_outlined),
  'diagnostico': ('Diagnóstico', Color(0xFF1565C0), Icons.search),
  'por_autorizar': ('Por autorizar', Color(0xFF8E24AA), Icons.hourglass_top),
  'autorizada': ('Autorizada', Color(0xFF00897B), Icons.verified_outlined),
  'en_reparacion': ('En reparación', Color(0xFFEF6C00), Icons.build_outlined),
  'espera_refaccion': ('Espera de refacción', Color(0xFFF9A825), Icons.inventory_2_outlined),
  'terminada': ('Terminada', Color(0xFF43A047), Icons.task_alt),
  'liberada': ('Liberada', Color(0xFF2E7D32), Icons.check_circle),
  'rechazada': ('Rechazada', Color(0xFFC62828), Icons.block),
  'cancelada': ('Cancelada', Color(0xFF757575), Icons.cancel_outlined),
};

(String, Color, IconData) estadoOt(String? e) => estadosOt[e] ?? ('$e', Colors.grey, Icons.help_outline);

/// Estados de la tarea.
const estadosTarea = <String, (String, Color, IconData)>{
  'libre': ('Libre', Color(0xFF607D8B), Icons.pan_tool_alt_outlined),
  'asignada': ('En cola', Color(0xFF1565C0), Icons.queue_outlined),
  'en_curso': ('En curso', Color(0xFFEF6C00), Icons.play_circle_outline),
  'en_pausa': ('En pausa', Color(0xFFF9A825), Icons.pause_circle_outline),
  'por_revisar': ('Por revisar', Color(0xFF8E24AA), Icons.fact_check_outlined),
  'aprobada': ('Aprobada', Color(0xFF2E7D32), Icons.check_circle_outline),
  'cancelada': ('Cancelada', Color(0xFF757575), Icons.cancel_outlined),
};

(String, Color, IconData) estadoTarea(String? e) => estadosTarea[e] ?? ('$e', Colors.grey, Icons.help_outline);

const prioridades = {'urgente': 'Urgente', 'normal': 'Normal', 'programada': 'Programada'};
const sistemas = [
  'Frenos y aire', 'Eléctrico y luces', 'Motor', 'Tren motriz', 'Dirección y suspensión', 'Llantas', 'Cabina',
  'Carrocería y caja', 'Seguridad', 'Otro',
];
const motivosPausa = ['Esperando refacción', 'Comida', 'Fin de turno', 'Me pidieron otra cosa', 'Otro'];

bool otAbierta(String? e) => !const {'liberada', 'rechazada', 'cancelada'}.contains(e);

String unidadTexto(Fila f) =>
    '${f['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${f['unidad_numero'] ?? ''}';

/// "1 h 25 min", "12 min", "0 min"
String duracion(num? minutos) {
  final m = (minutos ?? 0).floor();
  if (m < 60) return '$m min';
  final h = m ~/ 60;
  final r = m % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}

/// Orden de la cola: lo que fijó taller, luego urgentes, luego lo más antiguo.
int compararCola(Fila a, Fila b) {
  int n(Object? x) => (x as num?)?.toInt() ?? 1 << 30;
  final p = n(a['posicion']).compareTo(n(b['posicion']));
  if (p != 0) return p;
  final q = n(a['prioridad_orden']).compareTo(n(b['prioridad_orden']));
  if (q != 0) return q;
  return '${a['asignada_en'] ?? a['creada_en']}'.compareTo('${b['asignada_en'] ?? b['creada_en']}');
}

/// Tiempo trabajado que sigue corriendo en pantalla mientras la tarea está
/// en curso. Parte del valor que calculó el servidor al cargar.
class Cronometro extends StatefulWidget {
  final num minutosBase;
  final bool corriendo;
  final TextStyle? estilo;
  const Cronometro({super.key, required this.minutosBase, required this.corriendo, this.estilo});

  @override
  State<Cronometro> createState() => _CronometroState();
}

class _CronometroState extends State<Cronometro> {
  final _desde = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.corriendo) _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seg = (widget.minutosBase * 60).floor() +
        (widget.corriendo ? DateTime.now().difference(_desde).inSeconds : 0);
    final h = seg ~/ 3600, m = (seg % 3600) ~/ 60, s = seg % 60;
    String d2(int x) => x.toString().padLeft(2, '0');
    return Text(widget.corriendo ? '$h:${d2(m)}:${d2(s)}' : duracion(seg / 60),
        style: widget.estilo ?? const TextStyle(fontFeatures: [FontFeature.tabularFigures()]));
  }
}

/// Elegir motivo de pausa (lista + otro).
Future<String?> elegirMotivoPausa(BuildContext context) => showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('¿Por qué pausas?'),
        children: [
          for (final m in motivosPausa)
            SimpleDialogOption(
              onPressed: () async {
                if (m != 'Otro') return Navigator.pop(d, m);
                final c = TextEditingController();
                final otro = await showDialog<String>(
                  context: d,
                  builder: (d2) => AlertDialog(
                    title: const Text('Motivo de la pausa'),
                    content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.sentences),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(d2), child: const Text('Cancelar')),
                      FilledButton(
                          onPressed: () => Navigator.pop(d2, c.text.trim().isEmpty ? null : c.text.trim()),
                          child: const Text('Aceptar')),
                    ],
                  ),
                );
                if (d.mounted && otro != null) Navigator.pop(d, otro);
              },
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(m)),
            ),
        ],
      ),
    );

/// Texto libre opcional (nota al terminar, nota de liberación…).
Future<String?> pedirTexto(BuildContext context, String titulo,
    {String etiqueta = 'Nota (opcional)', bool obligatorio = false, String boton = 'Aceptar'}) async {
  final c = TextEditingController();
  final r = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(titulo),
      content: TextField(
        controller: c,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: obligatorio ? '$etiqueta *' : etiqueta),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () {
            if (obligatorio && c.text.trim().isEmpty) return;
            Navigator.pop(d, c.text.trim());
          },
          child: Text(boton),
        ),
      ],
    ),
  );
  Future.delayed(const Duration(seconds: 1), c.dispose);
  return r;
}
