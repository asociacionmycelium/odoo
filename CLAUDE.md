# CLAUDE.md

Imagen de Odoo Community 19.0 de la Asociación Mycelium. Repositorio **público**. Lee `README.md`.

## Reglas
- Odoo no se modifica: lo propio son módulos (en repositorios aparte) o `scripts/`.
- Todo fijado: la imagen base por digest y cada repositorio OCA por commit completo.
- `scripts/prueba.sh` en verde antes de cada push que cambie la imagen.
- Textos en español. Nada de detalles de la infraestructura donde corre (direcciones, nombres de
  máquinas, dominios internos): este repositorio solo describe la imagen.

## Antes de cada push (obligatorio)
Hasta la inscripción no se publican datos de socios: ni nombres, ni nombres unidos a cargos, ni
correos personales, ni domicilios.
1. Invoca el subagente `revisor-publicacion` con el rango que se va a subir
   (`git log origin/main..HEAD`; en el primer push, todo el árbol). Si devuelve BLOQUEAR, corrige.
2. El hook `pre-push` (`scripts/guardia.sh`) se ejecuta solo (`git config core.hooksPath
   .githooks` una vez por clon). No lo saltes con `--no-verify`.
3. Commits firmados (SSH) y con el correo noreply de GitHub.
