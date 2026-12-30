# overleaf

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 6.3.4](https://img.shields.io/badge/AppVersion-6.3.4-informational?style=flat-square)

Overleaf Community Edition - a collaborative, self-hosted LaTeX editor - with bundled MongoDB and Redis.

## Install

```sh
helm repo add danussi https://danussi.github.io/helm
helm install overleaf danussi/overleaf -n overleaf --create-namespace \
  --set httpRoute.enabled=true \
  --set 'httpRoute.parentRefs[0].name=my-gateway' \
  --set 'httpRoute.parentRefs[0].namespace=gateway-system' \
  --set 'httpRoute.hostnames[0]=overleaf.example.com'
```

or from OCI: `helm install overleaf oci://ghcr.io/danussi/charts/overleaf -n overleaf --create-namespace ...`

Then open `https://<host>/launchpad` to create the first admin account.

## Architecture

| Component | Default | Alternatives |
|-----------|---------|--------------|
| Overleaf CE (`sharelatex/sharelatex`) | Deployment, 1 replica, `Recreate` strategy, data PVC at `/var/lib/overleaf` | - |
| MongoDB >= 8.0 | single-member replica set (StatefulSet), initialised by an init container | `mongodb.enabled=false` + `mongodb.externalUrl` |
| Redis | `redis.mode=standalone`: StatefulSet with AOF persistence and a generated password | `operator` ([OpsTree redis-operator](https://github.com/OT-CONTAINER-KIT/redis-operator) `Redis` resource), `external` |
| Exposure | Service only | `httpRoute` (Gateway API) or `ingress` |

## Notes

- **Secrets.** `OVERLEAF_INVITE_TOKEN_SECRET` (required since Overleaf 6.x), `OVERLEAF_SESSION_SECRET` and the Redis password
  are generated on first install and reused on upgrades (via `lookup`). Tools that render without cluster access
  (`helm template`, some GitOps setups) would regenerate them: set `secrets.existingSecret` or explicit values there.
- **TLS.** Terminate TLS at your Gateway/Ingress. `secureCookie: true` (default) requires the site to be served over HTTPS.
- **Scaling.** Overleaf CE is a single-instance application; do not increase replicas.
- **Volumes.** StatefulSet volume sizes (`mongodb.persistence.size`, `redis.*.persistence.size`) can't be changed by
  `helm upgrade`; resize the PVCs directly. All volumes are kept on `helm uninstall` by default.
- **TeX Live.** The image ships only TeX Live `scheme-basic` (~150 packages; no TikZ, biblatex, siunitx, fontspec, ...).
  Enable `texlive.enabled` to serve a full TeX Live from a shared volume instead, see below.
- **SSO, LDAP, sandboxed compiles** are not part of upstream Community Edition. OpenID Connect is supported through the
  [Extended Community Edition](https://github.com/yu-i-i/overleaf-cep) image, see below.

## TeX Live on a shared volume

```yaml
texlive:
  enabled: true
  scheme: scheme-full            # or scheme-medium, scheme-small + extraPackages
  persistence:
    storageClass: cephfs         # ReadWriteMany
  timeZone: Europe/Vienna
  schedule: "30 3 * * *"
```

- A PVC (`<release>-texlive`, ReadWriteMany) holds the installation. The `texlive-init` Job installs it right after
  `helm install` (scheme-full: 5+ GB download, ~30-60 min); the Overleaf pod waits for it in an init container.
- The `texlive-update` CronJob runs `tlmgr update --self --all` on schedule. When CTAN publishes a new TeX Live
  release (yearly), it installs the new year next to the old one, switches the `current` symlink and deletes the old
  year - no image change needed. A run that fails midway is retried from scratch the next time.
- Overleaf mounts the volume read-only at `/usr/local/texlive` and puts `current/bin` first in `PATH`. Font caches for
  XeLaTeX (fontconfig, `FONTCONFIG_FILE`) and LuaLaTeX (luaotfload) are built by the Job.
- Trigger an update by hand: `kubectl create job --from=cronjob/<release>-texlive-update texlive-manual`.
- Logs: `kubectl logs job/<job name>`. Updates are in place; a compile running at that moment may fail once.

## OpenID Connect (single sign-on)

Upstream Overleaf CE has no SSO. The community-maintained
[Extended Community Edition](https://github.com/yu-i-i/overleaf-cep) (`overleafcep/sharelatex`, same Overleaf version
plus extensions) adds OIDC login, and this chart configures it via `oidc.*`:

```yaml
image:
  repository: overleafcep/sharelatex
  tag: 6.3.4-ext-v5.2   # matches appVersion 6.3.4
oidc:
  enabled: true
  # values from https://<provider>/.well-known/openid-configuration
  issuer: https://auth.example.com/application/o/overleaf/
  authorizationUrl: https://auth.example.com/application/o/authorize/
  tokenUrl: https://auth.example.com/application/o/token/
  userInfoUrl: https://auth.example.com/application/o/userinfo/
  logoutUrl: https://auth.example.com/application/o/overleaf/end-session/
  clientId: <client id>
  existingSecret: overleaf-oidc   # key: client-secret
  buttonLabel: Log in with Example SSO
```

Behaviour:

- Register **`<siteUrl>/oidc/login/callback`** as redirect URI at the provider.
- On first login a user is created (restrict with `allowedEmailDomains`), or an existing Overleaf user with the same
  email is linked. Restrict *who* may log in at the provider (e.g. Authentik application policy bindings).
- Local password accounts, such as the first admin created at `/launchpad`, keep working - keep one as break-glass admin.
- Admin rights from the provider: `adminClaim`/`adminClaimValue` compare one claim with a **string** (lists such as
  `groups` don't match). When set, admin rights are granted and revoked on every OIDC login.

### Authentik

1. **Applications → Create with provider → OAuth2/OpenID**: client type *Confidential*, redirect URI (strict)
   `https://overleaf.example.com/oidc/login/callback`, signing key set. The application slug determines the
   issuer: `https://<authentik>/application/o/<slug>/`.
2. Optional, admin rights from a group: create a **Scope Mapping** with scope name `overleaf` and expression
   ```python
   return {"overleaf_admin": "true" if ak_is_group_member(request.user, name="overleaf-admins") else "false"}
   ```
   add it to the provider's scopes, and set `oidc.scope: openid profile email overleaf`,
   `oidc.adminClaim: overleaf_admin`, `oidc.adminClaimValue: "true"`.
3. Bind a group/policy to the application to control who may log in.

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| DaNussi |  | <https://github.com/DaNussi> |

## Source Code

* <https://github.com/DaNussi/helm/tree/main/charts/overleaf>
* <https://github.com/overleaf/overleaf>
* <https://github.com/overleaf/toolkit>

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| adminEmail | string | `""` | Contact address shown to users (`OVERLEAF_ADMIN_EMAIL`) |
| affinity | object | `{}` | Affinity |
| appName | string | `"Overleaf Community Edition"` | Application name shown in the UI (`OVERLEAF_APP_NAME`) |
| clusterDomain | string | `""` | Kubernetes cluster DNS domain (e.g. `cluster.local`), appended to the MongoDB replica set member hostname. Empty relies on the pod's DNS search path, which works on any cluster |
| compileTimeout | int | `180` | LaTeX compile timeout in seconds (`COMPILE_TIMEOUT`) |
| email.customFooter | string | `""` | Custom footer appended to emails |
| email.fromAddress | string | `""` | Sender address (`OVERLEAF_EMAIL_FROM_ADDRESS`). Email is disabled while this is empty |
| email.smtp.existingSecret | string | `""` | Existing Secret containing the SMTP password |
| email.smtp.existingSecretKey | string | `"smtp-password"` | Key in `existingSecret` holding the SMTP password |
| email.smtp.host | string | `""` | SMTP server host |
| email.smtp.ignoreTLS | bool | `false` | Do not use STARTTLS even if the server offers it |
| email.smtp.password | string | `""` | SMTP password (stored in the chart's Secret). Prefer `existingSecret` |
| email.smtp.port | int | `587` | SMTP server port |
| email.smtp.secure | bool | `false` | Use implicit TLS (port 465). For STARTTLS on 587 keep `false` |
| email.smtp.tlsRejectUnauthorized | bool | `true` | Reject SMTP servers with invalid TLS certificates |
| email.smtp.user | string | `""` | SMTP username |
| emailConfirmationDisabled | bool | `true` | Skip the email confirmation step for new accounts |
| enableConversions | bool | `true` | Generate project thumbnails/previews (`ENABLE_CONVERSIONS`) |
| enabledLinkedFileTypes | string | `"project_file,project_output_file"` | Linked file types users may add (`ENABLED_LINKED_FILE_TYPES`) |
| extraEnv | list | `[]` | Extra environment variables for the Overleaf container (see https://github.com/overleaf/toolkit/blob/master/doc/configuration.md) |
| extraEnvFrom | list | `[]` | Extra envFrom sources for the Overleaf container |
| fullnameOverride | string | `""` | Override the full resource name prefix |
| httpRoute.annotations | object | `{}` | HTTPRoute annotations |
| httpRoute.enabled | bool | `false` | Create an HTTPRoute |
| httpRoute.hostnames | list | `[]` | Hostnames. The first one is used to derive `siteUrl` |
| httpRoute.parentRefs | list | `[]` | Gateways to attach to |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| image.repository | string | `"sharelatex/sharelatex"` | Overleaf image. Use `overleafcep/sharelatex` (Extended Community Edition) for `oidc` |
| image.tag | string | `""` | Image tag. Defaults to the chart's appVersion. For the Extended CE use e.g. `6.3.4-ext-v5.2` |
| imagePullSecrets | list | `[]` | Image pull secrets for all pods |
| ingress.annotations | object | `{}` | Ingress annotations |
| ingress.className | string | `""` | IngressClass name |
| ingress.enabled | bool | `false` | Create an Ingress |
| ingress.hosts | list | `[]` | Ingress hosts. The first one is used to derive `siteUrl` when no HTTPRoute is configured |
| ingress.tls | list | `[]` | Ingress TLS configuration |
| livenessProbe | object | `{"failureThreshold":6,"httpGet":{"path":"/status","port":"http"},"periodSeconds":20,"timeoutSeconds":5}` | Liveness probe |
| mongodb.affinity | object | `{}` | Affinity |
| mongodb.database | string | `"sharelatex"` | Database name |
| mongodb.enabled | bool | `true` | Deploy a single-member MongoDB replica set with the chart. Set `false` to use `mongodb.externalUrl` |
| mongodb.externalUrl | string | `""` | Connection string of an external MongoDB (>= 8.0, replica set required) when `enabled: false` |
| mongodb.externalUrlSecret | string | `""` | Existing Secret with the external connection string (overrides `externalUrl`) |
| mongodb.externalUrlSecretKey | string | `"mongodb-url"` | Key in `externalUrlSecret` |
| mongodb.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| mongodb.image.repository | string | `"mongo"` | MongoDB image. Overleaf requires MongoDB >= 8.0 |
| mongodb.image.tag | string | `"8.0.40"` | MongoDB image tag |
| mongodb.nodeSelector | object | `{}` | Node selector |
| mongodb.persistence.size | string | `"10Gi"` | Volume size. Note: StatefulSet volumeClaimTemplates are immutable - resize the PVC directly |
| mongodb.persistence.storageClass | string | `""` | StorageClass. Empty uses the cluster default |
| mongodb.replicaSetName | string | `"overleaf"` | Replica set name. Overleaf needs a replica set (transactions) |
| mongodb.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | MongoDB resources |
| mongodb.tolerations | list | `[]` | Tolerations |
| nameOverride | string | `""` | Override the chart name used in resource names |
| navTitle | string | `""` | Title in the navigation bar (`OVERLEAF_NAV_TITLE`). Empty uses appName |
| networkPolicy.enabled | bool | `true` | Only allow the Overleaf pod to reach the bundled MongoDB and standalone Redis |
| nodeSelector | object | `{}` | Node selector |
| oidc.adminClaim | string | `""` | Claim that grants admin rights when it equals `adminClaimValue` (string comparison; `email` compares the email). When both are set, admin rights are granted *and revoked* on every OIDC login. Leave empty to manage admins in Overleaf |
| oidc.adminClaimValue | string | `""` | Value of `adminClaim` that grants admin rights |
| oidc.allowedEmailDomains | string | `nil` | Comma-separated email domains (`*.` wildcards allowed) for which new accounts are created on first login. `null` allows all; `""` disables automatic account creation (admins create users, who then link by email) |
| oidc.authorizationUrl | string | `""` | Authorization endpoint (`authorization_endpoint`) |
| oidc.buttonLabel | string | `""` | Login button label. Empty shows "Log in with OIDC Provider" |
| oidc.clientId | string | `""` | OAuth client ID |
| oidc.clientSecret | string | `""` | OAuth client secret (stored in the chart's Secret). Prefer `existingSecret` |
| oidc.enabled | bool | `false` | Enable "Log in with <provider>" |
| oidc.existingSecret | string | `""` | Existing Secret with the client credentials |
| oidc.existingSecretClientIdKey | string | `""` | Key in `existingSecret` holding the client ID. Empty uses `clientId` |
| oidc.existingSecretClientSecretKey | string | `"client-secret"` | Key in `existingSecret` holding the client secret |
| oidc.issuer | string | `""` | Issuer URL (`issuer` in the provider's `.well-known/openid-configuration`) |
| oidc.logoutUrl | string | `""` | End-session endpoint (`end_session_endpoint`), used to log out of the provider too |
| oidc.providerId | string | `"oidc"` | Internal provider ID, stored with linked accounts. Don't change it after users have logged in |
| oidc.scope | string | `"openid profile email"` | Requested scopes. Add custom scopes here if the admin claim comes from one |
| oidc.tokenUrl | string | `""` | Token endpoint (`token_endpoint`) |
| oidc.updateUserDetailsOnLogin | bool | `true` | Overwrite the user's first/last name from the provider on every login |
| oidc.userIdField | string | `"id"` | Profile field used as the stable external user ID (`id` = the `sub` claim, `email`, or `username`) |
| oidc.userInfoUrl | string | `""` | UserInfo endpoint (`userinfo_endpoint`) |
| persistence.accessMode | string | `"ReadWriteOnce"` | Access mode |
| persistence.annotations | object | `{}` | PVC annotations |
| persistence.enabled | bool | `true` | Persist Overleaf data (`/var/lib/overleaf`: project files, history, compiles). Strongly recommended |
| persistence.existingClaim | string | `""` | Use an existing PVC |
| persistence.retainOnUninstall | bool | `true` | Keep the PVC when the release is uninstalled (`helm.sh/resource-policy: keep`), like the MongoDB/Redis StatefulSet volumes. Delete it by hand to remove the data |
| persistence.size | string | `"20Gi"` | Volume size |
| persistence.storageClass | string | `""` | StorageClass. Empty uses the cluster default |
| podAnnotations | object | `{}` | Pod annotations |
| podLabels | object | `{}` | Pod labels |
| podSecurityContext | object | `{"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. Overleaf runs its services as root/www-data via runit and needs a writable root filesystem, so it can't meet the `restricted` Pod Security Standard (it does meet `baseline`) |
| readinessProbe | object | `{"failureThreshold":3,"httpGet":{"path":"/status","port":"http"},"periodSeconds":10,"timeoutSeconds":5}` | Readiness probe |
| redis.external.existingSecret | string | `""` | Existing Secret containing the external Redis password |
| redis.external.existingSecretKey | string | `"redis-password"` | Key in `existingSecret` |
| redis.external.host | string | `""` | External Redis host |
| redis.external.password | string | `""` | External Redis password (stored in the chart's Secret). Prefer `existingSecret` |
| redis.external.port | int | `6379` | External Redis port |
| redis.external.tls | bool | `false` | Connect with TLS |
| redis.mode | string | `"standalone"` | How Redis is provided: `standalone` (StatefulSet in this chart), `operator` (an OpsTree redis-operator `Redis` resource, https://github.com/OT-CONTAINER-KIT/redis-operator) or `external` |
| redis.operator.image | string | `"quay.io/opstree/redis:v7.4.11"` | Redis image used by the operator |
| redis.operator.imagePullPolicy | string | `"IfNotPresent"` | Image pull policy |
| redis.operator.persistence.size | string | `"1Gi"` | Volume size |
| redis.operator.persistence.storageClass | string | `""` | StorageClass. Empty uses the cluster default |
| redis.operator.podSecurityContext | object | `{"fsGroup":1000,"runAsUser":1000}` | Pod security context for the Redis pod |
| redis.operator.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"50m","memory":"64Mi"}}` | Redis resources |
| redis.standalone.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| redis.standalone.image.repository | string | `"redis"` | Redis image |
| redis.standalone.image.tag | string | `"7.4.12"` | Redis image tag |
| redis.standalone.persistence.enabled | bool | `true` | Persist Redis data (AOF) |
| redis.standalone.persistence.size | string | `"1Gi"` | Volume size |
| redis.standalone.persistence.storageClass | string | `""` | StorageClass. Empty uses the cluster default |
| redis.standalone.resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"50m","memory":"64Mi"}}` | Redis resources |
| resources | object | `{"limits":{"memory":"4Gi"},"requests":{"cpu":"500m","memory":"1Gi"}}` | Overleaf container resources. LaTeX compiles run inside this container |
| secrets.existingSecret | string | `""` | Use an existing Secret for the application secrets instead of generating them. It must contain the keys `invite-token-secret` and `session-secret`. |
| secrets.inviteTokenSecret | string | `""` | `OVERLEAF_INVITE_TOKEN_SECRET`: encrypts sharing link tokens. Generated (and kept across upgrades) if empty. Must stay stable - changing it invalidates existing share links. |
| secrets.sessionSecret | string | `""` | `OVERLEAF_SESSION_SECRET`: signs session cookies. Generated (and kept across upgrades) if empty. |
| secureCookie | bool | `true` | Mark session cookies as secure. Keep `true` when served over HTTPS (also behind a TLS-terminating proxy) |
| securityContext | object | `{}` | Container security context |
| service.annotations | object | `{}` | Service annotations |
| service.port | int | `80` | Service port |
| service.type | string | `"ClusterIP"` | Service type |
| siteUrl | string | `""` | Public URL of the instance, e.g. `https://overleaf.example.com`. If empty, it is derived from the first HTTPRoute/Ingress hostname (https), falling back to `http://localhost`. |
| startupProbe | object | `{"failureThreshold":60,"httpGet":{"path":"/status","port":"http"},"periodSeconds":10,"timeoutSeconds":5}` | Startup probe. Overleaf runs database migrations on start, which can take a while |
| terminationGracePeriodSeconds | int | `120` | Grace period so Overleaf can flush documents from Redis to MongoDB on shutdown |
| texlive.enabled | bool | `false` | Serve TeX Live from a shared, regularly updated volume |
| texlive.extraPackages | list | `[]` | Additional packages/collections to install on top of the scheme, e.g. `[collection-langgerman]` |
| texlive.job.activeDeadlineSeconds | int | `21600` | Maximum run time of one install/update in seconds |
| texlive.job.backoffLimit | int | `2` | Retries of a failed run |
| texlive.job.failedJobsHistoryLimit | int | `2` | Failed CronJob runs to keep |
| texlive.job.nodeSelector | object | `{}` | Node selector of the Job |
| texlive.job.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"100m","memory":"256Mi"}}` | Resources of the install/update Job |
| texlive.job.successfulJobsHistoryLimit | int | `1` | Successful CronJob runs to keep |
| texlive.job.tolerations | list | `[]` | Tolerations of the Job |
| texlive.persistence.accessMode | string | `"ReadWriteMany"` | Access mode. The update Job and Overleaf may run on different nodes, so `ReadWriteMany` |
| texlive.persistence.annotations | object | `{}` | PVC annotations |
| texlive.persistence.existingClaim | string | `""` | Use an existing PVC |
| texlive.persistence.retainOnUninstall | bool | `false` | Keep the PVC when the release is uninstalled (`helm.sh/resource-policy: keep`) |
| texlive.persistence.size | string | `"15Gi"` | Volume size. scheme-full needs ~6 GiB; a yearly release switch briefly needs two installations |
| texlive.persistence.storageClass | string | `""` | StorageClass. Must support the access mode (e.g. CephFS, NFS). Empty uses the cluster default |
| texlive.repository | string | `"https://mirror.ctan.org/systems/texlive/tlnet"` | CTAN repository. `mirror.ctan.org` redirects to a nearby mirror (pinned per run) |
| texlive.schedule | string | `"30 3 * * *"` | Update schedule (cron) |
| texlive.scheme | string | `"scheme-full"` | TeX Live scheme (`scheme-full`, `scheme-medium`, `scheme-small`, ...) |
| texlive.timeZone | string | `""` | Time zone of the schedule, e.g. `Europe/Vienna`. Empty uses the controller's time zone (usually UTC) |
| tolerations | list | `[]` | Tolerations |
