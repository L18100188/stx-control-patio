-- =====================================================================
-- Facturas que llegan después de terminar la OT
--
-- Con la OT terminada o liberada, cada factura que se agrega, se quita o
-- se corrige ajusta el costo final por la diferencia (así se conserva la
-- mano de obra u otros gastos que taller ya había sumado). Queda en el
-- historial de la OT. Si el nuevo costo final pasa de lo autorizado, se
-- avisa a la directora.
-- =====================================================================
create or replace function _ajustar_costo_por_factura() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_delta numeric := 0;
  o       ordenes_trabajo;
  v_nuevo numeric;
begin
  if coalesce(new.tipo, old.tipo) <> 'factura' then
    return null;
  end if;
  if tg_op = 'INSERT' then
    if new.anulado_en is null then v_delta := new.total_mxn; end if;
  elsif new.anulado_en is not null and old.anulado_en is null then
    v_delta := -old.total_mxn;
  elsif new.anulado_en is null and new.total_mxn is distinct from old.total_mxn then
    v_delta := new.total_mxn - old.total_mxn;
  end if;
  if coalesce(v_delta, 0) = 0 then
    return null;
  end if;

  select * into o from ordenes_trabajo where id = new.ot_id for update;
  if o.estado not in ('terminada', 'liberada') then
    return null;   -- antes de terminar, el costo final se captura al terminar
  end if;
  v_nuevo := greatest(coalesce(o.costo_final, 0) + v_delta, 0);
  update ordenes_trabajo set costo_final = v_nuevo, actualizado_en = now() where id = o.id;
  insert into ot_historial (ot_id, estado_anterior, estado, nota)
  values (o.id, o.estado, o.estado,
          'Costo final actualizado por factura ' || case when v_delta > 0 then 'agregada' else 'quitada o corregida' end
          || ': $' || to_char(coalesce(o.costo_final, 0), 'FM999,999,990.00')
          || ' → $' || to_char(v_nuevo, 'FM999,999,990.00'));
  if v_nuevo > coalesce(o.monto_autorizado, 0) and o.monto_autorizado is not null
     and coalesce(o.costo_final, 0) <= o.monto_autorizado then
    perform _push(null, array['direccion'], 'Gasto de OT arriba de lo autorizado',
      _etiqueta_ot(o.id) || ': por facturas que llegaron después, el costo final es $'
        || to_char(v_nuevo, 'FM999,999,990') || ' (autorizado $' || to_char(o.monto_autorizado, 'FM999,999,990') || ').',
      jsonb_build_object('pantalla', 'ot', 'ot_id', o.id));
  end if;
  return null;
end $$;

create trigger ajustar_costo_por_factura
  after insert or update of anulado_en, total, tipo_cambio on ot_documentos
  for each row execute function _ajustar_costo_por_factura();
revoke execute on function _ajustar_costo_por_factura() from public, anon, authenticated;
