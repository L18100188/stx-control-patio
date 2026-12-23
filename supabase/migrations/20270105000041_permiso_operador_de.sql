-- =====================================================================
-- STX Control de Patio — Corrección de la 2.8.0
--
-- La vista v_ordenes_trabajo muestra el operador asignado con la función
-- _operador_de, pero la migración 39 le quitó el permiso a los usuarios y
-- en Supabase todo lo que lee las OT marcaba
-- "permission denied for function _operador_de".
-- Solo regresa el id del operador asignado a una unidad.
-- =====================================================================
grant execute on function _operador_de(uuid) to authenticated;
