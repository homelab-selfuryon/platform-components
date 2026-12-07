# platform-components

Everything cluster-scoped in the [homelab-selfuryon](https://github.com/homelab-selfuryon) platform,
as CUE:

- the cluster definitions (Talos);
- the platform components, charts rendered to plain objects;
- the Kyverno policies;
- the onboarding of product teams.

The delivery flow and the contracts between the repositories are in
[`meta/delivery.md`](https://github.com/homelab-selfuryon/meta/blob/main/delivery.md).

CUE module `github.com/homelab-selfuryon/platform-components@v0`. Owner: the platform team.

## How it fits

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/homelab-selfuryon/meta/main/diagrams/platform-change-dark.png">
  <img alt="Renovate bumps latest.json, promote copies versions into a cluster's pins.json; the PR renders, checks and shows an object diff; on main a signed cluster artifact is pushed and a PR to gitops releases.json opened for the platform to approve; after merge gitops publishes, Flux verifies and applies set by set, a Kustomization per component with its own ServiceAccount." src="https://raw.githubusercontent.com/homelab-selfuryon/meta/main/diagrams/platform-change-light.png">
</picture>

- This repository holds the _inputs_: component definitions and the version pins of each cluster.
- Which artifact each cluster runs (the output lock) is in `gitops`; a rollback is a revert there.
- PR checks call `components-check.yaml` from `github-workflows`.
- The release (push and sign the cluster artifact, PR to `gitops`) runs in this repository's own
  `.github/workflows/release.yaml`, so the signature names this repository and `main`: Flux accepts
  nothing else.

## Layout

```
cue.mod/                       module github.com/homelab-selfuryon/platform-components@v0
schema/                        #Cluster, #Component, #Chart, whitelist (#Allow), typed manifests
registry/                      latest.json (Renovate), #Resolve (channel + pins)
render/                        component -> Flux Kustomization, plain objects, meta for the render script
components/<category>/<name>/  one package per component (chart + typed values, plain objects,
                               namespace, network policy, cluster-scoped whitelist)
policies/                      Kyverno CEL policies (workloads, tenants, component ServiceAccounts)
teams/                         catalog.json (which teams exist, from the catalog) -> Teams with defaults, <team>.cue for a team's own values, render
bootstrap/                     what is applied by hand once
clusters/<cluster>/            cluster.cue, pins.json, talos/ (machine config patches + gen.sh)
clusters/defaults.cue          #Platform: how each component is built, which run by default (#run)
crd/                           CUE schemas generated with `cue get crd` (Cilium, Flux Operator, Kyverno)
ext_tool.cue                   `cue cmd` commands
scripts/                       render_component.py, check_whitelist.py, kyverno-check.sh, cue-vet.bash, ...
docs/                          bootstrap + break-glass, secrets, gateways, teams, finops
.github/workflows/             check, release, promote, lint (callers of github-workflows)
```

## Commands

```bash
devenv shell                                   # render and check: cue, helm, kustomize, kyverno, kubeconform, yq
devenv --profile ops shell                     # + talosctl, kubectl, flux, argocd, cosign, oras, gh, age (direnv enables it)
cue cmd clusters                              # JSON: clusters, publish flag, sets
cue cmd render  -t cluster=alpha-01           # out/<c>/<set>/{flux,components/<name>}/  (needs network: helm pulls charts)
cue cmd check   -t cluster=alpha-01           # every cluster-scoped object of the render must match its component's whitelist
cue cmd bootstrap -t cluster=alpha-01         # out/<c>/bootstrap.yaml, applied by hand once (docs/bootstrap.md)
cue cmd promote -t to=alpha-01 [-t from=latest|<cluster>] [-t components=a,b]    # clusters/<to>/pins.json, under registry/holds.cue
bash scripts/cue-vet.bash                     # cue fmt --check and vet of every package
bash scripts/kyverno-check.sh alpha-01        # the rendered policies over the render; userInfo policies per component SA
```

## Sets and components on `alpha-01`

One signed artifact per cluster, a directory per set: `<set>/components/<name>/{kustomization.yaml,manifests.yaml}` plus
`<set>/flux/kustomizations.yaml`, one Flux `Kustomization` per component, each with its own ServiceAccount.

| Set        | Components                                                                                                                                                                                                                                                                   |
| ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `rbac`     | `rbac` (privileged): namespaces, ServiceAccounts `component-<name>`, Roles and ClusterRoles generated from the components' whitelists; ServiceAccount `argo-apps`                                                                                                            |
| `system`   | `cilium` (priv.), `flux-operator` + Flux (priv.), `kyverno` (priv., HelmRelease), `gateway-api` (Gateway API + Envoy Gateway CRDs), `cert-manager`, `internal-ca`                                                                                                            |
| `policy`   | `kyverno-policies`, `host-firewall`: right after `system`, before any platform component                                                                                                                                                                                     |
| `platform` | `local-path-provisioner`, `kubelet-csr-approver`, `metrics-server`, `victoria-metrics`, `opencost`, `envoy-gateway`, `external-dns`, `cnpg`, `secrets-store-csi-driver`, `openbao`, `openbao-csi-provider`, `argocd`, `cluster-issuers`, `gateways`, `kyverno-policies-rbac` |
| `tenants`  | `team-notes` (from `teams/catalog.json`)                                                                                                                                                                                                                                     |

The versions it runs are in [`clusters/alpha-01/pins.json`](clusters/alpha-01/pins.json).

## Versions: a lockfile per cluster

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/homelab-selfuryon/meta/main/diagrams/pins-dark.png">
  <img alt="Renovate updates registry/latest.json and promote copies versions into clusters/<cluster>/pins.json: charts by digest or by the commit of a git tag, every image as <component>:<image> by digest; versions can be frozen, skipped or held per cluster, and Kyverno admits only the images of the render." src="https://raw.githubusercontent.com/homelab-selfuryon/meta/main/diagrams/pins-light.png">
</picture>

**How versions move.** Renovate updates `registry/latest.json`; `cue cmd promote` (or the Promote
workflow) copies versions into a cluster's `pins.json` as a pull request.

- Holds in `registry/holds.cue` (every cluster) and `clusters/<c>/holds.cue` (one cluster) keep a
  component where it is.
- No downgrades: roll back by editing `pins.json`.
- A new major version only when the component is named.

**What is pinned.** Everything, by digest or commit:

| What                                                                          | Pinned as                                                                                     |
| ----------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| OCI charts                                                                    | `1.2.3@sha256:...`; Helm verifies the content                                                 |
| charts without an OCI release (metrics-server, Secrets Store CSI, local-path) | `1.2.3@<commit>` of their git tag; the render checks it out and fails on another commit       |
| container images                                                              | entries `<component>:<image>` (`kyverno:background-controller`) with a digest                 |
| Flux                                                                          | the distribution in the flux-operator image (pinned by digest); `flux` only picks its version |

**Images.** The render sets each container image to `name:<version>@<digest>` and fails if one is
left without a digest, or if the chart asks for a newer version than the pin (a chart bump needs
its images bumped). Renovate bumps a chart and its images in one PR (a `groupName` per component),
and promote moves them together: naming or holding a component covers its images.

**In the cluster** the policy `platform-images` admits, in every namespace that is not a team's,
only the images of the render:

- exactly (tag and digest) for the components outside `system` and for Talos' own images
  (`talos/images.json`);
- by repository with a digest for the `system` set, which rolls out before the policy's new list,
  and for images an operator picks itself (`runtimeRepositories`: Flux controllers, Envoy proxies).

`scripts/platform_images.py` fills in the lists after the render.

## Adding a cluster

1. `clusters/<c>/cluster.cue`: `defaults.#Platform & {config: {...}, #run: {...}}`.
   - `#run` turns components on or off where the cluster differs from the defaults in
     `clusters/defaults.cue` (`*true` everywhere, `*false` only where turned on).
   - Cilium, Flux and Kyverno run in every cluster; a component's `dependsOn` must run too.
2. `clusters/<c>/pins.json`: a copy of an existing cluster's pins (a `stable` cluster runs only
   what is pinned). Later versions arrive with `cue cmd promote -t from=<cluster> -t to=<c>`.
3. `clusters/<c>/holds.cue` (`cluster: config: holds: {}`): components promote must leave alone on
   this cluster.
4. Register it in `clusters/clusters.cue` (import and `Clusters: "<c>": ...`).
5. Add it to the `to` and `from` options of `.github/workflows/promote.yaml`: the Promote
   workflow offers clusters as a choice, and the Check workflow fails while a cluster in
   `clusters/` is missing there.
6. `gitops`: `clusters/<c>/` and its import in `registry.cue` (see its README); the first release
   from `main` fills `releases.json`.
7. Bootstrap the cluster: [docs/bootstrap.md](docs/bootstrap.md).

## What the render guarantees

- **Plain objects by default.** `helm template` runs in CI from typed CUE values, with
  `--kube-version` and `--api-versions` from the cluster definition. Install hooks become ordinary
  objects; upgrade, delete and test hooks are dropped (`scripts/render_component.py`).
- **A Flux HelmRelease when the hooks matter.** `variant: "helmrelease"` is for a chart whose hooks
  or `lookup` matter: Kyverno on alpha-01, whose upgrade hooks migrate stored resources and whose
  delete hooks remove the webhooks first.
  - The artifact then holds a `HelmRelease` and its `OCIRepository` (chart by digest) in
    `flux-system`, installing into the component's namespace as the component's ServiceAccount
    (policy `helmrelease-service-accounts`).
  - CI still renders the chart, hooks included, to `out/<c>/.approx` for the diff, the whitelist and
    Kyverno, without publishing it.
  - Only privileged components may use it for now.
- **Deterministic.** Two renders of the same inputs are byte-identical (checked), so an unchanged platform is
  never re-published.
- **Cluster-scoped whitelist, enforced three times.** A component lists the cluster-scoped kinds and
  names it may create. Tenants have none.
  - `cue cmd check` verifies the render.
  - The `rbac` set gives the component's Flux ServiceAccount RBAC for exactly those kinds, and
    `escalate`/`bind` on exactly its ClusterRoles.
  - The policy `component-whitelist` checks the names at admission, which RBAC `create` cannot
    restrict.

  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/homelab-selfuryon/meta/main/diagrams/whitelist-dark.png">
    <img alt="OpenBao's whitelist in CUE (a ClusterRole, two ClusterRoleBindings, bind on system:auth-delegator) is enforced three times: by CI on the render, by the RBAC of the component's own Flux ServiceAccount, and by a generated Kyverno policy at admission." src="https://raw.githubusercontent.com/homelab-selfuryon/meta/main/diagrams/whitelist-light.png">
  </picture>

- **A Kustomization can only use its own ServiceAccount**: policy `kustomization-service-accounts`
  (and a HelmRelease: `helmrelease-service-accounts`).
  Core components (Cilium, Flux, Kyverno, the `rbac` set) are `privileged` with a written reason and
  run as `flux-privileged`; the default ServiceAccount of Flux has no rights.
- **Namespaces belong to the platform.** The `rbac` set creates every component namespace
  (`<name>-system`, Pod Security `restricted` unless `psa` says why not), so a compromised chart cannot
  relabel its own namespace; each gets a generated default-deny and the component's own network policy.

## Secrets

None in git, encrypted or not. OpenBao is the store (static seal, key created at bootstrap and kept
offline); platform components that need a Kubernetes Secret get it from the CSI driver, allowed in
`*-system` namespaces only. [docs/secrets.md](docs/secrets.md).

## Placeholders

- alpha-01 uses its real private networks (an IPv6 ULA prefix and an RFC 1918 LAN) and the domain
  `homelab.ys7.me`, whose records point at those private addresses (`meta/decisions.md`).
- Nothing public is committed: no public prefix, disk, serial or MAC. The install disk lives in the
  git-ignored `.secrets/talos/<cluster>/local.yaml`.
- Other examples use `homelab.example`, 192.0.2.0/24 and 2001:db8::/32.

## Development

Conventional Commits (`feat(cilium): ...`, `fix(policies): ...`, `!` for breaking changes), signed
commits, PRs. Read `CLAUDE.md` for the conventions and `.claude/skills/` for how to add a component or
a CRD schema.

License: Apache-2.0.
