# Odoo de la Asociación Mycelium

Imagen de **Odoo Community 19.0** con los módulos de la [OCA](https://github.com/OCA) que usa la
asociación. La elección de Odoo y de la versión está razonada en la decisión D25 de
[`transparencia`](https://github.com/asociacionmycelium/transparencia/blob/main/docs/02-arquitectura.md).

Es la imagen oficial `odoo:19.0`, sin cambios en Odoo, más:
- los módulos OCA de [`modulos.txt`](modulos.txt), cada repositorio fijado por commit en el
  [`Dockerfile`](Dockerfile);
- `mycelium-arranque`, que prepara la base antes de arrancar el servidor;
- `mycelium-copia` y `mycelium-restaura` (con `age` y `rclone`), para la copia cifrada de la base
  y de los adjuntos.

Se usa hoy para gestión de proyectos, calendario, conversaciones, contactos, socios, encuestas y
eventos. La contabilidad está en la imagen, pero **no se instala hasta que la asociación tenga
cuenta bancaria**.

## Módulos

`modulos.txt` es el **cierre de dependencias** de lo que se pide: cada módulo OCA que hace falta, y
solo esos. Que un módulo esté en la imagen solo lo hace disponible: se instala desde el panel de
Odoo (Aplicaciones), o la primera vez con `ODOO_MODULOS_INICIALES`.

| Para qué | Módulos OCA (y lo que arrastran) |
|---|---|
| Cronograma de proyectos (el Gantt nativo es de Enterprise) | `project_timeline`, `web_timeline` |
| Socios y cuotas (Odoo lo sacó del núcleo en 19.0) | `membership` |
| Contabilidad: AEAT (303, 347), Norma 43, CAMT, conciliación, informes, cuentas anuales de entidades sin fines lucrativos, ejercicios | `l10n_es_aeat*`, `l10n_es_account_statement_import_n43`, `l10n_es_mis_report`, `account_reconcile_oca`, `account_statement_import_*`, `account_financial_report`, `mis_builder`, `account_fiscal_year`, y sus dependencias (`account_tax_balance`, `report_xlsx`, `date_range`, …) |

El plan contable es el del núcleo de Odoo: `l10n_es`, plantilla **`es_assec`** (entidades sin
fines lucrativos).

Una rama de OCA no quiere decir que los módulos estén portados. Antes de añadir uno, comprueba que
está en el árbol de la rama 19.0 del repositorio.

## `mycelium-arranque`

Se ejecuta antes del servidor y termina (en Kubernetes, como `initContainer`):

- **Base vacía:** instala `ODOO_MODULOS_INICIALES`, carga el español y pone la contraseña del
  administrador. Odoo crea el usuario `admin` con la contraseña `admin`; sin
  `ODOO_ADMIN_PASSWORD` (16 caracteres como mínimo), el arranque **no instala nada**. Después se
  cambia desde el panel, junto con la verificación en dos pasos.
- **Base instalada e imagen nueva:** actualiza todos los módulos (`odoo -u all`).
- **Si está la contabilidad** (`membership` la trae): deja la empresa en España, en EUR y con el
  plan `ODOO_PLAN_CONTABLE` (por defecto `es_assec`). Odoo la crea en EE. UU. con un plan
  genérico, y solo deja cambiar de plan **mientras no hay asientos**. Si ya está bien, no toca
  nada. Si hay que cambiarla y ya hay asientos, se para con error. La primera vez deja también al
  administrador en español y con la hora de Madrid.
- **Misma imagen que la última vez:** no hace nada.

La revisión aplicada se apunta en el directorio de datos (`.mycelium-revision`, junto a los
adjuntos), y solo cuando todo ha ido bien: si algo falla, el siguiente arranque lo repite.

| Variable | Para qué |
|---|---|
| `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD` | Conexión a PostgreSQL (Odoo 19 también las lee) |
| `PGDATABASE` | La base de Odoo |
| `ODOO_MODULOS_INICIALES` | Módulos a instalar en una base vacía, separados por comas |
| `ODOO_PLAN_CONTABLE` | Plantilla del plan contable (por defecto `es_assec`) |
| `ODOO_ADMIN_PASSWORD` | Contraseña inicial del administrador; solo se usa al crear la base |
| `ODOO_RC` | Fichero de configuración de Odoo (la imagen oficial trae `/etc/odoo/odoo.conf`) |

En la configuración de producción, `list_db = False` (sin gestor de bases) y una `admin_passwd`
propia.

## Copias

`mycelium-copia` hace una copia **cifrada y portable**: un único fichero
`<base>-<AAAAMMDDTHHMMSSZ>.tar.age` con el volcado de la base (`pg_dump`, formato custom, sin
dueños ni permisos), los adjuntos y un `manifiesto.txt` (fecha, revisión de la imagen, versión de
Odoo y de PostgreSQL).

- Se cifra con la clave **pública** de age (`COPIA_RECIPIENT`): quien hace la copia no puede
  leerla.
- Se sube con rclone a `COPIA_DESTINO`, primero como `.parcial` y después con su nombre: una copia
  a medias nunca parece buena. Antes de dar la pasada por buena, comprueba que el fichero subido
  empieza por la cabecera de age.
- Borra las que pasen de `COPIA_GUARDA` (14 por defecto), solo entre las de esa base.
- Necesita el directorio de datos montado (los adjuntos) y las variables `PG*`.

`mycelium-restaura <copia> <identidad>` la descifra con la clave **privada** y la restaura en una
base **vacía**. Se niega si la base ya tiene Odoo o si el directorio de adjuntos no está vacío. La
base de origen puede llamarse distinto. El siguiente `mycelium-arranque` actualiza los módulos.

| Variable | Para qué |
|---|---|
| `COPIA_RECIPIENT` | Clave pública de age |
| `COPIA_DESTINO` | Destino de rclone: un remoto definido por `RCLONE_CONFIG_<REMOTO>_*` o una ruta local |
| `COPIA_GUARDA` | Cuántas copias se guardan (por defecto 14) |

## Probar en local

```bash
docker buildx build --load -t mycelium-odoo:prueba .
scripts/prueba.sh mycelium-odoo:prueba
```

`prueba.sh` usa un PostgreSQL 16 efímero y lo borra todo al terminar. Comprueba:
1. que sin `ODOO_ADMIN_PASSWORD` no se instala nada;
2. que una base vacía queda con las apps de entrada, en España y con `es_assec`;
3. que todos los módulos de `modulos.txt` se instalan;
4. que un segundo arranque no hace nada;
5. que el servidor responde, que `admin` entra con su contraseña y no con `admin`, y que el
   gestor de bases niega la lista y la copia aunque se le dé la contraseña maestra correcta;
6. la ida y vuelta de la copia: tres pasadas con guarda 2 dejan dos, otra clave de age no
   descifra, la copia se restaura en una base nueva con los mismos contactos y adjuntos, no se
   restaura encima de una base con Odoo, y el arranque posterior termina.

El CI corre esa misma prueba en amd64 y en arm64, cada una en un runner nativo.

## Publicación

Cada push a `main` publica `ghcr.io/asociacionmycelium/odoo:sha-<7>`, un índice con amd64 y arm64
(el resumen del workflow da el digest). Se despliega **por digest**, nunca por etiqueta.

## Subir OCA

Los commits de OCA no los sube Dependabot (solo la imagen base y las acciones):
1. Para cada repositorio del `Dockerfile`, el último commit de su rama `19.0`.
2. Si un módulo nuevo trae dependencias, añadirlas a `modulos.txt`.
3. `scripts/prueba.sh` en verde antes del push.

Al desplegar una imagen nueva, `mycelium-arranque` actualiza los módulos.

## Módulos propios

Irán en repositorios aparte. Para incluirlos: un `ADD` más en el `Dockerfile`, fijado por commit,
y sus líneas en `modulos.txt`.

## Licencia

AGPL-3.0-or-later, como Odoo Community y los módulos de la OCA.
