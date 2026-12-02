# Usuarios y roles

| Rol en la app | `rol` en la base | Ve en el menú | Puede |
|---|---|---|---|
| **Administrador** | `admin` | Todo | Todo: registrar, autorizar o rechazar, reportes, catálogos y empleados |
| **Guardia** | `caseta` | Entrada y salida de unidad, Personal, Visitantes, Vehículo particular, Patio | Registrar entradas y salidas; consultar el patio; enviar a taller |
| **Despachador** | `despachador` | Patio, Pendientes, Reportes | Consultar; retener o liberar unidades; resolver conflictos; autorizar o rechazar anomalías **solo si** `puede_autorizar = true`. No registra entradas ni salidas |

Los permisos se validan en el servidor, no solo en el menú.

## Crear un usuario
1. Supabase → **Authentication → Users → Add user → Create new user**.
2. Escribe el correo y la contraseña, y marca **Auto Confirm User**.
3. El usuario nace **desactivado**. Actívalo y asígnale su rol en **SQL Editor**:

**Guardia:**
```sql
update perfiles set rol = 'caseta', activo = true, nombre = 'Nombre del guardia'
where id = (select id from auth.users where email = 'guardia@correo.com');
```

**Despachador que puede autorizar anomalías:**
```sql
update perfiles set rol = 'despachador', puede_autorizar = true, activo = true, nombre = 'Nombre'
where id = (select id from auth.users where email = 'despachador@correo.com');
```

**Despachador que solo consulta** (sin autorizar): usa `puede_autorizar = false`.

## Desactivar a alguien
Por ejemplo, cuando un guardia deja la empresa. No se borra, para conservar su historial:
```sql
update perfiles set activo = false
where id = (select id from auth.users where email = 'guardia@correo.com');
```

## Ver todos los usuarios
```sql
select u.email, p.nombre, p.rol, p.puede_autorizar, p.activo
from perfiles p join auth.users u on u.id = p.id
order by p.rol, p.nombre;
```

## Consejo
Para los guardias, usa **un usuario por guardia**, no uno compartido. Así cada registro y cada firma quedan a nombre de quien realmente estuvo en caseta.
