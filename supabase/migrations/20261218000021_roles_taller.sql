-- =====================================================================
-- Taller — Fase 0 (parte 1): roles nuevos.
-- Va en su propio archivo porque un valor nuevo de enum no se puede usar
-- en la misma transacción en que se agrega.
--
--   taller     jefe de taller y su asistente (mismos permisos)
--   direccion  autoriza OT arriba del monto y todo taller externo
--   gerencia   consulta tablero, costos y reportes
--   mecanico   ve y trabaja sus OT asignadas
-- =====================================================================
alter type rol_usuario add value if not exists 'taller';
alter type rol_usuario add value if not exists 'direccion';
alter type rol_usuario add value if not exists 'gerencia';
alter type rol_usuario add value if not exists 'mecanico';
