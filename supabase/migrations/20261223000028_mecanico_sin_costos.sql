-- =====================================================================
-- Taller — el mecánico no ve costos ni tiempos
--
-- Los costos de la OT y el contador de cada tarea son internos de taller.
-- El usuario de mecánico (opcional) ya no lee las tablas de taller:
-- solo recibe, por dos funciones, sus tareas y las OT abiertas, sin
-- montos, sin proveedor y sin minutos.
-- =====================================================================

-- Las tablas de OT y personal ya no son legibles para el mecánico
drop policy lectura_taller on ordenes_trabajo;
drop policy lectura_taller on ot_historial;
drop policy lectura_taller on ot_tareas;
drop policy lectura_taller on ot_tramos;
drop policy lectura_taller on personal_taller;
create policy lectura_taller on ordenes_trabajo for select to authenticated
  using (tengo_modulo('taller') and mi_rol() <> 'mecanico');
create policy lectura_taller on ot_historial for select to authenticated
  using (tengo_modulo('taller') and mi_rol() <> 'mecanico');
create policy lectura_taller on ot_tareas for select to authenticated
  using (tengo_modulo('taller') and mi_rol() <> 'mecanico');
create policy lectura_taller on ot_tramos for select to authenticated
  using (tengo_modulo('taller') and mi_rol() <> 'mecanico');
create policy lectura_taller on personal_taller for select to authenticated
  using (tengo_modulo('taller') and mi_rol() <> 'mecanico');

-- Mis tareas abiertas (el mecánico ligado a su registro)
create or replace function mis_tareas_mecanico() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_yo uuid := _mi_personal();
begin
  perform _exigir(mi_rol() = 'mecanico', 'Solo para usuarios de mecánico');
  return jsonb_build_object(
    'ligado', v_yo is not null,
    'tareas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'ot_id', t.ot_id, 'folio_texto', _folio_ot(o.folio),
               'unidad_tipo', u.tipo, 'unidad_numero', u.numero,
               'descripcion', t.descripcion, 'estado', t.estado, 'prioridad', o.prioridad,
               'prioridad_orden', case o.prioridad when 'urgente' then 0 when 'normal' then 1 else 2 end,
               'posicion', t.posicion, 'motivo_pausa', t.motivo_pausa, 'motivo_regreso', t.motivo_regreso,
               'asignada_en', t.asignada_en, 'creada_en', t.creada_en))
        from ot_tareas t
        join ordenes_trabajo o on o.id = t.ot_id
        join unidades u on u.id = o.unidad_id
       where v_yo is not null and t.mecanico_id = v_yo
         and t.estado in ('asignada', 'en_curso', 'en_pausa', 'por_revisar')), '[]'::jsonb));
end $$;

-- Órdenes abiertas con sus tareas, sin costos ni proveedor ni tiempos
create or replace function ot_abiertas_mecanico() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(mi_rol() = 'mecanico', 'Solo para usuarios de mecánico');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', o.id, 'folio_texto', _folio_ot(o.folio), 'unidad_tipo', u.tipo, 'unidad_numero', u.numero,
             'marca', u.marca, 'modelo', u.modelo, 'prioridad', o.prioridad, 'sistema', o.sistema,
             'falla', o.falla, 'diagnostico', o.diagnostico, 'externo', o.externo, 'estado', o.estado,
             'creado_en', o.creado_en,
             'tareas', coalesce((
               select jsonb_agg(jsonb_build_object('descripcion', t.descripcion, 'estado', t.estado,
                                                   'mecanico', pt.nombre) order by t.creada_en)
                 from ot_tareas t left join personal_taller pt on pt.id = t.mecanico_id
                where t.ot_id = o.id and t.estado <> 'cancelada'), '[]'::jsonb))
           order by case o.prioridad when 'urgente' then 0 when 'normal' then 1 else 2 end, o.creado_en)
      from ordenes_trabajo o join unidades u on u.id = o.unidad_id
     where o.estado not in ('liberada', 'rechazada', 'cancelada')), '[]'::jsonb);
end $$;

revoke execute on function mis_tareas_mecanico(), ot_abiertas_mecanico() from public, anon;
grant execute on function mis_tareas_mecanico(), ot_abiertas_mecanico() to authenticated;
