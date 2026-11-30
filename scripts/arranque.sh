#!/bin/bash
# mycelium-arranque: deja la base lista antes de arrancar Odoo. Se ejecuta antes del servidor
# (en Kubernetes, como initContainer) y termina; no sirve peticiones.
#
#   - Base vacía: instala ODOO_MODULOS_INICIALES (en 19.0 sin datos de demo por defecto),
#     carga el español y pone la contraseña del administrador (ODOO_ADMIN_PASSWORD; sin ella
#     no instala, porque Odoo dejaría admin/admin).
#   - Base ya instalada y otra imagen (otra revisión): actualiza todos los módulos (-u all).
#   - En los dos casos, si está instalada la contabilidad (membership la trae), comprueba la
#     empresa: España y el plan ODOO_PLAN_CONTABLE (empresa.py, que no toca nada si ya está).
#   - Misma imagen que la última vez: no hace nada.
#
# La revisión de la imagen está en /etc/odoo/mycelium-revision. La última aplicada se apunta en
# el directorio de datos de Odoo, junto al filestore, y solo cuando todo ha ido bien: si algo
# falla, el siguiente arranque lo repite.
#
# Conexión: variables estándar de PostgreSQL (PGHOST, PGPORT, PGUSER, PGPASSWORD) y PGDATABASE,
# que Odoo 19 también lee. Configuración: ODOO_RC.
set -euo pipefail

: "${PGDATABASE:?falta PGDATABASE}"
: "${ODOO_MODULOS_INICIALES:?falta ODOO_MODULOS_INICIALES}"
DATOS="${ODOO_DATA_DIR:-/var/lib/odoo}"
MARCA="$DATOS/.mycelium-revision"
revision=$(cat /etc/odoo/mycelium-revision)

sql() { psql -tAX -c "$1"; }

# Espera a PostgreSQL (un cambio de primario tarda unos segundos).
for _ in $(seq 60); do
  pg_isready -q && break
  sleep 2
done
pg_isready -q || { echo "mycelium-arranque: PostgreSQL no responde" >&2; exit 1; }

if [ "$(sql "select 1 from information_schema.tables where table_name = 'ir_module_module'")" != "1" ]; then
  # Odoo crea el usuario admin con la contraseña «admin». Se comprueba ANTES de instalar que hay
  # otra: si faltara después, la base ya existiría y el siguiente arranque no la crearía.
  clave="${ODOO_ADMIN_PASSWORD:-}"
  if [ "${#clave}" -lt 16 ] || [ "$clave" = admin ]; then
    echo "mycelium-arranque: base vacía y ODOO_ADMIN_PASSWORD falta o es corta (mínimo 16)" >&2
    exit 1
  fi
  echo "mycelium-arranque: base vacía, instalo: $ODOO_MODULOS_INICIALES"
  odoo -d "$PGDATABASE" -i "$ODOO_MODULOS_INICIALES" --load-language=es_ES --stop-after-init
  odoo shell -d "$PGDATABASE" --no-http < /usr/local/lib/mycelium/admin.py
elif [ "$(cat "$MARCA" 2>/dev/null || true)" != "$revision" ]; then
  echo "mycelium-arranque: imagen nueva ($revision), actualizo los módulos"
  odoo -d "$PGDATABASE" -u all --stop-after-init
else
  echo "mycelium-arranque: nada que hacer ($revision)"
  exit 0
fi

if [ "$(sql "select 1 from ir_module_module where name = 'account' and state = 'installed'")" = "1" ]; then
  odoo shell -d "$PGDATABASE" --no-http < /usr/local/lib/mycelium/empresa.py
fi

tmp=$(mktemp "$DATOS/.mycelium-revision.XXXXXX")
printf '%s\n' "$revision" > "$tmp"
mv -f "$tmp" "$MARCA"
echo "mycelium-arranque: listo ($revision)"
