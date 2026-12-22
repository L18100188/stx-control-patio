-- =====================================================================
-- Diésel: captura mínima y correo de rendimiento bajo
--
-- En la bomba solo se teclea el km actual de la unidad y los galones.
-- Todo lo demás lo pone el sistema:
--   km inicial      = km del relleno anterior de esa unidad
--   totalizador ini = el de después de la carga anterior
--   totalizador fin = opcional; si no se captura, inicial + galones
--   litros          = galones × 3.785
--   rendimiento     = (km actual − km inicial) ÷ litros
-- Si el rendimiento sale fuera del rango (o salió diésel sin registrar),
-- además del aviso al teléfono se manda un correo a los destinatarios de
-- diésel (Admin › Correos y avisos).
-- =====================================================================

-- ¿El totalizador final se leyó de la bomba o lo calculó el sistema?
alter table diesel_cargas add column totalizador_capturado boolean not null default true;

-- La vista muestra si el totalizador se capturó (columna nueva al final)
create or replace view v_diesel_cargas as
select c.id, c.folio, 'D-' || c.folio as folio_texto, c.unidad_id, u.numero as unidad_numero,
       c.operador_id, o.nombre as operador, c.km, c.km_anterior, c.km - c.km_anterior as km_recorridos,
       c.galones, c.litros, c.totalizador_inicial, c.totalizador_final, c.diferencia_galones, c.rendimiento,
       c.precio_litro, round(c.litros * c.precio_litro, 2) as costo, c.alertas,
       cardinality(c.alertas) > 0 and c.revisada_en is null as por_revisar,
       c.revisada_en, pr.nombre as revisada_por, c.nota_revision, c.nota, c.imagenes, c.imagenes_borradas_en,
       c.anulada_en, c.motivo_anulacion, c.creado_en, pg.nombre as registrado_por,
       c.totalizador_capturado
  from diesel_cargas c
  join unidades u on u.id = c.unidad_id
  left join operadores o on o.id = c.operador_id
  left join perfiles pr on pr.id = c.revisada_por
  left join perfiles pg on pg.id = c.registrado_por;
alter view v_diesel_cargas set (security_invoker = true);

-- Destinatarios por tipo de correo: caseta (lo de siempre) o diésel
alter table correo_destinatarios
  add column caseta boolean not null default true,
  add column diesel boolean not null default false;

alter table correos_avisos drop constraint correos_avisos_tipo_check;
alter table correos_avisos add constraint correos_avisos_tipo_check
  check (tipo in ('recordatorio', 'conteo', 'incidencia', 'conteo_faltante', 'entrega_turno', 'diesel'));

-- Datos de una carga para el correo (lo lee la función del servidor)
create or replace function carga_diesel_correo(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(v) || jsonb_build_object('rendimiento_minimo', coalesce((ajustes_taller() ->> 'rendimiento_minimo')::numeric, 2.8))
    from v_diesel_cargas v where v.id = p_id
$$;
revoke execute on function carga_diesel_correo(uuid) from public, anon, authenticated;
grant execute on function carga_diesel_correo(uuid) to service_role;

create or replace function registrar_carga_diesel(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  a        jsonb := ajustes_taller();
  v_unidad uuid := (p ->> 'unidad_id')::uuid;
  v_oper   uuid := nullif(p ->> 'operador_id', '')::uuid;
  v_km     numeric := (p ->> 'km')::numeric;
  v_gal    numeric := (p ->> 'galones')::numeric;
  v_tfin   numeric := nullif(p ->> 'totalizador_final', '')::numeric;
  v_kmini  numeric := nullif(p ->> 'km_inicial', '')::numeric;
  v_captura boolean;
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
  v_img := coalesce(array(select jsonb_array_elements_text(p -> 'imagenes')), '{}');
  perform _exigir(not exists (select 1 from unnest(v_img) r where r not like 'diesel/%'), 'Ruta de imagen no válida');

  -- Una carga a la vez: el totalizador y el folio van en orden
  perform pg_advisory_xact_lock(hashtext('diesel_cargas'));

  v_tini := _totalizador_diesel();
  perform _exigir(v_tini is not null,
    'Falta la lectura del totalizador de la bomba. El administrador la captura en Ajustes de taller.');
  -- El totalizador final es opcional: si no se captura, se calcula (inicial + galones)
  v_captura := v_tfin is not null;
  v_tfin := coalesce(v_tfin, v_tini + v_gal);
  perform _exigir(v_tfin > v_tini, 'El totalizador después de cargar (' || v_tfin || ') debe ser mayor al de antes ('
                                   || v_tini || '). Revisa el contador de abajo.');
  v_antes := _nivel_tanque_diesel();

  select km into v_kmant from diesel_cargas where unidad_id = v_unidad and anulada_en is null order by folio desc limit 1;
  -- Primer relleno de la unidad en el sistema: el km inicial se toma de la nota anterior
  if v_kmant is null and v_kmini is not null then
    perform _exigir(v_kmini > 0 and v_kmini < v_km, 'El km inicial debe ser menor al km actual');
    v_kmant := v_kmini;
  end if;
  perform _exigir(v_kmant is null or v_km > v_kmant,
    'El kilometraje (' || v_km || ') debe ser mayor al del relleno anterior de la unidad ' || v_num || ' (' || v_kmant || ')');

  v_dif := round(v_tfin - v_tini - v_gal, 1);
  if not v_captura then
    null;  -- sin lectura real del totalizador no se puede comparar
  elsif v_dif > coalesce((a ->> 'diesel_tolerancia_galones')::numeric, 0.5) then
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
                             totalizador_final, totalizador_capturado, rendimiento, precio_litro, alertas, nota, imagenes)
  values (v_folio, v_unidad, v_oper, v_km, v_kmant, v_gal, v_tini, v_tfin, v_captura, v_rend,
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
    -- Correo a los destinatarios de diésel
    insert into correos_avisos (tipo, referencia) values ('diesel', jsonb_build_object('carga_id', v_id));
    perform _push(null, array['taller'], '⛽ Revisar carga de diésel D-' || v_folio,
      'Unidad ' || v_num || ': ' || array_to_string(v_alertas, '. '),
      jsonb_build_object('pantalla', 'diesel', 'carga_id', v_id));
  end if;
  perform _auditar('registrar_carga_diesel', 'diesel_cargas', v_id, p - 'imagenes');
  return jsonb_build_object('id', v_id, 'folio', v_folio, 'litros', round(v_gal * 3.785, 1), 'rendimiento', v_rend,
                            'km_recorridos', v_km - v_kmant, 'diferencia_galones', case when v_captura then v_dif end, 'totalizador_final', v_tfin, 'km_inicial', v_kmant, 'alertas', to_jsonb(v_alertas));
end $$;


