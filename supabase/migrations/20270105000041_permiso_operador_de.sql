-- =====================================================================
-- STX Control de Patio — Corrección de la 2.8.0
--
-- Las vistas v_ordenes_trabajo y v_unidades_propias usan las funciones
-- _operador_de y _ot_abierta, pero los usuarios no tenían permiso de
-- ejecutarlas y en Supabase las pantallas marcaban
-- "permission denied for function …".
-- Solo regresan el operador asignado a una unidad y si un estado de OT está abierto.
-- (Se puede volver a ejecutar sin problema.)
-- =====================================================================
grant execute on function _operador_de(uuid) to authenticated;
grant execute on function _ot_abierta(text) to authenticated;
