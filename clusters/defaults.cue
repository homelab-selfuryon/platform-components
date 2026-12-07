package defaults

import (
	"list"
	"github.com/homelab-selfuryon/platform-components/schema"
	"github.com/homelab-selfuryon/platform-components/registry"
	"github.com/homelab-selfuryon/platform-components/render"
	app_cilium "github.com/homelab-selfuryon/platform-components/components/network/cilium"
	app_hostfirewall "github.com/homelab-selfuryon/platform-components/components/network/hostfirewall"
	app_fluxoperator "github.com/homelab-selfuryon/platform-components/components/gitops/fluxoperator"
	app_kyverno "github.com/homelab-selfuryon/platform-components/components/security/kyverno"
	app_gatewayapi "github.com/homelab-selfuryon/platform-components/components/network/gatewayapi"
	app_certmanager "github.com/homelab-selfuryon/platform-components/components/security/certmanager"
	app_internalca "github.com/homelab-selfuryon/platform-components/components/security/internalca"
	app_localpath "github.com/homelab-selfuryon/platform-components/components/storage/localpath"
	app_cnpg "github.com/homelab-selfuryon/platform-components/components/storage/cnpg"
	app_kubeletcsrapprover "github.com/homelab-selfuryon/platform-components/components/security/kubeletcsrapprover"
	app_metricsserver "github.com/homelab-selfuryon/platform-components/components/observability/metricsserver"
	app_victoriametrics "github.com/homelab-selfuryon/platform-components/components/observability/victoriametrics"
	app_opencost "github.com/homelab-selfuryon/platform-components/components/observability/opencost"
	app_envoygateway "github.com/homelab-selfuryon/platform-components/components/network/envoygateway"
	app_gateways "github.com/homelab-selfuryon/platform-components/components/network/gateways"
	app_externaldns "github.com/homelab-selfuryon/platform-components/components/network/externaldns"
	app_csidriver "github.com/homelab-selfuryon/platform-components/components/security/csidriver"
	app_openbao "github.com/homelab-selfuryon/platform-components/components/security/openbao"
	app_openbaocsi "github.com/homelab-selfuryon/platform-components/components/security/openbaocsi"
	app_clusterissuers "github.com/homelab-selfuryon/platform-components/components/security/clusterissuers"
	app_argocd "github.com/homelab-selfuryon/platform-components/components/gitops/argocd"
	app_rbac "github.com/homelab-selfuryon/platform-components/components/security/rbac"
	"github.com/homelab-selfuryon/platform-components/teams"
	"github.com/homelab-selfuryon/platform-components/policies"
)

// Everything a cluster needs besides its config, pins and component set: version resolution, how
// each component is built and the render. A cluster unifies #Platform with its config, pins and the
// components it runs, then sets values of its own:
//
//   cluster: defaults.#Platform & {config: {...}, #pins: _pins, #run: opencost: true}
//   cluster: components: cilium: values: hubble: relay: enabled: false
//
// The policies, rbac and the teams' components are derived and always there; every other
// component runs where #run says so: a default here (*true: every cluster, *false: where a
// cluster turns it on), a cluster sets only what differs.
#Cluster: {
	config: schema.#Cluster

	// clusters/<name>/pins.json
	#pins: registry.#Versions

	let _pins = #pins
	versions: (registry.#Resolve & {
		#channel: config.channel
		#pins:    _pins
	}).out

	// The same as strings ("1.2.3" or "1.2.3@sha256:...", the form of pins.json).
	resolved: (registry.#Resolve & {
		#channel: config.channel
		#pins:    _pins
	}).versions

	// A hold names a component the cluster runs: a typo would hold nothing.
	config: holds: [string]~(N,_): {_known: true & resolved[N] != _|_}

	components: schema.#Components

	// Each component's images (registry.images), at the cluster's versions.
	components: [string]~(N,_): images: [for n, i in registry.images if i.component == N {
		name:    i.name
		version: versions[n].version
		digest:  versions[n].digest
	}]

	rendered: render.#Cluster & {
		#cluster:    config
		#components: components
	}
}

#Platform: #Cluster & {
	// Bring the fields into lexical scope for the references below.
	config:   _
	versions: _

	// The policies come right after what they need (Kyverno, Cilium), before any platform component:
	// nothing in `platform` (external-dns waiting for a token, say) can hold them back.
	config: sets: ["rbac", "system", "policy", "platform", "tenants"]

	// The platform components a cluster runs besides the foundation. The defaults are the fleet's:
	// *true runs everywhere unless a cluster turns it off, *false only where a cluster turns it on.
	// A cluster sets only what differs (`#run: opencost: true`); a name that is not here is an
	// error (the definition is closed). A component's dependsOn must run too.
	#run: {
		"host-firewall":            *true | bool
		"gateway-api":              *true | bool
		"cert-manager":             *true | bool
		"internal-ca":              *true | bool
		"cluster-issuers":          *true | bool
		"local-path-provisioner":   *true | bool
		"kubelet-csr-approver":     *true | bool
		"metrics-server":           *true | bool
		"envoy-gateway":            *true | bool
		gateways:                   *true | bool
		"external-dns":             *true | bool
		cnpg:                       *true | bool
		"secrets-store-csi-driver": *true | bool
		openbao:                    *true | bool
		"openbao-csi-provider":     *true | bool
		argocd:                     *true | bool
		// Observability: needs room (VictoriaMetrics keeps its data on the node).
		"victoria-metrics": *false | bool
		opencost:           *false | bool
	}

	// Every component that can be built has a default here.
	_runDefaults: {for n, _ in #available {(n): true & #run[n] != _|_}}

	components: {
		// The foundation every cluster runs: the network (every component's network policy is a
		// CiliumNetworkPolicy), the delivery and the admission policies.
		cilium: (app_cilium.#Cilium & {#cluster: config, #ref: versions.cilium}).component
		"flux-operator": (app_fluxoperator.#Flux & {
			#cluster:  config
			#operator: versions["flux-operator"]
			#flux:     versions.flux
		}).component
		kyverno: (app_kyverno.#Kyverno & {#cluster: config, #ref: versions.kyverno}).component

		// In the order of #available: the render does not depend on how #run is written.
		for n, c in #available if #run[n] {(n): c}

		// Derived from the others: the policies bind ServiceAccounts to the components, the rbac set
		// creates them. A comprehension, so that they follow the platform components (their order is
		// the order of rules and objects in the render).
		for n, c in {
			"kyverno-policies":      (policies.#Policies & {#cluster: config, #components: _base, #teams: teams.Teams}).component
			"kyverno-policies-rbac": policies.#PolicyRBAC.component
			rbac:                    (app_rbac.#RBAC & {#cluster: config, #components: _noRBAC}).component
		} {(n): c}

		// One component per team in teams/.
		for n, t in teams.Teams {
			"team-\(n)": (teams.#Tenants & {#team: t}).component
		}
	}

	// Every component another one waits for (dependsOn) runs in the cluster.
	_dependsOn: {for n, c in components for d in c.dependsOn {"\(n) -> \(d)": true & components[d] != _|_}}

	// How each platform component is built; only those in #run are.
	#available: {
		"gateway-api":   (app_gatewayapi.#GatewayAPI & {#cluster: config, #ref: versions["gateway-api"]}).component
		"cert-manager":  (app_certmanager.#CertManager & {#cluster: config, #ref: versions["cert-manager"]}).component
		"internal-ca":   (app_internalca.#InternalCA & {#cluster: config}).component
		"host-firewall": (app_hostfirewall.#HostFirewall & {#cluster: config}).component

		"local-path-provisioner": (app_localpath.#LocalPath & {#cluster: config, #ref: versions["local-path-provisioner"]}).component
		"kubelet-csr-approver":   (app_kubeletcsrapprover.#KubeletCSRApprover & {#cluster: config, #ref: versions["kubelet-csr-approver"]}).component
		"metrics-server":         (app_metricsserver.#MetricsServer & {#cluster: config, #ref: versions["metrics-server"]}).component
		"victoria-metrics":       (app_victoriametrics.#VictoriaMetrics & {#cluster: config, #ref: versions["victoria-metrics"]}).component
		opencost:                 (app_opencost.#OpenCost & {#cluster: config, #ref: versions.opencost}).component
		"envoy-gateway":          (app_envoygateway.#EnvoyGateway & {#cluster: config, #ref: versions["envoy-gateway"]}).component
		"external-dns":           (app_externaldns.#ExternalDNS & {#cluster: config, #ref: versions["external-dns"]}).component
		cnpg: (app_cnpg.#CNPG & {
			#cluster:     config
			#ref:         versions.cnpg
			#operatorRef: versions["cnpg-operator"]

			// `postgresql` (the newest major), then `postgresql-<major>` pins kept during a major upgrade.
			#postgresRefs: [versions.postgresql, for n, r in versions if n =~ "^postgresql-[0-9]+$" {r}]
		}).component
		"secrets-store-csi-driver": (app_csidriver.#CSIDriver & {#cluster: config, #ref: versions["secrets-store-csi-driver"]}).component
		openbao:                    (app_openbao.#OpenBao & {#cluster: config, #ref: versions.openbao}).component
		"openbao-csi-provider":     (app_openbaocsi.#OpenBaoCSI & {#cluster: config, #ref: versions.openbao}).component
		argocd: (app_argocd.#ArgoCD & {
			#cluster:       config
			#ref:           versions.argocd
			#impersonate:   list.Concat([["deployer"], [for _, t in teams.Teams {t.previewDeployer}]])
			#appNamespaces: [for _, t in teams.Teams {t.namespaces.argocd}]
		}).component

		"cluster-issuers": (app_clusterissuers.#ClusterIssuers & {#cluster: config}).component
		gateways:          (app_gateways.#Gateways & {#cluster: config}).component
	}

	// The policies and rbac are built from everything else, rbac also from the policies. They are
	// kept apart from each other (no component value contains itself).
	let _base = {for k, v in components if k != "rbac" && k != "kyverno-policies" {(k): v}}
	let _noRBAC = _base & {"kyverno-policies": components["kyverno-policies"]}
}
