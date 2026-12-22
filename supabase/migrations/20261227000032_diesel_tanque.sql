-- =====================================================================
-- Diésel: cambiar el totalizador y nivel del tanque
--
-- 1. El administrador o la directora pueden corregir la lectura del
--    totalizador de la bomba (por ejemplo, si se cambió o se reinició la
--    bomba). La siguiente carga se compara contra la lectura nueva.
-- 2. Nivel aproximado del tanque: la última medición (con regla o el
--    medidor del tanque) + pipas que entraron − cargas que salieron desde
--    entonces. Con la capacidad se dibuja el tanque y con el mínimo se
--    avisa a taller para pedir pipa.
-- =====================================================================

update configuracion set valor = jsonb_build_object(
  'tanque_capacidad_l',             null,  -- litros que le caben al tanque
  'tanque_minimo_l',                null,  -- abajo de esto, avisa para pedir pipa
  'diesel_totalizador_ajustado_en', null   -- cuándo se capturó o corrigió el totalizador
) || valor
 where clave = 'taller';

-- Si ya se capturó antes, cuenta desde que se aplicó esta migración
update configuracion set valor = jsonb_set(valor, '{diesel_totalizador_ajustado_en}', to_jsonb(now()))
 where clave = 'taller' and valor ->> 'diesel_totalizador_inicial' is not null
   and valor ->> 'diesel_totalizador_ajustado_en' is null
   and not exists (select 1 from diesel_cargas);

-- Totalizador de antes de la siguiente carga: el final de la última carga,
-- salvo que el administrador lo haya corregido después.
create or replace function _totalizador_diesel() returns numeric
language sql stable security definer set search_path = public as $$
  with a as (select ajustes_taller() v),
       u as (select totalizador_final, creado_en from diesel_cargas where anulada_en is null order by folio desc limit 1)
  select case
           when (select creado_en from u) is null then ((select v from a) ->> 'diesel_totalizador_inicial')::numeric
           when ((select v from a) ->> 'diesel_totalizador_ajustado_en') is not null
                and ((select v from a) ->> 'diesel_totalizador_ajustado_en')::timestamptz > (select creado_en from u)
             then ((select v from a) ->> 'diesel_totalizador_inicial')::numeric
           else (select totalizador_final from u)
         end
$$;

create or replace function cambiar_totalizador_diesel(p_valor numeric, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_antes numeric := _totalizador_diesel();
begin
  perform _exigir(mi_rol() = 'admin', 'Solo el administrador o la directora cambian el totalizador');
  perform _exigir(p_valor is not null and p_valor >= 0, 'La lectura del totalizador debe ser un número');
  perform _exigir(v_antes is null or nullif(trim(coalesce(p_motivo, '')), '') is not null,
                  'Escribe por qué se cambia el totalizador');
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));
  update configuracion
     set valor = valor || jsonb_build_object('diesel_totalizador_inicial', p_valor,
                                             'diesel_totalizador_ajustado_en', clock_timestamp())
   where clave = 'taller';
  perform _auditar('cambiar_totalizador_diesel', 'configuracion', null,
                   jsonb_build_object('antes', v_antes, 'despues', p_valor, 'motivo', p_motivo));
end $$;

-- Ajustes: el totalizador ya no se cambia aquí (tiene su propia función);
-- se agregan capacidad y mínimo del tanque.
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
  -- Opcionales: se pueden dejar vacíos
  foreach k in array array['tanque_capacidad_l', 'tanque_minimo_l'] loop
    if p ? k then
      perform _exigir(p -> k = 'null'::jsonb or (jsonb_typeof(p -> k) = 'number' and (p ->> k)::numeric > 0),
                      'El valor de ' || replace(k, '_', ' ') || ' debe ser un número mayor a cero');
      v_nuevo := jsonb_set(v_nuevo, array[k], p -> k);
    end if;
  end loop;
  perform _exigir(coalesce((v_nuevo ->> 'rendimiento_maximo')::numeric, 99) > coalesce((v_nuevo ->> 'rendimiento_minimo')::numeric, 0),
                  'El rendimiento máximo debe ser mayor al mínimo');
  perform _exigir((v_nuevo ->> 'tanque_minimo_l') is null or (v_nuevo ->> 'tanque_capacidad_l') is null
                  or (v_nuevo ->> 'tanque_minimo_l')::numeric < (v_nuevo ->> 'tanque_capacidad_l')::numeric,
                  'El mínimo del tanque debe ser menor a su capacidad');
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
-- Mediciones del tanque
-- ---------------------------------------------------------------------
create table diesel_mediciones (
  id             uuid primary key default gen_random_uuid(),
  litros         numeric not null check (litros >= 0),
  estimado       numeric,          -- lo que el sistema calculaba en ese momento
  nota           text,
  registrado_por uuid references perfiles (id) default auth.uid(),
  creado_en      timestamptz not null default now()
);
alter table diesel_mediciones enable row level security;
create policy lectura_diesel on diesel_mediciones for select to authenticated using (administro_taller());
revoke insert, update, delete on diesel_mediciones from authenticated, anon;

-- Litros aproximados en el tanque ahora (null sin ninguna medición)
create or replace function _nivel_tanque_diesel() returns numeric
language sql stable security definer set search_path = public as $$
  with m as (select litros, creado_en from diesel_mediciones order by creado_en desc limit 1)
  select (select litros from m)
       + coalesce((select sum(litros) from diesel_pipas where anulada_en is null
                     and creado_en > (select creado_en from m)), 0)
       - coalesce((select sum(litros) from diesel_cargas where anulada_en is null
                     and creado_en > (select creado_en from m)), 0)
$$;

create or replace function registrar_medicion_tanque(p_litros numeric, p_nota text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_cap numeric := (ajustes_taller() ->> 'tanque_capacidad_l')::numeric;
  v_est numeric := _nivel_tanque_diesel();
  v_id  uuid;
begin
  perform _exigir(administro_taller(), 'Solo taller registra mediciones del tanque');
  perform _exigir(p_litros is not null and p_litros >= 0, 'Captura los litros medidos');
  perform _exigir(v_cap is null or p_litros <= v_cap, 'La medición pasa de la capacidad del tanque (' || v_cap || ' L)');
  insert into diesel_mediciones (litros, estimado, nota) values (p_litros, v_est, nullif(trim(coalesce(p_nota, '')), ''))
  returning id into v_id;
  perform _auditar('registrar_medicion_tanque', 'diesel_mediciones', v_id,
                   jsonb_build_object('litros', p_litros, 'estimado', v_est, 'nota', p_nota));
  return jsonb_build_object('id', v_id, 'estimado', v_est, 'diferencia', round(p_litros - v_est, 1));
end $$;

-- Tanque: nivel aproximado, capacidad, entradas y salidas desde la última medición
drop function if exists resumen_tanque_diesel();
create or replace function resumen_tanque_diesel() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  a jsonb := ajustes_taller();
  m record;
begin
  perform _exigir(administro_taller(), 'Solo taller ve el tanque');
  select litros, creado_en into m from diesel_mediciones order by creado_en desc limit 1;
  return jsonb_build_object(
    'capacidad', (a ->> 'tanque_capacidad_l')::numeric,
    'minimo', (a ->> 'tanque_minimo_l')::numeric,
    'nivel', round(_nivel_tanque_diesel(), 0),
    'medicion_litros', m.litros,
    'medicion_en', m.creado_en,
    'entradas_desde', coalesce((select sum(litros) from diesel_pipas where anulada_en is null and creado_en > m.creado_en), 0),
    'salidas_desde', coalesce((select sum(litros) from diesel_cargas where anulada_en is null and creado_en > m.creado_en), 0),
    'cargas_desde', (select count(*) from diesel_cargas where anulada_en is null and creado_en > m.creado_en),
    'litros_entrados', coalesce((select sum(litros) from diesel_pipas where anulada_en is null), 0),
    'litros_cargados', coalesce((select sum(litros) from diesel_cargas where anulada_en is null), 0),
    'por_revisar', (select count(*) from diesel_cargas where anulada_en is null and cardinality(alertas) > 0
                      and revisada_en is null),
    'ultimo_totalizador', _totalizador_diesel(),
    'precio_litro', (select precio_litro from diesel_pipas where anulada_en is null and precio_litro is not null
                      order by fecha desc, creado_en desc limit 1),
    'mediciones', coalesce((select jsonb_agg(x order by x.creado_en desc) from (
        select d.litros, d.estimado, round(d.litros - d.estimado, 1) as diferencia, d.nota, d.creado_en,
               p.nombre as registrado_por
          from diesel_mediciones d left join perfiles p on p.id = d.registrado_por
         order by d.creado_en desc limit 10) x), '[]'::jsonb));
end $$;

-- Captura: el totalizador sale de _totalizador_diesel()
create or replace function datos_carga_diesel(p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare a jsonb := ajustes_taller();
begin
  perform _exigir(puedo_cargar_diesel(), 'No tienes permiso para registrar diésel');
  return jsonb_build_object(
    'totalizador_inicial', _totalizador_diesel(),
    'folio', (select greatest(coalesce(max(folio) + 1, 0), coalesce((a ->> 'diesel_folio_inicial')::int, 1)) from diesel_cargas),
    'km_anterior', (select km from diesel_cargas where unidad_id = p_unidad and anulada_en is null order by folio desc limit 1),
    'fecha_anterior', (select creado_en from diesel_cargas where unidad_id = p_unidad and anulada_en is null order by folio desc limit 1),
    'km_actual', (select km_actual from unidades where id = p_unidad),
    'rendimiento_minimo', coalesce((a ->> 'rendimiento_minimo')::numeric, 2.8),
    'rendimiento_maximo', coalesce((a ->> 'rendimiento_maximo')::numeric, 4),
    'tolerancia_galones', coalesce((a ->> 'diesel_tolerancia_galones')::numeric, 0.5));
end $$;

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
  v_antes  numeric;
  v_despues numeric;
begin
  perform _exigir(puedo_cargar_diesel(), 'No tienes permiso para registrar diésel');
  perform _exigir(v_unidad is not null, 'Elige la unidad');
  select numero into v_num from unidades where id = v_unidad and tipo = 'tractocamion';
  perform _exigir(v_num is not null, 'Elige un tractocamión');
  perform _exigir(v_oper is null or exists (select 1 from operadores where id = v_oper and activo), 'Elige un operador activo');
  perform _exigir(v_km is not null and v_km > 0, 'Captura el km actual de la unidad (tablero del camión)');
  perform _exigir(v_gal is not null and v_gal > 0, 'Captura los galones que marcó la bomba en esta carga');
  perform _exigir(v_tfin is not null and v_tfin > 0, 'Captura el totalizador de la bomba (el contador de abajo)');
  v_img := coalesce(array(select jsonb_array_elements_text(p -> 'imagenes')), '{}');
  perform _exigir(not exists (select 1 from unnest(v_img) r where r not like 'diesel/%'), 'Ruta de imagen no válida');

  -- Una carga a la vez: el totalizador y el folio van en orden
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));

  v_tini := _totalizador_diesel();
  perform _exigir(v_tini is not null,
    'Falta la lectura del totalizador de la bomba. El administrador la captura en Ajustes de taller.');
  perform _exigir(v_tfin > v_tini, 'El totalizador después de cargar (' || v_tfin || ') debe ser mayor al de antes ('
                                   || v_tini || '). Revisa el contador de abajo.');
  v_antes := _nivel_tanque_diesel();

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

  -- Tanque abajo del mínimo: avisa una vez, al cruzarlo
  v_despues := _nivel_tanque_diesel();
  if (a ->> 'tanque_minimo_l') is not null and v_despues is not null
     and v_despues < (a ->> 'tanque_minimo_l')::numeric
     and (v_antes is null or v_antes >= (a ->> 'tanque_minimo_l')::numeric) then
    perform _push(null, array['taller'], '⛽ Tanque de diésel bajo',
      'Quedan aproximadamente ' || round(v_despues) || ' litros. Hay que pedir pipa.',
      jsonb_build_object('pantalla', 'tanque'));
  end if;

  if cardinality(v_alertas) > 0 then
    perform _push(null, array['taller'], '⛽ Revisar carga de diésel D-' || v_folio,
      'Unidad ' || v_num || ': ' || array_to_string(v_alertas, '. '),
      jsonb_build_object('pantalla', 'diesel', 'carga_id', v_id));
  end if;
  perform _auditar('registrar_carga_diesel', 'diesel_cargas', v_id, p - 'imagenes');
  return jsonb_build_object('id', v_id, 'folio', v_folio, 'litros', round(v_gal * 3.785, 1), 'rendimiento', v_rend,
                            'km_recorridos', v_km - v_kmant, 'diferencia_galones', v_dif, 'alertas', to_jsonb(v_alertas));
end $$;


revoke execute on function _totalizador_diesel(), _nivel_tanque_diesel() from public, anon, authenticated;
revoke execute on function cambiar_totalizador_diesel(numeric, text), registrar_medicion_tanque(numeric, text),
  resumen_tanque_diesel() from public, anon;
grant execute on function cambiar_totalizador_diesel(numeric, text), registrar_medicion_tanque(numeric, text),
  resumen_tanque_diesel() to authenticated;
