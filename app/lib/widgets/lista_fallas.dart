import 'package:flutter/material.dart';

/// Sistemas de la unidad (los mismos nombres que usa taller) con su ícono.
const sistemasFalla = <(String, IconData)>[
  ('Motor', Icons.settings),
  ('Frenos y aire', Icons.do_not_step),
  ('Llantas', Icons.tire_repair),
  ('Eléctrico y luces', Icons.lightbulb_outline),
  ('Dirección y suspensión', Icons.swap_vert),
  ('Tren motriz', Icons.precision_manufacturing_outlined),
  ('Cabina', Icons.airline_seat_recline_normal),
  ('Carrocería y caja', Icons.rv_hookup),
  ('Seguridad', Icons.health_and_safety_outlined),
  ('Otro', Icons.more_horiz),
];

/// Sistemas que no aplican a una caja.
const _soloTracto = {'Motor', 'Tren motriz', 'Cabina'};

const maxFallas = 10;

/// Una falla en captura.
class FallaCaptura {
  String? sistema;
  final TextEditingController texto;
  FallaCaptura({this.sistema, String? falla}) : texto = TextEditingController(text: falla);

  bool get vacia => texto.text.trim().isEmpty;
  Map<String, dynamic> toJson() => {'sistema': sistema, 'falla': texto.text.trim()};
}

/// Controla la lista de fallas de un formulario.
class ListaFallasController extends ChangeNotifier {
  final List<FallaCaptura> fallas;
  ListaFallasController({String? falla, String? sistema})
      : fallas = [FallaCaptura(sistema: sistema, falla: falla)];

  /// Las fallas escritas, sin las vacías: `[{sistema, falla}]`.
  List<Map<String, dynamic>> get valor => [for (final f in fallas) if (!f.vacia) f.toJson()];
  bool get vacia => valor.isEmpty;

  void agregar() {
    if (fallas.length >= maxFallas) return;
    fallas.add(FallaCaptura());
    notifyListeners();
  }

  void quitar(int i) {
    if (fallas.length <= 1) {
      fallas.first
        ..texto.clear()
        ..sistema = null;
    } else {
      fallas.removeAt(i).texto.dispose();
    }
    notifyListeners();
  }

  void sistema(int i, String? s) {
    fallas[i].sistema = fallas[i].sistema == s ? null : s;
    notifyListeners();
  }

  void limpiar() {
    for (final f in fallas.skip(1)) {
      f.texto.dispose();
    }
    fallas
      ..removeRange(1, fallas.length)
      ..first.texto.clear()
      ..first.sistema = null;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final f in fallas) {
      f.texto.dispose();
    }
    super.dispose();
  }
}

/// Lista de fallas: cada una con su sistema (opcional) y descripción, y el botón
/// "Agregar otra falla". La usan el operador, caseta, despacho y taller.
class ListaFallas extends StatelessWidget {
  final ListaFallasController controller;
  final String? tipoUnidad; // 'caja' oculta motor, tren motriz y cabina
  final bool mostrarError;
  final bool autofocus;
  const ListaFallas(
      {super.key, required this.controller, this.tipoUnidad, this.mostrarError = false, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final lista = sistemasFalla.where((s) => tipoUnidad != 'caja' || !_soloTracto.contains(s.$1)).toList();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final fallas = controller.fallas;
        final varias = fallas.length > 1;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, f) in fallas.indexed)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 10),
              decoration: BoxDecoration(
                border: Border.all(color: tema.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(varias ? 'Falla ${i + 1}' : 'Falla', style: tema.textTheme.titleSmall)),
                  if (varias || !f.vacia)
                    IconButton(
                      tooltip: varias ? 'Quitar esta falla' : 'Borrar',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => controller.quitar(i),
                    ),
                ]),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final (s, icono) in lista)
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(icono, size: 16),
                      label: Text(s),
                      selected: f.sistema == s,
                      onSelected: (_) => controller.sistema(i, s),
                    ),
                ]),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: TextField(
                    controller: f.texto,
                    autofocus: autofocus && i == 0,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: 400,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: '¿Qué tiene?',
                      hintText: 'Qué pasa, dónde, desde cuándo',
                      counterText: '',
                      errorText: mostrarError && i == 0 && controller.vacia ? 'Describe la falla' : null,
                    ),
                  ),
                ),
              ]),
            ),
          if (fallas.length < maxFallas)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: controller.agregar,
                icon: const Icon(Icons.add_circle_outline),
                label: const Text('Agregar otra falla'),
              ),
            ),
        ]);
      },
    );
  }
}
