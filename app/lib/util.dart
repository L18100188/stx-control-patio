/// Formatos de fecha y tiempo en español, sin dependencias extra.
String dosDigitos(int n) => n.toString().padLeft(2, '0');

String fechaHora(DateTime d) {
  final l = d.toLocal();
  return '${dosDigitos(l.day)}/${dosDigitos(l.month)} ${dosDigitos(l.hour)}:${dosDigitos(l.minute)}';
}

String hora(DateTime d) {
  final l = d.toLocal();
  return '${dosDigitos(l.hour)}:${dosDigitos(l.minute)}';
}

/// "45 min", "3 h 20 min", "2 d 4 h"
String duracionDesde(DateTime d) {
  final t = DateTime.now().difference(d);
  if (t.inMinutes < 1) return 'recién';
  if (t.inHours < 1) return '${t.inMinutes} min';
  if (t.inDays < 1) return '${t.inHours} h ${t.inMinutes % 60} min';
  return '${t.inDays} d ${t.inHours % 24} h';
}
