package envoygateway

import "github.com/homelab-selfuryon/platform-components/schema"

#namespace: "envoy-gateway-system"

// Envoy Gateway: the Gateway API implementation. The Gateways, their certificates and the
// EnvoyProxy are in the `gateways` component (policy set).
#EnvoyGateway: {
	#cluster: schema.#Cluster
	#ref:     schema.#Ref
	let _ref = #ref

	component: schema.#Component & {
		name:        "envoy-gateway"
		description: "Envoy Gateway controller (Gateway API)."
		namespace:   #namespace
		set:         "platform"
		dependsOn:   ["gateway-api"]
		// The proxies: Envoy Gateway's default image, pinned by digest in its release.
		runtimeRepositories: ["docker.io/envoyproxy/envoy"]

		chart: schema.#Chart & {
			#ref:        _ref
			kind:        "oci"
			url:         "oci://docker.io/envoyproxy"
			name:        "gateway-helm"
			releaseName: "eg"
		}
		images: _ // in lexical scope below
		values: {
			config: envoyGateway: {
				gateway: controllerName: "gateway.envoyproxy.io/gatewayclass-controller"
				provider: type:          "Kubernetes"
				logging: level: default: "info"
				// The proxies' shutdown manager runs the controller's image; it is set in the config,
				// not in a container, so the render cannot pin it: the values do.
				for i in images if i.name == "docker.io/envoyproxy/gateway" {
					provider: kubernetes: shutdownManager: image: "\(i.name):\(i.version)@\(i.digest)"
				}
			}
			// No pod topology webhook.
			topologyInjector: enabled: false
		}

		// The safe-upgrades policy for the Gateway API CRDs ships with them (gateway-api).
		postRender: [for k in ["ValidatingAdmissionPolicy", "ValidatingAdmissionPolicyBinding"] {
			target: {kind: k, name: "safe-upgrades.gateway.networking.k8s.io"}
			patch: """
				$patch: delete
				apiVersion: admissionregistration.k8s.io/v1
				kind: \(k)
				metadata:
				  name: safe-upgrades.gateway.networking.k8s.io
				"""
		}]

		network: {
			ingress: [
				schema.Net.sameNamespaceIn,
				// Admission webhooks of the controller
				schema.Net.apiserverIn & {toPorts: [{ports: [{port: "9443", protocol: "TCP"}]}]},
				// Traffic the proxies terminate: the Gateways' listeners (10080/10443 behind 80/443)
				{
					fromEntities: ["world", "cluster", "host", "remote-node"]
					toPorts:      [{ports: [{port: "10080", protocol: "TCP"}, {port: "10443", protocol: "TCP"}]}]
				},
			]
			egress: [
				schema.Net.apiserverOut,
				schema.Net.sameNamespaceOut,
				// Backends in the tenant namespaces (their own policies decide)
				{toEntities: ["cluster"]},
			]
		}

		whitelist: [
			schema.#ClusterRole & {names: ["eg-gateway-helm-envoy-gateway-role"]},
			schema.#ClusterRoleBinding & {names: ["eg-gateway-helm-envoy-gateway-rolebinding"]},
		]
	}
}
