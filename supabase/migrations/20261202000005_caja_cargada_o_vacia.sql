-- =====================================================================
-- La caja en una entrada/salida debe ser "cargada" o "vacía".
-- Se elimina la opción "no especificada" para nuevos registros.
-- (NOT VALID: no revisa registros anteriores, solo los nuevos.)
-- =====================================================================
alter table movimientos
  add constraint mov_caja_cargada_o_vacia
  check (tipo_movimiento not in ('entrada', 'salida')
         or tipo_operacion is distinct from 'caja'
         or condicion_caja in ('cargada', 'vacia'))
  not valid;
