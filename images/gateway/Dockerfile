ARG PYTHON=python3.12
ARG BASE_IMAGE=docker.io/rockylinux/rockylinux:9

# =============================================================================
# UI Builder stage: build Platform UI (Vite SPA) from SRPM source
# =============================================================================
FROM ${BASE_IMAGE} AS ui-builder

# Use the distro-provided npm to bootstrap Node 20 LTS (required for Vite build)
RUN dnf install -y nodejs && npm install -g n && n 20

ARG AP_NAME="Automation Platform"

# Copy platform UI source (placed in build context by build.sh)
COPY aap-ui/ /tmp/aap-ui/
# `npm install` (not `npm ci`): the vendor's Cachi2-wired lockfile was stripped
# in build.sh so deps resolve from the public npm registry (.npmrc guards kept).
RUN cd /tmp/aap-ui && npm install
RUN cd /tmp/aap-ui/platform && APPLICATION_NAME="${AP_NAME}" NODE_OPTIONS=--max-old-space-size=8192 npx vite build

# Debrand the built platform UI bundle: collapse "<Vendor> <Brand> Automation Platform"
# -> "${AP_NAME}" across the compiled JS/CSS and the i18next locale JSON
# (locales/<lang>/translation.json). Operating on the built output catches product-name
# strings from platform components, the embedded AWX/EDA/Hub UIs (e.g. the HashiCorp
# Vault OIDC config panel), and any pulled in from bundled dependencies, in one
# structural pass. The mark is never written here.
RUN AP_NAME="${AP_NAME}" node -e '\
const fs = require("fs"), path = require("path"); \
const apName = process.env.AP_NAME; \
const rx = /(?:[A-Z][a-z]+ )+Automation Platform/g; \
const exts = new Set([".js", ".css", ".json", ".map"]); \
function walk(dir) { \
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) { \
    const fp = path.join(dir, ent.name); \
    if (ent.isDirectory()) walk(fp); \
    else if (exts.has(path.extname(ent.name))) { \
      const src = fs.readFileSync(fp, "utf8"); \
      const out = src.replace(rx, () => apName); \
      if (out !== src) fs.writeFileSync(fp, out, "utf8"); \
    } \
  } \
} \
walk("/tmp/aap-ui/platform/dist");'

# =============================================================================
# Python Builder stage: install Python deps into a venv
# =============================================================================
FROM ${BASE_IMAGE} AS builder
ARG PYTHON=python3.12

ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en

RUN dnf install -y epel-release && \
    dnf config-manager --set-enabled crb && \
    dnf install -y \
    git \
    gcc \
    ${PYTHON}-devel \
    ${PYTHON} \
    ${PYTHON}-pip \
    libpq \
    libpq-devel \
    libtool-ltdl-devel \
    openldap-devel \
    xmlsec1-devel && \
    dnf clean all

RUN mkdir -p /opt/aap_gateway && chgrp -R 0 /opt/aap_gateway && chmod -R g=u /opt/aap_gateway

RUN /usr/bin/${PYTHON} -m venv /opt/aap_gateway/venv
RUN echo "/opt/aap_gateway/aap_gateway" > /opt/aap_gateway/venv/lib/${PYTHON}/site-packages/project.pth

# Upper bound <81 keeps pkg_resources (removed in 81; gateway transitive deps
# still rely on it) — a FUNCTIONAL bound, not a CVE floor.
RUN /opt/aap_gateway/venv/bin/pip install --upgrade 'setuptools<81'

COPY requirements/requirements.txt /tmp/requirements.txt
COPY requirements/requirements_git.txt /tmp/requirements_git.txt
RUN /opt/aap_gateway/venv/bin/pip --no-cache-dir install -r /tmp/requirements.txt
RUN /opt/aap_gateway/venv/bin/pip --no-cache-dir install -r /tmp/requirements_git.txt
RUN /opt/aap_gateway/venv/bin/pip --no-cache-dir install colorama logutils

# CVE bumps — residual critical/high from `docker scout` on the clean
# 2.6.20261116 build (reset 2026-11; the SRPM already carries sqlparse 0.6.0,
# urllib3 2.8.0, requests 2.32.3, setuptools 78.1.1 — so last wave's sqlparse sed
# is now baseline and dropped).
#   django   5.2.9  -> 5.2.17 (5H: CVE-2026-3902/-33034/-1287/-1207/-33033 + more;
#            5.2.17 = AWX 4.7.20 SRPM baseline, kept in parity)
#   cryptography 48.0.0 -> 50.0.1 (3H: GHSA-537c OOB, CVE-2026-69249 DoS, -69247
#     timing). Gateway's dep set does NOT cap cryptography <47 (unlike awx/eda's
#     pyopenssl 26.0.0), so the full fix line resolves.
#   protobuf 5.29.5 -> 5.29.6 (1H CVE-2026-0994 uncontrolled recursion). This is a
#     PATCH within 5.29.x (not the 6.x major), so no gRPC/wire-compat risk — safe
#     to take (unlike the deferred lxml 6.x major).
#   certifi  2026.7.22 -> 2026.10.19 (1C GHSA-6q48-6c7w-9gw2 cert validation).
#     Gateway ships a REAL bundled pip certifi (not the system-certifi shim), so
#     the advisory applies — same as EDA.
#
# NOT bumped (documented):
#   lxml 5.3.0 -> 6.x (major, SAML/XML XXE regression risk). Deferred.
#   setuptools/wheel/jaraco-context = RPM/bootstrap/build-tooling shadows (the
#   aap_gateway venv ships fixed setuptools<81 etc). social-auth-app-django
#   CVE-2025-61783 stays BLOCKED — DAB hard-pins ==5.4.1; a >= here silently
#   resolves back to 5.4.1.
RUN /opt/aap_gateway/venv/bin/pip install --no-cache-dir --upgrade \
    "django>=5.2.17,<6.0" \
    "cryptography>=50.0.1,<51" \
    "protobuf>=5.29.6,<6.0" \
    "certifi>=2026.10.19"

# Install the gateway package itself
ARG VERSION
ARG SETUPTOOLS_SCM_PRETEND_VERSION
COPY . /tmp/gateway-src
RUN cd /tmp/gateway-src && /opt/aap_gateway/venv/bin/pip --no-cache-dir install .

# =============================================================================
# Runtime stage
# =============================================================================
FROM ${BASE_IMAGE}
ARG PYTHON=python3.12

# Full `dnf -y update` (not just --security): Rocky's security errata metadata is
# incomplete, so --security left curl-minimal/libcurl-minimal/expat/vim-minimal at
# vulnerable base versions (CVE scan flagged ~48 High). A full update pulls the
# patched -44.el9_9.1 rpms.
RUN dnf -y update && \
    dnf install -y epel-release && \
    dnf module install -y nginx:1.26/common && \
    dnf install -y \
    glibc-langpack-en \
    less \
    libpq \
    ${PYTHON} \
    ${PYTHON}-pip \
    supervisor \
    xmlsec1-openssl && \
    dnf clean all

COPY --from=builder /opt/aap_gateway /opt/aap_gateway
COPY tools/scripts/launch-gateway /usr/bin/launch-gateway
COPY tools/scripts/aap-gateway-manage /usr/bin/aap-gateway-manage
COPY tools/configs/nginx.conf /etc/ansible-automation-platform/gateway/nginx.conf
COPY tools/configs/nginx-gateway.conf /etc/ansible-automation-platform/gateway/nginx-gateway.conf
COPY tools/configs/uwsgi.ini /etc/ansible-automation-platform/gateway/uwsgi.ini
COPY tools/configs/supervisord.conf /etc/supervisord.conf
COPY tools/scripts/envoy-path-rewrite.lua /etc/ansible-automation-platform/gateway/envoy-path-rewrite.lua

RUN for dir in \
      /etc/nginx \
      /opt/aap_gateway \
      /opt/aap_gateway/src \
      /opt/aap_gateway/static \
      /var/log/supervisor \
      /var/run/supervisor \
      /var/run/uwsgi \
      /var/run/nginx \
      /var/log/nginx \
      /var/log/ansible-automation-platform/gateway \
      /var/cache/ansible-automation-platform/gateway \
      /var/run/django_metrics ; \
    do mkdir -m 0775 -p "$dir" ; chmod g+rwx "$dir" ; chgrp root "$dir" ; done && \
    for file in \
      /etc/nginx/gateway.crt \
      /etc/nginx/gateway.key ; \
    do touch "$file" ; chmod g+rw "$file" ; chgrp root "$file" ; done && \
    ln -s /usr/bin/aap-gateway-manage /usr/bin/gateway-manage && \
    chmod +x /usr/bin/launch-gateway /usr/bin/aap-gateway-manage

RUN chown -R 1000 /opt/aap_gateway/static
RUN chown -R 1000 /var/cache/ansible-automation-platform/gateway

# Required for xds protobuf definitions compatibility with protobuf 3.21+
ENV PROTOCOL_BUFFERS_PYTHON_IMPLEMENTATION=python

COPY aap_gateway_api /opt/aap_gateway/src/aap_gateway_api/

# VERSION file: read by aap_gateway_api.version at runtime
COPY VERSION /opt/aap_gateway/src/VERSION

ENV PATH=/opt/aap_gateway/venv/bin:$PATH
ENV PYTHONPATH=/opt/aap_gateway/src
ENV DJANGO_SETTINGS_MODULE=aap_gateway_api.settings

# Pull in the platform-ui built from SRPM source (Apache-2.0)
COPY --from=ui-builder /tmp/aap-ui/platform/dist /opt/aap_gateway/platform_ui

USER 1000
EXPOSE 8000
EXPOSE 50051

WORKDIR /opt
CMD ["/usr/bin/launch-gateway"]
