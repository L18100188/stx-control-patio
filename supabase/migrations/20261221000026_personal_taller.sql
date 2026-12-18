-- =====================================================================
-- Taller — Fase 1A (ajuste): los mecánicos no usan la app
--
-- Los mecánicos no tienen teléfono de la empresa. Ahora:
--   * Son "personal de taller": una lista que maneja taller (como los
--     operadores), sin usuario ni contraseña.
--   * El jefe de taller o Alexis marcan las tareas a su nombre: empezar,
--     pausar y terminada/aprobada. El contador de tiempo no cambia.
--   * Queda preparado para que, si algún día hay una terminal o alguien
--     quiere usar su teléfono, el mecánico marque él mismo (perfil_id).
-- Cada tramo de tiempo guarda quién lo registró.
-- =====================================================================

create table personal_taller (
  id              uuid primary key default gen_random_uuid(),
  nombre          text not null check (length(trim(nombre)) > 0),
  numero_empleado text,
  especialidad    text,              -- mecánico, eléctrico, llantero, ayudante…
  telefono        text,
  perfil_id       uuid unique references perfiles (id),  -- solo si usa la app con su usuario
  activo          boolean not null default true,
  baja_en         timestamptz,
  baja_motivo     text,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz
);
create unique index personal_taller_numero_uq on personal_taller (upper(trim(numero_empleado)))
  where numero_empleado is not null;
create unique index personal_taller_nombre_uq on personal_taller (upper(trim(nombre))) where activo;

alter table personal_taller enable row level security;
create policy lectura_taller on personal_taller for select to authenticated using (tengo_modulo('taller'));
revoke insert, update, delete on personal_taller from authenticated, anon;

-- Los usuarios mecánico que ya existían pasan a la lista con el mismo id,
-- así sus tareas y tiempos se conservan.
insert into personal_taller (id, nombre, perfil_id, activo)
select p.id, p.nombre, p.id, p.activo from perfiles p where p.rol = 'mecanico'
on conflict do nothing;

alter table ot_tareas drop constraint ot_tareas_mecanico_id_fkey;
alter table ot_tareas add constraint ot_tareas_mecanico_id_fkey
  foreign key (mecanico_id) references personal_taller (id);
alter table ot_tramos drop constraint ot_tramos_mecanico_id_fkey;
alter table ot_tramos add constraint ot_tramos_mecanico_id_fkey
  foreign key (mecanico_id) references personal_taller (id);
alter table ot_tramos
  add column registrado_por uuid references perfiles (id) default auth.uid(),  -- quién marcó el inicio
  add column cerrado_por    uuid references perfiles (id);                     -- quién marcó el fin

-- ---------------------------------------------------------------------
-- Catálogo de personal de taller
-- ---------------------------------------------------------------------
create or replace function guardar_personal_taller(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_nombre text := _texto(p, 'nombre');
  v_num    text := upper(_texto(p, 'numero_empleado'));
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta personal de taller');
  perform _exigir(v_nombre is not null, 'Escribe el nombre');
  perform _exigir(v_num is null or not exists (select 1 from personal_taller where upper(trim(numero_empleado)) = v_num
                                                  and id is distinct from v_id), 'Ya existe alguien con ese número de empleado');
  perform _exigir(not exists (select 1 from personal_taller where activo and upper(trim(nombre)) = upper(v_nombre)
                                and id is distinct from v_id), 'Ya existe alguien activo con ese nombre');
  if v_id is null then
    insert into personal_taller (nombre) values (v_nombre) returning id into v_id;
  end if;
  update personal_taller set nombre = v_nombre, numero_empleado = v_num, especialidad = _texto(p, 'especialidad'),
                             telefono = _texto(p, 'telefono'), actualizado_en = now()
   where id = v_id;
  perform _exigir(found, 'No existe');
  perform _auditar('guardar_personal_taller', 'personal_taller', v_id, p);
  return v_id;
end $$;

create or replace function baja_personal_taller(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de baja personal de taller');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo de la baja');
  perform _exigir(not exists (select 1 from ot_tareas where mecanico_id = p_id and estado in ('en_curso', 'en_pausa', 'asignada')),
                  'Tiene tareas pendientes. Reasígnalas antes de darlo de baja.');
  update personal_taller set activo = false, baja_en = now(), baja_motivo = trim(p_motivo), actualizado_en = now()
   where id = p_id;
  perform _exigir(found, 'No existe');
  perform _auditar('baja_personal_taller', 'personal_taller', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

create or replace function reactivar_personal_taller(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'No tienes permiso para reactivar personal de taller');
  update personal_taller set activo = true, baja_en = null, baja_motivo = null, actualizado_en = now() where id = p_id;
  perform _exigir(found, 'No existe');
  perform _auditar('reactivar_personal_taller', 'personal_taller', p_id, null);
end $$;

-- ---------------------------------------------------------------------
-- Ayudantes
-- ---------------------------------------------------------------------
-- El tramo abierto se cierra guardando quién lo cerró
create or replace function _cerrar_tramo(p_tarea uuid, p_motivo text) returns void
language sql security definer set search_path = public as $$
  update ot_tramos set fin = now(), motivo = p_motivo, cerrado_por = auth.uid()
   where tarea_id = p_tarea and fin is null
$$;

-- Avisos: solo si el mecánico usa la app con su usuario (opcional)
create or replace function _avisar_tarea(p_tarea uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  t ot_tareas;
  v_perfil uuid;
begin
  select * into t from ot_tareas where id = p_tarea;
  if t.estado <> 'asignada' then return; end if;
  select perfil_id into v_perfil from personal_taller where id = t.mecanico_id;
  if v_perfil is null then return; end if;
  perform _push(v_perfil, null,
    case when t.veces_regresada > 0 and t.motivo_regreso is not null then 'Tarea regresada para corregir'
         else 'Tarea nueva asignada' end,
    _etiqueta_ot(t.ot_id) || ': ' || left(t.descripcion, 100) || coalesce(' — ' || left(t.motivo_regreso, 80), ''),
    jsonb_build_object('pantalla', 'tareas'));
end $$;

-- Mi registro de personal de taller (si uso la app como mecánico)
create or replace function _mi_personal() returns uuid
language sql stable security definer set search_path = public as $$
  select pt.id from personal_taller pt join perfiles p on p.id = pt.perfil_id
   where pt.perfil_id = auth.uid() and pt.activo and p.activo
$$;

-- ¿Quién puede mover esta tarea? Taller (a nombre del mecánico) o el propio mecánico.
create or replace function _mi_tarea(p_id uuid) returns ot_tareas
language plpgsql security definer set search_path = public as $$
declare t ot_tareas;
begin
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(found, 'La tarea no existe');
  perform _exigir(administro_taller() or (t.mecanico_id is not null and t.mecanico_id = _mi_personal()),
                  'No tienes permiso para mover esta tarea');
  return t;
end $$;

create or replace function _validar_personal(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(p_id is null or exists (select 1 from personal_taller where id = p_id and activo),
                  'Elige a alguien del personal de taller activo');
end $$;

-- Inicia (o reanuda) una tarea; la usan iniciar_tarea y agregar_tarea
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
  perform _exigir(v_ot in ('solicitud', 'diagnostico', 'autorizada', 'en_reparacion', 'espera_refaccion'),
                  'La OT ya no está abierta');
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
  elsif v_ot = 'solicitud' then
    perform _cambiar_estado_ot(t.ot_id, 'diagnostico', 'Empezó una tarea');
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Tareas: taller
-- ---------------------------------------------------------------------
-- p: ot_id, descripcion, mecanico_id (vacío = sin asignar), minutos_estimados, iniciar (empieza ya)
create or replace function agregar_tarea(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_ot  uuid := (p ->> 'ot_id')::uuid;
  v_mec uuid := (p ->> 'mecanico_id')::uuid;
  v_id  uuid;
  v_estado text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para agregar tareas');
  select estado into v_estado from ordenes_trabajo where id = v_ot for update;
  perform _exigir(v_estado is not null, 'La OT no existe');
  perform _exigir(_ot_abierta(v_estado) and v_estado <> 'terminada', 'La OT ya no admite tareas');
  perform _exigir(_texto(p, 'descripcion') is not null, 'Describe la tarea');
  perform _validar_personal(v_mec);
  insert into ot_tareas (ot_id, descripcion, mecanico_id, estado, minutos_estimados, asignada_en)
  values (v_ot, _texto(p, 'descripcion'), v_mec, case when v_mec is null then 'libre' else 'asignada' end,
          (p ->> 'minutos_estimados')::int, case when v_mec is not null then now() end)
  returning id into v_id;
  if v_estado = 'solicitud' then
    perform _cambiar_estado_ot(v_ot, 'diagnostico', 'Taller revisa la solicitud');
  end if;
  if v_mec is not null and coalesce((p ->> 'iniciar')::boolean, false) then
    perform _iniciar_tarea(v_id);
  else
    perform _avisar_tarea(v_id);
  end if;
  perform _auditar('agregar_tarea', 'ot_tareas', v_id, p);
  return v_id;
end $$;

-- Asigna, reasigna o deja sin asignar (p_mecanico null). Si estaba en curso, se pausa.
create or replace function asignar_tarea(p_id uuid, p_mecanico uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  t ot_tareas;
  v_perfil uuid;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para asignar tareas');
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(found, 'La tarea no existe');
  perform _exigir(t.estado in ('libre', 'asignada', 'en_curso', 'en_pausa'), 'La tarea ya se terminó');
  perform _validar_personal(p_mecanico);
  if t.mecanico_id is not distinct from p_mecanico then return; end if;
  perform _cerrar_tramo(p_id, 'Reasignada');
  update ot_tareas set
    mecanico_id  = p_mecanico,
    estado       = case when p_mecanico is null then 'libre' else 'asignada' end,
    asignada_en  = case when p_mecanico is null then null else now() end,
    posicion     = null,
    motivo_pausa = null,
    actualizado_en = now()
  where id = p_id;
  select perfil_id into v_perfil from personal_taller where id = t.mecanico_id;
  if v_perfil is not null then
    perform _push(v_perfil, null, 'Tarea reasignada',
      _etiqueta_ot(t.ot_id) || ': ' || left(t.descripcion, 80) || ' ya no está en tu cola.',
      jsonb_build_object('pantalla', 'tareas'));
  end if;
  perform _avisar_tarea(p_id);
  perform _auditar('asignar_tarea', 'ot_tareas', p_id, jsonb_build_object('mecanico_id', p_mecanico));
end $$;

-- Aprobar acepta la tarea por revisar, o directamente la que está en curso o
-- en pausa (el jefe la vio terminada en el patio). Regresar solo por revisar.
create or replace function revisar_tarea(p_id uuid, p_aprobar boolean, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para revisar tareas');
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(found, 'La tarea no existe');
  if p_aprobar then
    perform _exigir(t.estado in ('por_revisar', 'en_curso', 'en_pausa'),
                    'Solo se aprueba una tarea empezada o por revisar');
    perform _cerrar_tramo(p_id, 'Terminada y aprobada');
    update ot_tareas set estado = 'aprobada', aprobada_por = auth.uid(), aprobada_en = now(),
                         terminada_en = coalesce(terminada_en, now()), motivo_pausa = null,
                         nota_mecanico = coalesce(nullif(trim(coalesce(p_motivo, '')), ''), nota_mecanico),
                         actualizado_en = now()
     where id = p_id;
    perform _revisar_fin_ot(t.ot_id);
  else
    perform _exigir(t.estado = 'por_revisar', 'La tarea no está por revisar');
    perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe qué hay que corregir');
    update ot_tareas set estado = 'asignada', motivo_regreso = trim(p_motivo), veces_regresada = veces_regresada + 1,
                         terminada_en = null, posicion = 0, actualizado_en = now()
     where id = p_id;
    perform _avisar_tarea(p_id);
  end if;
  perform _auditar('revisar_tarea', 'ot_tareas', p_id, jsonb_build_object('aprobar', p_aprobar, 'motivo', p_motivo));
end $$;

-- ---------------------------------------------------------------------
-- Tareas: empezar, pausar, terminar (taller a nombre del mecánico, o el mecánico)
-- ---------------------------------------------------------------------
create or replace function tomar_tarea(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_yo uuid := _mi_personal();
begin
  perform _exigir(v_yo is not null, 'Solo el personal de taller con usuario toma tareas');
  update ot_tareas set mecanico_id = v_yo, estado = 'asignada', asignada_en = now(), actualizado_en = now()
   where id = p_id and estado = 'libre';
  perform _exigir(found, 'Alguien más ya tomó esta tarea');
  perform _auditar('tomar_tarea', 'ot_tareas', p_id, null);
end $$;

create or replace function iniciar_tarea(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas := _mi_tarea(p_id);
begin
  perform _iniciar_tarea(t.id);
  perform _auditar('iniciar_tarea', 'ot_tareas', p_id, null);
end $$;

create or replace function pausar_tarea(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas := _mi_tarea(p_id);
begin
  perform _exigir(t.estado = 'en_curso', 'La tarea no está en curso');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Elige el motivo de la pausa');
  perform _cerrar_tramo(p_id, 'Pausa: ' || trim(p_motivo));
  update ot_tareas set estado = 'en_pausa', motivo_pausa = trim(p_motivo), actualizado_en = now() where id = p_id;
  perform _auditar('pausar_tarea', 'ot_tareas', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

-- Terminar deja la tarea por revisar (lo usa el mecánico que tiene la app)
create or replace function terminar_tarea(p_id uuid, p_nota text default null) returns void
language plpgsql security definer set search_path = public as $$
declare t ot_tareas := _mi_tarea(p_id);
begin
  perform _exigir(t.estado in ('en_curso', 'en_pausa'), 'Empieza la tarea antes de terminarla');
  perform _cerrar_tramo(p_id, 'Terminada');
  update ot_tareas set estado = 'por_revisar', nota_mecanico = nullif(trim(coalesce(p_nota, '')), ''),
                       terminada_en = now(), motivo_pausa = null, actualizado_en = now()
   where id = p_id;
  if not administro_taller() then
    perform _push(null, array['taller'], 'Tarea terminada, por revisar',
      _etiqueta_ot(t.ot_id) || ': ' || left(t.descripcion, 80) || ' — ' ||
        coalesce((select nombre from personal_taller where id = t.mecanico_id), 'mecánico'),
      jsonb_build_object('pantalla', 'ot', 'ot_id', t.ot_id));
  end if;
  perform _auditar('terminar_tarea', 'ot_tareas', p_id, jsonb_build_object('nota', p_nota));
end $$;

-- ---------------------------------------------------------------------
-- Vistas
-- ---------------------------------------------------------------------
create or replace view v_tareas as
select t.id, t.ot_id, o.folio, _folio_ot(o.folio) as folio_texto, o.estado as estado_ot, o.prioridad,
       u.tipo as unidad_tipo, u.numero as unidad_numero,
       t.descripcion, t.estado, t.mecanico_id, m.nombre as mecanico,
       t.minutos_estimados, t.posicion, t.motivo_pausa, t.nota_mecanico, t.motivo_regreso, t.veces_regresada,
       t.creada_en, t.asignada_en, t.iniciada_en, t.terminada_en, t.aprobada_en,
       ab.inicio as en_curso_desde,
       coalesce(tr.segundos, 0) / 60.0 as minutos_trabajados,
       extract(epoch from (coalesce(t.aprobada_en, now()) - coalesce(t.asignada_en, t.creada_en))) / 60.0
         as minutos_totales,
       case o.prioridad when 'urgente' then 0 when 'normal' then 1 else 2 end as prioridad_orden
  from ot_tareas t
  join ordenes_trabajo o on o.id = t.ot_id
  join unidades u on u.id = o.unidad_id
  left join personal_taller m on m.id = t.mecanico_id
  left join ot_tramos ab on ab.tarea_id = t.id and ab.fin is null
  left join lateral (
    select sum(extract(epoch from (coalesce(x.fin, now()) - x.inicio))) as segundos
      from ot_tramos x where x.tarea_id = t.id
  ) tr on true;
alter view v_tareas set (security_invoker = true);

drop view v_mecanicos;
create view v_mecanicos as
select pt.id, pt.nombre, pt.especialidad, pt.perfil_id
  from personal_taller pt where pt.activo;
alter view v_mecanicos set (security_invoker = true);

-- ---------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------
revoke execute on function _mi_personal(), _validar_personal(uuid), _iniciar_tarea(uuid), _cerrar_tramo(uuid, text),
  _avisar_tarea(uuid), _mi_tarea(uuid)
  from public, anon, authenticated;
revoke execute on function guardar_personal_taller(jsonb), baja_personal_taller(uuid, text), reactivar_personal_taller(uuid)
  from public, anon;
grant execute on function guardar_personal_taller(jsonb), baja_personal_taller(uuid, text), reactivar_personal_taller(uuid)
  to authenticated;
revoke all on v_mecanicos from anon;
grant select on v_mecanicos to authenticated;
