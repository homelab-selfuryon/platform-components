package fluxoperator

import (
	"encoding/yaml"
	"strings"
	"github.com/homelab-selfuryon/platform-components/schema"
)

#namespace: "flux-system"

// Flux Operator and the FluxInstance that installs Flux itself. The same render is applied by
// hand once (`cue cmd bootstrap`); afterwards Flux manages both, including upgrades of the
// operator. What Flux applies next (the `gitops` artifact) is set up by bootstrap, not here.
//
// Multi-tenant lockdown: the default ServiceAccount of every Kustomization has no rights, no
// cross-namespace references, no remote bases. Every Kustomization names its own ServiceAccount.
#Flux: {
	#cluster:  schema.#Cluster
	#operator: schema.#Ref
	#flux:     schema.#Ref

	component: schema.#Component & {
		name:        "flux-operator"
		description: "Flux Operator and the FluxInstance (multi-tenant lockdown)."
		namespace:   #namespace
		set:         "system"
		// The controllers the FluxInstance runs: the operator takes their digests from the
		// distribution embedded in its image (pinned by digest).
		runtimeRepositories: [for c in manifests.scoped[#namespace].fluxInstance.flux.spec.components {"ghcr.io/fluxcd/\(c)"}]
		// Created by bootstrap together with the first Flux objects.
		createNamespace: false
		privileged:      true
		reason:          "Flux itself: runs the controllers every other component is delivered by."
		// The FluxInstance generates Flux's own NetworkPolicies in flux-system.
		network: policy: false

		chart: schema.#Chart & {
			#ref: #operator
			kind: "oci"
			url:  "oci://ghcr.io/controlplaneio-fluxcd/charts"
			name: "flux-operator"
		}
		values: {
			// No web UI: Flux is driven through the gitops artifact and the CLI.
			web: enabled: false
		}

		manifests: scoped: (#namespace): fluxInstance: flux: spec: {
			// No `artifact`: the operator takes the distribution embedded in its own image, which is
			// pinned by digest, so the Flux manifests and their image digests are too. With the
			// public artifact (a moving `latest`) Flux could change without a change here. A new
			// Flux version comes with a new operator image (Renovate groups them).
			distribution: {
				version:  strings.TrimPrefix(#flux.version, "v")
				registry: "ghcr.io/fluxcd"
			}
			// No notification-controller: nothing sends or receives alerts yet. helm-controller
			// serves the (listed) HelmRelease exceptions.
			components: [
				"source-controller",
				"kustomize-controller",
				"helm-controller",
			]
			cluster: {
				type:                        "kubernetes"
				size:                        "small"
				multitenant:                 true
				tenantDefaultServiceAccount: "default"
				networkPolicy:               true
				domain:                      "cluster.local"
			}
			// The operator applies flux-system from the distribution (PSA `warn` only) and replaces
			// the labels bootstrap set: the platform's labels and PSA `enforce`/`audit` go in here.
			kustomize: patches: [{
				target: {kind: "Namespace", name: #namespace}
				patch: yaml.Marshal({
					apiVersion: "v1"
					kind:       "Namespace"
					metadata: {
						name: #namespace
						labels: {
							"\(schema.#Prefix)/managed-by":       "platform"
							"pod-security.kubernetes.io/enforce": "restricted"
							"pod-security.kubernetes.io/audit":   "restricted"
						}
					}
				})
			}]
		}

		whitelist: [
			schema.#CRD & {names: ["*.fluxcd.controlplane.io", "*.fluxcd.io"]},
			schema.#ClusterRole & {names: ["flux-operator", "flux-operator-edit", "flux-operator-view"]},
			schema.#ClusterRoleBinding & {names: ["flux-operator"], bind: ["cluster-admin"]},
		]
	}
}
