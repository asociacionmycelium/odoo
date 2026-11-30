#!/bin/bash
# prueba.sh <imagen>: prueba la imagen contra un PostgreSQL 16 efímero, como se usa en el clúster.
#
#  0. Sin ODOO_ADMIN_PASSWORD, mycelium-arranque no instala nada (Odoo dejaría admin/admin).
#  1. mycelium-arranque en una base vacía instala las apps de entrada y deja la empresa en
#     España, en EUR y con el plan contable es_assec (entidades sin fines lucrativos).
#  2. Se instalan los módulos de contabilidad de modulos.txt: el cierre de dependencias está
#     completo y sus dependencias Python están en la imagen.
#  3. mycelium-arranque otra vez no hace nada (misma revisión).
#  4. El servidor arranca: /web/login responde 200, admin entra con su contraseña y no con
#     «admin», y el gestor de bases niega la lista y la copia.
#  5. mycelium-copia cifra y poda (3 pasadas, guarda 2); otra clave de age no descifra; la copia
#     se restaura en una base nueva con los mismos contactos y adjuntos; no se restaura encima de
#     una base con Odoo; y mycelium-arranque deja lista la restaurada.
#
# Lo usan el CI y quien quiera probar en local. Lo borra todo al salir.
set -euo pipefail

IMAGEN=${1:?uso: prueba.sh <imagen>}
POSTGRES=postgres:16@sha256:ce81150802644ddfac1db4da9e63be6f2a3818aa6ee98a7a28838aeea65dc37a
APPS=project,project_todo,project_timeline,calendar,contacts,mail,membership,survey,event,auth_totp
CONTABILIDAD=$(grep -Ev '^[[:space:]]*(#|$)' "$(dirname "$0")/../modulos.txt" | awk '{print $2}' | paste -sd,)
PUERTO=${PUERTO:-18069}

red=odoo-prueba-$$
conf=$(mktemp)
limpia() {
  docker rm -f "$red-db" "$red-web" >/dev/null 2>&1 || true
  docker network rm "$red" >/dev/null 2>&1 || true
  docker volume rm "$red-datos" "$red-datos2" "$red-copias" "$red-claves" >/dev/null 2>&1 || true
  rm -f "$conf"
}
trap limpia EXIT
docker network create "$red" >/dev/null
docker volume create "$red-datos" >/dev/null
docker run -d --name "$red-db" --network "$red" \
  -e POSTGRES_USER=odoo -e POSTGRES_PASSWORD=prueba -e POSTGRES_DB=mycelium_odoo "$POSTGRES" >/dev/null

cat > "$conf" <<'EOF'
[options]
addons_path = /mnt/extra-addons
data_dir = /var/lib/odoo
list_db = False
dbfilter = ^mycelium_odoo$
proxy_mode = True
admin_passwd = prueba-no-sirve
EOF
chmod 644 "$conf"

odoo_run() {
  docker run --rm "$@"
}
CLAVE=prueba-$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')
sin_clave=(--network "$red" -v "$conf:/etc/odoo/odoo.conf:ro" -v "$red-datos:/var/lib/odoo"
  -e PGHOST="$red-db" -e PGUSER=odoo -e PGPASSWORD=prueba -e PGDATABASE=mycelium_odoo
  -e ODOO_MODULOS_INICIALES="$APPS" --entrypoint "")
opciones=("${sin_clave[@]}" -e ODOO_ADMIN_PASSWORD="$CLAVE")
psql_db() { docker exec "$red-db" psql -U odoo -d mycelium_odoo -tAX -c "$1"; }

for _ in $(seq 30); do docker exec "$red-db" pg_isready -q -U odoo && break; sleep 1; done

echo "== 0. base vacía sin ODOO_ADMIN_PASSWORD: no instala"
if odoo_run "${sin_clave[@]}" "$IMAGEN" mycelium-arranque; then
  echo "::error::instaló sin contraseña de administrador"; exit 1
fi
[ -z "$(psql_db "select 1 from information_schema.tables where table_name = 'ir_module_module'")" ] \
  || { echo "::error::la base quedó a medias"; exit 1; }

echo "== 1. base vacía"
odoo_run "${opciones[@]}" "$IMAGEN" mycelium-arranque
empresa=$(psql_db "select co.code || ' ' || cu.name || ' ' || c.chart_template from res_company c
  join res_partner p on p.id = c.partner_id join res_country co on co.id = p.country_id
  join res_currency cu on cu.id = c.currency_id")
echo "empresa: $empresa"
[ "$empresa" = "ES EUR es_assec" ] || { echo "::error::empresa mal configurada: $empresa"; exit 1; }

echo "== 2. contabilidad: $CONTABILIDAD"
odoo_run "${opciones[@]}" "$IMAGEN" odoo -d mycelium_odoo -i "$CONTABILIDAD" --stop-after-init
faltan=$(psql_db "select string_agg(name, ',') from unnest(string_to_array('$CONTABILIDAD', ',')) name
  where name not in (select name from ir_module_module where state = 'installed')")
[ -z "$faltan" ] || { echo "::error::sin instalar: $faltan"; exit 1; }

echo "== 3. arranque repetido"
salida=$(odoo_run "${opciones[@]}" "$IMAGEN" mycelium-arranque)
echo "$salida"
grep -q 'nada que hacer' <<< "$salida" || { echo "::error::el segundo arranque hizo algo"; exit 1; }

echo "== 4. servidor"
docker run -d --name "$red-web" -p "127.0.0.1:$PUERTO:8069" "${opciones[@]}" "$IMAGEN" \
  odoo -d mycelium_odoo >/dev/null
for _ in $(seq 60); do
  codigo=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PUERTO/web/login" || true)
  [ "$codigo" = 200 ] && break
  sleep 2
done
[ "$codigo" = 200 ] || { docker logs "$red-web" | tail -40; echo "::error::/web/login da $codigo"; exit 1; }
echo "/web/login 200"
entra() {
  curl -s -X POST -H 'Content-Type: application/json' \
    -d "{\"jsonrpc\":\"2.0\",\"method\":\"call\",\"params\":{\"db\":\"mycelium_odoo\",\"login\":\"admin\",\"password\":\"$1\"}}" \
    "http://127.0.0.1:$PUERTO/web/session/authenticate"
}
grep -q '"uid": *2' <<< "$(entra "$CLAVE")" || { echo "::error::admin no entra con su contraseña"; exit 1; }
if grep -q '"uid": *2' <<< "$(entra admin)"; then echo "::error::admin entra con «admin»"; exit 1; fi
echo "admin: entra con su contraseña, no con «admin»"
# list_db = False: la página del gestor se pinta igual, pero sus operaciones se niegan. La copia
# se pide con la contraseña maestra correcta, así que lo que la para es list_db y no la clave.
lista=$(curl -s -X POST -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","method":"call","params":{}}' "http://127.0.0.1:$PUERTO/web/database/list")
grep -q 'AccessDenied' <<< "$lista" || { echo "::error::/web/database/list no se niega: $lista"; exit 1; }
tipo=$(curl -s -o /dev/null -w '%{content_type}' -X POST \
  -d 'master_pwd=prueba-no-sirve&name=mycelium_odoo&backup_format=zip' "http://127.0.0.1:$PUERTO/web/database/backup")
case "$tipo" in
  text/html*) echo "gestor de bases: lista y copia negadas" ;;
  *) echo "::error::/web/database/backup devuelve $tipo"; exit 1 ;;
esac
docker rm -f "$red-web" >/dev/null

echo "== 5. copia cifrada, poda y restauración"
docker volume create "$red-copias" >/dev/null
docker volume create "$red-datos2" >/dev/null
docker volume create "$red-claves" >/dev/null
claves=(-v "$red-claves:/claves")
# Los volúmenes nuevos nacen de root: se preparan como root y se dejan al usuario odoo (100:101).
odoo_run --network none --user 0 "${claves[@]}" -v "$red-copias:/copias" --entrypoint "" "$IMAGEN" sh -c \
  'age-keygen -o /claves/buena 2>/dev/null && age-keygen -o /claves/otra 2>/dev/null &&
   chown -R 100:101 /claves /copias && chmod 600 /claves/*'
publica=$(odoo_run "${claves[@]}" --entrypoint "" "$IMAGEN" age-keygen -y /claves/buena)
copia=("${opciones[@]}" -v "$red-copias:/copias" -e COPIA_RECIPIENT="$publica" -e COPIA_DESTINO=/copias -e COPIA_GUARDA=2)
for _ in 1 2 3; do odoo_run "${copia[@]}" "$IMAGEN" mycelium-copia; sleep 1; done
mapfile -t copias < <(odoo_run -v "$red-copias:/copias" --entrypoint "" "$IMAGEN" ls /copias)
echo "copias: ${copias[*]}"
[ "${#copias[@]}" -eq 2 ] || { echo "::error::la poda dejó ${#copias[@]} copias, no 2"; exit 1; }
ultima=${copias[-1]}
case "$ultima" in mycelium_odoo-*Z.tar.age) ;; *) echo "::error::nombre inesperado: $ultima"; exit 1 ;; esac

restaura=(--network "$red" -v "$conf:/etc/odoo/odoo.conf:ro" -v "$red-datos2:/var/lib/odoo"
  -v "$red-copias:/copias:ro" "${claves[@]}" -e PGHOST="$red-db" -e PGUSER=odoo -e PGPASSWORD=prueba
  -e PGDATABASE=restaurada -e ODOO_MODULOS_INICIALES="$APPS" --entrypoint "")
docker exec "$red-db" createdb -U odoo restaurada
# Tiene que fallar por la clave, no por otra cosa: se exige el error de age.
if salida=$(odoo_run "${restaura[@]}" "$IMAGEN" mycelium-restaura "/copias/$ultima" /claves/otra 2>&1); then
  echo "::error::otra clave descifró la copia"; exit 1
fi
grep -q 'no identity matched' <<< "$salida" || { echo "::error::falló por otro motivo: $salida"; exit 1; }
echo "otra clave: no descifra (no identity matched)"
odoo_run "${restaura[@]}" "$IMAGEN" mycelium-restaura "/copias/$ultima" /claves/buena
contar() { docker exec "$red-db" psql -U odoo -d "$1" -tAX -c "select count(*) from res_partner"; }
[ "$(contar mycelium_odoo)" = "$(contar restaurada)" ] || { echo "::error::contactos distintos tras restaurar"; exit 1; }
ficheros() { odoo_run -v "$1:/d" --entrypoint "" "$IMAGEN" sh -c "find /d/filestore/$2 -type f | wc -l"; }
[ "$(ficheros "$red-datos" mycelium_odoo)" = "$(ficheros "$red-datos2" restaurada)" ] \
  || { echo "::error::adjuntos distintos tras restaurar"; exit 1; }
if odoo_run "${restaura[@]}" "$IMAGEN" mycelium-restaura "/copias/$ultima" /claves/buena 2>/dev/null; then
  echo "::error::restauró encima de una base con Odoo"; exit 1
fi
echo "restaurar encima: se niega"
odoo_run "${restaura[@]}" "$IMAGEN" mycelium-arranque | grep -q 'listo' \
  || { echo "::error::el arranque tras restaurar no terminó"; exit 1; }
echo "arranque tras restaurar: módulos actualizados"
echo "== prueba superada"
