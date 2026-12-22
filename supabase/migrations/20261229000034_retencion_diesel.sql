-- =====================================================================
-- Rendimiento bajo: la unidad queda retenida hasta que taller la libere
--
-- El relleno se acepta siempre. Si el rendimiento sale abajo del mínimo
-- (2.8 km/L), el tractocamión queda RETENIDO: caseta no puede registrar
-- su salida hasta que el jefe de taller, Alexis, la directora o el
-- administrador lo liberen con una nota (por ejemplo, qué dijo el
-- operador o qué se revisó). El despachador no la libera.
-- =====================================================================

create table retenciones_taller (
  id              uuid primary key default gen_random_uuid(),
  unidad_id       uuid not null references unidades (id),
  carga_id        uuid references diesel_cargas (id),
  motivo          text not null,
  creado_en       timestamptz not null default now(),
  liberada_en     timestamptz,
  liberada_por    uuid references perfiles (id),
  nota_liberacion text
);
-- Una sola retención activa por unidad
create unique index retenciones_taller_activa on retenciones_taller (unidad_id) where liberada_en is null;

alter table retenciones_taller enable row level security;
create policy lectura_retenciones on retenciones_taller for select to authenticated using (mi_rol() is not null);
revoke insert, update, delete on retenciones_taller from authenticated, anon;

-- ---------------------------------------------------------------------
-- Al guardar un relleno con rendimiento bajo, se retiene la unidad
-- ---------------------------------------------------------------------
create or replace function _retener_por_diesel() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_min numeric := coalesce((ajustes_taller() ->> 'rendimiento_minimo')::numeric, 2.8);
  v_num text;
begin
  if new.rendimiento is null or new.rendimiento >= v_min then
    return new;
  end if;
  select numero into v_num from unidades where id = new.unidad_id;
  insert into retenciones_taller (unidad_id, carga_id, motivo)
  values (new.unidad_id, new.id,
          'Rendimiento de diésel bajo: ' || new.rendimiento || ' km/L en D-' || new.folio || ' (mínimo ' || v_min || ')')
  on conflict (unidad_id) where liberada_en is null do nothing;
  perform _push(null, array['taller', 'direccion', 'admin', 'caseta'], '🔒 Unidad ' || v_num || ' retenida',
    'Rendimiento de diésel bajo (' || new.rendimiento || ' km/L). No puede salir hasta que taller la libere.',
    jsonb_build_object('pantalla', 'retenciones', 'unidad_id', new.unidad_id));
  return new;
end $$;

create trigger retener_por_diesel after insert on diesel_cargas
  for each row execute function _retener_por_diesel();

-- Si se anula el relleno que la retuvo, la retención se libera sola
create or replace function _liberar_si_anulada() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.anulada_en is not null and old.anulada_en is null then
    update retenciones_taller
       set liberada_en = now(), liberada_por = auth.uid(), nota_liberacion = 'Se anuló el relleno D-' || new.folio
     where carga_id = new.id and liberada_en is null;
  end if;
  return new;
end $$;

create trigger liberar_si_anulada after update of anulada_en on diesel_cargas
  for each row execute function _liberar_si_anulada();

-- ---------------------------------------------------------------------
-- Liberar (taller, directora o admin)
-- ---------------------------------------------------------------------
create or replace function liberar_retencion_taller(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_unidad uuid;
  v_num    text;
begin
  perform _exigir(administro_taller(), 'Solo taller, la directora o el administrador liberan la unidad');
  perform _exigir(nullif(trim(coalesce(p_nota, '')), '') is not null, 'Escribe por qué se libera');
  update retenciones_taller
     set liberada_en = now(), liberada_por = auth.uid(), nota_liberacion = trim(p_nota)
   where id = p_id and liberada_en is null
  returning unidad_id into v_unidad;
  perform _exigir(v_unidad is not null, 'La retención no existe o ya se liberó');
  select numero into v_num from unidades where id = v_unidad;
  perform _push(null, array['caseta', 'taller'], '🔓 Unidad ' || v_num || ' liberada',
    'Taller liberó la unidad: ya puede salir.', jsonb_build_object('pantalla', 'retenciones', 'unidad_id', v_unidad));
  perform _auditar('liberar_retencion_taller', 'retenciones_taller', p_id, jsonb_build_object('nota', p_nota));
end $$;

-- Retenciones con sus datos (todas las ve cualquier usuario activo; caseta las necesita)
create or replace function retenciones_taller_lista(p_activas boolean default true) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.creado_en desc), '[]'::jsonb) from (
    select r.id, r.unidad_id, u.numero as unidad_numero, r.motivo, r.creado_en, r.liberada_en,
           r.nota_liberacion, pl.nombre as liberada_por, c.folio, c.rendimiento, c.km_recorridos, c.litros,
           o.nombre as operador
      from retenciones_taller r
      join unidades u on u.id = r.unidad_id
      left join v_diesel_cargas c on c.id = r.carga_id
      left join operadores o on o.id = c.operador_id
      left join perfiles pl on pl.id = r.liberada_por
     where mi_rol() is not null
       and (case when p_activas then r.liberada_en is null else r.liberada_en is not null end)
     order by r.creado_en desc
     limit 200) x
$$;

-- ---------------------------------------------------------------------
-- Caseta: no se registra la salida de un tracto retenido por taller
-- ---------------------------------------------------------------------
alter function registrar_movimiento(jsonb) rename to _registrar_movimiento_v33;
revoke execute on function _registrar_movimiento_v33(jsonb) from public, anon, authenticated;

create or replace function registrar_movimiento(p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id     uuid := (p->>'id')::uuid;
  v_tracto uuid;
  v_ret    retenciones_taller;
  v_num    text;
begin
  if p->>'tipo_movimiento' = 'salida' and v_id is not null
     and not exists (select 1 from movimientos where id = v_id) then
    v_tracto := coalesce(nullif(p->>'tractocamion_id', '')::uuid,
                         (select id from unidades where tipo = 'tractocamion'
                             and upper(trim(numero)) = upper(trim(p->>'tractocamion_numero'))));
    if v_tracto is not null then
      select * into v_ret from retenciones_taller where unidad_id = v_tracto and liberada_en is null;
      if v_ret.id is not null then
        select numero into v_num from unidades where id = v_tracto;
        raise exception 'La unidad % está RETENIDA por taller: %. No puede salir hasta que taller, la directora o el administrador la liberen.',
          v_num, v_ret.motivo using errcode = 'P0001';
      end if;
    end if;
  end if;
  return _registrar_movimiento_v33(p);
end $$;

revoke execute on function _retener_por_diesel(), _liberar_si_anulada() from public, anon, authenticated;
revoke execute on function liberar_retencion_taller(uuid, text), retenciones_taller_lista(boolean), registrar_movimiento(jsonb)
  from public, anon;
grant execute on function liberar_retencion_taller(uuid, text), retenciones_taller_lista(boolean), registrar_movimiento(jsonb)
  to authenticated;
