#!/usr/bin/env bash
# Give Argo CD read access to this repository while it is private.
#
# The token is a GitHub fine-grained personal access token limited to this
# one repository with read-only "Contents" permission. It is stored in
# Vaultwarden and read with the Bitwarden CLI, so it never touches Git, the
# shell history or the command line of another process.
#
# Usage (with an unlocked bw session, BW_SESSION exported):
#   bash kubernetes/bootstrap/add-repo-credential.sh
#   BW_ITEM="some other item" bash kubernetes/bootstrap/add-repo-credential.sh
#
# Once the repository is public, Argo CD needs no credential: delete the
# Secret with
#   kubectl -n argocd delete secret repo-homelab-architecture
set -euo pipefail

BW_ITEM="${BW_ITEM:-argocd homelab-architecture read token}"
REPO_URL=https://github.com/mwimpelberg28/homelab-architecture.git
SECRET_NAME=repo-homelab-architecture

if [[ "$(bw status | jq -r .status)" != "unlocked" ]]; then
  echo "Unlock Vaultwarden first: export BW_SESSION=\"\$(bw unlock --raw)\"" >&2
  exit 1
fi

# The token travels from bw to kubectl through a pipe only.
bw get password "${BW_ITEM}" | tr -d '\n' |
  kubectl -n argocd create secret generic "${SECRET_NAME}" \
    --from-literal=type=git \
    --from-literal=url="${REPO_URL}" \
    --from-literal=username=git \
    --from-file=password=/dev/stdin \
    --dry-run=client -o yaml |
  kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml |
  kubectl apply -f -

echo "Repository credential ${SECRET_NAME} is in place for ${REPO_URL}"
