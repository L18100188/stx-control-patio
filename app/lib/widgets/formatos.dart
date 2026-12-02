import 'package:flutter/material.dart';

// =============================================================================
// Datos extra del formato CTPAT (17 puntos)
// =============================================================================

const tiposRemolque = {
  'caja': 'Caja',
  'plataforma': 'Plataforma',
  'semi_low_boy': 'Semi low boy',
  'low_boy': 'Low boy',
  'contenedor': 'Contenedor',
  'popis': 'Popis',
};

const plagas = {
  'libre_larvas': 'Larvas, gusanos, hormigas, abejas, etc.',
  'libre_maleza': 'Maleza, escombro',
  'libre_aranas': 'Arañas y telarañas',
  'libre_tarimas': 'Tarimas sin fumigar',
};

const accionesRequeridas = {'limpieza': 'Limpieza', 'lavado': 'Lavado', 'fumigacion': 'Fumigación'};

class CtpatCtrl extends ChangeNotifier {
  final placas = TextEditingController();
  final localizacion = TextEditingController(text: 'Patio STX');
  final largo = TextEditingController(text: '53');
  String? tipoRemolque = 'caja';
  final Map<String, bool?> libreDe = {for (final k in plagas.keys) k: null}; // null = sin revisar
  final Set<String> acciones = {};

  bool get plagasRevisadas => libreDe.values.every((v) => v != null);

  void todoLibre() {
    libreDe.updateAll((_, v) => v ?? true);
    notifyListeners();
  }

  void cambiar(VoidCallback f) {
    f();
    notifyListeners();
  }

  Map<String, dynamic> aJson({required bool conRemolque, String? chasis}) => {
        'placas': placas.text.trim(),
        'localizacion': localizacion.text.trim(),
        if (conRemolque) 'tipo_remolque': tipoRemolque,
        if (conRemolque) 'largo_pies': double.tryParse(largo.text.trim().replaceAll(',', '.')),
        if (conRemolque && chasis != null) 'numero_chasis': chasis,
        for (final e in libreDe.entries) e.key: e.value,
        'accion_requerida': acciones.toList(),
      };

  @override
  void dispose() {
    placas.dispose();
    localizacion.dispose();
    largo.dispose();
    super.dispose();
  }
}

class SeccionCtpat extends StatelessWidget {
  final CtpatCtrl ctrl;
  final bool conRemolque;
  final bool mostrarErrores;

  const SeccionCtpat({super.key, required this.ctrl, required this.conRemolque, this.mostrarErrores = false});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: ctrl.placas,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Placas del tractocamión'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: ctrl.localizacion,
                  decoration: const InputDecoration(labelText: 'Localización'),
                ),
              ),
            ],
          ),
          if (conRemolque) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    initialValue: ctrl.tipoRemolque,
                    decoration: const InputDecoration(labelText: 'Tipo de remolque'),
                    items: [
                      for (final e in tiposRemolque.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => ctrl.cambiar(() => ctrl.tipoRemolque = v),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: ctrl.largo,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Largo (pies)'),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text('El contenedor/unidad se encuentra libre de:', style: tema.textTheme.titleSmall),
              ),
              TextButton.icon(
                onPressed: ctrl.plagasRevisadas ? null : ctrl.todoLibre,
                icon: const Icon(Icons.done_all),
                label: const Text('Todo libre'),
              ),
            ],
          ),
          for (final e in plagas.entries) ...[
            const SizedBox(height: 8),
            Text(e.value),
            const SizedBox(height: 4),
            SegmentedButton<bool>(
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, label: Text('Libre')),
                ButtonSegment(value: false, label: Text('Se encontró')),
              ],
              selected: {?ctrl.libreDe[e.key]},
              onSelectionChanged: (s) {
                if (s.isNotEmpty) ctrl.cambiar(() => ctrl.libreDe[e.key] = s.first);
              },
            ),
            if (mostrarErrores && ctrl.libreDe[e.key] == null)
              Text('Falta revisar', style: TextStyle(color: tema.colorScheme.error, fontSize: 12)),
          ],
          const SizedBox(height: 16),
          Text('Acción requerida', style: tema.textTheme.titleSmall),
          Wrap(
            spacing: 8,
            children: [
              for (final e in accionesRequeridas.entries)
                FilterChip(
                  label: Text(e.value),
                  selected: ctrl.acciones.contains(e.key),
                  onSelected: (v) => ctrl.cambiar(() => v ? ctrl.acciones.add(e.key) : ctrl.acciones.remove(e.key)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Intercambio (lado izquierdo = entrada, lado derecho = salida)
// =============================================================================

const accesorios = {
  'luces_laterales': 'Luces laterales ámbar / direccionales',
  'luces_frente': 'Luces del frente (cuartos ámbar)',
  'luces_traseras': 'Luces traseras (cuartos rojos)',
  'luces_reflejantes': 'Luces reflejantes',
  'luces_alto': 'Luces de alto traseras y señales',
  'luz_placas': 'Luz de placas',
  'gomas': 'Gomas (2)',
  'manitas': 'Manitas (2)',
  'coples': 'Coples / niples (2)',
  'bolsa_aire': 'Bolsa de aire',
  'loderas': 'Loderas / soqueteras (2)',
  'manivela': 'Manivela',
  'placa': 'Placa',
};

const estadosAccesorio = {'ok': 'OK', 'falta': 'Falta', 'danado': 'Dañado'};

const zonasDano = {
  'lado_izquierdo': 'Lado izquierdo',
  'lado_derecho': 'Lado derecho',
  'frente': 'Frente',
  'techo': 'Techo',
  'piso': 'Piso',
  'atras': 'Atrás / puertas',
};

class LlantaProblema {
  int posicion = 1;
  final marca = TextEditingController();
  final desgaste = TextEditingController();
  final psi = TextEditingController();
  String tipo = 'O'; // O = original, R = recapeada
  final nota = TextEditingController();

  Map<String, dynamic> aJson() => {
        'posicion': posicion,
        'marca': marca.text.trim(),
        'desgaste': desgaste.text.trim(),
        'psi': psi.text.trim(),
        'tipo': tipo,
        'nota': nota.text.trim(),
      };

  void dispose() {
    for (final c in [marca, desgaste, psi, nota]) {
      c.dispose();
    }
  }
}

class IntercambioCtrl extends ChangeNotifier {
  final bool esEntrada;
  IntercambioCtrl({required this.esEntrada});

  int? folioAbierto; // salida: folio del intercambio de entrada

  // Datos del semirremolque
  final serie = TextEditingController();
  final marca = TextEditingController();
  final modelo = TextEditingController();
  final placa = TextEditingController();
  final chasis = TextEditingController();
  final ciaCruce = TextEditingController();
  final agenteAduanal = TextEditingController();
  // Solo salida (lado derecho)
  final danosA = TextEditingController();
  final direccion = TextEditingController();
  final telefono = TextEditingController();
  final observaciones = TextEditingController();

  bool llantasOk = true;
  final List<LlantaProblema> llantas = [];
  final Map<String, String> accesoriosEstado = {for (final k in accesorios.keys) k: 'ok'};
  final Map<String, String> danos = {}; // zona -> descripción

  void cambiar(VoidCallback f) {
    f();
    notifyListeners();
  }

  /// Prellenar la salida con lo capturado en la entrada.
  void prellenar(int folio, Map<String, dynamic>? entrada) {
    folioAbierto = folio;
    if (entrada != null) {
      for (final (c, k) in [
        (serie, 'serie'),
        (marca, 'marca'),
        (modelo, 'modelo'),
        (placa, 'placa'),
        (chasis, 'chasis'),
        (agenteAduanal, 'agente_aduanal'),
      ]) {
        final v = entrada[k];
        if (v is String && v.isNotEmpty && c.text.isEmpty) c.text = v;
      }
    }
    notifyListeners();
  }

  List<String> errores() => [
        for (final (i, l) in llantas.indexed)
          if (l.nota.text.trim().isEmpty && l.marca.text.trim().isEmpty) 'Describir el problema de la llanta ${i + 1}',
        for (final e in danos.entries)
          if (e.value.trim().isEmpty) 'Describir el daño en ${zonasDano[e.key]!.toLowerCase()}',
      ];

  Map<String, dynamic> aJson() => {
        'serie': serie.text.trim(),
        'marca': marca.text.trim(),
        'modelo': modelo.text.trim(),
        'placa': placa.text.trim().toUpperCase(),
        'chasis': chasis.text.trim().toUpperCase(),
        'cia_cruce': ciaCruce.text.trim(),
        'agente_aduanal': agenteAduanal.text.trim(),
        if (!esEntrada) 'danos_a': danosA.text.trim(),
        if (!esEntrada) 'direccion': direccion.text.trim(),
        if (!esEntrada) 'telefono': telefono.text.trim(),
        'llantas_ok': llantasOk && llantas.isEmpty,
        'llantas': [for (final l in llantas) l.aJson()],
        'accesorios': accesoriosEstado,
        'danos': [for (final e in danos.entries) {'zona': e.key, 'descripcion': e.value.trim()}],
        'observaciones': observaciones.text.trim(),
      };

  @override
  void dispose() {
    for (final c in [
      serie, marca, modelo, placa, chasis, ciaCruce, agenteAduanal, danosA, direccion, telefono, observaciones
    ]) {
      c.dispose();
    }
    for (final l in llantas) {
      l.dispose();
    }
    super.dispose();
  }
}

class SeccionIntercambio extends StatelessWidget {
  final IntercambioCtrl ctrl;
  final bool mostrarErrores;

  const SeccionIntercambio({super.key, required this.ctrl, this.mostrarErrores = false});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    const espacio = SizedBox(height: 12, width: 12);

    Widget campo(TextEditingController c, String etiqueta, {bool mayus = true, TextInputType? teclado}) =>
        Expanded(
          child: TextField(
            controller: c,
            keyboardType: teclado,
            textCapitalization: mayus ? TextCapitalization.characters : TextCapitalization.sentences,
            decoration: InputDecoration(labelText: etiqueta),
          ),
        );

    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!ctrl.esEntrada)
            Card(
              color: ctrl.folioAbierto != null ? Colors.green.withValues(alpha: 0.15) : null,
              child: ListTile(
                leading: Icon(ctrl.folioAbierto != null ? Icons.link : Icons.info_outline),
                title: Text(ctrl.folioAbierto != null
                    ? 'Intercambio folio ${ctrl.folioAbierto}'
                    : 'Sin intercambio de entrada'),
                subtitle: Text(ctrl.folioAbierto != null
                    ? 'Se completará el lado derecho (salida)'
                    : 'Escribe o elige el número de caja; si entró antes del sistema se crea uno nuevo'),
              ),
            ),
          Text(ctrl.esEntrada ? 'Lado izquierdo (entrada)' : 'Lado derecho (salida)',
              style: tema.textTheme.titleSmall),
          espacio,
          Row(children: [campo(ctrl.serie, 'No. de serie'), espacio, campo(ctrl.placa, 'Placa')]),
          espacio,
          Row(children: [campo(ctrl.marca, 'Marca', mayus: false), espacio, campo(ctrl.modelo, 'Modelo')]),
          espacio,
          Row(children: [campo(ctrl.chasis, 'No. de chasis'), espacio, campo(ctrl.ciaCruce, 'Cía. de cruce', mayus: false)]),
          espacio,
          Row(children: [campo(ctrl.agenteAduanal, 'Agente aduanal americano', mayus: false)]),
          if (!ctrl.esEntrada) ...[
            espacio,
            Row(children: [campo(ctrl.danosA, 'Daños a', mayus: false)]),
            espacio,
            Row(children: [
              campo(ctrl.direccion, 'Dirección del cliente', mayus: false),
              espacio,
              campo(ctrl.telefono, 'Tel.', teclado: TextInputType.phone),
            ]),
          ],

          // Llantas
          const SizedBox(height: 20),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Llantas: todas en buen estado'),
            subtitle: const Text('Apágalo para registrar llantas con problema'),
            value: ctrl.llantasOk && ctrl.llantas.isEmpty,
            onChanged: (v) => ctrl.cambiar(() {
              ctrl.llantasOk = v;
              if (v) {
                for (final l in ctrl.llantas) {
                  l.dispose();
                }
                ctrl.llantas.clear();
              } else if (ctrl.llantas.isEmpty) {
                ctrl.llantas.add(LlantaProblema());
              }
            }),
          ),
          for (final (i, l) in ctrl.llantas.indexed) _TarjetaLlanta(ctrl: ctrl, indice: i, llanta: l),
          if (!ctrl.llantasOk || ctrl.llantas.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => ctrl.cambiar(() => ctrl.llantas.add(LlantaProblema())),
              icon: const Icon(Icons.add),
              label: const Text('Otra llanta con problema'),
            ),

          // Accesorios
          const SizedBox(height: 20),
          Text('Luces y accesorios (toca para marcar falta o daño)', style: tema.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in accesorios.entries)
                _ChipAccesorio(
                  etiqueta: e.value,
                  estado: ctrl.accesoriosEstado[e.key]!,
                  onCambio: (v) => ctrl.cambiar(() => ctrl.accesoriosEstado[e.key] = v),
                ),
            ],
          ),

          // Daños por zona
          const SizedBox(height: 20),
          Text('Daños en la caja (marca la zona)', style: tema.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final e in zonasDano.entries)
                FilterChip(
                  label: Text(e.value),
                  selected: ctrl.danos.containsKey(e.key),
                  selectedColor: Colors.orange.withValues(alpha: 0.4),
                  onSelected: (v) => ctrl.cambiar(() => v ? ctrl.danos[e.key] = '' : ctrl.danos.remove(e.key)),
                ),
            ],
          ),
          for (final zona in ctrl.danos.keys) ...[
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey('dano_$zona'),
              initialValue: ctrl.danos[zona],
              decoration: InputDecoration(
                labelText: 'Daño en ${zonasDano[zona]!.toLowerCase()} *',
                errorText: mostrarErrores && ctrl.danos[zona]!.trim().isEmpty ? 'Describe el daño' : null,
              ),
              onChanged: (t) => ctrl.danos[zona] = t,
            ),
          ],

          const SizedBox(height: 20),
          TextField(
            controller: ctrl.observaciones,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Observaciones del intercambio'),
          ),
        ],
      ),
    );
  }
}

class _TarjetaLlanta extends StatelessWidget {
  final IntercambioCtrl ctrl;
  final int indice;
  final LlantaProblema llanta;

  const _TarjetaLlanta({required this.ctrl, required this.indice, required this.llanta});

  @override
  Widget build(BuildContext context) {
    const espacio = SizedBox(width: 8, height: 8);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                const Text('Posición'),
                espacio,
                DropdownButton<int>(
                  value: llanta.posicion,
                  items: [for (var p = 1; p <= 8; p++) DropdownMenuItem(value: p, child: Text('$p'))],
                  onChanged: (v) => ctrl.cambiar(() => llanta.posicion = v!),
                ),
                const SizedBox(width: 12),
                const Text('(1,2,5,6 izq · 3,4,7,8 der)', style: TextStyle(fontSize: 12)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => ctrl.cambiar(() => ctrl.llantas.removeAt(indice).dispose()),
                ),
              ],
            ),
            Row(children: [
              Expanded(child: TextField(controller: llanta.marca, decoration: const InputDecoration(labelText: 'Marca'))),
              espacio,
              Expanded(child: TextField(controller: llanta.desgaste, decoration: const InputDecoration(labelText: 'Desgaste'))),
            ]),
            espacio,
            Row(children: [
              Expanded(
                child: TextField(
                  controller: llanta.psi,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'PSI'),
                ),
              ),
              espacio,
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'O', label: Text('Original')),
                  ButtonSegment(value: 'R', label: Text('Recapeada')),
                ],
                selected: {llanta.tipo},
                onSelectionChanged: (s) => ctrl.cambiar(() => llanta.tipo = s.first),
              ),
            ]),
            espacio,
            TextField(controller: llanta.nota, decoration: const InputDecoration(labelText: 'Problema / nota')),
          ],
        ),
      ),
    );
  }
}

class _ChipAccesorio extends StatelessWidget {
  final String etiqueta;
  final String estado;
  final ValueChanged<String> onCambio;

  const _ChipAccesorio({required this.etiqueta, required this.estado, required this.onCambio});

  @override
  Widget build(BuildContext context) {
    final color = switch (estado) {
      'falta' => Colors.red.withValues(alpha: 0.35),
      'danado' => Colors.orange.withValues(alpha: 0.4),
      _ => null,
    };
    return PopupMenuButton<String>(
      onSelected: onCambio,
      itemBuilder: (_) => [
        for (final e in estadosAccesorio.entries) PopupMenuItem(value: e.key, child: Text(e.value)),
      ],
      child: Chip(
        backgroundColor: color,
        avatar: Icon(estado == 'ok' ? Icons.check : Icons.warning_amber, size: 18),
        label: Text(estado == 'ok' ? etiqueta : '$etiqueta: ${estadosAccesorio[estado]}'),
      ),
    );
  }
}
