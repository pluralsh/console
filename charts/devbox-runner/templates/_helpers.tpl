{{/* The DevboxRunner's name: .Values.name, else the release name. */}}
{{- define "devbox-runner.name" -}}
{{- .Values.name | default .Release.Name | toString | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* The chart's labels with .Values.labels merged over them, as one map so a clash can't duplicate a key. */}}
{{- define "devbox-runner.labels" -}}
{{- $labels := dict
  "app.kubernetes.io/name" "devbox-runner"
  "app.kubernetes.io/instance" (.Release.Name | toString)
  "app.kubernetes.io/managed-by" .Release.Service
  "helm.sh/chart" (printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-")
-}}
{{- toYaml (merge (deepCopy (.Values.labels | default dict)) $labels) -}}
{{- end -}}
