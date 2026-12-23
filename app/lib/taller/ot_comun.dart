import 'dart:async';

import 'package:flutter/material.dart';

import 'comun.dart';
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
  'libre': ('Sin asignar', Color(0xFF607D8B), Icons.pan_tool_alt_outlined),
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
/// Sistemas que aplican a una caja (sin motor ni cabina).
const sistemasCaja = [
  'Frenos y aire', 'Eléctrico y luces', 'Dirección y suspensión', 'Llantas', 'Carrocería y caja', 'Seguridad', 'Otro',
];

/// Ícono y color por tipo de unidad.
IconData iconoUnidad(String? tipo) => tipo == 'caja' ? Icons.rv_hookup : Icons.local_shipping;
Color colorUnidad(String? tipo) => tipo == 'caja' ? const Color(0xFF6D4C41) : const Color(0xFF1565C0);

const motivosPausa = ['Esperando refacción', 'Comida', 'Fin de turno', 'Se le pidió otra cosa', 'Otro'];

/// ¿Ya se puede trabajar? (OT autorizada, en reparación o en espera de refacción)
bool puedeTrabajarOt(String? e) => const {'autorizada', 'en_reparacion', 'espera_refaccion'}.contains(e);

bool otAbierta(String? e) => !const {'liberada', 'rechazada', 'cancelada'}.contains(e);

String unidadTexto(Fila f) => '${f['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${f['unidad_numero'] ?? ''}'
    '${f['cliente'] != null ? ' (${f['cliente']})' : ''}';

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
  DateTime _desde = DateTime.now();
  Timer? _timer;

  void _arrancar() {
    _timer?.cancel();
    _timer = widget.corriendo ? Timer.periodic(const Duration(seconds: 1), (_) => setState(() {})) : null;
  }

  @override
  void initState() {
    super.initState();
    _arrancar();
  }

  // Al recargar llega un valor nuevo del servidor: se cuenta desde ese momento
  @override
  void didUpdateWidget(Cronometro viejo) {
    super.didUpdateWidget(viejo);
    if (viejo.minutosBase != widget.minutosBase || viejo.corriendo != widget.corriendo) {
      _desde = DateTime.now();
      _arrancar();
    }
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
        title: const Text('¿Por qué se pausa?'),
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

/// Elegir a quién se le asigna. Regresa '' para dejarla sin asignar.
Future<String?> elegirPersonal(BuildContext context, List<Fila> personal, {String? actual}) async {
  const sinAsignar = '__sin__';
  final r = await showDialog<String>(
    context: context,
    builder: (d) => SimpleDialog(
      title: const Text('¿Quién la hace?'),
      children: [
        for (final m in personal)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(d, '${m['id']}'),
            child: ListTile(
              leading: const Icon(Icons.engineering_outlined),
              title: Text('${m['nombre']}'),
              subtitle: m['especialidad'] == null ? null : Text('${m['especialidad']}'),
              trailing: m['id'] == actual ? const Icon(Icons.check) : null,
            ),
          ),
        if (personal.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Aún no hay personal de taller. Agrégalo en "Personal de taller".'),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(d, sinAsignar),
          child: const ListTile(
            leading: Icon(Icons.pan_tool_alt_outlined),
            title: Text('Sin asignar'),
            subtitle: Text('Se decide después'),
          ),
        ),
      ],
    ),
  );
  return r == null ? null : (r == sinAsignar ? '' : r);
}

/// Lo que taller puede hacer con una tarea, a nombre del mecánico.
/// Regresa true si algo cambió. [editar] abre el diálogo de edición (opcional).
Future<bool> accionesTareaTaller(BuildContext context, Fila t,
    {required List<Fila> personal, Future<bool> Function()? editar, VoidCallback? abrirOt}) async {
  final estado = t['estado'] as String?;
  final abierta = !const {'aprobada', 'cancelada'}.contains(estado);
  final quien = t['mecanico'] as String?;
  final autorizada = puedeTrabajarOt(t['estado_ot'] as String?);
  final accion = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (d) => SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text('${t['descripcion']}', style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text('${t['folio_texto'] ?? ''} · ${quien ?? 'Sin asignar'} · ${estadoTarea(estado).$1}'),
        ),
        if (quien != null && (estado == 'asignada' || estado == 'en_pausa'))
          ListTile(
              enabled: autorizada,
              leading: Icon(Icons.play_arrow, color: autorizada ? const Color(0xFFEF6C00) : null),
              title: Text(estado == 'en_pausa' ? 'Reanudar' : 'Empezar'),
              subtitle: Text(autorizada ? '$quien empieza a trabajar; corre el contador' : 'Primero autoriza la OT'),
              onTap: () => Navigator.pop(d, 'empezar')),
        if (estado == 'en_curso')
          ListTile(
              leading: const Icon(Icons.pause, color: Color(0xFFF9A825)),
              title: const Text('Pausar'),
              subtitle: const Text('Se detiene el contador'),
              onTap: () => Navigator.pop(d, 'pausar')),
        if (const {'en_curso', 'en_pausa', 'por_revisar'}.contains(estado))
          ListTile(
              leading: const Icon(Icons.check_circle, color: Color(0xFF2E7D32)),
              title: const Text('Terminada y aprobada'),
              subtitle: const Text('Ya la revisaste; se cierra la tarea'),
              onTap: () => Navigator.pop(d, 'aprobar')),
        if (estado == 'por_revisar')
          ListTile(
              leading: const Icon(Icons.undo, color: Color(0xFFC62828)),
              title: const Text('Regresar para corregir'),
              onTap: () => Navigator.pop(d, 'regresar')),
        if (abierta && estado != 'por_revisar' && estado != 'en_curso')
          ListTile(
              leading: const Icon(Icons.person_add_alt),
              title: Text(quien == null ? 'Asignar' : 'Reasignar'),
              onTap: () => Navigator.pop(d, 'asignar')),
        if (abierta && editar != null)
          ListTile(leading: const Icon(Icons.edit), title: const Text('Editar'), onTap: () => Navigator.pop(d, 'editar')),
        if (abierta)
          ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Cancelar tarea'),
              onTap: () => Navigator.pop(d, 'cancelar')),
        if (abierta && abrirOt != null)
          ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text('Abrir la ${t['folio_texto'] ?? 'OT'}'),
              onTap: () => Navigator.pop(d, 'ot')),
      ]),
    ),
  );
  if (!context.mounted || accion == null) return false;
  final id = '${t['id']}';
  switch (accion) {
    case 'empezar':
      return empezarTarea(context, t);
    case 'pausar':
      return pausarTareaTaller(context, t);
    case 'aprobar':
      return aprobarTarea(context, t);
    case 'regresar':
      final m = await pedirTexto(context, 'Regresar tarea',
          etiqueta: '¿Qué hay que corregir?', obligatorio: true, boton: 'Regresar');
      if (m == null || !context.mounted) return false;
      return intentar(context, () => DatosTaller.revisarTarea(id, false, m), exito: 'Tarea regresada');
    case 'asignar':
      final m = await elegirPersonal(context, personal, actual: t['mecanico_id'] as String?);
      if (m == null || !context.mounted) return false;
      return intentar(context, () => DatosTaller.asignarTarea(id, m.isEmpty ? null : m),
          exito: m.isEmpty ? 'Tarea sin asignar' : 'Tarea asignada');
    case 'editar':
      return editar!();
    case 'cancelar':
      return intentar(context, () => DatosTaller.cancelarTarea(id), exito: 'Tarea cancelada');
    case 'ot':
      abrirOt!();
  }
  return false;
}

/// Taller arranca (o reanuda) la tarea a nombre del mecánico.
Future<bool> empezarTarea(BuildContext context, Fila t) =>
    intentar(context, () => DatosTaller.iniciarTarea('${t['id']}'),
        exito: t['estado'] == 'en_pausa' ? 'Tarea reanudada' : 'Contador corriendo');

/// Taller pausa la tarea (pide motivo).
Future<bool> pausarTareaTaller(BuildContext context, Fila t) async {
  final m = await elegirMotivoPausa(context);
  if (m == null || !context.mounted) return false;
  return intentar(context, () => DatosTaller.pausarTarea('${t['id']}', m), exito: 'Tarea en pausa');
}

/// Taller da la tarea por terminada y aprobada en un solo paso.
Future<bool> aprobarTarea(BuildContext context, Fila t) async {
  final n = await pedirTexto(context, 'Terminada y aprobada: ${t['descripcion']}',
      etiqueta: 'Nota (qué se hizo, opcional)', boton: 'Aprobar');
  if (n == null || !context.mounted) return false;
  return intentar(context, () => DatosTaller.revisarTarea('${t['id']}', true, n.isEmpty ? null : n),
      exito: 'Tarea terminada');
}
