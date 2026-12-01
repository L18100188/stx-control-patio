-- =====================================================================
-- STX Control de Patio — Datos base (necesarios también en producción)
-- Checklists CTPAT y cliente INTERNO STX.
-- Los textos deben validarse con el responsable de seguridad/CTPAT.
-- =====================================================================

insert into clientes (nombre, es_interno) values ('INTERNO STX', true);

with p as (
  insert into plantillas_inspeccion (codigo, nombre, elemento)
  values ('tractocamion_7', 'Tractocamión — 7 puntos', 'tractocamion')
  returning id
)
insert into plantilla_puntos (plantilla_id, orden, descripcion)
select p.id, v.orden, v.descripcion from p, (values
  (1, 'Defensa, llantas y rines'),
  (2, 'Puertas, compartimentos de herramientas y mecanismos de cierre'),
  (3, 'Caja de baterías'),
  (4, 'Filtro de aire'),
  (5, 'Tanques de combustible'),
  (6, 'Compartimentos interiores de cabina y dormitorio'),
  (7, 'Carenados y techo')
) as v(orden, descripcion);

with p as (
  insert into plantillas_inspeccion (codigo, nombre, elemento)
  values ('caja_10', 'Caja o remolque — 10 puntos', 'caja')
  returning id
)
insert into plantilla_puntos (plantilla_id, orden, descripcion)
select p.id, v.orden, v.descripcion from p, (values
  (1,  'Quinta rueda, compartimento natural y placa de deslizamiento'),
  (2,  'Exterior frontal y laterales'),
  (3,  'Parte trasera, defensa y puertas'),
  (4,  'Pared frontal interior'),
  (5,  'Lado izquierdo'),
  (6,  'Lado derecho'),
  (7,  'Piso'),
  (8,  'Techo'),
  (9,  'Puertas interiores y exteriores y mecanismos de cierre'),
  (10, 'Exterior inferior y chasis')
) as v(orden, descripcion);
