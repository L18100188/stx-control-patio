-- =====================================================================
-- 2.18.0 · Varias fallas en un mismo reporte a taller
--
-- Operador (link), despachador y guardia (solicitud de OT), taller (nueva OT
-- y entrada de taller) pueden mandar una lista de fallas, cada una con su
-- sistema. Se guardan en ot_fallas; la OT conserva en `falla` el texto con
-- todas (numeradas) y en `sistema` el de la primera, para que todo lo que ya
-- existía siga igual. Taller puede pasar cada falla a tarea.
--
-- Las funciones reciben `fallas: [{sistema, falla}]` (hasta 10). Si no viene,
-- siguen aceptando `falla` y `sistema` como antes.
-- =====================================================================

create table if not exists ot_fallas (
  id        uuid primary key default gen_random_uuid(),
  ot_id     uuid not null references ordenes_trabajo (id) on delete cascade,
  orden     int not null default 1,
  sistema   text,
  falla     text not null,
  origen    text not null default 'taller',     -- operador, caseta, despacho, taller
  reporto   text,
  tarea_id  uuid references ot_tareas (id) on delete set null,
  automatica boolean not null default false,   -- copiada de la OT al crearla
  creado_en timestamptz not null default now()
);
create index if not exists ot_fallas_ot on ot_fallas (ot_id, orden);
alter table ot_fallas enable row level security;
drop policy if exists lectura_taller on ot_fallas;
create policy lectura_taller on ot_fallas for select to authenticated using (tengo_modulo('taller'));

-- Las OT que ya existen: su falla como la primera de la lista
insert into ot_fallas (ot_id, orden, sistema, falla, origen, reporto, creado_en)
select o.id, 1, o.sistema, o.falla, o.origen, null, o.creado_en
  from ordenes_trabajo o
 where o.falla is not null and not exists (select 1 from ot_fallas f where f.ot_id = o.id);

-- Toda OT nueva (caseta, preventivo, llantas…) empieza con su falla en la lista;
-- si quien la creó mandó varias, _guardar_fallas la reemplaza por la lista.
-- Si la OT tiene una sola falla y se corrige el texto, se corrige también aquí.
create or replace function _ot_falla_inicial() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if new.falla is not null then
      insert into ot_fallas (ot_id, orden, sistema, falla, origen, automatica)
      values (new.id, 1, new.sistema, new.falla, new.origen, true);
    end if;
  elsif new.falla is distinct from old.falla or new.sistema is distinct from old.sistema then
    if (select count(*) from ot_fallas where ot_id = new.id) = 1 and new.falla is not null then
      update ot_fallas set falla = new.falla, sistema = new.sistema where ot_id = new.id;
    end if;
  end if;
  return null;
end $$;
drop trigger if exists ot_falla_inicial on ordenes_trabajo;
create trigger ot_falla_inicial after insert or update of falla, sistema on ordenes_trabajo
  for each row execute function _ot_falla_inicial();

-- Lista limpia de fallas: [{sistema, falla}]
create or replace function _fallas_de(p jsonb) returns jsonb
language plpgsql immutable as $$
declare r jsonb := '[]'; e jsonb;
begin
  if jsonb_typeof(p -> 'fallas') = 'array' then
    for e in select * from jsonb_array_elements(p -> 'fallas') loop
      if jsonb_typeof(e) = 'object' and nullif(trim(coalesce(e ->> 'falla', '')), '') is not null then
        r := r || jsonb_build_array(jsonb_build_object(
               'sistema', nullif(trim(coalesce(e ->> 'sistema', '')), ''),
               'falla', trim(e ->> 'falla')));
      end if;
    end loop;
  elsif nullif(trim(coalesce(p ->> 'falla', '')), '') is not null then
    r := jsonb_build_array(jsonb_build_object('sistema', nullif(trim(coalesce(p ->> 'sistema', '')), ''),
                                              'falla', trim(p ->> 'falla')));
  end if;
  return r;
end $$;

-- Pone en p.falla el texto con todas y en p.sistema el de la primera
create or replace function _con_fallas(p jsonb) returns jsonb
language plpgsql as $$
declare f jsonb := _fallas_de(p); n int := jsonb_array_length(_fallas_de(p));
begin
  perform _exigir(n <= 10, 'Máximo 10 fallas por reporte');
  perform _exigir(not exists (select 1 from jsonb_array_elements(f) e where length(e ->> 'falla') > 400),
                  'Cada falla puede tener hasta 400 letras');
  if n = 0 then
    return p - 'fallas';
  elsif n = 1 then
    return p || jsonb_build_object('falla', f -> 0 ->> 'falla', 'sistema', f -> 0 ->> 'sistema');
  end if;
  return p || jsonb_build_object(
    'sistema', (select e ->> 'sistema' from jsonb_array_elements(f) with ordinality x(e, i)
                 where e ->> 'sistema' is not null order by i limit 1),
    'falla', (select string_agg(i || '. ' || coalesce('[' || (e ->> 'sistema') || '] ', '') || (e ->> 'falla'), E'\n' order by i)
                from jsonb_array_elements(f) with ordinality x(e, i)));
end $$;

create or replace function _guardar_fallas(p_ot uuid, p jsonb, p_origen text, p_reporto text) returns int
language plpgsql security definer set search_path = public as $$
declare v_base int; v_n int;
begin
  if p_ot is null then return 0; end if;
  -- La copia automática de esta misma operación se cambia por la lista con quién reportó
  delete from ot_fallas where ot_id = p_ot and automatica and creado_en = now();
  select coalesce(max(orden), 0) into v_base from ot_fallas where ot_id = p_ot;
  insert into ot_fallas (ot_id, orden, sistema, falla, origen, reporto)
  select p_ot, v_base + i, e ->> 'sistema', e ->> 'falla', p_origen, p_reporto
    from jsonb_array_elements(_fallas_de(p)) with ordinality x(e, i);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

revoke execute on function _guardar_fallas(uuid, jsonb, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Las funciones de siempre quedan por dentro; las públicas aceptan fallas[]
-- ---------------------------------------------------------------------
do $$
begin
  if to_regprocedure('_solicitar_ot_una(jsonb)') is null then
    alter function solicitar_ot(jsonb) rename to _solicitar_ot_una;
    alter function crear_ot(jsonb) rename to _crear_ot_una;
    alter function entrada_taller(jsonb) rename to _entrada_taller_una;
    alter function reportar_falla(jsonb) rename to _reportar_falla_una;
  end if;
end $$;
revoke execute on function _solicitar_ot_una(jsonb), _crear_ot_una(jsonb), _entrada_taller_una(jsonb),
  _reportar_falla_una(jsonb) from public, anon, authenticated;

-- El reporte del operador acepta más texto (varias fallas) y regresa la OT
do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('_reportar_falla_una(jsonb)'::regprocedure) into v_def;
  v_nuevo := replace(replace(v_def,
    'length(v_falla) <= 1000', 'length(v_falla) <= 4500'),
    'jsonb_build_object(''folio_texto'', _folio_ot(v_folio), ''nueva'', v_nueva)',
    'jsonb_build_object(''folio_texto'', _folio_ot(v_folio), ''nueva'', v_nueva, ''ot_id'', v_id)');
  if v_nuevo = v_def or position('4500' in v_nuevo) = 0 or position('''ot_id'', v_id' in v_nuevo) = 0 then
    raise exception 'No se pudo actualizar reportar_falla';
  end if;
  execute v_nuevo;
end $$;

create or replace function solicitar_ot(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  r := _solicitar_ot_una(_con_fallas(p));
  perform _guardar_fallas((r ->> 'ot_id')::uuid, p,
    case when puedo_operar() and not puedo_supervisar() then 'caseta' else 'despacho' end,
    (select nombre from perfiles where id = auth.uid()));
  return r || jsonb_build_object('fallas', jsonb_array_length(_fallas_de(p)));
end $$;

create or replace function crear_ot(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  v_id := _crear_ot_una(_con_fallas(p));
  perform _guardar_fallas(v_id, p, 'taller', (select nombre from perfiles where id = auth.uid()));
  return v_id;
end $$;

create or replace function entrada_taller(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; v_abierta boolean;
begin
  v_abierta := exists (select 1 from ordenes_trabajo where unidad_id = (p ->> 'unidad_id')::uuid and _ot_abierta(estado));
  r := _entrada_taller_una(_con_fallas(p));
  if coalesce((p ->> 'en_taller')::boolean, false) and not coalesce((r ->> 'duplicado')::boolean, false) then
    -- Si la unidad ya tenía OT abierta, las fallas se agregan a esa OT
    perform _guardar_fallas((r ->> 'ot_id')::uuid, p, 'taller', (select nombre from perfiles where id = auth.uid()));
    if v_abierta and jsonb_array_length(_fallas_de(p)) > 0 then
      insert into ot_historial (ot_id, estado_anterior, estado, nota)
      select o.id, o.estado, o.estado, 'Entró a taller con: ' || left(_con_fallas(p) ->> 'falla', 600)
        from ordenes_trabajo o where o.id = (r ->> 'ot_id')::uuid;
    end if;
  end if;
  return r;
end $$;

create or replace function reportar_falla(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  r := _reportar_falla_una(_con_fallas(p));
  perform _guardar_fallas((r ->> 'ot_id')::uuid, p, 'operador',
    trim(p ->> 'nombre') || ' (tel. ' || _solo_digitos(p ->> 'telefono') || ')');
  return r - 'ot_id';
end $$;

revoke execute on function solicitar_ot(jsonb), crear_ot(jsonb), entrada_taller(jsonb), reportar_falla(jsonb) from public;
revoke execute on function solicitar_ot(jsonb), crear_ot(jsonb), entrada_taller(jsonb) from anon;
grant execute on function solicitar_ot(jsonb), crear_ot(jsonb), entrada_taller(jsonb), reportar_falla(jsonb) to authenticated;
grant execute on function reportar_falla(jsonb) to anon;

-- ---------------------------------------------------------------------
-- Taller: pasar una falla a tarea (o todas las que faltan)
-- ---------------------------------------------------------------------
create or replace function fallas_a_tareas(p_ot uuid, p_falla uuid default null) returns int
language plpgsql security definer set search_path = public as $$
declare f ot_fallas; v_t uuid; v_n int := 0;
begin
  perform _exigir(administro_taller(), 'No tienes permiso');
  for f in select * from ot_fallas
            where ot_id = p_ot and tarea_id is null and (p_falla is null or id = p_falla)
            order by orden loop
    v_t := agregar_tarea(jsonb_build_object('ot_id', p_ot,
             'descripcion', coalesce(f.sistema || ': ', '') || f.falla));
    update ot_fallas set tarea_id = v_t where id = f.id;
    v_n := v_n + 1;
  end loop;
  perform _exigir(v_n > 0 or p_falla is null, 'Esa falla ya es tarea');
  return v_n;
end $$;
revoke execute on function fallas_a_tareas(uuid, uuid) from public, anon;
grant execute on function fallas_a_tareas(uuid, uuid) to authenticated;
