# homepage

![Version: 0.2.0](https://img.shields.io/badge/Version-0.2.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square)

Homepage of nussi.net and the 404 page for every unused *.nussi.net name.

The image is a static site on nginx that picks the response by `Host` header, so all routes go to the same Service.

## Requirements

- Gateway API CRDs and a Gateway with a `*.nussi.net` listener and certificate (`httpRoute.parentRefs`, by default
  `traefik-gateway` in `traefik-system`).
- Traefik's CRDs, for the error page middleware (`errorPages.enabled`).
- Traefik's Ingress provider and cert-manager with the ClusterIssuer `cloudflare-issuer`, for `nussi.net` itself.
- A pull secret, because the Harbor project is private. Use a pull-only robot account:

  ```sh
  kubectl create namespace homepage
  kubectl -n homepage create secret docker-registry homepage-pull-secret \
    --docker-server=docker.nussi.net --docker-username='<robot account>' --docker-password='<token>'
  ```

## Install

```sh
helm repo add danussi https://danussi.github.io/helm
helm install homepage danussi/homepage -n homepage \
  --set 'imagePullSecrets[0].name=homepage-pull-secret'
```

or from OCI: `helm install homepage oci://ghcr.io/danussi/charts/homepage -n homepage ...`

## Routing and TLS

| Name | Resource | TLS |
|------|----------|-----|
| `www.nussi.net` | HTTPRoute | `*.nussi.net` certificate of the Gateway |
| every unused `*.nussi.net` name | HTTPRoute `<release>-catch-all` | `*.nussi.net` certificate of the Gateway |
| `nussi.net` | Ingress | own certificate from cert-manager (`ingress.tls`) |

- **`nussi.net` needs the Ingress** because a `*.nussi.net` listener or certificate doesn't include the bare domain.
  Alternatively, add listeners for `nussi.net` to the Gateway and set `ingress.enabled=false`. The HTTPRoute already
  lists the name.
- **The catch-all has the lowest priority** because an exact hostname always wins over a wildcard. HTTPRoute has no
  priority field. One exception in Traefik 3.8: it compares hostname lengths, so a one-character name such as
  `x.nussi.net` ties with `*.nussi.net` and can show the 404 page. Use names with two or more characters.
- **Don't replace the catch-all with an IngressRoute or Ingress.** Traefik 3.8 gives requests for `*.nussi.net` to the
  Gateway listener first, so it would never be reached.

## Error pages for other services

The chart creates the Traefik middleware `<fullname>-error-pages`. A route that uses it shows an error page instead of
the service's 502, 503 and 504 responses. Put it first in the route's list. The examples assume the release `homepage` in
the namespace `homepage`.

**IngressRoute** (from another namespace this needs `providers.kubernetesCRD.allowCrossNamespace: true` in Traefik):

```yaml
middlewares:
  - name: homepage-error-pages
    namespace: homepage
```

**Ingress**:

```yaml
annotations:
  traefik.ingress.kubernetes.io/router.middlewares: homepage-homepage-error-pages@kubernetescrd
```

**HTTPRoute**: a route can only use a middleware in its own namespace, so create one there that points to this chart's
Service. This needs `allowCrossNamespace` too.

```yaml
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: error-pages
  namespace: my-app
spec:
  errors:
    status: ["502-504"]
    query: "/{status}.html"
    service:
      name: homepage
      namespace: homepage
      port: 80
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
# ...
spec:
  rules:
    - filters:
        - type: ExtensionRef
          extensionRef:
            group: traefik.io
            kind: Middleware
            name: error-pages
```

- Leave out services whose clients read the body of 502-504 responses, such as some APIs.
- Set `allowEmptyServices: true` for Traefik's `kubernetesCRD` and `kubernetesIngress` providers. Otherwise a service
  without running pods may show the 404 page instead of the 503.
- The pages load their script from `https://nussi.net/assets/`. Don't remove the `Access-Control-Allow-Origin` header there.

## Image updates

Set `image.tag` to the new version. Fixed versions never change, so they are pulled with `IfNotPresent`.

With the tag `latest` the image is pulled on every pod start. To load a new one:

```sh
kubectl -n homepage rollout restart deployment/homepage
```

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| DaNussi |  | <https://github.com/DaNussi> |

## Source Code

* <https://github.com/DaNussi/helm/tree/main/charts/homepage>
* <https://github.com/DaNussi/www-nussi-net>

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Affinity |
| errorPages.enabled | bool | `true` | Create the middleware `<fullname>-error-pages`. It does nothing until a route uses it |
| errorPages.status | list | `["502-504"]` | Status codes to replace. Leave out 500, or Traefik replaces the services' own error responses. The image has pages for 500 to 505 |
| fullnameOverride | string | `""` | Override the full resource name |
| httpRoute.annotations | object | `{}` | Annotations for both HTTPRoutes |
| httpRoute.catchAll.enabled | bool | `true` | Create a second HTTPRoute that shows the 404 page on every unused name |
| httpRoute.catchAll.hostnames | list | `["*.nussi.net"]` | Wildcard hostnames. Routes with an exact hostname win over these |
| httpRoute.enabled | bool | `true` | Create the HTTPRoute for the homepage |
| httpRoute.hostnames | list | `["nussi.net","www.nussi.net"]` | Homepage hostnames. The image serves the homepage only for these two names. Names without a matching Gateway listener are ignored |
| httpRoute.parentRefs | list | `[{"name":"traefik-gateway","namespace":"traefik-system"}]` | Gateways both HTTPRoutes attach to. Set `sectionName` to use a single listener |
| image.pullPolicy | string | `""` | Image pull policy. Empty: `Always` for the tag `latest`, otherwise `IfNotPresent` |
| image.repository | string | `"docker.nussi.net/homelab/homepage"` | Image repository |
| image.tag | string | `"1.2.0"` | Image tag. `latest` follows every push to the website's `main` branch |
| imagePullSecrets | list | `[]` | Existing pull secrets for the private Harbor project (type `kubernetes.io/dockerconfigjson`) |
| ingress.annotations | object | `{"cert-manager.io/cluster-issuer":"cloudflare-issuer"}` | Ingress annotations. The cert-manager annotation issues the certificate in `ingress.tls` |
| ingress.className | string | `"traefik"` | IngressClass name |
| ingress.enabled | bool | `true` | Create an Ingress |
| ingress.hosts | list | `["nussi.net"]` | Ingress hostnames. Don't put wildcards here, use `httpRoute.catchAll` |
| ingress.tls | list | `[{"hosts":["nussi.net"],"secretName":"nussi-net-tls"}]` | Ingress TLS configuration |
| nameOverride | string | `""` | Override the chart name |
| nodeSelector | object | `{"kubernetes.io/arch":"amd64"}` | Node selector. The image is built for amd64 only |
| podAnnotations | object | `{}` | Extra pod annotations |
| replicaCount | int | `2` | Number of pods. The site is stateless, so any number works |
| resources | object | `{"limits":{"memory":"128Mi"},"requests":{"cpu":"10m","memory":"32Mi"}}` | Container resources |
| service.port | int | `80` | Service port |
| tolerations | list | `[]` | Tolerations |
