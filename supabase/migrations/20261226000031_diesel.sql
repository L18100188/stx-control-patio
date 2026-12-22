-- =====================================================================
-- Fase 2 — Diésel
--
-- Cada carga en la bomba Fill-Rite guarda:
--   * Galones de la carga: la pantalla de arriba (se reinicia en cada carga).
--   * Totalizador: el contador de abajo, que nunca se reinicia.
-- La lectura inicial del totalizador es la final de la carga anterior. Si el
-- totalizador avanzó más que los galones de la carga, salió diésel sin
-- registrar y se avisa.
-- Rendimiento = km recorridos desde el relleno anterior ÷ litros de hoy
-- (el tanque siempre se llena completo). Fuera de 2.8–4 km/L se avisa.
--
-- Quién: taller (jefe, Alexis), admin y directora; y cualquier usuario con
-- el módulo "diésel" (por ejemplo, un guardia o el encargado de la bomba)
-- que solo captura. Las fotos y la firma se borran después de N días.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Permisos y ajustes
-- ---------------------------------------------------------------------
-- Capturar cargas: taller o quien tenga el módulo diésel (el mecánico no)
create or replace function puedo_cargar_diesel() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(administro_taller() or (tengo_modulo('diesel') and mi_rol() <> 'mecanico'), false)
$$;

-- El rol de taller trae el módulo diésel
create or replace function _modulos_por_rol(p_rol rol_usuario) returns text[]
language sql immutable as $$
  select case p_rol::text
    when 'taller'    then array['taller', 'diesel']
    when 'direccion' then array['taller', 'diesel']
    when 'gerencia'  then array['taller']
    when 'mecanico'  then array['taller']
    else '{}'::text[]
  end
$$;
update perfiles set modulos = array_append(modulos, 'diesel')
 where rol in ('taller', 'direccion') and not ('diesel' = any (modulos));

-- Valores nuevos (si ya existían, se respetan)
update configuracion set valor = jsonb_build_object(
  'rendimiento_maximo',         4,      -- km/L; arriba de esto también se revisa
  'diesel_tolerancia_galones',  0.5,    -- diferencia aceptada entre pantalla y totalizador
  'diesel_folio_inicial',       6035,   -- las notas en papel llegaron a D-6034
  'diesel_dias_imagenes',       90,     -- fotos y firma se borran después de N días
  'diesel_totalizador_inicial', null    -- lectura del totalizador antes de la primera carga
) || valor
 where clave = 'taller';

create or replace function guardar_ajustes_taller(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_actual jsonb := ajustes_taller();
  v_nuevo  jsonb := v_actual;
  k text;
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador cambia los ajustes de taller');
  foreach k in array array['monto_autorizacion', 'dias_aviso_gerencia', 'dias_aviso_documentos',
                           'rendimiento_minimo', 'folio_ot_inicial', 'rendimiento_maximo',
                           'diesel_tolerancia_galones', 'diesel_folio_inicial', 'diesel_dias_imagenes'] loop
    if p ? k then
      perform _exigir(jsonb_typeof(p -> k) = 'number' and (p ->> k)::numeric > 0,
                      'El valor de ' || replace(k, '_', ' ') || ' debe ser un número mayor a cero');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  -- La lectura inicial del totalizador solo se fija antes de la primera carga
  if p ? 'diesel_totalizador_inicial' and p -> 'diesel_totalizador_inicial' is distinct from v_actual -> 'diesel_totalizador_inicial' then
    perform _exigir(not exists (select 1 from diesel_cargas where anulada_en is null),
                    'Ya hay cargas de diésel: el totalizador sigue solo de una carga a la siguiente');
    perform _exigir(jsonb_typeof(p -> 'diesel_totalizador_inicial') = 'number'
                    and (p ->> 'diesel_totalizador_inicial')::numeric >= 0,
                    'La lectura del totalizador debe ser un número');
    v_nuevo := jsonb_set(v_nuevo, '{diesel_totalizador_inicial}', p -> 'diesel_totalizador_inicial');
  end if;
  perform _exigir(coalesce((v_nuevo ->> 'rendimiento_maximo')::numeric, 99) > coalesce((v_nuevo ->> 'rendimiento_minimo')::numeric, 0),
                  'El rendimiento máximo debe ser mayor al mínimo');
  if p ? 'empresa_propia_id' then
    perform _exigir(p -> 'empresa_propia_id' = 'null'::jsonb
                    or exists (select 1 from empresas where id = (p ->> 'empresa_propia_id')::uuid),
                    'La línea seleccionada no existe');
    v_nuevo := jsonb_set(v_nuevo, '{empresa_propia_id}', p -> 'empresa_propia_id');
  end if;
  update configuracion set valor = v_nuevo where clave = 'taller';
  perform _auditar('ajustes_taller', 'configuracion', null, jsonb_build_object('antes', v_actual, 'despues', v_nuevo));
  return v_nuevo;
end $$;

-- ---------------------------------------------------------------------
-- 2. Tablas
-- ---------------------------------------------------------------------
create table diesel_cargas (
  id                  uuid primary key default gen_random_uuid(),
  folio               int not null unique,
  unidad_id           uuid not null references unidades (id),
  operador_id         uuid references operadores (id),
  km                  numeric not null check (km >= 0),
  km_anterior         numeric,                 -- odómetro del relleno anterior de esa unidad
  galones             numeric not null check (galones > 0),          -- pantalla de la carga
  litros              numeric generated always as (round(galones * 3.785, 1)) stored,
  totalizador_inicial numeric not null,        -- = final de la carga anterior
  totalizador_final   numeric not null,
  diferencia_galones  numeric generated always as (round(totalizador_final - totalizador_inicial - galones, 1)) stored,
  rendimiento         numeric,                 -- km/L (null en el primer relleno de la unidad)
  precio_litro        numeric,                 -- de la última pipa registrada
  alertas             text[] not null default '{}',
  revisada_por        uuid references perfiles (id),
  revisada_en         timestamptz,
  nota_revision       text,
  nota                text,
  imagenes            text[] not null default '{}',   -- rutas en Storage: fotos y firma
  imagenes_borradas_en timestamptz,
  anulada_por         uuid references perfiles (id),
  anulada_en          timestamptz,
  motivo_anulacion    text,
  registrado_por      uuid references perfiles (id) default auth.uid(),
  creado_en           timestamptz not null default now(),
  check (totalizador_final > totalizador_inicial)
);
create index diesel_cargas_unidad_idx on diesel_cargas (unidad_id, creado_en desc) where anulada_en is null;
create index diesel_cargas_fecha_idx on diesel_cargas (creado_en desc);

-- Entradas al tanque (pipas)
create table diesel_pipas (
  id             uuid primary key default gen_random_uuid(),
  fecha          date not null default current_date,
  litros         numeric not null check (litros > 0),
  precio_litro   numeric check (precio_litro is null or precio_litro > 0),
  proveedor_id   uuid references proveedores (id),
  factura        text,
  nota           text,
  anulada_en     timestamptz,
  registrado_por uuid references perfiles (id) default auth.uid(),
  creado_en      timestamptz not null default now()
);

alter table diesel_cargas enable row level security;
alter table diesel_pipas enable row level security;
create policy lectura_diesel on diesel_cargas for select to authenticated using (puedo_cargar_diesel());
create policy lectura_diesel on diesel_pipas for select to authenticated using (administro_taller());
revoke insert, update, delete on diesel_cargas, diesel_pipas from authenticated, anon;

-- ---------------------------------------------------------------------
-- 3. Registrar una carga
-- ---------------------------------------------------------------------
-- p: unidad_id, operador_id, km, galones, totalizador_final, nota, imagenes [rutas diesel/...]
-- Regresa la carga con sus cálculos y alertas.
create or replace function registrar_carga_diesel(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  a        jsonb := ajustes_taller();
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_oper   uuid := nullif(p ->> 'operador_id', '')::uuid;
  v_km     numeric := (p ->> 'km')::numeric;
  v_gal    numeric := (p ->> 'galones')::numeric;
  v_tfin   numeric := (p ->> 'totalizador_final')::numeric;
  v_tini   numeric;
  v_kmant  numeric;
  v_rend   numeric;
  v_dif    numeric;
  v_folio  int;
  v_id     uuid;
  v_alertas text[] := '{}';
  v_num    text;
  v_img    text[];
begin
  perform _exigir(puedo_cargar_diesel(), 'No tienes permiso para registrar diésel');
  perform _exigir(v_unidad is not null, 'Elige la unidad');
  select numero into v_num from unidades where id = v_unidad and tipo = 'tractocamion';
  perform _exigir(v_num is not null, 'Elige un tractocamión');
  perform _exigir(v_oper is null or exists (select 1 from operadores where id = v_oper and activo), 'Elige un operador activo');
  perform _exigir(v_km is not null and v_km > 0, 'Captura el kilometraje del odómetro');
  perform _exigir(v_gal is not null and v_gal > 0, 'Captura los galones que marcó la bomba en esta carga');
  perform _exigir(v_tfin is not null and v_tfin > 0, 'Captura el totalizador de la bomba (el contador de abajo)');
  v_img := coalesce(array(select jsonb_array_elements_text(p -> 'imagenes')), '{}');
  perform _exigir(not exists (select 1 from unnest(v_img) r where r not like 'diesel/%'), 'Ruta de imagen no válida');

  -- Una carga a la vez: el totalizador y el folio van en orden
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));

  select totalizador_final into v_tini from diesel_cargas where anulada_en is null order by folio desc limit 1;
  v_tini := coalesce(v_tini, (a ->> 'diesel_totalizador_inicial')::numeric);
  perform _exigir(v_tini is not null,
    'Falta la lectura inicial del totalizador. El administrador la captura en Ajustes de taller antes de la primera carga.');
  perform _exigir(v_tfin > v_tini, 'El totalizador final (' || v_tfin || ') debe ser mayor al de la carga anterior ('
                                   || v_tini || '). Revisa el contador de abajo.');

  select km into v_kmant from diesel_cargas where unidad_id = v_unidad and anulada_en is null order by folio desc limit 1;
  perform _exigir(v_kmant is null or v_km > v_kmant,
    'El kilometraje (' || v_km || ') debe ser mayor al del relleno anterior de la unidad ' || v_num || ' (' || v_kmant || ')');

  v_dif := round(v_tfin - v_tini - v_gal, 1);
  if v_dif > coalesce((a ->> 'diesel_tolerancia_galones')::numeric, 0.5) then
    v_alertas := v_alertas || ('Salieron ' || v_dif || ' gal sin registrar desde la carga anterior');
  elsif v_dif < -coalesce((a ->> 'diesel_tolerancia_galones')::numeric, 0.5) then
    v_alertas := v_alertas || ('La pantalla marca ' || abs(v_dif) || ' gal más de lo que avanzó el totalizador');
  end if;

  if v_kmant is not null then
    v_rend := round((v_km - v_kmant) / (v_gal * 3.785), 2);
    if v_rend < coalesce((a ->> 'rendimiento_minimo')::numeric, 2.8) then
      v_alertas := v_alertas || ('Rendimiento bajo: ' || v_rend || ' km/L');
    elsif v_rend > coalesce((a ->> 'rendimiento_maximo')::numeric, 4) then
      v_alertas := v_alertas || ('Rendimiento muy alto: ' || v_rend || ' km/L (¿no se llenó el tanque o el km está mal?)');
    end if;
  end if;

  select greatest(coalesce(max(folio) + 1, 0), coalesce((a ->> 'diesel_folio_inicial')::int, 1))
    into v_folio from diesel_cargas;

  insert into diesel_cargas (folio, unidad_id, operador_id, km, km_anterior, galones, totalizador_inicial,
                             totalizador_final, rendimiento, precio_litro, alertas, nota, imagenes)
  values (v_folio, v_unidad, v_oper, v_km, v_kmant, v_gal, v_tini, v_tfin, v_rend,
          (select precio_litro from diesel_pipas where anulada_en is null and precio_litro is not null
            order by fecha desc, creado_en desc limit 1),
          v_alertas, _texto(p, 'nota'), v_img)
  returning id into v_id;

  -- El km del camión queda al día
  update unidades set km_actual = v_km, km_actualizado_en = now()
   where id = v_unidad and (km_actual is null or km_actual < v_km);

  if cardinality(v_alertas) > 0 then
    perform _push(null, array['taller'], '⛽ Revisar carga de diésel D-' || v_folio,
      'Unidad ' || v_num || ': ' || array_to_string(v_alertas, '. '),
      jsonb_build_object('pantalla', 'diesel', 'carga_id', v_id));
  end if;
  perform _auditar('registrar_carga_diesel', 'diesel_cargas', v_id, p - 'imagenes');
  return jsonb_build_object('id', v_id, 'folio', v_folio, 'litros', round(v_gal * 3.785, 1), 'rendimiento', v_rend,
                            'km_recorridos', v_km - v_kmant, 'diferencia_galones', v_dif, 'alertas', to_jsonb(v_alertas));
end $$;

-- Lo que la pantalla de captura muestra antes de guardar
create or replace function datos_carga_diesel(p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare a jsonb := ajustes_taller();
begin
  perform _exigir(puedo_cargar_diesel(), 'No tienes permiso para registrar diésel');
  return jsonb_build_object(
    'totalizador_inicial', coalesce((select totalizador_final from diesel_cargas where anulada_en is null
                                      order by folio desc limit 1), (a ->> 'diesel_totalizador_inicial')::numeric),
    'folio', (select greatest(coalesce(max(folio) + 1, 0), coalesce((a ->> 'diesel_folio_inicial')::int, 1)) from diesel_cargas),
    'km_anterior', (select km from diesel_cargas where unidad_id = p_unidad and anulada_en is null order by folio desc limit 1),
    'km_actual', (select km_actual from unidades where id = p_unidad),
    'rendimiento_minimo', coalesce((a ->> 'rendimiento_minimo')::numeric, 2.8),
    'rendimiento_maximo', coalesce((a ->> 'rendimiento_maximo')::numeric, 4),
    'tolerancia_galones', coalesce((a ->> 'diesel_tolerancia_galones')::numeric, 0.5));
end $$;

-- ---------------------------------------------------------------------
-- 4. Revisar y anular
-- ---------------------------------------------------------------------
create or replace function revisar_carga_diesel(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'Solo taller revisa las cargas de diésel');
  perform _exigir(nullif(trim(coalesce(p_nota, '')), '') is not null, 'Escribe qué se revisó');
  update diesel_cargas set revisada_por = auth.uid(), revisada_en = now(), nota_revision = trim(p_nota)
   where id = p_id and anulada_en is null;
  perform _exigir(found, 'La carga no existe');
  perform _auditar('revisar_carga_diesel', 'diesel_cargas', p_id, jsonb_build_object('nota', p_nota));
end $$;

-- Solo la última carga se anula (las siguientes dependen de su totalizador)
create or replace function anular_carga_diesel(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v_folio int;
begin
  perform _exigir(administro_taller(), 'Solo taller anula cargas de diésel');
  perform _exigir(nullif(trim(coalesce(p_motivo, '')), '') is not null, 'Escribe el motivo');
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));
  select folio into v_folio from diesel_cargas where id = p_id and anulada_en is null;
  perform _exigir(v_folio is not null, 'La carga no existe o ya está anulada');
  perform _exigir(not exists (select 1 from diesel_cargas where anulada_en is null and folio > v_folio),
                  'Solo se puede anular la última carga. Anula primero las que siguen.');
  update diesel_cargas set anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = trim(p_motivo) where id = p_id;
  perform _auditar('anular_carga_diesel', 'diesel_cargas', p_id, jsonb_build_object('motivo', p_motivo));
end $$;

-- ---------------------------------------------------------------------
-- 5. Pipas (entradas al tanque)
-- ---------------------------------------------------------------------
create or replace function registrar_pipa(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform _exigir(administro_taller(), 'Solo taller registra pipas');
  perform _exigir((p ->> 'litros')::numeric > 0, 'Captura los litros que entraron al tanque');
  perform _exigir(p ->> 'proveedor_id' is null or exists (select 1 from proveedores where id = (p ->> 'proveedor_id')::uuid),
                  'El proveedor no existe');
  insert into diesel_pipas (fecha, litros, precio_litro, proveedor_id, factura, nota)
  values (coalesce((p ->> 'fecha')::date, current_date), (p ->> 'litros')::numeric, nullif(p ->> 'precio_litro', '')::numeric,
          (p ->> 'proveedor_id')::uuid, _texto(p, 'factura'), _texto(p, 'nota'))
  returning id into v_id;
  perform _auditar('registrar_pipa', 'diesel_pipas', v_id, p);
  return v_id;
end $$;

create or replace function anular_pipa(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'Solo taller anula pipas');
  update diesel_pipas set anulada_en = now() where id = p_id and anulada_en is null;
  perform _exigir(found, 'La pipa no existe o ya está anulada');
  perform _auditar('anular_pipa', 'diesel_pipas', p_id, null);
end $$;

-- ---------------------------------------------------------------------
-- 6. Vistas y reportes
-- ---------------------------------------------------------------------
create view v_diesel_cargas as
select c.id, c.folio, 'D-' || c.folio as folio_texto, c.unidad_id, u.numero as unidad_numero,
       c.operador_id, o.nombre as operador, c.km, c.km_anterior, c.km - c.km_anterior as km_recorridos,
       c.galones, c.litros, c.totalizador_inicial, c.totalizador_final, c.diferencia_galones, c.rendimiento,
       c.precio_litro, round(c.litros * c.precio_litro, 2) as costo, c.alertas,
       cardinality(c.alertas) > 0 and c.revisada_en is null as por_revisar,
       c.revisada_en, pr.nombre as revisada_por, c.nota_revision, c.nota, c.imagenes, c.imagenes_borradas_en,
       c.anulada_en, c.motivo_anulacion, c.creado_en, pg.nombre as registrado_por
  from diesel_cargas c
  join unidades u on u.id = c.unidad_id
  left join operadores o on o.id = c.operador_id
  left join perfiles pr on pr.id = c.revisada_por
  left join perfiles pg on pg.id = c.registrado_por;
alter view v_diesel_cargas set (security_invoker = true);

create view v_diesel_pipas as
select p.id, p.fecha, p.litros, p.precio_litro, round(p.litros * p.precio_litro, 2) as importe,
       p.proveedor_id, pv.nombre as proveedor, p.factura, p.nota, p.anulada_en, p.creado_en, pg.nombre as registrado_por
  from diesel_pipas p
  left join proveedores pv on pv.id = p.proveedor_id
  left join perfiles pg on pg.id = p.registrado_por;
alter view v_diesel_pipas set (security_invoker = true);

-- Rendimiento por unidad en un periodo (fechas locales de Nuevo Laredo)
create or replace function reporte_diesel_unidades(p_desde date, p_hasta date)
returns table (unidad_id uuid, unidad_numero text, cargas int, litros numeric, km numeric, rendimiento numeric,
               costo numeric, alertas int, ultima_carga timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'Solo taller ve los reportes de diésel');
  return query
  select c.unidad_id, u.numero, count(*)::int, sum(c.litros),
         sum(c.km - c.km_anterior) filter (where c.km_anterior is not null),
         round(sum(c.km - c.km_anterior) filter (where c.km_anterior is not null)
               / nullif(sum(c.litros) filter (where c.km_anterior is not null), 0), 2),
         sum(round(c.litros * c.precio_litro, 2)),
         count(*) filter (where cardinality(c.alertas) > 0)::int,
         max(c.creado_en)
    from diesel_cargas c join unidades u on u.id = c.unidad_id
   where c.anulada_en is null
     and c.creado_en >= (p_desde::timestamp at time zone 'America/Matamoros')
     and c.creado_en <  ((p_hasta + 1)::timestamp at time zone 'America/Matamoros')
   group by c.unidad_id, u.numero
   order by 6 nulls last;
end $$;

-- Tanque: lo que entró en pipas menos lo que salió en cargas
create or replace function resumen_tanque_diesel() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform _exigir(administro_taller(), 'Solo taller ve el tanque');
  return jsonb_build_object(
    'litros_entrados', coalesce((select sum(litros) from diesel_pipas where anulada_en is null), 0),
    'litros_cargados', coalesce((select sum(litros) from diesel_cargas where anulada_en is null), 0),
    'por_revisar', (select count(*) from diesel_cargas where anulada_en is null and cardinality(alertas) > 0
                      and revisada_en is null),
    'ultimo_totalizador', (select totalizador_final from diesel_cargas where anulada_en is null order by folio desc limit 1),
    'precio_litro', (select precio_litro from diesel_pipas where anulada_en is null and precio_litro is not null
                      order by fecha desc, creado_en desc limit 1));
end $$;

-- ---------------------------------------------------------------------
-- 7. Fotos y firma: Storage y limpieza
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('storage.objects') is not null then
    execute $p$create policy diesel_subir on storage.objects for insert to authenticated
               with check (bucket_id = 'evidencias' and name like 'diesel/%' and public.puedo_cargar_diesel())$p$;
  end if;
end $$;

create or replace function diesel_imagenes_por_borrar() returns table (id uuid, rutas text[])
language sql stable security definer set search_path = public as $$
  select c.id, c.imagenes from diesel_cargas c
   where cardinality(c.imagenes) > 0 and c.imagenes_borradas_en is null
     and c.creado_en < now() - make_interval(days => coalesce((ajustes_taller() ->> 'diesel_dias_imagenes')::int, 90))
   limit 200
$$;

create or replace function marcar_diesel_imagenes_borradas(p_ids uuid[]) returns void
language sql security definer set search_path = public as $$
  update diesel_cargas set imagenes_borradas_en = now() where id = any (p_ids)
$$;

-- ---------------------------------------------------------------------
-- 8. Permisos de ejecución
-- ---------------------------------------------------------------------
revoke execute on function diesel_imagenes_por_borrar(), marcar_diesel_imagenes_borradas(uuid[])
  from public, anon, authenticated;
grant execute on function diesel_imagenes_por_borrar(), marcar_diesel_imagenes_borradas(uuid[]) to service_role;
revoke execute on function puedo_cargar_diesel(), registrar_carga_diesel(jsonb), datos_carga_diesel(uuid),
  revisar_carga_diesel(uuid, text), anular_carga_diesel(uuid, text), registrar_pipa(jsonb), anular_pipa(uuid),
  reporte_diesel_unidades(date, date), resumen_tanque_diesel()
  from public, anon;
grant execute on function puedo_cargar_diesel(), registrar_carga_diesel(jsonb), datos_carga_diesel(uuid),
  revisar_carga_diesel(uuid, text), anular_carga_diesel(uuid, text), registrar_pipa(jsonb), anular_pipa(uuid),
  reporte_diesel_unidades(date, date), resumen_tanque_diesel()
  to authenticated;
revoke all on v_diesel_cargas, v_diesel_pipas from anon;
grant select on v_diesel_cargas, v_diesel_pipas to authenticated;
