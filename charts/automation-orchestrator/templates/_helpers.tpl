{{- define "automation-orchestrator.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "automation-orchestrator.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "automation-orchestrator.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "automation-orchestrator.labels" -}}
app.kubernetes.io/name: {{ include "automation-orchestrator.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- end -}}

{{- define "automation-orchestrator.serviceAccountName" -}}
{{- printf "%s-controller-manager" (include "automation-orchestrator.fullname" .) -}}
{{- end -}}

{{- define "automation-orchestrator.postgresNamespace" -}}
{{- default .Release.Namespace .Values.postgres.namespace -}}
{{- end -}}

{{- define "automation-orchestrator.postgresName" -}}
{{- default "ao-pg" .Values.postgres.name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
