# helm

Helm charts by DaNussi, published both as a classic Helm repository (GitHub Pages) and as signed OCI artifacts on ghcr.io.

## Usage

### Helm repository (GitHub Pages)

```sh
helm repo add danussi https://danussi.github.io/helm
helm repo update
helm install my-release danussi/<chart>
```

### OCI registry (ghcr.io)

```sh
helm install my-release oci://ghcr.io/danussi/charts/<chart> --version <version>
```

OCI charts are signed with keyless [cosign](https://docs.sigstore.dev/). To verify:

```sh
cosign verify ghcr.io/danussi/charts/<chart>:<version> \
  --certificate-identity-regexp '^https://github.com/DaNussi/helm/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Charts

| Chart | Description |
|-------|-------------|
| [hello-world](charts/hello-world) | A hello-world Helm chart deploying a simple nginx web server. |
| [www-nussi-net](charts/www-nussi-net) | Homepage of nussi.net and the 404 page for every unused `*.nussi.net` name. |

## Development

Repository layout:

```
charts/<name>/          one directory per chart
ct.yaml                 chart-testing config
artifacthub-repo.yml    Artifact Hub metadata (published to gh-pages)
.github/workflows/
  lint.yaml             PR checks: ct lint + helm-docs
  release.yaml          tag-triggered release
```

### Making changes

1. Edit the chart under `charts/<name>/`.
2. **Bump `version` in `Chart.yaml`**. CI (`ct lint`) fails if a changed chart has no version bump.
3. Regenerate the chart README with [helm-docs](https://github.com/norwoodj/helm-docs) and commit it:
   ```sh
   helm-docs --chart-search-root=charts
   ```
   Document values with `# -- description` comments in `values.yaml` so they show up in the README.
4. Open a PR. The **Lint** workflow runs `ct lint` and checks that the READMEs are up to date.

### Releasing

Releases are triggered by pushing a tag named `<chart>-<version>`, matching `version` in `Chart.yaml`:

```sh
git tag hello-world-0.1.0
git push origin hello-world-0.1.0
```

The **Release** workflow then:

1. checks that the tag version matches `Chart.yaml`
2. packages the chart and attaches it to a GitHub release
3. pushes it to `oci://ghcr.io/danussi/charts/<chart>` and signs it with cosign (keyless)
   - if configured, also pushes and signs it in a self-hosted OCI registry (see below)
4. merges the new entry into `index.yaml` on the `gh-pages` branch and publishes `artifacthub-repo.yml`

### One-time setup

- After the first release creates the `gh-pages` branch, enable **Settings → Pages → Deploy from branch → `gh-pages` / root**.
- After the first OCI push, the ghcr.io package is private by default. Make it public under **Packages → `charts/<chart>` → Package settings → Change visibility**.
- Self-hosted OCI registry (optional): under **Settings → Secrets and variables → Actions**, set
  - variable `REGISTRY_URL`, e.g. `registry.example.com/charts` (no `oci://` prefix)
  - secrets `REGISTRY_USERNAME` and `REGISTRY_PASSWORD`

  If `REGISTRY_URL` is unset, the workflow skips this step. The registry must be reachable from GitHub-hosted runners.
- Artifact Hub: add the repository (type *Helm charts*, URL `https://danussi.github.io/helm`), then put the repository ID in `artifacthub-repo.yml` to get the Verified Publisher badge.
