# STX Control de Patio

Sistema de control de entradas y salidas de cajas, tractocamiones, vehículos particulares, personal y visitantes, con inspecciones CTPAT. Incluye una app Android para caseta y un panel web para el despachador.

**Stack:** Flutter/Dart · Supabase (PostgreSQL, Auth, Storage, Realtime)

## Estructura

```
app/            App Flutter (Android para caseta + web para despachador)
supabase/
  migrations/   SQL de la base de datos (aplicar en orden)
  tests/        Pruebas del modelo de datos
  functions/    Función del servidor que genera PDF y envía correos
docs/
  modelo-de-datos.md
```

## Avance

| Etapa | Estado |
|---|---|
| Modelo de datos, SQL, RLS y funciones | ✅ Listo y probado |
| Proyecto Supabase | ✅ Creado y con la base cargada |
| App Flutter: inicio de sesión, menú por rol, resumen del patio | ✅ Base lista |
| Entradas/salidas de cajas y trompos con CTPAT, intercambio y firmas | ✅ |
| Correo automático con PDF (CTPAT e Intercambio) | ✅ |
| Pendientes, Personal, Visitantes, Vehículo particular y Patio | ✅ |
| Reportes con Excel (movimientos, accesos, asistencia, anomalías) | ✅ |
| Panel web | Pendiente |

- [Modelo de datos](docs/modelo-de-datos.md)
- [Instalación del entorno](docs/instalacion-entorno.md)
- [Cómo correr la app](app/README.md)
- [Correos automáticos y formatos PDF](docs/correos-y-formatos.md)
- [Usuarios y roles](docs/usuarios.md)
- [Reglas de caseta y controles](docs/reglas-de-caseta.md)
- [Publicar la app y el panel web](docs/publicar.md)
