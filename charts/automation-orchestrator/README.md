# Automation Orchestrator Helm Chart

Installs the Automation Orchestrator Kubernetes operator (`AutomationOrchestrator`, `aap.ansible.com/v1alpha1`) wired to community multi-arch (`amd64` + `arm64`) component images via `RELATED_IMAGE_*` environment variables.

## PostgreSQL: External by Default, Opt-In Bundled Dev Postgres

By default (`postgres.enabled: false`), this chart installs **the operator only** and expects an external, TLS-enabled PostgreSQL 15+ instance with:

- Databases for backend (`orchestrator`) and Temporal (`temporal` + `temporal_visibility`), plus optionally `execution_plane`
- Two Kubernetes Secrets in the workload namespace (`backend-db-secret` and `temporal-db-secret`), each containing keys `database`, `username`, and `password`

All internal secrets (CA, mTLS certificates, JWT keys, encryption key, cache password, initial admin password) are generated automatically by the operator.

For dev / quick-start clusters, you have two ways to provision an in-cluster PostgreSQL matching the operator's contract:

1. **Opt-in via Helm (`postgres.enabled: true`):** deploys a PostgreSQL 15 `StatefulSet`, headless `Service`, init `ConfigMap` (`temporal`, `temporal_visibility`, `execution_plane`), and DB `Secret`s into `postgres.namespace` (defaults to the release namespace).
2. **Standalone manifest:** apply `images/automation-orchestrator-operator/deploy/postgres-dev.yaml` directly into your workload namespace.

## Quick Start

### 1. Apply the CRD

Apply the CRD with server-side apply (the CRD exceeds the 256 KiB client-side annotation limit):

```bash
kubectl apply --server-side -f images/automation-orchestrator-operator/crds/
```

### 2. Install the operator chart

**Default (external PostgreSQL):**

```bash
helm upgrade --install ao charts/automation-orchestrator \
  --namespace ansible-operators --create-namespace
```

**Or with opt-in bundled dev PostgreSQL in workload namespace `ansible`:**

```bash
kubectl create namespace ansible --dry-run=client -o yaml | kubectl apply -f -
helm upgrade --install ao charts/automation-orchestrator \
  --namespace ansible-operators --create-namespace \
  --set postgres.enabled=true \
  --set postgres.namespace=ansible
```

*(If you did not enable `postgres.enabled=true`, you can alternatively deploy the standalone dev Postgres example: `kubectl apply -f images/automation-orchestrator-operator/deploy/postgres-dev.yaml`.)*

### 3. Apply the sample CR

Apply the sample `AutomationOrchestrator` CR (pre-wired to `namespace: ansible` and `ao-pg.ansible.svc.cluster.local` + `backend-db-secret` + `temporal-db-secret`):

```bash
kubectl apply -f images/automation-orchestrator-operator/deploy/ao-sample.yaml
```

### 4. Watch reconciliation and get the initial password

```bash
kubectl get automationorchestrator -n ansible
kubectl get secret ao-initial-admin-password -n ansible -o jsonpath='{.data.password}' | base64 -d; echo
```

## Operator Logging

The operator binary defaults to controller-runtime zap development mode (per-resource `DEBUG` logs on every reconcile). This chart defaults to `--zap-devel=false --zap-log-level=info --zap-encoder=console` via `logging.{devel,level,encoder}` in `values.yaml`. To temporarily re-enable debug logs:

```bash
helm upgrade ao charts/automation-orchestrator -n ansible-operators --reuse-values --set logging.level=debug
```

## Plain Kubernetes Ingress / Gateway API Note

On clusters without OpenShift `Route` support:

- Set `spec.ingress.type: Ingress` (creates a Kubernetes `Ingress` and opens the UI `NetworkPolicy` to ingress traffic), **or**
- Set `spec.ingress.type: None` **and `spec.ingress.host: <external-hostname>`** and attach your own Gateway API `HTTPRoute` / `Ingress` together with a supplemental `NetworkPolicy` allowing your gateway controller namespace to reach `ao-ui` on TCP `8080`. Setting `spec.ingress.host` is required even when `type: None` so the operator wires `APP_SERVER_PUBLIC_URL` and `EP_AO_JWT_ISSUER` (needed for Execution Plane service-to-service JWT authentication and OAuth callbacks).

## Optional: Enabling Execution Plane

The operator supports an opt-in Execution Plane deployment via the `{cr-name}-admin-settings` ConfigMap:

1. Ensure the `execution_plane` database exists (created automatically by both `postgres.enabled=true` and `deploy/postgres-dev.yaml`) and create Secret `{cr-name}-execution-plane-database` (`database`, `username`, `password`) — or pass `--set postgres.executionPlane.enabled=true` when using the bundled chart PostgreSQL.
2. Create ConfigMap `{cr-name}-admin-settings` with `ENABLE_EXECUTION_PLANE: "true"`.
