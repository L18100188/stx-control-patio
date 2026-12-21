-- =====================================================================
-- Taller — correcciones de las pruebas de la Fase 1A
--
--  * No se trabaja una OT sin autorizar: las tareas se pueden planear,
--    pero ninguna empieza hasta que la OT está autorizada.
--  * Una OT solo se termina con al menos una tarea terminada y aprobada.
--  * El historial de la OT guarda también los avances de cada tarea
--    (agregada, asignada, empezó, pausa, terminada, regresada, cancelada)
--    con quién lo marcó.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Empezar tareas solo con la OT autorizada
-- ---------------------------------------------------------------------
create or replace function _iniciar_tarea(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  t ot_tareas;
  v_ot text;
  v_otra text;
  v_nombre text;
begin
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(t.mecanico_id is not null, 'Asigna la tarea a alguien antes de empezarla');
  perform _exigir(t.estado in ('asignada', 'en_pausa'), 'La tarea no se puede empezar');
  select estado into v_ot from ordenes_trabajo where id = t.ot_id for update;
  perform _exigir(v_ot <> 'por_autorizar', 'La OT espera la autorización de la directora. Aún no se puede trabajar.');
  perform _exigir(v_ot not in ('solicitud', 'diagnostico'), 'Autoriza la OT antes de empezar a trabajar.');
  perform _exigir(v_ot in ('autorizada', 'en_reparacion', 'espera_refaccion'), 'La OT ya no está abierta');
  select descripcion into v_otra from ot_tareas where mecanico_id = t.mecanico_id and estado = 'en_curso';
  select nombre into v_nombre from personal_taller where id = t.mecanico_id;
  perform _exigir(v_otra is null, v_nombre || ' ya tiene una tarea en curso (' || left(coalesce(v_otra, ''), 60)
                                  || '). Páusala o termínala primero.');
  insert into ot_tramos (tarea_id, mecanico_id) values (p_id, t.mecanico_id);
  update ot_tareas set estado = 'en_curso', iniciada_en = coalesce(iniciada_en, now()), motivo_pausa = null,
                       actualizado_en = now()
   where id = p_id;
  if v_ot in ('autorizada', 'espera_refaccion') then
    perform _cambiar_estado_ot(t.ot_id, 'en_reparacion', 'Empezó una tarea');
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 2. Terminar la OT a mano: necesita al menos una tarea aprobada
-- ---------------------------------------------------------------------
create or replace function cambiar_estado_ot(p_id uuid, p_estado text, p_nota text default null) returns text
language plpgsql security definer set search_path = public as $$
declare o ordenes_trabajo;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para cambiar la OT');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(
    (p_estado = 'espera_refaccion' and o.estado in ('autorizada', 'en_reparacion'))
    or (p_estado = 'en_reparacion' and o.estado = 'espera_refaccion')
    or (p_estado = 'terminada' and o.estado in ('autorizada', 'en_reparacion', 'espera_refaccion')),
    'No se puede pasar de ' || o.estado || ' a ' || p_estado);
  if p_estado = 'terminada' then
    perform _exigir(exists (select 1 from ot_tareas where ot_id = p_id and estado = 'aprobada'),
                    'La OT no tiene ninguna tarea terminada. Agrega y termina al menos una.');
    perform _exigir(not exists (select 1 from ot_tareas where ot_id = p_id and estado not in ('aprobada', 'cancelada')),
                    'Hay tareas sin terminar en esta OT');
  end if;
  perform _cambiar_estado_ot(p_id, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
  perform _auditar('cambiar_estado_ot', 'ordenes_trabajo', p_id, jsonb_build_object('estado', p_estado, 'nota', p_nota));
  return p_estado;
end $$;

-- ---------------------------------------------------------------------
-- 3. Historial con los avances de cada tarea
-- ---------------------------------------------------------------------
alter table ot_historial add column if not exists tarea_id uuid references ot_tareas (id) on delete cascade;

create or replace function _historial_tarea() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_quien text := (select nombre from personal_taller where id = new.mecanico_id);
  v_texto text;
begin
  if tg_op = 'INSERT' then
    v_texto := 'Tarea agregada' || coalesce(' y asignada a ' || v_quien, ', sin asignar');
  elsif new.estado is distinct from old.estado or new.mecanico_id is distinct from old.mecanico_id then
    v_texto := case
      when new.estado = 'en_curso' and old.estado = 'en_pausa' then 'Reanudó ' || coalesce(v_quien, '')
      when new.estado = 'en_curso' then 'Empezó ' || coalesce(v_quien, '')
      when new.estado = 'en_pausa' then 'Pausa: ' || coalesce(new.motivo_pausa, '')
      when new.estado = 'por_revisar' then 'Terminada, por revisar'
      when new.estado = 'aprobada' then 'Terminada y aprobada' || coalesce(': ' || new.nota_mecanico, '')
      when new.estado = 'cancelada' then 'Cancelada'
      when new.estado = 'libre' then 'Quedó sin asignar'
      when new.estado = 'asignada' and old.estado = 'por_revisar' then 'Regresada: ' || coalesce(new.motivo_regreso, '')
      when new.estado = 'asignada' and old.mecanico_id is not null then 'Reasignada a ' || coalesce(v_quien, '')
      when new.estado = 'asignada' then 'Asignada a ' || coalesce(v_quien, '')
      else new.estado end;
  end if;
  if v_texto is not null then
    insert into ot_historial (ot_id, tarea_id, estado_anterior, estado, nota)
    select new.ot_id, new.id, o.estado, o.estado, left(new.descripcion, 80) || ' — ' || trim(v_texto)
      from ordenes_trabajo o where o.id = new.ot_id;
  end if;
  return null;
end $$;

drop trigger if exists historial_tarea on ot_tareas;
create trigger historial_tarea after insert or update on ot_tareas
  for each row execute function _historial_tarea();
revoke execute on function _historial_tarea() from public, anon, authenticated;

create or replace view v_ot_historial as
select h.id, h.ot_id, h.estado_anterior, h.estado, h.nota, h.en, p.nombre as usuario, h.tarea_id
  from ot_historial h left join perfiles p on p.id = h.usuario_id;
alter view v_ot_historial set (security_invoker = true);
