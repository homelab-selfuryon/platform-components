package policies

_policy: "tenant-image-signatures": {
	#ctx: #Context

	// Cosign keyless identity of the workflow that built an image, per environment. The
	// environment is the label of the namespace, which only the platform sets. Init containers run
	// the same way with the same rights, so their images are checked too; ephemeral containers are
	// refused altogether (tenant-deny-shell-access).
	let _images = "(images.containers + images.?initContainers.orValue([]))"

	global: imageValidatingPolicy: {
		"tenant-image-signatures-release": spec: _ivp & {
			matchConstraints: namespaceSelector: matchExpressions: [{key: _env, operator: "In", values: ["staging", "prod"]}]
			attestors: [{
				name: "release"
				cosign: keyless: identities: [{issuer: #ctx.issuer, subjectRegExp: #ctx.wf.appRelease}]
			}]
			// app-release attests, with the same identity, that the image passed the vulnerability scan
			// (no fixable critical) and how it was built (buildx provenance, SLSA v1).
			attestations: [{
				name: "vuln"
				intoto: type: "https://cosign.sigstore.dev/attestation/vuln/v1"
			}, {
				name: "provenance"
				intoto: type: "https://slsa.dev/provenance/v1"
			}]
			validations: [{
				expression: "\(_images).map(image, verifyImageSignatures(image, [attestors.release])).all(e, e > 0)"
				message:    "Images in staging and prod must be signed by app-release.yaml of github-workflows."
			}, {
				expression: "\(_images).map(image, verifyAttestationSignatures(image, attestations.vuln, [attestors.release])).all(e, e > 0)"
				message:    "Images in staging and prod must carry the vulnerability scan attestation of app-release.yaml."
			}, {
				expression: "\(_images).map(image, verifyAttestationSignatures(image, attestations.provenance, [attestors.release])).all(e, e > 0)"
				message:    "Images in staging and prod must carry the build provenance attestation of app-release.yaml."
			}]
		}
		"tenant-image-signatures-preview": spec: _ivp & {
			matchConstraints: namespaceSelector: matchExpressions: [{key: _env, operator: "In", values: ["preview"]}]
			attestors: [{
				name: "preview"
				cosign: keyless: identities: [{issuer: #ctx.issuer, subjectRegExp: #ctx.wf.appPreview}]
			}]
			validations: [{
				expression: "\(_images).map(image, verifyImageSignatures(image, [attestors.preview])).all(e, e > 0)"
				message:    "Images in preview namespaces must be signed by app-preview.yaml of github-workflows."
			}]
		}
	}
}
