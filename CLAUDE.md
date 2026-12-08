# CLAUDE.md

Try to keep this CLAUDE file up to date with any gotchas you encounter while working on this repo. It is not a replacement for the official Helm docs, but a supplement to them.

## Style

- branches are always $type/$scope/$name
  - $type and $scope are from <https://www.conventionalcommits.org>
  - meaning a docs change for base-cluster would be docs/base-cluster/add-info-about-new-feature
- commits are always conventional commits, often without any body, but if a body is useful, a rather short one
  - big explanations can be written in the PR body
  - don't set footers like `BREAKING CHANGE:`, this is parsed automatically via the `!` in the first line

## helm-unittest gotchas

- Once a test sets `kubernetesProvider:`, ALL `lookup` calls in the rendered template chain go through the fake client — not just the ones under test. Every GVR touched by any lookup in that render path needs a `scheme:` entry, or it panics: `coding error: you must register resource to list kind...`.
- A scheme-registered GVR with a LIST-style `lookup` (empty name arg) and zero matching objects panics with the same error, even though the scheme entry exists. Fix: register at least one (even non-matching) dummy object of that kind, or skip the lookup entirely with an explicit override value.
- GET-style `lookup` (name given) has no such restriction.
- `kubernetesProvider.scheme` keys and `gvr.group/version/resource` values are unquoted by convention in this repo (e.g. `apps/v1/DaemonSet`, `group: apps`) — no quotes needed even for CRD groups with dots/slashes.
- Testing "does resource X exist / is it ready" logic (a GET-style `lookup` by name) only needs `kubernetesProvider` on the specific `it:` cases that assert against a live object — the default (no `kubernetesProvider`) case already exercises the "doesn't exist" branch, since unmocked `lookup` returns nil.
- A suite's top-level `templates:` list is rendered in full for every `it:` case, regardless of which one the case's own `template:` field targets. If any rendered template pulls in another via `common.utils.checksumTemplate` (or similar), that other template must be listed too, or it fails with `no template "..." associated with template "gotpl"`. Same consequence for `kubernetesProvider` scheme entries: they must cover every `lookup` reachable from the whole suite's template set, not just the one under test.
- `kubernetesProvider` can also be set at the suite level (sibling to `templates:`/`tests:`), not just per `it:`. Its `scheme` gets merged into every test's own scheme, and its `objects` get appended after each test's own objects. Hoist a shared `scheme:` block to suite level freely — merging it in doesn't activate the fake client by itself. Do NOT hoist shared `objects:` to suite level unless every test in that suite already sets `kubernetesProvider` — the fake client only activates when a test's (post-merge) object list is non-empty, so adding suite-level objects would silently pull tests that currently rely on "no `kubernetesProvider` → all lookups nil" into fake-client mode, requiring scheme coverage for every GVR they touch.

## Chart README gotchas

- `charts/*/README.md` is a generated artifact — never hand-edit it. Only edit `charts/*/README.md.gotmpl`; regeneration happens via the `release-update-metadata` CI workflow at release time (and needs `values.md`, see below).
- `go-task chart:docs CHART=<chart>` runs bare `helm-docs`, which reads `{{ .Files.Get "values.md" }}` for the Values section. `values.md` is gitignored and only produced in CI (`generate-schema-doc` from `json-schema-for-humans`, driven by `.github/workflows/release-update-metadata.yaml`). Running `chart:docs` locally without first generating `values.md` silently wipes the entire Values section from `README.md` instead of erroring.
- Any instruction to "adjust/update/fix the README" (or similar) for a chart always means `README.md.gotmpl`, never the rendered `README.md` — except the repo-root `README.md`, which is a plain hand-written file (no `.gotmpl` source) and is edited directly.

## Go template gotchas

- Sprig `ternary`'s test argument must be a strict `bool`. Piping `and`/`or` output straight into it fails (`wrong type for value; expected bool; got string`) because `and`/`or` return one of their operands verbatim, not a coerced bool. Convert first, e.g. `eq (include "...") "true" | ternary ...`.
- `if`/`and`/`or` themselves accept any value via Go's generic truthiness (zero-value check) — no `eq`/`ne` needed when just branching on an `include` result inside a plain `if`.
- Wrap context in `deepCopy` before passing it into `tpl`-based helpers like `common.tplvalues.render` inside loops, or context mutations bleed across iterations.
- `common.helm.labels` ignores its passed argument entirely (built purely from `.Release`/`.Chart`) — always call it with an empty `dict`.

## Values design

- Keep `values.yaml` minimal and abstract: expose the decision the user actually has to make, not how the chart implements it underneath. Don't leak implementation choices into the field name/shape — if that implementation changes later, the values contract shouldn't have to.
  - Example: north-south traffic to a service can go through a plain Ingress or Gateway API; rather than two independent toggles, that's one `ingress.type: ingress | gatewayApi` field. When it's `gatewayApi`, attaching needs *something* to point at, and we chose to always create our own `ListenerSet` so callers don't depend on the Gateway owner pre-provisioning a listener. The values field for that is just `ingress.gatewayApi.gateway: {name, namespace}` — not `listenerSet: {gatewayName, gatewayNamespace}`. Listener name/port/protocol, TLS mode, and the cert Secret name are all derived by convention, not exposed as fields.
- Prefer deriving over configuring wherever there's only one sane value in this repo's context (a fixed port, a fixed naming convention for a Secret) — every extra field is something every consumer has to read about before they can ignore it.
- Prefer one field with a `type`/mode discriminator over multiple independent `enabled` toggles when the options are mutually exclusive ways to do the same thing (e.g. one ingress mechanism, not "ingress OR gatewayApi, both togglable at once").

## SBOM generation

- `.github/scripts/generate-sbom.sh <chart-dir> <output-file>` builds one SPDX 2.3 SBOM per chart, rooted at the chart itself: a hand-authored root package (`pkg:helm/<name>@<version>` purl, `SPDXRef-Package-Chart-<name>`) since syft has no Helm cataloger — `syft dir:<chart>` only produces a generic directory/`FILE`-purpose stub, not a real package, so don't use it for the chart itself. Each image from the chart's `artifacthub.io/images` annotation (same source as `scan-for-licenses.sh`/`generate-sarif-reports.sh`) gets its own `syft` scan, and its packages/files get merged in, with the document wired as `SPDXRef-DOCUMENT DESCRIBES <chart>` and `<chart> CONTAINS <image>` (each image's own `DESCRIBES` relationship is dropped during merge so there's exactly one root, not one per merged document). Each image root's SPDXID gets suffixed with the scanned image digest (full SHA-256 hex), because syft builds it from the repo name only and two tags of the same repo (e.g. `kubectl:1.33.4` + `kubectl:v1.36.0` in `base-cluster`) would otherwise collapse in the `unique_by(.SPDXID)` merge; refs resolving to the same digest still correctly merge into one root. Charts the chart pulls in are added as `pkg:helm/<name>@<version>?repository_url=<url>` packages with `<chart> DEPENDS_ON <dep>`: the `Chart.lock` dependencies (falls back to `Chart.yaml` without a lock) plus every chart deployed by a templated `HelmRelease` (from the chart rendered with each `ci/artifacthub-values*.yaml`, version/URL taken from the HelmRelease and its `HelmRepository`/`GitRepository` source). That render runs on a temp copy of the chart after `prepare-values.sh`, since the raw `values.yaml` usually fails the chart's schema and `prepare-values.sh` would otherwise mutate the real file. Always produces a file, even for charts with zero images (e.g. `teuto-cnpg`) — just the chart package on its own, no images/`CONTAINS`. Wired up as the `chart:sbom` task and, in `release-chart.yaml`, attached to the published chart OCI artifact with `oras attach` after `helm push` (tag = `Chart.yaml`'s `version`, already release-please-bumped by that point).
- Validate a generated SBOM with the official SPDX validator: `nix-shell -p python3Packages.spdx-tools --run 'pyspdxtools --infile <sbom.spdx.json>'` (silent + exit 0 = valid). The merge must carry over each image doc's `hasExtractedLicensingInfos`, otherwise the `LicenseRef-…` IDs its packages reference are undefined and the document is invalid.
- CI runners ship jq 1.7, which is stricter than newer releases: an object value built from an operator needs parentheses (`{a: ([1] + [2])}`). Test jq changes with 1.7, e.g. `nix-shell -I nixpkgs=https://github.com/NixOS/nixpkgs/archive/nixos-24.05.tar.gz -p jq`.
- Local testing with `nix-shell -p ... parallel moreutils ...`: nixpkgs `moreutils` also ships a binary called `parallel` (different tool, not GNU parallel) that can shadow GNU `parallel` on `$PATH` depending on shell ordering, causing `parallel: invalid option` errors. Not an issue in CI (no moreutils `parallel` there), only when testing locally with both packages in the same `nix-shell`.

## Chart lint/test gotchas

- `chart:lint` and `chart:template` depend on `chart:prepare-values`, which runs `.github/scripts/prepare-values.sh`. That script merges each chart's `ci/_common.sh` overrides straight into `charts/<chart>/values.yaml` via `sponge` — an in-place, destructive overwrite of the real file (e.g. it stomps `global.clusterName`/`monitoring.grafana.adminPassword` with CI test values), not a copy. It's meant for a disposable CI checkout. `chart:test` does not depend on it. Running `chart:lint`/`chart:template` against a local working tree permanently mutates `values.yaml`; check the resulting diff and restore only the CI-override fields it touched (a blind `git checkout -- charts/<chart>/values.yaml` can discard unrelated unstaged edits to that file). Prefer plain `helm lint`/`helm template` locally when just sanity-checking a values change.

## CI workflows and fork PRs

- `actions/checkout` v7 refuses fork PR code under `pull_request_target`/`workflow_run` (needs `allow-unsafe-pr-checkout: true`). Don't set that flag: anything that checks out fork code belongs on plain `pull_request`.
- `.github/scripts/prepare-values.sh` executes the chart's `ci/_common.sh`, so any job running it executes PR code. That is fine on `pull_request` without secrets, never under `pull_request_target`.
- Only `label-pullrequest.yaml` stays on `pull_request_target`, because it needs the bot token and never checks out PR code. Don't add a checkout there.
- Jobs that need secrets (`check-licenses` image scan, `pr-comment-diff`, `release-update-metadata`) are skipped for fork PRs (`head.repo.full_name != github.repository`) instead of failing. The image scan still runs for fork PRs in the merge queue (`merge_group`), which only a maintainer can enter after reviewing the PR.
- Skip by putting the `head.repo.full_name == github.repository` `if:` on the root `getChangedChart` job; jobs that `need` it are skipped implicitly (no `always()`/`!cancelled()` on them, or they would run anyway). `wait-for-checks` accepts `skipped` conclusions. Consequence: a fork PR adding a new chart doesn't get its `release-please/config.json` entry, a maintainer has to add it.
- `merge_group` has no `github.event.pull_request`, so concurrency groups must fall back to `github.ref` and must not `cancel-in-progress` there.
- `registry-gitlab.teuto.net` (and its token endpoint `gitlab.teuto.net/jwt/auth`) is IP-restricted, so jobs pulling `teuto-portal-k8s-worker`'s image (`scan-for-cves`, `check-licenses` image scan, `release-chart` SBOM) pick `self-hosted-small` via a `matrix.chart`-based `runs-on` expression. In `check-licenses` that expression must also exclude fork PRs (PR code would run on our runner). Self-hosted runners (image `ghcr.io/teutonet/oci-images/actions-runner`) have no Linuxbrew and don't get the `pip`/`apt` installs or the scanner setup actions (`download-grype`, `download-syft`, `setup-trivy`), the tools are baked into the runner image instead; missing tools go into the image, not into the workflows. `.github/scripts/check-runner-tools.sh` fails early on missing or wrong-flavour tools (go-yq, moreutils' `parallel`). The `PATH` prefix from a setup action's `cmd` output must be guarded with `[[ -n ... ]]`, as the output is empty on self-hosted runners.
- `registry-gitlab.teuto.net` temporarily bans an IP after repeated failed logins (`too many failed authentication attempts from this network`), which then also rejects a valid token. Registry scans therefore retry through `retryUnlessDenied` (`grype-login-to-registries.sh`), never through `parallel --retries`.

## Scripts that process rendered charts

- Flux resources are not always top-level documents of the rendered chart: e.g. t8s-cluster nests its `HelmRelease`s (cilium, etcd-defrag, teuto-rbac) in a `ResourceSet`'s `spec.resources[]`. Any script that walks rendered output (SBOM, image extraction, license/CVE scans, ...) must handle such intermediaries, otherwise whatever sits inside silently goes missing. When touching or adding such a script, grep the templates for wrapper kinds (`rg 'kind: ResourceSet'`, and similar) and check the script covers each one; when a chart introduces a new wrapper, check the existing scripts against it.
- `splitYamlIntoDir` explodes `ResourceSet`s like `HelmRelease`s: `<ns>/ResourceSet/<name>/<ns>/<Kind>/<name>.yaml` holds every entry of `spec.resources[]` (nested HelmReleases are then rendered one level further down, with their sources taken from the top-level render plus any source documents inside the ResourceSet, at every nesting depth). `extract-artifacthub-images.sh` drops the wrapper files at every level so their embedded values aren't grepped for images. `templateHelmChart.sh` (recursive mode) and `generate-sbom.sh` pick up nested HelmReleases the same way.

## Flux and the `static` chart (t8s-cluster)

- `t8s-cluster.helm.resourceIntoCluster` deploys manifests into the workload cluster via the `static` chart, which runs `tpl` over them inside the HelmRelease. With `render` unset the text is passed on untouched, so `{{ }}` (e.g. a `lookup`) is evaluated by the HelmRelease against the workload cluster, not by t8s-cluster against the management cluster. `render: true` evaluates it in t8s-cluster instead.
- helm-controller only upgrades a release when the chart or values change, never because a `lookup` result changed. Lookup-gated content therefore doesn't disappear on its own; use Helm hooks with `hook-delete-policy: hook-succeeded` for one-off work (see `files/kube-proxy-removal.yaml`).
- Hook deletion can get lost (e.g. the API connection drops while the control plane rolls). The release then fails, Flux's remediation uninstall keeps hook objects, and a retry whose `lookup` gate is already false never deletes them. Gate the hooks on their own leftovers too and give Jobs `ttlSecondsAfterFinished`.
- Helm only waits for Jobs and Pods when running hooks, other kinds count as ready once created. `hook-succeeded` deletes all hooks of a phase together after the last one succeeded, so RBAC hooks survive until the Jobs are done.
- `ClusterClass` deletion is rejected while a `Cluster` still uses it, so `helm uninstall` of a t8s-cluster release fails once and has to be repeated after CAPI finished deleting the cluster.

## Miscellaneous

- `README.md` and `Chart.yaml` files are generated by CI. Do not edit or commit them manually.
