package policies

// Images of the platform: in every namespace that is not a team's, a pod runs only what the
// cluster's render contains, by digest. The lists are filled in after the render
// (scripts/platform_images.py replaces the two placeholders):
//
//   exact         every image in the render of the components outside `system`, their declared
//                 images (registry `<component>:<image>`, set in flags and config too) and Talos'
//                 own (cluster systemImages); allowed as they are, tag and digest
//   repositories  the repositories of the `system` set's images (Cilium, Flux, Kyverno) and the
//                 components' runtimeRepositories (Flux controllers, Envoy proxies); allowed with
//                 any digest
//
// Why not exact for `system`: it rolls out before the `policy` set, so a new Cilium image would wait
// for the list that only comes after it. Its repositories are still fixed, and a digest required.
#PlatformImagesExact:        "@@PLATFORM_IMAGES_EXACT@@"
#PlatformImagesRepositories: "@@PLATFORM_IMAGES_REPOSITORIES@@"

_policy: "platform-images": {
	#ctx: #Context

	let _images = "(object.spec.containers + object.spec.?initContainers.orValue([]) + object.spec.?ephemeralContainers.orValue([])).map(c, c.image)"
	let _oldImages = "(oldObject.spec.containers + oldObject.spec.?initContainers.orValue([]) + oldObject.spec.?ephemeralContainers.orValue([])).map(c, c.image)"

	global: validatingPolicy: {
		"platform-images": spec: _pods & {
			validationActions: ["Deny"]
			matchConstraints: namespaceSelector: matchExpressions: [{key: _team, operator: "DoesNotExist"}]
			// The first variable is _pods' `containers`.
			variables: [{}, {
				name:       "exact"
				expression: "json.unmarshal(r'\(#PlatformImagesExact)')"
			}, {
				name:       "repositories"
				expression: "json.unmarshal(r'\(#PlatformImagesRepositories)')"
			}, {
				// As in tenant-images-by-digest: an update that keeps the pod's images is not judged
				// again, so pods started before a new list can still be patched by their operators (only
				// on UPDATE: see tenant-images-by-digest).
				name:       "imagesUnchanged"
				expression: "request.?operation.orValue('') == 'UPDATE' && oldObject != null && \(_images) == \(_oldImages)"
			}]
			validations: [{
				expression: "variables.imagesUnchanged || variables.containers.all(c, c.image in variables.exact || (c.image.matches('@sha256:[0-9a-f]{64}$') && variables.repositories.exists(r, c.image.startsWith(r + ':') || c.image.startsWith(r + '@'))))"
				message:    "Platform pods run the images of the cluster's render only (policy platform-images): this image is not in it."
			}]
		}
	}
}
