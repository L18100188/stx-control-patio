import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/repositorio.dart';

/// Estado de una inspección (checklist) mientras se llena.
class InspeccionCtrl extends ChangeNotifier {
  final String elemento; // 'caja' | 'tractocamion'
  final String plantilla; // 'caja_10' | 'tractocamion_7'
  final String id = const Uuid().v4();
  List<PuntoPlantilla> puntos = const [];
  final Map<int, String> resultados = {}; // orden -> correcto | anomalia | no_aplica
  final Map<int, String> observaciones = {};
  String? errorCarga;
  bool cargando = true;

  InspeccionCtrl({required this.elemento, required this.plantilla}) {
    cargar();
  }

  String get titulo => elemento == 'caja' ? 'Inspección de caja' : 'Inspección de tractocamión';

  Future<void> cargar() async {
    cargando = true;
    errorCarga = null;
    notifyListeners();
    try {
      puntos = await Repositorio().puntosPlantilla(plantilla);
      if (puntos.isEmpty) errorCarga = 'No se encontró el checklist "$plantilla"';
    } catch (e) {
      errorCarga = mensajeDeError(e);
    }
    cargando = false;
    notifyListeners();
  }

  bool get completa => puntos.isNotEmpty && puntos.every((p) => resultados.containsKey(p.orden));
  int get contestados => puntos.where((p) => resultados.containsKey(p.orden)).length;
  bool get tieneAnomalia => resultados.values.contains('anomalia');

  /// Las anomalías deben llevar una descripción.
  bool get anomaliasDescritas => resultados.entries
      .where((e) => e.value == 'anomalia')
      .every((e) => (observaciones[e.key] ?? '').trim().isNotEmpty);

  void marcar(int orden, String resultado) {
    resultados[orden] = resultado;
    notifyListeners();
  }

  void todoCorrecto() {
    for (final p in puntos) {
      resultados.putIfAbsent(p.orden, () => 'correcto');
    }
    notifyListeners();
  }

  void observar(int orden, String texto) => observaciones[orden] = texto;

  Map<String, dynamic> aJson() => {
        'id': id,
        'elemento': elemento,
        'plantilla': plantilla,
        'puntos': [
          for (final p in puntos)
            {
              'orden': p.orden,
              'resultado': resultados[p.orden],
              if ((observaciones[p.orden] ?? '').trim().isNotEmpty)
                'observaciones': observaciones[p.orden]!.trim(),
            }
        ],
      };
}

class ChecklistInspeccion extends StatelessWidget {
  final InspeccionCtrl ctrl;
  final bool mostrarErrores;

  const ChecklistInspeccion({super.key, required this.ctrl, this.mostrarErrores = false});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        if (ctrl.cargando) {
          return const Padding(
              padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
        }
        if (ctrl.errorCarga != null) {
          return ListTile(
            leading: Icon(Icons.error_outline, color: tema.colorScheme.error),
            title: Text(ctrl.errorCarga!),
            trailing: TextButton(onPressed: ctrl.cargar, child: const Text('Reintentar')),
          );
        }
        final incompleta = mostrarErrores && !ctrl.completa;
        return Card(
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: incompleta
                  ? tema.colorScheme.error
                  : ctrl.tieneAnomalia
                      ? Colors.orange
                      : tema.colorScheme.outlineVariant,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('${ctrl.titulo} (${ctrl.contestados}/${ctrl.puntos.length})',
                          style: tema.textTheme.titleSmall),
                    ),
                    TextButton.icon(
                      onPressed: ctrl.completa ? null : ctrl.todoCorrecto,
                      icon: const Icon(Icons.done_all),
                      label: const Text('Resto correcto'),
                    ),
                  ],
                ),
                for (final p in ctrl.puntos) ...[
                  const Divider(height: 20),
                  Text('${p.orden}. ${p.descripcion}'),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    emptySelectionAllowed: true,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'correcto', label: Text('Correcto')),
                      ButtonSegment(value: 'anomalia', label: Text('Anomalía')),
                      ButtonSegment(value: 'no_aplica', label: Text('No aplica')),
                    ],
                    selected: {if (ctrl.resultados[p.orden] != null) ctrl.resultados[p.orden]!},
                    onSelectionChanged: (s) {
                      if (s.isNotEmpty) ctrl.marcar(p.orden, s.first);
                    },
                    style: ButtonStyle(
                      backgroundColor: WidgetStateProperty.resolveWith((estados) {
                        if (!estados.contains(WidgetState.selected)) return null;
                        return switch (ctrl.resultados[p.orden]) {
                          'correcto' => Colors.green.withValues(alpha: 0.25),
                          'anomalia' => Colors.orange.withValues(alpha: 0.35),
                          _ => null,
                        };
                      }),
                    ),
                  ),
                  if (ctrl.resultados[p.orden] == 'anomalia') ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: ctrl.observaciones[p.orden],
                      decoration: InputDecoration(
                        labelText: 'Describe la anomalía *',
                        errorText: mostrarErrores && (ctrl.observaciones[p.orden] ?? '').trim().isEmpty
                            ? 'Obligatorio'
                            : null,
                      ),
                      onChanged: (t) => ctrl.observar(p.orden, t),
                    ),
                  ],
                  if (mostrarErrores && ctrl.resultados[p.orden] == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('Falta revisar este punto',
                          style: TextStyle(color: tema.colorScheme.error, fontSize: 12)),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
