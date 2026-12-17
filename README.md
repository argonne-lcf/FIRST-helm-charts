# Inference API Deployment

This repository holds a [Helm Chart](https://helm.sh/) for the ALCF Inference
Service API, targeting FIRST v2. It deploys the gateway, controller-manager,
migrations, and optional supporting services.

Set your environment variables:

```bash
NAMESPACE=first-v2
RELEASE=first-v2
VALUES_FILE=values.yaml
ROBOT_ACCOUNT_USERNAME=<YOUR-ROBOT-ACCOUNT-USERNAME>
REGISTRY=<YOUR-OCI-REGISTRY>
PROJECT=<YOUR-CHART-PROJECT>
```

`VALUES_FILE` points to `values.yaml` for local rendering. Set it to a protected
environment-specific file before installing. `REGISTRY` and `PROJECT` select the
OCI destination used when publishing the chart.

## Structure of this repository

- `Chart.yaml`: Chart metadata, including the chart version and FIRST app
  version.
- `values.yaml`: Default deployment settings. These defaults use external
  PostgreSQL and Redis instances and reference externally managed Secrets.
- `values.schema.json`: Validation rules applied by Helm to supplied values.
- `templates/`: Kubernetes resources and the post-install `NOTES.txt` message.
- `README.md`: Installation, release, and FIRST operational guidance.

The default gateway has 4 replicas. The controller-manager is a private
single-replica service. Database migrations run as Kubernetes Jobs. PostgreSQL
18 and Redis 8 can optionally be deployed as StatefulSets for development.

## Development Requirements

Use Helm 3.14 or later. Rendering and packaging only require the `helm` CLI.
Deploying also requires `kubectl`, a `KUBECONFIG` with access to the target
namespace, and permission to create the chart's resources. Publishing requires
access to an OCI registry.

The default FIRST image is `ghcr.io/argonne-lcf/first_gateway:10bfee0`. Set
`image.tag` to the FIRST commit you are deploying. Configure
`imagePullSecrets` if the package is private or use an approved mirror.

## Common tasks

### Rendering the chart with custom values

```bash
helm template "$RELEASE" . \
  --namespace "$NAMESPACE" \
  --values "$VALUES_FILE"
```

Run strict linting before packaging or installation:

```bash
helm lint --strict .
```

Helm validates `values.yaml` and any overrides against `values.schema.json`.
These checks catch configuration errors, but they do not validate credentials,
connectivity, or the FIRST resource catalog.

### Cutting a chart release

Update `Chart.yaml` with a semantic chart version and the intended FIRST
`appVersion`, then package and inspect the chart:

```bash
helm package .
tar tvfz alcf-inference-api-<chart-version>.tgz
```

Local `.env*` files and packaged `.tgz` artifacts are excluded by `.helmignore`.

### Publishing a chart release

Log in to the configured OCI registry and push the packaged chart:

```bash
helm registry login -u "$ROBOT_ACCOUNT_USERNAME" "$REGISTRY"
helm push ./alcf-inference-api-<chart-version>.tgz \
  "oci://$REGISTRY/$PROJECT"
```

Use the registry organization's required project and credential conventions.
The image registry used by the deployed Pods is configured separately in
`values.yaml`.

### Applying the chart to a cluster

After completing the configuration below, install or upgrade with Helm:

```bash
helm upgrade --install "$RELEASE" . \
  --namespace "$NAMESPACE" \
  --create-namespace \
  --values "$VALUES_FILE"
```

Use Helm for subsequent upgrades so `.Release.Revision` advances and creates a
new migration Job. Applying rendered YAML directly is not a supported upgrade
path because it would keep the migration Job's revision fixed.

Helm displays the rendered `templates/NOTES.txt` after installation. Retrieve
it again with:

```bash
helm get notes "$RELEASE" --namespace "$NAMESPACE"
```

## Deployment configuration

### Application settings

Replace every `REPLACE_ME` in `values.yaml` and review the authorization
configuration for your environment. Keep credentials in Kubernetes Secrets or
a protected override file, not in version control.

For example, an `environment-values.yaml` might contain:

```yaml
config:
  FIRST_GLOBUS__POLICIES: '["your-policy-uuid"]'
  FIRST_GLOBUS__ADMIN_GROUP: your-admin-group-uuid
  FIRST_GLOBUS__AUTHORIZED_IDP_DOMAINS: '["idp.example.org"]'
  FIRST_GLOBUS__AUTHORIZED_GROUPS_PER_IDP: >-
    {"idp.example.org":["authorized-group-uuid"]}
```

Nested FIRST settings use the `FIRST_` prefix and `__` delimiter. List and map
values are JSON strings. Data staging is disabled until its collection ID and
client credentials are configured. Set `VALUES_FILE` to this file when using it
for installation.

### Required Secrets

The defaults reference externally managed Secrets. Create them with a secret
manager or from protected `.env` files using
`kubectl create secret generic --from-env-file`.

| Default Secret | Consumer | Required content |
| --- | --- | --- |
| `first-gateway-secret` | Gateway | `FIRST_GLOBUS__APP_ID` and `FIRST_GLOBUS__APP_SECRET`. Add data-staging credentials and required `FIRST_UPSTREAM_KEY_*` values as needed |
| `first-controller-secret` | Controller | Resource-server credentials, plus the Compute, Keycloak, Slack, and upstream credentials required by the catalog |
| `first-database-secret` | Gateway, controller, migration | `FIRST_DB_URL`, such as `postgresql+psycopg://user:password@postgres.example.org:5432/first_gateway` |
| `first-redis-secret` | Gateway and controller | `FIRST_REDIS_URL`, such as `redis://redis.example.org:6379/1` |
| `first-router-pki` | Gateway | `pilot_ca.crt`, `pilot_client.crt`, and `pilot_client.key` for the router identity |
| `first-control-pki` | Controller | The same three keys for the distinct controller identity |

Keep the identities separate. Never place
`FIRST_GLOBUS__COMPUTE_CLIENT_SECRET` or `FIRST_KEYCLOAK_CLIENTS` in the
internet-facing gateway. FIRST refuses to start with those credentials.

Each optional `pki.upstream` entry mounts a Secret at
`/run/secrets/upstream/<name>/`. It must contain `ca.crt`, `client.crt`, and
`client.key`, matching the corresponding `StaticDeployment.mtls` paths. Restart
the gateway and controller after certificate rotation.

Secret-backed environment variables are loaded when Pods start. Secret values
are deliberately excluded from config checksum annotations. After changing
application, database, or Redis credentials or connection URLs, coordinate the
change with the backing service, run any required migrations, and restart both
application Deployments. This applies to external Secrets and values that
generate or change chart-managed Secrets.

```bash
kubectl -n "$NAMESPACE" rollout restart deployment \
  -l app.kubernetes.io/instance="$RELEASE",app.kubernetes.io/component=gateway
kubectl -n "$NAMESPACE" rollout restart deployment \
  -l app.kubernetes.io/instance="$RELEASE",app.kubernetes.io/component=controller-manager
```

The prompt-record PVC defaults to 50 Gi and `ReadWriteMany`. Set
`promptRecords.storageClass` if the cluster default does not provide suitable
shared storage.

### Optional bundled development services

For a disposable development installation, enable PostgreSQL and Redis and
clear the application Secret references. In that mode, `secretEnv` supplies
chart-generated development credentials:

```yaml
gateway:
  enabled: true
  existingSecret: ""
  replicaCount: 2
  secretEnv:
    FIRST_GLOBUS__APP_ID: development-client-id
    FIRST_GLOBUS__APP_SECRET: development-client-secret
controller:
  existingSecret: ""
  secretEnv:
    FIRST_GLOBUS__APP_ID: development-client-id
    FIRST_GLOBUS__APP_SECRET: development-client-secret
    FIRST_KEYCLOAK_CLIENTS: "{}"
database:
  existingSecret: ""
  password: development-only-password
postgres:
  enabled: true
redis:
  enabled: true
  existingSecret: ""
promptRecords:
  size: 20Gi
  storageClass: ""
```

Include the environment configuration from the previous section in the same
protected file. Do not use chart-generated Secrets or the development database
password in a shared installation.

The default PKI Secret names match FIRST development certificate roles. After
running `make pki` in the FIRST checkout, create the router and control Secrets
from `pki/ca.crt` and the `first-router` and `first-control` certificate pairs.

### Optional Open WebUI

The upstream Open WebUI workload is available as an opt-in component. It is
disabled by default because OAuth clients, external URLs, and UI credentials
are environment-specific. Enabling it builds the required startup checks into
Helm rather than relying on application startup failures.

A complete starting example, with deployment-specific identifiers replaced, is:

```yaml
globus:
  authorized:
    idpDomains: [idp.example.org]
    groupsPerIDP:
      # Comma-separated group UUID strings, not JSON arrays.
      idp.example.org: group-uuid-1,group-uuid-2
  client:
    id: your-open-webui-client-id
    # Scope requested during login and selected from the returned other_tokens.
    scope: https://inference.example.org/scope
    # Optional override. Request-derived callback URLs are used when omitted.
    redirectUri: https://chat.example.org/oauth/globus/callback
open-webui:
  enabled: true
  url: https://chat.example.org
```

Create these Secrets before enabling the UI:

- `globus-secrets`, containing `GLOBUS_CLIENT_SECRET` for the confidential OAuth
  client.
- `open-webui-secrets`, containing a stable `WEBUI_SECRET_KEY`. This key is used
  for session and application-secret encryption. Do not rely on rotating the
  key generated by the container entrypoint.

After changing Globus or UI Secret contents, restart the UI Deployment. This
includes chart-generated Secrets and external pre-created Secrets, whose
contents do not automatically replace Pods.

```bash
kubectl -n "$NAMESPACE" rollout restart deployment \
  -l app.kubernetes.io/instance="$RELEASE",app.kubernetes.io/component=open-webui
```

The `globus` settings and OAuth client Secret are consumed only by Open WebUI.
They are never injected into the gateway or controller-manager.

The chart derives both V2 API endpoints from the internal gateway Service:

- `/resource_server/whoami`, used during Globus login and token validation.
- `/resource_server/list-endpoints`, used to filter per-user model visibility.

The UI Service listens on port 80 and targets the image's actual port 8080. Its
Pods mount a default 10 Gi `ReadWriteOnce` claim at `/app/backend/data` and add
`/health` startup, readiness, and liveness probes. Configure
`open-webui.persistence.storageClass` as needed or use
`open-webui.persistence.existingClaim`. Setting `persistence.enabled: false`
uses `emptyDir` instead.

Open WebUI supports the same workload and Service annotations, pod and
container security contexts, resources, and global scheduling settings as the
other components. Its non-secret `env` and probe settings are configurable.
When backend TLS is enabled, HTTP probe definitions automatically use HTTPS
unless their `httpGet.scheme` is explicitly set. Credentials must stay in the
referenced Secrets rather than `env`.

The optional `http_proxy`, `https_proxy`, and `no_proxy` values are scoped to
the UI. The internal gateway hostname is always appended to `NO_PROXY`. Backend
TLS is disabled unless `open-webui.tlsSecretName` names a Secret containing
`server.crt` and `server.key`. Otherwise, terminate TLS at the front door.

Enabling Open WebUI does not seed an AuroraGPT connection or model IDs. An
administrator must configure the desired cluster and model selection in the UI
before end users can access models. Set `globus.existingSecret` or
`open-webui.existingSecret` to use different pre-created Secret names.

## Database migrations

Each Helm revision creates `*-migrate-<revision>` and runs Alembic's
`upgrade head`. New application Pods wait until `first.alembic_version` matches
the migrations bundled in their image. Existing gateway Pods remain available
during a rolling update.

```bash
kubectl -n "$NAMESPACE" get jobs -l app.kubernetes.io/instance="$RELEASE"
kubectl -n "$NAMESPACE" logs job/first-v2-alcf-inference-api-migrate-1
```

Set `migrations.enabled: false` only when an external deployment process runs
migrations. Leave `migrations.waitForCompletion: true` so application Pods still
verify the schema version. The wait times out after 15 minutes.

Migrations are forward-only. A rollback across a schema change requires a
separately tested downgrade or restore plan.

## Admin API and resource catalog

The controller exposes the admin API, catalog, service discovery, and
operational endpoints on port 9100. It is restricted to a `ClusterIP` Service.
Do not expose it publicly.

```bash
kubectl -n "$NAMESPACE" port-forward \
  service/first-v2-alcf-inference-api-controller 9100:9100
```

Configure `first-admin` to use `http://localhost:9100`. The chart does not seed
models, clusters, deployments, or access groups:

```bash
first-admin plan path/to/catalog
first-admin apply path/to/catalog
```

Review the complete plan before applying. Omitted resources are deleted from a
complete catalog. Use `--no-prune` for an intentional partial update.

## Public gateway access

The gateway listens for inference traffic on port 7000. Public access is left to
an external front door by default. That front door must preserve SSE streaming,
client IP headers, large request bodies, and long request timeouts.

When enabled, metrics are available only through a separate `ClusterIP` Service
on port 9101, labeled `app.kubernetes.io/component=gateway-metrics`. The public
gateway Service and Ingress expose only the inference port, including when the
gateway Service is a `NodePort` or `LoadBalancer`.
For Nginx Ingress, a starting configuration is:

```yaml
ingress:
  enabled: true
  className: nginx
  annotations:
    nginx.ingress.kubernetes.io/proxy-body-size: 20m
    nginx.ingress.kubernetes.io/proxy-buffering: "off"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "900"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "900"
  hosts:
    - host: inference-gateway.example.org
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: inference-gateway-tls
      hosts: [inference-gateway.example.org]
```

Configure equivalent behavior for another ingress implementation. Never point
the public Ingress at the controller Service.

## Storage notes

- `promptRecords.existingClaim` selects a pre-provisioned claim.
- `promptRecords.enabled: false` replaces the claim with `emptyDir`.
- A storage class of `""` selects the cluster default. `"-"` explicitly sets
  `storageClassName: ""`.
- Bundled PostgreSQL and Redis use independent `ReadWriteOnce` claims.
- Redis state is persistent but expendable. Back up PostgreSQL and define log
  retention before production use.
