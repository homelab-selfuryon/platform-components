@extern(embed)

package alpha01

import "github.com/homelab-selfuryon/platform-components/clusters:defaults"

_pins:        _ @embed(file="pins.json")
_talosImages: _ @embed(file="talos/images.json")

// Single-node Talos cluster. Talos machine config lives in ./talos (see talos/gen.sh).
// The networks are private (IPv6 ULA, RFC 1918 LAN). The domain's records point at those private
// addresses: reachable at home and over NetBird only (meta/decisions.md).
cluster: defaults.#Platform & {
	config: {
		name:    "alpha-01"
		channel: "stable"
		domain:  "homelab.ys7.me"
		// Talos' own images (talos/gen.sh patches the machine config with the same file).
		systemImages: _talosImages
		kubernetes: {
			version: "v1.37.1"
			apiVersions: [
				"cilium.io/v2",
				"gateway.networking.k8s.io/v1",
				"cert-manager.io/v1",
				"policy/v1/PodDisruptionBudget",
			]
		}
		network: {
			// Dual-stack, IPv6 primary; must match talos/patches/node.yaml.
			podCIDRs:     ["fd00:10:244::/56", "10.244.0.0/16"]
			serviceCIDRs: ["fd00:10:96::/112", "10.96.0.0/12"]
			devices:      ["enp2s0"]
			// Networks that may reach Talos API and kube-apiserver through the host firewall: the
			// home ULA site prefix and the LAN.
			trustedCIDRs: ["fdc0:ff20:737b::/48", "192.168.1.0/24"]
			// The home ULA site reaches pods directly (route fd00:10:244::/56 via the node).
			podAccessCIDRs: ["fdc0:ff20:737b::/48"]
		}
	}
	#pins: _pins

	// The platform components alpha-01 runs besides the foundation (Cilium, Flux, Kyverno); how
	// each is built is in clusters/defaults.cue.
	#run: [
		"host-firewall",
		"gateway-api",
		"cert-manager",
		"internal-ca",
		"cluster-issuers",
		"local-path-provisioner",
		"metrics-server",
		"victoria-metrics",
		"opencost",
		"envoy-gateway",
		"gateways",
		"external-dns",
		"cnpg",
		"secrets-store-csi-driver",
		"openbao",
		"openbao-csi-provider",
		"argocd",
	]
}
