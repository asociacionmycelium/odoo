# Contraseña del administrador, para `odoo shell`. La llama mycelium-arranque solo al crear la
# base: Odoo la crea con el usuario `admin` y la contraseña `admin`, y así no puede quedar.
# La contraseña llega en ODOO_ADMIN_PASSWORD; después se cambia desde el panel, junto con la
# verificación en dos pasos. `env` lo pone `odoo shell`.
import os
import sys

clave = os.environ.get("ODOO_ADMIN_PASSWORD", "")
if len(clave) < 16 or clave == "admin":
    print("admin: ODOO_ADMIN_PASSWORD falta o es corta (mínimo 16)", file=sys.stderr)
    sys.exit(1)

env.ref("base.user_admin").password = clave  # noqa: F821
env.cr.commit()  # noqa: F821
print("admin: contraseña puesta")
