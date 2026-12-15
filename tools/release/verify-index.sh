#!/bin/sh
set -eu
. "$(dirname "$0")/registry.sh"
digest=$1
registry_get "manifests/$digest" "$RELEASE_DIR/index.json"
jq -e '
  .schemaVersion==2 and
  ([.manifests[] | select(.platform.os=="linux") | .platform.architecture] | index("amd64")!=null and index("arm64")!=null)
' "$RELEASE_DIR/index.json" >/dev/null
for arch in amd64 arm64; do
    runtime=$(jq -er --arg a "$arch" '[.manifests[] | select(.platform.os=="linux" and .platform.architecture==$a)] | select(length==1) | .[0].digest' "$RELEASE_DIR/index.json")
    attestation=$(jq -er --arg d "$runtime" '[.manifests[] | select(.annotations["vnd.docker.reference.type"]=="attestation-manifest" and .annotations["vnd.docker.reference.digest"]==$d)] | select(length==1) | .[0].digest' "$RELEASE_DIR/index.json")
    registry_get "manifests/$attestation" "$RELEASE_DIR/attestation.json"
    jq -e '[.layers[].annotations["in-toto.io/predicate-type"]] |
      any(.[]; .=="https://spdx.dev/Document") and any(.[]; startswith("https://slsa.dev/provenance/"))' "$RELEASE_DIR/attestation.json" >/dev/null
done
