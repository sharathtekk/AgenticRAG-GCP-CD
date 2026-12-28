{{- define "app.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/part-of: arxiv
{{- end }}

{{- define "app.image" -}}
{{ required "image.registry is required" .root.Values.image.registry }}/{{ .name }}:{{ required "image.tag is required" .root.Values.image.tag }}
{{- end }}

{{- define "app.container" -}}
allowPrivilegeEscalation: false
capabilities:
  drop: [ALL]
{{- end }}
