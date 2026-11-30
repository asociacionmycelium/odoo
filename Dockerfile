# syntax=docker/dockerfile:1.17@sha256:38387523653efa0039f8e1c89bb74a30504e76ee9f565e25c9a09841f9427b05
#
# Odoo Community 19.0 de la Asociación Mycelium: la imagen oficial y los módulos OCA de
# modulos.txt, cada repositorio fijado por commit. Ver README.md.

# --- Módulos OCA ---------------------------------------------------------------------------
# ADD de git fija el contenido por commit (integridad de git), sin descargar tarballs.
# La misma imagen en los dos FROM: Dependabot solo la sube si está escrita en el FROM.
FROM odoo:19.0@sha256:c30b26d599d06c2fe9ce5c215725f034ad7636326b4f9ce2469eabb5e59ea1a3 AS oca
USER root
ADD --keep-git-dir=false https://github.com/OCA/project.git#d54696c3d6179efcce4a9c8394be2314c0dde312 /oca/project
ADD --keep-git-dir=false https://github.com/OCA/web.git#1992ed8833d18cbccfdcd8ad8eb6f18d1e9ed0f7 /oca/web
ADD --keep-git-dir=false https://github.com/OCA/vertical-association.git#a36cce3cf827d3e2e92e75df7e82a41de3544ae0 /oca/vertical-association
ADD --keep-git-dir=false https://github.com/OCA/l10n-spain.git#77fcc0634fbb28f4cc7c6079ae9c2f9cf1a85202 /oca/l10n-spain
ADD --keep-git-dir=false https://github.com/OCA/account-reconcile.git#fa7be059a06dc87a2df84926b40183a77e409ece /oca/account-reconcile
ADD --keep-git-dir=false https://github.com/OCA/bank-statement-import.git#813d49470afcd0422672d9a818ef73e3ae232dfc /oca/bank-statement-import
ADD --keep-git-dir=false https://github.com/OCA/account-financial-reporting.git#cb29a0138464ee2d0fb5cce410059b72b94a9e7d /oca/account-financial-reporting
ADD --keep-git-dir=false https://github.com/OCA/account-financial-tools.git#0572ec7ee2427a5bff90ffe82e7f526d6d5c7283 /oca/account-financial-tools
ADD --keep-git-dir=false https://github.com/OCA/mis-builder.git#e8e7e927c2c5553cf10a60129293cc6b9a7c5fc8 /oca/mis-builder
ADD --keep-git-dir=false https://github.com/OCA/reporting-engine.git#e6a79d3e5821b5b6463427ffb26df0f64b3bb95c /oca/reporting-engine
ADD --keep-git-dir=false https://github.com/OCA/server-ux.git#0e1041b9820b85ddf10db9aec063e05470251607 /oca/server-ux
COPY modulos.txt /oca/modulos.txt
# Solo los módulos de la lista: un repo OCA trae decenas, y lo que no se usa no entra.
RUN set -eu; mkdir /addons; \
    grep -Ev '^[[:space:]]*(#|$)' /oca/modulos.txt | while read -r repo modulo; do \
      test -f "/oca/$repo/$modulo/__manifest__.py" || { echo "falta $repo/$modulo" >&2; exit 1; }; \
      cp -a "/oca/$repo/$modulo" /addons/; \
    done

# --- Imagen final --------------------------------------------------------------------------
FROM odoo:19.0@sha256:c30b26d599d06c2fe9ce5c215725f034ad7636326b4f9ce2469eabb5e59ea1a3
USER root
# chardet y unidecode: dependencias Python de los módulos OCA (external_dependencies).
# age y rclone: la copia cifrada de la base y de los adjuntos.
RUN apt-get update \
    && apt-get install -y --no-install-recommends python3-chardet python3-unidecode age rclone \
    && rm -rf /var/lib/apt/lists/*
COPY --from=oca /addons /mnt/extra-addons
COPY --chmod=0755 scripts/arranque.sh /usr/local/bin/mycelium-arranque
COPY --chmod=0755 scripts/copia.sh /usr/local/bin/mycelium-copia
COPY --chmod=0755 scripts/restaura.sh /usr/local/bin/mycelium-restaura
# 0755 y no 0644: --chmod se aplica también al directorio que crea, y sin x no se atraviesa.
COPY --chmod=0755 scripts/empresa.py scripts/admin.py /usr/local/lib/mycelium/
# La revisión de esta imagen: mycelium-arranque actualiza los módulos cuando cambia.
ARG REVISION=local
RUN echo "$REVISION" > /etc/odoo/mycelium-revision
USER odoo
