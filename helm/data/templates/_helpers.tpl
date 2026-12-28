{{- define "data.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/part-of: arxiv
{{- end }}

{{- define "data.container" -}}
allowPrivilegeEscalation: false
capabilities:
  drop: [ALL]
{{- end }}

{{/* Schedule onto the tainted Spot pool */}}
{{- define "data.batchPool" -}}
nodeSelector:
  pool: {{ .Values.batchPool }}
tolerations:
  - key: pool
    operator: Equal
    value: {{ .Values.batchPool }}
    effect: NoSchedule
{{- end }}

{{- define "data.claim" -}}
- metadata:
    name: data
  spec:
    accessModes: [ReadWriteOnce]
    storageClassName: {{ .root.Values.storageClass }}
    resources:
      requests:
        storage: {{ .size }}
{{- end }}
