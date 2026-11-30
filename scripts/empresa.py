# Configuración de la empresa, para `odoo shell`. La llama mycelium-arranque al crear la base y
# en cada imagen nueva; si ya está como debe, no toca nada.
#
# Odoo crea la empresa en EE. UU., en USD y con el plan genérico. Aquí queda en España con el plan
# contable de ODOO_PLAN_CONTABLE (es_assec: entidades sin fines lucrativos, D25). La primera vez,
# el administrador queda además en español y con la hora de Madrid.
#
# Odoo solo cambia de plan si no hay contabilidad. Si hace falta cambiarlo y ya hay asientos,
# para con error y no toca nada. `env` lo pone `odoo shell`.
import os
import sys

plan = os.environ.get("ODOO_PLAN_CONTABLE", "es_assec")
empresa = env.company  # noqa: F821
espana = env.ref("base.es")  # noqa: F821

if empresa.partner_id.country_id == espana and empresa.chart_template == plan:
    print(f"empresa: ya está ({espana.code} {empresa.currency_id.name} {plan})")
    sys.exit(0)

if empresa.root_id._existing_accounting():
    print(
        f"empresa: hay asientos y el plan es {empresa.chart_template}, no {plan}: no se toca",
        file=sys.stderr,
    )
    sys.exit(1)

empresa.partner_id.country_id = espana
env["account.chart.template"].try_loading(plan, company=empresa)  # noqa: F821
env.ref("base.user_admin").write({"lang": "es_ES", "tz": "Europe/Madrid"})  # noqa: F821
env.cr.commit()  # noqa: F821
print(f"empresa: {espana.code} {empresa.currency_id.name} {empresa.chart_template}")
