-- =====================================================================
-- 2.19.1 · Reporte de diésel con el formato de la hoja de control
--
-- Cada relleno trae km inicial (el del relleno anterior), semana del año
-- (ISO, la misma que usa la hoja) y el tipo de unidad, para la tabla
-- "Rellenos" y la de "Por semana".
-- =====================================================================
do $$
declare v_def text; v_nuevo text;
begin
  select pg_get_functiondef('reporte_diesel(date, date)'::regprocedure) into v_def;
  if position('''km_inicial''' in v_def) > 0 then
    return;
  end if;
  v_nuevo := replace(v_def,
    '''operador'', coalesce(o.nombre, ''Sin operador''), ''km'', c.km, ''recorridos'', c.km - c.km_anterior,',
    '''operador'', coalesce(o.nombre, ''Sin operador''), ''km'', c.km, ''recorridos'', c.km - c.km_anterior,
        ''km_inicial'', c.km_anterior,
        ''semana'', extract(week from (c.creado_en at time zone ''America/Matamoros''))::int,
        ''anio_semana'', extract(isoyear from (c.creado_en at time zone ''America/Matamoros''))::int,
        ''unidad_tipo'', u.tipo,');
  if v_nuevo = v_def then
    raise exception 'No se pudo actualizar reporte_diesel';
  end if;
  execute v_nuevo;
end $$;
