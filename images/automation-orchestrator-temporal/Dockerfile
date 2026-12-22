###
### automation-orchestrator-temporal
###
### Built from public upstream Temporal Go modules (MIT):
###   - github.com/temporalio/temporal (temporal-server, temporal-sql-tool, schema)
###   - github.com/temporalio/cli      (temporal CLI)
### Packaged on Rocky Linux 9 minimal with envsubst, server-config.yaml, and
### entrypoint/namespace-registration scripts matching the Automation Orchestrator
### operator's runtime contract.
###

ARG GO_IMAGE=docker.io/library/golang:1.25
ARG RUNTIME_IMAGE=docker.io/rockylinux/rockylinux:9-minimal

FROM --platform=$BUILDPLATFORM ${GO_IMAGE} AS server-builder

ARG TARGETARCH

WORKDIR /workspace
COPY src/temporal-server/ ./

RUN CGO_ENABLED=0 GOOS=linux GOARCH=${TARGETARCH} go build -trimpath -ldflags="-s -w" -tags osusergo -o /out/temporal-server ./cmd/server \
    && CGO_ENABLED=0 GOOS=linux GOARCH=${TARGETARCH} go build -trimpath -ldflags="-s -w" -o /out/temporal-sql-tool ./cmd/tools/sql \
    && cp -r /workspace/schema /out/schema \
    && cp /workspace/LICENSE /out/LICENSE-temporal-server

FROM --platform=$BUILDPLATFORM ${GO_IMAGE} AS cli-builder

ARG TARGETARCH

WORKDIR /cli-build
COPY src/temporal-cli/ ./

RUN CGO_ENABLED=0 GOOS=linux GOARCH=${TARGETARCH} go build -trimpath -ldflags="-s -w" -o /out/temporal ./cmd/temporal \
    && cp /cli-build/LICENSE /out/LICENSE-temporal-cli

FROM ${RUNTIME_IMAGE}

USER 0

RUN microdnf install --setopt=install_weak_deps=0 --nodocs -y \
        gettext \
        ca-certificates \
        tzdata \
    && microdnf update --nodocs -y \
    && microdnf clean all \
    && ln -sf /usr/bin/envsubst /usr/local/bin/envsubst

RUN mkdir -p /etc/temporal/config /licenses \
    && chgrp -R 0 /etc/temporal \
    && chmod -R g=u /etc/temporal

COPY --from=server-builder /out/LICENSE-temporal-server /licenses/LICENSE-temporal-server
COPY --from=cli-builder /out/LICENSE-temporal-cli /licenses/LICENSE-temporal-cli

COPY --from=server-builder --chown=1000:0 /out/temporal-server /usr/local/bin/temporal-server
COPY --from=server-builder --chown=1000:0 /out/temporal-sql-tool /usr/local/bin/temporal-sql-tool
COPY --from=cli-builder --chown=1000:0 /out/temporal /usr/local/bin/temporal
COPY --from=server-builder --chown=1000:0 /out/schema /etc/temporal/schema

COPY --chown=1000:0 config/server-config.yaml /etc/temporal/config/server-config.yaml
COPY --chown=1000:0 scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY --chown=1000:0 scripts/register-namespace.sh /usr/local/bin/register-namespace.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/register-namespace.sh

USER 1000

EXPOSE 7233

# USER env is required by Go's os/user.Current() when compiled with CGO_ENABLED=0
ENV USER="temporal"

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD []
