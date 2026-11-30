#!/bin/bash
# mycelium-copia: copia cifrada y portable de Odoo. Un fichero por pasada:
#
#   <base>-<AAAAMMDDTHHMMSSZ>.tar.age = age( tar( base.pgdump, filestore/, manifiesto.txt ) )
#
# - base.pgdump: pg_dump en formato custom, sin dueños ni permisos (se restaura con cualquier rol).
# - filestore/: los adjuntos (DATA_DIR/filestore/<base>).
# - manifiesto.txt: fecha, revisión de la imagen, versión de Odoo y del servidor PostgreSQL.
#
# Se cifra con la clave PÚBLICA de age (COPIA_RECIPIENT): quien hace la copia no puede leerla.
# Se sube con rclone a COPIA_DESTINO (p. ej. `s3:copias`, con el remoto definido por
# variables RCLONE_CONFIG_*), primero con un nombre .parcial y después se renombra: una copia a
# medias nunca tiene el nombre de una buena. Al final borra las que pasen de COPIA_GUARDA.
# Restaurar: mycelium-restaura.
#
# Necesita el directorio de datos de Odoo montado (para el filestore) y las variables PG*.
set -euo pipefail
export LC_ALL=C.UTF-8

: "${PGDATABASE:?falta PGDATABASE}"
: "${COPIA_RECIPIENT:?falta COPIA_RECIPIENT (clave pública de age)}"
: "${COPIA_DESTINO:?falta COPIA_DESTINO (destino de rclone)}"
GUARDA="${COPIA_GUARDA:-14}"
DATOS="${ODOO_DATA_DIR:-/var/lib/odoo}"
FILESTORE="$DATOS/filestore/$PGDATABASE"

[[ "$GUARDA" =~ ^[1-9][0-9]*$ ]] || { echo "mycelium-copia: COPIA_GUARDA no es un número" >&2; exit 1; }
[ -d "$FILESTORE" ] || { echo "mycelium-copia: no existe $FILESTORE" >&2; exit 1; }

fecha=$(date -u +%Y%m%dT%H%M%SZ)
nombre="$PGDATABASE-$fecha.tar.age"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/copia.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

pg_dump --format=custom --no-owner --no-acl --file="$tmp/base.pgdump" "$PGDATABASE"
{
  echo "fecha: $fecha"
  echo "base: $PGDATABASE"
  echo "imagen: $(cat /etc/odoo/mycelium-revision 2>/dev/null || echo desconocida)"
  echo "odoo: $(python3 -c 'from odoo import release; print(release.version)' 2>/dev/null || echo desconocida)"
  echo "postgresql: $(psql -tAX -c 'show server_version')"
  echo "pg_dump: $(pg_dump --version)"
} > "$tmp/manifiesto.txt"

# El tar entra en age por tubería: lo único que toca el disco en claro es el volcado de la base,
# en el temporal del contenedor, y se borra al salir.
tar -C "$tmp" -cf - base.pgdump manifiesto.txt -C "$DATOS/filestore" --transform "s,^$PGDATABASE,filestore," "$PGDATABASE" \
  | age -r "$COPIA_RECIPIENT" \
  | rclone rcat "$COPIA_DESTINO/$nombre.parcial"
rclone moveto "$COPIA_DESTINO/$nombre.parcial" "$COPIA_DESTINO/$nombre"

# Lo que hay arriba empieza por la cabecera de age y no está vacío.
cabecera=$(rclone cat --count 21 "$COPIA_DESTINO/$nombre")
[ "$cabecera" = "age-encryption.org/v1" ] || { echo "mycelium-copia: $nombre no empieza por la cabecera de age" >&2; exit 1; }
tamano=$(rclone lsf --format s "$COPIA_DESTINO/$nombre")
echo "mycelium-copia: subida $nombre ($tamano bytes)"

# Poda: solo ficheros de esta base con el patrón exacto, los más nuevos primero.
mapfile -t todas < <(rclone lsf --files-only "$COPIA_DESTINO" \
  | grep -E "^$PGDATABASE-[0-9]{8}T[0-9]{6}Z\.tar\.age$" | sort -r)
for viejo in "${todas[@]:$GUARDA}"; do
  rclone deletefile "$COPIA_DESTINO/$viejo"
  echo "mycelium-copia: borrada $viejo"
done
quedan=$(( ${#todas[@]} < GUARDA ? ${#todas[@]} : GUARDA ))
echo "mycelium-copia: listo (quedan $quedan copias; guarda $GUARDA)"
