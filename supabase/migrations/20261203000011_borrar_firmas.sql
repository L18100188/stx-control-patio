-- =====================================================================
-- Ahorro de espacio: las imágenes de las firmas se borran de Storage en
-- cuanto ya no se necesitan para un PDF. Se conservan el nombre de quien
-- firmó y la fecha; solo se elimina la imagen.
--
-- Una firma ya no se necesita cuando:
--   * el correo de su movimiento ya se envió, y
--   * no es la entrada de una caja que sigue en patio (su intercambio
--     abierto todavía la usará en el PDF de salida).
-- =====================================================================

alter table firmas drop constraint firmas_ruta_storage_check;
alter table firmas alter column ruta_storage drop not null;
alter table firmas add constraint firmas_ruta_storage_check
  check (ruta_storage is null or ruta_storage like 'firmas/%');
alter table firmas add column imagen_borrada_en timestamptz;

-- Firmas cuya imagen ya se puede borrar (solo para la función del servidor)
create or replace function firmas_por_borrar(p_limite int default 200)
returns table (id uuid, ruta_storage text)
language sql stable security definer set search_path = public as $$
  select f.id, f.ruta_storage
    from firmas f
    join correos_pendientes c on c.movimiento_id = f.movimiento_id and c.enviado_en is not null
   where f.ruta_storage is not null
     and not exists (
       select 1 from intercambios i
        where i.entrada_movimiento_id = f.movimiento_id
          and i.salida_movimiento_id is null
          and not i.cancelado)
   order by f.creado_en
   limit p_limite
$$;

create or replace function marcar_firmas_borradas(p_ids uuid[])
returns void language sql security definer set search_path = public as $$
  update firmas set ruta_storage = null, imagen_borrada_en = now() where id = any (p_ids)
$$;

revoke execute on function firmas_por_borrar(int), marcar_firmas_borradas(uuid[]) from public, anon, authenticated;
grant execute on function firmas_por_borrar(int), marcar_firmas_borradas(uuid[]) to service_role;
