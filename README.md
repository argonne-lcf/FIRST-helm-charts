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

### Workload HA and voluntary disruption tolerance

Topology spreading and PodDisruptionBudgets (PDBs) are independently configurable
for the gateway and controller-manager. Both are opt-in and render no additional
configuration by default:

- `gateway.topologySpreadConstraints` and `controller.topologySpreadConstraints`
  accept Kubernetes topology-spread constraint lists. Include the release and
  component labels in each selector so one release does not spread against Pods
  from another release or workload.
- `gateway.podDisruptionBudget` and `controller.podDisruptionBudget` accept
  `enabled`, plus exactly one of `minAvailable` or `maxUnavailable` when enabled.
  Either budget can be a non-negative integer or a percentage such as `"50%"`.
  The component must have at least one replica. Disable its PDB when scaling the
  Deployment to zero.

For example, this configuration keeps at least two of three gateways available
and one of two controller replicas available during compatible voluntary drains.
It also spreads each component across zones and gives the gateway time to drain:

```yaml
gateway:
  replicaCount: 3
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: topology.kubernetes.io/zone
      whenUnsatisfiable: ScheduleAnyway
      labelSelector:
        matchLabels:
          app.kubernetes.io/name: alcf-inference-api
          app.kubernetes.io/instance: first-v2
          app.kubernetes.io/component: gateway
  podDisruptionBudget:
    enabled: true
    minAvailable: 2
  terminationGracePeriodSeconds: 90
  lifecycle:
    preStop:
      exec:
        command: ["sh", "-c", "sleep 10"]
  uvicorn:
    timeoutGracefulShutdown: 75

controller:
  replicaCount: 2
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: topology.kubernetes.io/zone
      whenUnsatisfiable: ScheduleAnyway
      labelSelector:
        matchLabels:
          app.kubernetes.io/name: alcf-inference-api
          app.kubernetes.io/instance: first-v2
          app.kubernetes.io/component: controller-manager
  podDisruptionBudget:
    enabled: true
    minAvailable: 1
```

Adjust `app.kubernetes.io/name` when using `nameOverride`, and use the actual
release name in `app.kubernetes.io/instance`. `ScheduleAnyway` is best-effort.
`DoNotSchedule` enforces the skew but can leave Pods pending. Neither option
creates nodes, zone labels, or capacity. A two-zone cluster cannot satisfy a
three-zone placement requirement, so size the topology and budgets together.

The controller defaults to `controller.replicaCount: 1`, `Recreate`, and `/healthz`
readiness. That preserves the original lease-acquisition rollout behavior. Zero
or one replica uses the same strategy and readiness path. Two or more replicas
select active/standby rolling updates with `maxSurge: 1` and `maxUnavailable: 0`.
Startup and liveness remain on `/healthz`, and readiness now defaults to `/healthz`
at every replica count.

Every healthy controller candidate serves the state-backed private admin API, while
only the PostgreSQL lease holder runs background workers. Healthy standby Pods must
therefore be Ready: they can serve admin Service traffic, contribute to Deployment
availability, and provide the healthy capacity assumed by the active/standby rollout
and PDB example above. Use a FIRST image that implements this healthy-candidate admin
API and PostgreSQL standby lease waiting before selecting multiple controller replicas.

`/readyz` is active-leader diagnostics only. An explicit
`controller.readinessProbe.httpGet.path` still takes precedence, so operators can
select `/readyz` deliberately, but it is intentionally not the Deployment/Service
readiness default. Standby candidates do not pass an active-only leader check and
would never contribute to desired availability or Service endpoints. During a rolling
update, the old active Pod holds the lease while the surge Pod starts as a standby.
That surge Pod could never pass `/readyz`. With `maxUnavailable: 0`, the Deployment
could not remove the old active Pod while its replacement was unavailable, so the
lease could not move and the rollout would deadlock. `/healthz` avoids making
background-worker leadership a prerequisite for Deployment availability.

**PDB limitations:** PDBs constrain voluntary evictions such as a correctly
implemented node drain. They do not prevent node or kernel failures, direct Pod
deletion, scale-down, or replacement by a Deployment rollout, and they do not
create redundancy by themselves. In particular, a PDB does not change the
single-controller `Recreate` strategy. An overly strict budget or insufficient
healthy capacity can block drains indefinitely. Keep `maxUnavailable: 0` or
`minAvailable` equal to all replicas only when intentional drain blockage is
acceptable. Test drains and upgrades with the actual replica count and topology.

The bundled development PostgreSQL and Redis StatefulSets remain single-replica
and have no HA/replica switches. Gateway and controller PDBs do not protect those
datastores. Use appropriately redundant external PostgreSQL and Redis services
for production HA.

#### Gateway termination and streaming

`gateway.terminationGracePeriodSeconds` retains the previous default of 30, and
`gateway.lifecycle` is an optional Kubernetes container lifecycle object. The
example's `preStop` delay gives endpoint removal time to propagate before Uvicorn
receives SIGTERM. It is not required and is omitted by default.

Set `gateway.uvicorn.timeoutGracefulShutdown` to add the
`UVICORN_TIMEOUT_GRACEFUL_SHUTDOWN` environment variable without replacing the
image command. Its null default preserves the image's existing behavior. The
value must be zero or greater and strictly less than
`gateway.terminationGracePeriodSeconds`. Also reserve time for every `preStop`
hook and a safety margin. In the example, the 10-second hook plus 75-second
Uvicorn timeout fits within the 90-second Pod grace period. Helm cannot infer the
duration of arbitrary lifecycle commands.

The companion stock FIRST Dockerfile integration is required to set
`ENV UVICORN_TIMEOUT_GRACEFUL_SHUTDOWN=20` and remove the stock
`--timeout-graceful-shutdown` CLI flag. Its Uvicorn launcher must honor `UVICORN_`
environment variables so the image default and this chart's environment-variable
override affect the server. This is separate image integration. The chart does not
build or publish an image.

Existing `gateway.command` overrides are rendered verbatim. An explicit custom
`--timeout-graceful-shutdown` command flag has Uvicorn's normal CLI precedence and
wins over the image or chart environment. A custom launcher that honors neither the
flag nor the environment variable must configure its own graceful-shutdown timeout.

A JLSE-vendored default command may instead set `--timeout-graceful-shutdown`
directly from this value. That downstream integration must later be transplanted to
the stock image ENV contract. It does not change the handling of explicit custom
`gateway.command` overrides.

**Streaming limitations:** neither a PDB nor these timeouts transfer existing
HTTP/SSE streams to another Pod or guarantee that a stream finishes. Kubernetes
termination grace is a hard deadline. Connections still running at the deadline
are terminated. Readiness removal and `preStop` propagation are also not
instantaneous at every proxy. Configure the external front door for connection
draining, SSE, and long request timeouts, and use client reconnect/retry behavior
for requests that must tolerate replacement. Long-lived streams may require a
larger, separately tested grace budget. A PDB does not extend that budget.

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
