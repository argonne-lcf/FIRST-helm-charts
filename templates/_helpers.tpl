{{- define "first.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "first.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.labels" -}}
helm.sh/chart: {{ include "first.chart" . }}
app.kubernetes.io/name: {{ include "first.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "first.selectorLabels" -}}
app.kubernetes.io/name: {{ include "first.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* Component suffixes must survive truncation of a long fullname. */}}
{{- define "first.gatewayName" -}}
{{- printf "%s-gateway" (include "first.fullname" . | trunc 55 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.gatewayMetricsName" -}}
{{- printf "%s-gateway-metrics" (include "first.fullname" . | trunc 47 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.controllerName" -}}
{{- printf "%s-controller" (include "first.fullname" . | trunc 52 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.openWebUIName" -}}
{{- printf "%s-open-webui" (include "first.fullname" . | trunc 52 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.openWebUIPVCName" -}}
{{- $openWebUI := index .Values "open-webui" -}}
{{- $openWebUI.persistence.existingClaim | default (include "first.openWebUIName" .) }}
{{- end }}

{{- define "first.openWebUIProbe" -}}
{{- $probe := deepCopy .probe -}}
{{- if and .tlsSecretName .probe.httpGet (not (hasKey .probe.httpGet "scheme")) -}}
{{- $_ := set $probe.httpGet "scheme" "HTTPS" -}}
{{- end -}}
{{- toYaml $probe -}}
{{- end }}

{{- define "first.controllerReadinessProbe" -}}
{{- $probe := deepCopy .Values.controller.readinessProbe -}}
{{- if and $probe.httpGet (not $probe.httpGet.path) -}}
{{- $_ := set $probe.httpGet "path" "/healthz" -}}
{{- end -}}
{{- toYaml $probe -}}
{{- end }}

{{- define "first.openWebUIConfigName" -}}
{{- printf "%s-open-webui-config" (include "first.fullname" . | trunc 45 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.openWebUIProxyConfigName" -}}
{{- printf "%s-open-webui-proxy" (include "first.fullname" . | trunc 46 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.globusConfigName" -}}
{{- printf "%s-open-webui-globus" (include "first.fullname" . | trunc 45 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.globusSecretName" -}}
{{- .Values.globus.existingSecret | default (include "first.globusConfigName" .) }}
{{- end }}

{{- define "first.postgresName" -}}
{{- printf "%s-postgres" (include "first.fullname" . | trunc 54 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.redisName" -}}
{{- printf "%s-redis" (include "first.fullname" . | trunc 57 | trimSuffix "-") | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.migrationName" -}}
{{- printf "%s-migrate-%d" (include "first.fullname" . | trunc 48 | trimSuffix "-") (int .Release.Revision) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "first.image" -}}
{{- printf "%s:%s" .Values.image.repository (.Values.image.tag | default .Chart.AppVersion) }}
{{- end }}

{{- define "first.gatewaySecretName" -}}
{{- .Values.gateway.existingSecret | default (include "first.gatewayName" .) }}
{{- end }}

{{- define "first.controllerSecretName" -}}
{{- .Values.controller.existingSecret | default (include "first.controllerName" .) }}
{{- end }}

{{- define "first.databaseSecretName" -}}
{{- .Values.database.existingSecret | default (printf "%s-database" (include "first.fullname" . | trunc 54 | trimSuffix "-") | trunc 63 | trimSuffix "-") }}
{{- end }}

{{- define "first.redisSecretName" -}}
{{- .Values.redis.existingSecret | default (include "first.redisName" .) }}
{{- end }}

{{- define "first.promptRecordsClaimName" -}}
{{- .Values.promptRecords.existingClaim | default (printf "%s-prompt-records" (include "first.fullname" . | trunc 48 | trimSuffix "-") | trunc 63 | trimSuffix "-") }}
{{- end }}

{{- define "first.databaseHost" -}}
{{- .Values.database.host | default (include "first.postgresName" .) }}
{{- end }}

{{- define "first.databaseURL" -}}
{{- if .Values.database.url }}
{{- .Values.database.url }}
{{- else }}
{{- if and (not .Values.postgres.enabled) (not .Values.database.host) }}
{{- required "database.host is required when postgres.enabled=false and database.url/existingSecret are not set" .Values.database.host }}
{{- end }}
{{- $user := .Values.database.user | urlquery | replace "+" "%20" }}
{{- $password := .Values.database.password | urlquery | replace "+" "%20" }}
{{- $port := .Values.database.port }}
{{- if .Values.postgres.enabled }}
{{- $port = .Values.postgres.service.port }}
{{- end }}
{{- printf "postgresql+psycopg://%s:%s@%s:%v/%s" $user $password (include "first.databaseHost" .) $port .Values.database.name }}
{{- end }}
{{- end }}

{{- define "first.redisURL" -}}
{{- if .Values.redis.url }}
{{- .Values.redis.url }}
{{- else if .Values.redis.enabled }}
{{- printf "redis://%s:%v/1" (include "first.redisName" .) .Values.redis.service.port }}
{{- else }}
{{- required "redis.url is required when redis.enabled=false and redis.existingSecret is not set" .Values.redis.url }}
{{- end }}
{{- end }}

{{/*
A storageClass value of "-" explicitly disables dynamic provisioning.
An empty value omits storageClassName and uses the cluster default.
*/}}
{{- define "first.storageClass" -}}
{{- if eq . "-" }}
storageClassName: ""
{{- else if . }}
storageClassName: {{ . | quote }}
{{- end }}
{{- end }}

{{- define "first.pkiVolumes" -}}
{{- $root := .root }}
{{- $component := .component }}
{{- if $root.Values.pki.enabled }}
- name: pilot-identity
  secret:
    secretName: {{ if eq $component "gateway" }}{{ required "pki.gatewaySecretName is required when pki.enabled=true" $root.Values.pki.gatewaySecretName }}{{ else }}{{ required "pki.controllerSecretName is required when pki.enabled=true" $root.Values.pki.controllerSecretName }}{{ end }}
    defaultMode: 0440
    items:
      - key: pilot_ca.crt
        path: pilot_ca.crt
      - key: pilot_client.crt
        path: pilot_client.crt
      - key: pilot_client.key
        path: pilot_client.key
{{- range $root.Values.pki.upstream }}
- name: {{ printf "upstream-%s" .name | trunc 63 | trimSuffix "-" }}
  secret:
    secretName: {{ required "Each pki.upstream entry requires secretName" .secretName }}
    defaultMode: 0440
    items:
      - key: ca.crt
        path: ca.crt
      - key: client.crt
        path: client.crt
      - key: client.key
        path: client.key
{{- end }}
{{- end }}
{{- end }}

{{- define "first.pkiVolumeMounts" -}}
{{- if .Values.pki.enabled }}
- name: pilot-identity
  mountPath: /run/secrets
  readOnly: true
{{- range .Values.pki.upstream }}
- name: {{ printf "upstream-%s" .name | trunc 63 | trimSuffix "-" }}
  mountPath: {{ printf "/run/secrets/upstream/%s" .name }}
  readOnly: true
{{- end }}
{{- end }}
{{- end }}

{{/*
Wait for the chart's migration Job (or an externally run equivalent). The app
image itself supplies both the expected Alembic heads and the synchronous
psycopg driver. Do not print connection errors, which could contain the DB URL.
*/}}
{{- define "first.migrationInitContainer" -}}
- name: wait-for-migrations
  image: {{ include "first.image" . }}
  imagePullPolicy: {{ .Values.image.pullPolicy }}
  command: [".venv/bin/python", "-c"]
  args:
    - |
      import os
      import time

      from alembic.config import Config
      from alembic.script import ScriptDirectory
      from sqlalchemy import create_engine, text

      ini = "packages/gateway/first_gateway/database/alembic.ini"
      expected = set(ScriptDirectory.from_config(Config(ini)).get_heads())
      engine = create_engine(os.environ["FIRST_DB_URL"])
      deadline = time.monotonic() + 900

      while True:
          try:
              with engine.connect() as conn:
                  current = {
                      row[0]
                      for row in conn.execute(text("SELECT version_num FROM first.alembic_version"))
                  }
              if current == expected:
                  print("Database migrations match this image", flush=True)
                  break
              print("Waiting for Alembic migration Job", flush=True)
          except Exception as exc:
              print(f"Database not ready for migration check ({type(exc).__name__})", flush=True)
          if time.monotonic() >= deadline:
              raise TimeoutError("Timed out waiting for database migrations")
          time.sleep(5)
  env:
    - name: FIRST_DB_URL
      valueFrom:
        secretKeyRef:
          name: {{ include "first.databaseSecretName" . }}
          key: FIRST_DB_URL
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop: [ALL]
    runAsNonRoot: true
    seccompProfile:
      type: RuntimeDefault
{{- end }}
