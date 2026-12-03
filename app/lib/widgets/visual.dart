import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../theme.dart';

/// Logo de STX (fondo transparente).
class LogoStx extends StatelessWidget {
  final double alto;
  const LogoStx({super.key, this.alto = 48});

  @override
  Widget build(BuildContext context) => Image.asset(
        // En modo oscuro: letras blancas (el rojo se conserva)
        Theme.of(context).brightness == Brightness.dark ? 'assets/logo_stx_oscuro.png' : 'assets/logo_stx.png',
        height: alto,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      );
}

/// Logo dentro de una "píldora" blanca, para fondos oscuros.
class LogoEnPildora extends StatelessWidget {
  final double alto;
  const LogoEnPildora({super.key, this.alto = 34});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 2))],
        ),
        child: Image.asset('assets/logo_stx.png', height: alto, fit: BoxFit.contain),
      );
}

/// Pantalla de carga con el logo animado.
class PantallaCarga extends StatelessWidget {
  final String? texto;
  const PantallaCarga({super.key, this.texto});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: ColoresStx.degradado),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 30, offset: Offset(0, 10))],
                ),
                child: Image.asset('assets/logo_stx.png', height: 70),
              )
                  .animate()
                  .fadeIn(duration: 500.ms)
                  .scale(begin: const Offset(0.8, 0.8), curve: Curves.easeOutBack, duration: 700.ms)
                  .then()
                  .shimmer(duration: 1200.ms, color: Colors.white70),
              const SizedBox(height: 28),
              const Text('Control de Patio',
                      style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 1))
                  .animate()
                  .fadeIn(delay: 300.ms, duration: 500.ms)
                  .slideY(begin: 0.4),
              const SizedBox(height: 28),
              const SizedBox(width: 160, child: LinearProgressIndicator(color: Colors.white, backgroundColor: Colors.white24))
                  .animate()
                  .fadeIn(delay: 600.ms),
              if (texto != null) ...[
                const SizedBox(height: 16),
                Text(texto!, style: const TextStyle(color: Colors.white70)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Número que sube animado hasta su valor.
class ContadorAnimado extends StatelessWidget {
  final int valor;
  final TextStyle? estilo;
  const ContadorAnimado({super.key, required this.valor, this.estilo});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: valor.toDouble()),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => Text('${v.round()}', style: estilo),
      );
}

/// Tarjeta que se "hunde" un poco al tocarla.
class TarjetaPresionable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final Color? color;
  const TarjetaPresionable({super.key, required this.child, this.onTap, this.color});

  @override
  State<TarjetaPresionable> createState() => _TarjetaPresionableState();
}

class _TarjetaPresionableState extends State<TarjetaPresionable> {
  bool _presionada = false;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _presionada ? 0.95 : 1,
      duration: const Duration(milliseconds: 120),
      child: Card(
        color: widget.color,
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: (v) => setState(() => _presionada = v),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Ícono grande animado para resultados (éxito, advertencia, error).
class IconoResultado extends StatelessWidget {
  final IconData icono;
  final Color color;
  const IconoResultado({super.key, required this.icono, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), shape: BoxShape.circle),
        child: Icon(icono, color: color, size: 56),
      )
          .animate()
          .scale(begin: const Offset(0.3, 0.3), curve: Curves.elasticOut, duration: 900.ms)
          .fadeIn(duration: 250.ms);
}

/// Saludo según la hora del día.
String saludo() {
  final h = DateTime.now().hour;
  if (h < 12) return 'Buenos días';
  if (h < 19) return 'Buenas tardes';
  return 'Buenas noches';
}
