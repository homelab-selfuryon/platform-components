package kubeletcsrapprover

import (
	"strings"

	"github.com/homelab-selfuryon/platform-components/schema"
)

// Approves the kubelets' serving certificate requests (signer kubernetes.io/kubelet-serving), so
// the kubelet API on 10250 has a certificate from the cluster CA instead of a self-signed one, and
// metrics-server and VictoriaMetrics verify it. Kubernetes does not approve these requests itself:
// a node could ask for any name or address. The approver checks that the request comes from the
// node it names, that the name matches `nodeNamePattern` and that every IP address in it is inside
// `network.nodeCIDRs`. Talos asks for the certificate once `serverTLSBootstrap` is on
// (talos/patches/kubernetes.yaml).
#KubeletCSRApprover: {
	#cluster: schema.#Cluster
	#ref:     schema.#Ref
	let _ref = #ref

	component: schema.#Component & {
		name:        "kubelet-csr-approver"
		description: "Approves kubelet serving certificate requests for the cluster's nodes."
		namespace:   "kubelet-csr-approver-system"
		set:         "platform"

		chart: schema.#Chart & {
			#ref: _ref
			kind: "oci"
			url:  "oci://ghcr.io/postfinance/charts"
			name: "kubelet-csr-approver"
		}
		values: {
			providerRegex:      #cluster.nodeNamePattern
			providerIpPrefixes: strings.Join(#cluster.network.nodeCIDRs, ",")
			// The node names (alpha-01) are not in DNS: only the name and IP checks apply.
			bypassDnsResolution: true
			// Only the node's own name, nothing else.
			allowedDnsNames: 1
			// A rejected request is denied, not left pending: the kubelet asks again.
			skipDenyStep: false
			replicas:     1
			metrics: enable: false
			resources: {
				requests: {cpu: "10m", memory: "32Mi"}
				limits: memory: "64Mi"
			}
		}

		network: egress: [schema.Net.apiserverOut]

		whitelist: [
			schema.#ClusterRole & {names: ["kubelet-csr-approver"]},
			schema.#ClusterRoleBinding & {names: ["kubelet-csr-approver"], bind: []},
		]
	}
}
