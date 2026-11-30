#!/bin/bash
# mycelium-restaura <copia.tar.age> <identidad-age>: restaura una copia de mycelium-copia en una
# base VACÍA (la de PGDATABASE) y en el directorio de datos de esta imagen.
#
# - La identidad es la clave PRIVADA de age, en un fichero (o /dev/stdin). No se copia a ningún
#   sitio.
# - Se niega si la base de destino ya tiene Odoo: restaurar encima mezclaría dos historias.
# - La base de origen puede llamarse distinto: el filestore se coloca con el nombre de destino.
# - Después, mycelium-arranque ve una revisión desconocida y actualiza los módulos (-u all).
set -euo pipefail
export LC_ALL=C.UTF-8

copia=${1:?uso: mycelium-restaura <copia.tar.age> <identidad-age>}
identidad=${2:?uso: mycelium-restaura <copia.tar.age> <identidad-age>}
: "${PGDATABASE:?falta PGDATABASE}"
DATOS="${ODOO_DATA_DIR:-/var/lib/odoo}"

if [ "$(psql -tAX -c "select 1 from information_schema.tables where table_name = 'ir_module_module'")" = "1" ]; then
  echo "mycelium-restaura: $PGDATABASE ya tiene Odoo: no restauro encima" >&2
  exit 1
fi
if [ -e "$DATOS/filestore/$PGDATABASE" ] && [ -n "$(ls -A "$DATOS/filestore/$PGDATABASE")" ]; then
  echo "mycelium-restaura: $DATOS/filestore/$PGDATABASE no está vacío" >&2
  exit 1
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/restaura.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
age -d -i "$identidad" < "$copia" | tar -C "$tmp" -xf -
echo "mycelium-restaura: copia descifrada"
cat "$tmp/manifiesto.txt"

# pg_restore de una versión más nueva que el servidor puede emitir parámetros que este no
# conoce (p. ej. transaction_timeout, desde 17). Se cuentan los errores y solo se aceptan esos.
pg_restore --no-owner --no-acl --dbname="$PGDATABASE" "$tmp/base.pgdump" 2> "$tmp/errores.txt" || true
if grep -E '^pg_restore: error:' "$tmp/errores.txt" | grep -vE 'unrecognized configuration parameter "transaction_timeout"' | grep -q .; then
  cat "$tmp/errores.txt" >&2
  echo "mycelium-restaura: pg_restore falló" >&2
  exit 1
fi
echo "mycelium-restaura: base restaurada ($(psql -tAX -c 'select count(*) from res_partner') contactos)"

mkdir -p "$DATOS/filestore"
rm -rf "${DATOS:?}/filestore/$PGDATABASE"
mv "$tmp/filestore" "$DATOS/filestore/$PGDATABASE"
echo "mycelium-restaura: filestore restaurado ($(find "$DATOS/filestore/$PGDATABASE" -type f | wc -l) ficheros)"
