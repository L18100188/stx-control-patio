-- =====================================================================
-- Taller — mecánico con usuario: solo consulta
--
-- Toda la asignación y el registro de tiempos los hace taller (jefe y
-- Alexis). El usuario de mecánico es opcional: quien quiera entra a ver
-- las tareas que le asignaron y las órdenes de trabajo abiertas, sin
-- poder moverlas. Taller liga el usuario a su registro de personal.
-- =====================================================================

-- Solo taller mueve tareas (empezar, pausar, terminar)
create or replace function _mi_tarea(p_id uuid) returns ot_tareas
language plpgsql security definer set search_path = public as $$
declare t ot_tareas;
begin
  select * into t from ot_tareas where id = p_id for update;
  perform _exigir(found, 'La tarea no existe');
  perform _exigir(administro_taller(), 'Solo taller marca las tareas');
  return t;
end $$;

-- Las tareas sin asignar las asigna taller; nadie las "toma"
create or replace function tomar_tarea(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(false, 'Las tareas las asigna taller');
end $$;

-- Guardar personal: ahora también liga (o desliga) su usuario de la app
create or replace function guardar_personal_taller(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p ->> 'id')::uuid;
  v_nombre text := _texto(p, 'nombre');
  v_num    text := upper(_texto(p, 'numero_empleado'));
  v_perfil uuid := nullif(p ->> 'perfil_id', '')::uuid;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para dar de alta personal de taller');
  perform _exigir(v_nombre is not null, 'Escribe el nombre');
  perform _exigir(v_num is null or not exists (select 1 from personal_taller where upper(trim(numero_empleado)) = v_num
                                                  and id is distinct from v_id), 'Ya existe alguien con ese número de empleado');
  perform _exigir(not exists (select 1 from personal_taller where activo and upper(trim(nombre)) = upper(v_nombre)
                                and id is distinct from v_id), 'Ya existe alguien activo con ese nombre');
  if p ? 'perfil_id' and v_perfil is not null then
    perform _exigir(exists (select 1 from perfiles where id = v_perfil and rol = 'mecanico'),
                    'El usuario elegido no es de mecánico');
    perform _exigir(not exists (select 1 from personal_taller where perfil_id = v_perfil and id is distinct from v_id),
                    'Ese usuario ya está ligado a otra persona');
  end if;
  if v_id is null then
    insert into personal_taller (nombre) values (v_nombre) returning id into v_id;
  end if;
  update personal_taller set nombre = v_nombre, numero_empleado = v_num, especialidad = _texto(p, 'especialidad'),
                             telefono = _texto(p, 'telefono'),
                             perfil_id = case when p ? 'perfil_id' then v_perfil else perfil_id end,
                             actualizado_en = now()
   where id = v_id;
  perform _exigir(found, 'No existe');
  perform _auditar('guardar_personal_taller', 'personal_taller', v_id, p);
  return v_id;
end $$;

revoke execute on function guardar_personal_taller(jsonb), tomar_tarea(uuid) from public, anon;
grant execute on function guardar_personal_taller(jsonb), tomar_tarea(uuid) to authenticated;
revoke execute on function _mi_tarea(uuid) from public, anon, authenticated;
