{{/*
Expand the name of the chart.
*/}}
{{- define "overleaf.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name (max 63 chars, leaving room for component suffixes).
*/}}
{{- define "overleaf.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 50 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 50 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 50 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "overleaf.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "overleaf.labels" -}}
helm.sh/chart: {{ include "overleaf.chart" . }}
{{ include "overleaf.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels (without component)
*/}}
{{- define "overleaf.selectorLabels" -}}
app.kubernetes.io/name: {{ include "overleaf.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/* Component names */}}
{{- define "overleaf.mongodb.fullname" -}}
{{- printf "%s-mongodb" (include "overleaf.fullname" .) }}
{{- end }}

{{- define "overleaf.redis.fullname" -}}
{{- printf "%s-redis" (include "overleaf.fullname" .) }}
{{- end }}

{{- define "overleaf.secretName" -}}
{{- printf "%s-secrets" (include "overleaf.fullname" .) }}
{{- end }}

{{- define "overleaf.appSecretName" -}}
{{- default (include "overleaf.secretName" .) .Values.secrets.existingSecret }}
{{- end }}

{{- define "overleaf.image" -}}
{{- printf "%s:%s" .Values.image.repository (default .Chart.AppVersion .Values.image.tag) }}
{{- end }}

{{- define "overleaf.texlive.claimName" -}}
{{- .Values.texlive.persistence.existingClaim | default (printf "%s-texlive" (include "overleaf.fullname" .)) }}
{{- end }}

{{/*
Job spec shared by the TeX Live CronJob and the initial Job. Runs as root (installs fontconfig for the font cache).
*/}}
{{- define "overleaf.texlive.jobSpec" -}}
backoffLimit: {{ .Values.texlive.job.backoffLimit }}
activeDeadlineSeconds: {{ .Values.texlive.job.activeDeadlineSeconds }}
template:
  metadata:
    annotations:
      checksum/script: {{ .Files.Get "files/update-texlive.sh" | sha256sum }}
    labels:
      {{- include "overleaf.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: texlive
  spec:
    restartPolicy: Never
    automountServiceAccountToken: false
    enableServiceLinks: false
    {{- with .Values.imagePullSecrets }}
    imagePullSecrets:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    securityContext:
      seccompProfile:
        type: RuntimeDefault
    containers:
      - name: texlive
        image: {{ include "overleaf.image" . | quote }}
        imagePullPolicy: {{ .Values.image.pullPolicy }}
        command: ["bash", "/scripts/update-texlive.sh"]
        env:
          - name: TEXLIVE_REPOSITORY
            value: {{ .Values.texlive.repository | quote }}
          - name: TEXLIVE_SCHEME
            value: {{ .Values.texlive.scheme | quote }}
          - name: TEXLIVE_EXTRA_PACKAGES
            value: {{ join " " .Values.texlive.extraPackages | quote }}
        volumeMounts:
          - name: texlive
            mountPath: /usr/local/texlive
          - name: scripts
            mountPath: /scripts
            readOnly: true
        {{- with .Values.texlive.job.resources }}
        resources:
          {{- toYaml . | nindent 10 }}
        {{- end }}
    volumes:
      - name: texlive
        persistentVolumeClaim:
          claimName: {{ include "overleaf.texlive.claimName" . }}
      - name: scripts
        configMap:
          name: {{ include "overleaf.fullname" . }}-texlive
    {{- with .Values.texlive.job.nodeSelector }}
    nodeSelector:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    {{- with .Values.texlive.job.tolerations }}
    tolerations:
      {{- toYaml . | nindent 6 }}
    {{- end }}
{{- end }}

{{/*
Public site URL: explicit value, else first HTTPRoute/Ingress hostname, else localhost.
*/}}
{{- define "overleaf.siteUrl" -}}
{{- if .Values.siteUrl }}
{{- .Values.siteUrl | trimSuffix "/" }}
{{- else if and .Values.httpRoute.enabled .Values.httpRoute.hostnames }}
{{- printf "https://%s" (first .Values.httpRoute.hostnames) }}
{{- else if and .Values.ingress.enabled .Values.ingress.hosts }}
{{- printf "https://%s" (first .Values.ingress.hosts) }}
{{- else }}
{{- print "http://localhost" }}
{{- end }}
{{- end }}

{{/*
MongoDB replica set member host (pod DNS name via the headless service).
*/}}
{{- define "overleaf.mongodb.host" -}}
{{- $svc := include "overleaf.mongodb.fullname" . }}
{{- printf "%s-0.%s.%s.svc" $svc $svc .Release.Namespace }}
{{- with .Values.clusterDomain }}.{{ . }}{{ end }}
{{- end }}

{{- define "overleaf.mongodb.url" -}}
{{- printf "mongodb://%s:27017/%s?replicaSet=%s" (include "overleaf.mongodb.host" .) .Values.mongodb.database .Values.mongodb.replicaSetName }}
{{- end }}

{{/*
Redis connection
*/}}
{{- define "overleaf.redis.host" -}}
{{- if eq .Values.redis.mode "external" }}
{{- required "redis.external.host is required when redis.mode=external" .Values.redis.external.host }}
{{- else }}
{{- include "overleaf.redis.fullname" . }}
{{- end }}
{{- end }}

{{- define "overleaf.redis.port" -}}
{{- if eq .Values.redis.mode "external" }}{{ .Values.redis.external.port }}{{ else }}6379{{ end }}
{{- end }}

{{/* Whether a Redis password is configured */}}
{{- define "overleaf.redis.hasPassword" -}}
{{- if or (ne .Values.redis.mode "external") .Values.redis.external.existingSecret .Values.redis.external.password }}true{{ end }}
{{- end }}

{{- define "overleaf.redis.passwordSecretName" -}}
{{- if and (eq .Values.redis.mode "external") .Values.redis.external.existingSecret }}
{{- .Values.redis.external.existingSecret }}
{{- else }}
{{- include "overleaf.secretName" . }}
{{- end }}
{{- end }}

{{- define "overleaf.redis.passwordSecretKey" -}}
{{- if and (eq .Values.redis.mode "external") .Values.redis.external.existingSecret }}
{{- .Values.redis.external.existingSecretKey }}
{{- else }}
{{- print "redis-password" }}
{{- end }}
{{- end }}

{{/*
Validate values
*/}}
{{- define "overleaf.validate" -}}
{{- if not (has .Values.redis.mode (list "standalone" "operator" "external")) }}
{{- fail "redis.mode must be one of: standalone, operator, external" }}
{{- end }}
{{- if and (not .Values.mongodb.enabled) (not .Values.mongodb.externalUrl) (not .Values.mongodb.externalUrlSecret) }}
{{- fail "mongodb.externalUrl or mongodb.externalUrlSecret is required when mongodb.enabled=false" }}
{{- end }}
{{- with .Values.oidc }}
{{- if .enabled }}
{{- if eq $.Values.image.repository "sharelatex/sharelatex" }}
{{- fail "oidc requires the Extended Community Edition image: set image.repository=overleafcep/sharelatex and image.tag (e.g. 6.3.4-ext-v5.2)" }}
{{- end }}
{{- range $k := list "issuer" "authorizationUrl" "tokenUrl" "userInfoUrl" "logoutUrl" }}
{{- if not (get $.Values.oidc $k) }}
{{- fail (printf "oidc.%s is required when oidc.enabled=true" $k) }}
{{- end }}
{{- end }}
{{- if not (or .clientId (and .existingSecret .existingSecretClientIdKey)) }}
{{- fail "oidc.clientId (or oidc.existingSecret + oidc.existingSecretClientIdKey) is required when oidc.enabled=true" }}
{{- end }}
{{- if not (or .clientSecret .existingSecret) }}
{{- fail "oidc.clientSecret or oidc.existingSecret is required when oidc.enabled=true" }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
