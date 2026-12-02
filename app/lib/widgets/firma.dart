import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Guarda los trazos de una firma y la exporta como PNG.
class FirmaCtrl extends ChangeNotifier {
  final List<List<Offset>> _trazos = [];
  Size _tamano = Size.zero;

  bool get vacia => _trazos.every((t) => t.length < 2);

  void _iniciar(Offset p) {
    _trazos.add([p]);
    notifyListeners();
  }

  void _agregar(Offset p) {
    if (_trazos.isEmpty) return;
    _trazos.last.add(p);
    notifyListeners();
  }

  void limpiar() {
    _trazos.clear();
    notifyListeners();
  }

  /// PNG con fondo blanco y tinta negra.
  Future<Uint8List> aPng() async {
    const escala = 2.0;
    final grabadora = ui.PictureRecorder();
    final lienzo = Canvas(grabadora);
    lienzo.scale(escala);
    lienzo.drawRect(Offset.zero & _tamano, Paint()..color = Colors.white);
    _pintar(lienzo, _trazos, Colors.black);
    final imagen = await grabadora
        .endRecording()
        .toImage((_tamano.width * escala).ceil(), (_tamano.height * escala).ceil());
    final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
    return datos!.buffer.asUint8List();
  }
}

void _pintar(Canvas c, List<List<Offset>> trazos, Color color) {
  final pincel = Paint()
    ..color = color
    ..strokeWidth = 2.5
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;
  for (final t in trazos) {
    if (t.length == 1) {
      c.drawCircle(t.first, 1.2, pincel..style = PaintingStyle.fill);
      pincel.style = PaintingStyle.stroke;
      continue;
    }
    final ruta = Path()..moveTo(t.first.dx, t.first.dy);
    for (final p in t.skip(1)) {
      ruta.lineTo(p.dx, p.dy);
    }
    c.drawPath(ruta, pincel);
  }
}

/// Recuadro para firmar con el dedo.
class CampoFirma extends StatelessWidget {
  final FirmaCtrl ctrl;
  final String titulo;
  final bool mostrarError;

  const CampoFirma({super.key, required this.ctrl, required this.titulo, this.mostrarError = false});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final error = mostrarError && ctrl.vacia;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(titulo, style: tema.textTheme.titleSmall)),
                TextButton.icon(
                  onPressed: ctrl.vacia ? null : ctrl.limpiar,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Borrar'),
                ),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: 150,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: error ? tema.colorScheme.error : Colors.grey, width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: LayoutBuilder(
                  builder: (context, c) {
                    ctrl._tamano = Size(c.maxWidth, c.maxHeight);
                    return GestureDetector(
                      // Evita que la pantalla se desplace mientras se firma
                      onVerticalDragStart: (d) => ctrl._iniciar(d.localPosition),
                      onVerticalDragUpdate: (d) => ctrl._agregar(d.localPosition),
                      onHorizontalDragStart: (d) => ctrl._iniciar(d.localPosition),
                      onHorizontalDragUpdate: (d) => ctrl._agregar(d.localPosition),
                      onTapDown: (d) => ctrl._iniciar(d.localPosition),
                      child: CustomPaint(
                        painter: _PintorFirma(ctrl._trazos),
                        size: Size.infinite,
                        child: ctrl.vacia
                            ? const Center(
                                child: Text('Firme aquí con el dedo', style: TextStyle(color: Colors.grey)))
                            : null,
                      ),
                    );
                  },
                ),
              ),
            ),
            if (error)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Falta la firma', style: TextStyle(color: tema.colorScheme.error, fontSize: 12)),
              ),
          ],
        );
      },
    );
  }
}

class _PintorFirma extends CustomPainter {
  final List<List<Offset>> trazos;
  _PintorFirma(this.trazos);

  @override
  void paint(Canvas canvas, Size size) => _pintar(canvas, trazos, Colors.black);

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
