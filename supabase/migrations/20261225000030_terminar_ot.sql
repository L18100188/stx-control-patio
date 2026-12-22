-- =====================================================================
-- Taller — la OT la termina taller, con el costo final
--
--  * Ya no se termina sola cuando se aprueban todas sus tareas: taller
--    recibe un aviso y la termina cuando revisó la unidad (puede salir
--    algo más con la misma unidad).
--  * Para terminarla se captura lo que se gastó (costo final). Si pasa de
--    lo autorizado y le toca a la directora, primero va a autorización.
--  * El costo final solo se captura con la OT ya autorizada.
-- =====================================================================

-- Aviso en lugar de terminar sola
create or replace function _revisar_fin_ot(p_ot uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from ordenes_trabajo where id = p_ot
               and estado in ('autorizada', 'en_reparacion', 'espera_refaccion'))
     and exists (select 1 from ot_tareas where ot_id = p_ot and estado = 'aprobada')
     and not exists (select 1 from ot_tareas where ot_id = p_ot and estado not in ('aprobada', 'cancelada')) then
    perform _push(null, array['taller'], 'Tareas terminadas',
      _etiqueta_ot(p_ot) || ': todas las tareas están terminadas. Revisa la unidad y termina la OT con el costo final.',
      jsonb_build_object('pantalla', 'ot', 'ot_id', p_ot));
  end if;
end $$;

-- Datos de diagnóstico y costos (el costo final, solo ya autorizada)
create or replace function editar_ot(p jsonb) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := (p ->> 'id')::uuid;
  o    ordenes_trabajo;
  v_costo numeric;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para editar órdenes de trabajo');
  select * into o from ordenes_trabajo where id = v_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(_ot_abierta(o.estado), 'La OT ya está cerrada');
  perform _exigir(not (p ? 'costo_final') or (p ->> 'costo_final') is null
                  or o.estado in ('autorizada', 'en_reparacion', 'espera_refaccion', 'terminada'),
                  'El costo final se captura después de autorizar la OT');
  perform _exigir(not coalesce((p ->> 'externo')::boolean, o.externo)
                  or coalesce((p ->> 'proveedor_id')::uuid, o.proveedor_id) is not null,
                  'Elige el proveedor del taller externo');

  update ordenes_trabajo set
    km                = case when p ? 'km' then (p ->> 'km')::numeric else km end,
    prioridad         = coalesce(_texto(p, 'prioridad'), prioridad),
    tipo              = coalesce(_texto(p, 'tipo'), tipo),
    sistema           = case when p ? 'sistema' then _texto(p, 'sistema') else sistema end,
    falla             = coalesce(_texto(p, 'falla'), falla),
    puede_rodar       = case when p ? 'puede_rodar' then (p ->> 'puede_rodar')::boolean else puede_rodar end,
    diagnostico       = case when p ? 'diagnostico' then _texto(p, 'diagnostico') else diagnostico end,
    trabajo_realizado = case when p ? 'trabajo_realizado' then _texto(p, 'trabajo_realizado') else trabajo_realizado end,
    externo           = coalesce((p ->> 'externo')::boolean, externo),
    proveedor_id      = case when p ? 'proveedor_id' then (p ->> 'proveedor_id')::uuid else proveedor_id end,
    costo_estimado    = case when p ? 'costo_estimado' then (p ->> 'costo_estimado')::numeric else costo_estimado end,
    costo_final       = case when p ? 'costo_final' then (p ->> 'costo_final')::numeric else costo_final end,
    actualizado_en    = now()
  where id = v_id
  returning * into o;

  -- Solicitud revisada por taller → diagnóstico
  if o.estado = 'solicitud' then
    perform _cambiar_estado_ot(v_id, 'diagnostico', 'Taller revisa la solicitud');
  end if;

  -- Ya autorizada: ¿el costo rebasa lo autorizado y le toca a la directora?
  v_costo := greatest(coalesce(o.costo_final, 0), coalesce(o.costo_estimado, 0));
  if o.estado in ('autorizada', 'en_reparacion', 'espera_refaccion', 'terminada')
     and _requiere_direccion(v_costo, o.externo)
     and (v_costo > coalesce(o.monto_autorizado, 0)
          or (o.externo and not exists (select 1 from perfiles where id = o.autorizada_por
                                          and rol in ('admin', 'direccion')))) then
    perform _cambiar_estado_ot(v_id, 'por_autorizar', 'El costo subió a ' || to_char(v_costo, 'FM999,999,990')
                                                      || ' MXN: vuelve a pedir autorización');
    perform _push(null, array['direccion'], 'OT por autorizar (el costo subió)',
      _etiqueta_ot(v_id) || ': ahora ' || to_char(v_costo, 'FM999,999,990') || ' MXN.',
      jsonb_build_object('pantalla', 'ot', 'ot_id', v_id));
  end if;

  perform _auditar('editar_ot', 'ordenes_trabajo', v_id, p);
  return (select estado from ordenes_trabajo where id = v_id);
end $$;

-- Autorización de la directora
create or replace function autorizar_ot(p_id uuid, p_aprobar boolean, p_motivo text default null) returns text
language plpgsql security definer set search_path = public as $$
declare
  o ordenes_trabajo;
  v_monto numeric;
  v_nuevo text;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo la directora autoriza esta OT');
  select * into o from ordenes_trabajo where id = p_id for update;
  perform _exigir(found, 'La OT no existe');
  perform _exigir(o.estado = 'por_autorizar', 'La OT no está esperando autorización');
  if p_aprobar then
    v_monto := greatest(coalesce(o.costo_final, 0), coalesce(o.costo_estimado, 0));
    update ordenes_trabajo set monto_autorizado = v_monto, autorizada_por = auth.uid(), autorizada_en = now(),
                               motivo = null where id = p_id;
    -- Si ya había trabajo (vuelve a autorizar por costo), regresa a reparación.
    -- Nunca se termina sola: la termina taller.
    v_nuevo := case when exists (select 1 from ot_tareas where ot_id = p_id and iniciada_en is not null)
                    then 'en_reparacion' else 'autorizada' end;
    perform _cambiar_estado_ot(p_id, v_nuevo, coalesce('Autorizada: ' || nullif(trim(p_motivo), ''), 'Autorizada'));
  else
    perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo del rechazo');
    update ordenes_trabajo set motivo = trim(p_motivo) where id = p_id;
    update ot_tareas set estado = 'cancelada', actualizado_en = now()
     where ot_id = p_id and estado not in ('aprobada', 'cancelada');
    update ot_tramos set fin = now(), motivo = 'OT rechazada'
     where fin is null and tarea_id in (select id from ot_tareas where ot_id = p_id);
    perform _cambiar_estado_ot(p_id, 'rechazada', trim(p_motivo));
  end if;
  perform _push(null, array['taller'],
    case when p_aprobar then '🟢 OT autorizada' else '🔴 OT rechazada' end,
    _etiqueta_ot(p_id) || case when p_aprobar then ': ya se puede trabajar.' else ': ' || left(trim(p_motivo), 100) end,
    jsonb_build_object('pantalla', 'ot', 'ot_id', p_id));
  perform _auditar('autorizar_ot', 'ordenes_trabajo', p_id, jsonb_build_object('aprobar', p_aprobar, 'motivo', p_motivo));
  return (select estado from ordenes_trabajo where id = p_id);
end $$;

-- Terminar a mano (cambiar_estado_ot) también pide el costo final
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
    perform _exigir(o.costo_final is not null, 'Captura el costo final (lo que se gastó) para terminar la OT');
  end if;
  perform _cambiar_estado_ot(p_id, p_estado, nullif(trim(coalesce(p_nota, '')), ''));
  perform _auditar('cambiar_estado_ot', 'ordenes_trabajo', p_id, jsonb_build_object('estado', p_estado, 'nota', p_nota));
  return p_estado;
end $$;

-- Taller termina la OT capturando lo que se gastó.
-- Regresa 'terminada', o 'por_autorizar' si el costo final pasó de lo autorizado.
create or replace function terminar_ot(p_id uuid, p_costo_final numeric, p_nota text default null) returns text
language plpgsql security definer set search_path = public as $$
declare v_estado text;
begin
  perform _exigir(administro_taller(), 'No tienes permiso para terminar la OT');
  perform _exigir(p_costo_final is not null and p_costo_final >= 0, 'Captura el costo final (lo que se gastó)');
  perform _exigir(exists (select 1 from ordenes_trabajo where id = p_id
                            and estado in ('autorizada', 'en_reparacion', 'espera_refaccion')),
                  'La OT no se puede terminar en su estado actual');
  perform _exigir(exists (select 1 from ot_tareas where ot_id = p_id and estado = 'aprobada'),
                  'La OT no tiene ninguna tarea terminada. Agrega y termina al menos una.');
  perform _exigir(not exists (select 1 from ot_tareas where ot_id = p_id and estado not in ('aprobada', 'cancelada')),
                  'Hay tareas sin terminar en esta OT');
  v_estado := editar_ot(jsonb_build_object('id', p_id, 'costo_final', p_costo_final));
  if v_estado = 'por_autorizar' then
    return v_estado;
  end if;
  return cambiar_estado_ot(p_id, 'terminada', p_nota);
end $$;

revoke execute on function terminar_ot(uuid, numeric, text) from public, anon;
grant execute on function terminar_ot(uuid, numeric, text) to authenticated;
