#!/usr/bin/env bash
# Give Argo CD read access to this repository over SSH, with a read-only
# GitHub deploy key.
#
# The private key is stored in Vaultwarden as a secure note and read with
# the Bitwarden CLI, so it never touches Git, a file on disk or the command
# line of another process. GitHub's host keys ship with Argo CD
# (argocd-ssh-known-hosts-cm), so nothing else is needed.
#
# Usage (with an unlocked bw session, BW_SESSION exported):
#   bash kubernetes/bootstrap/add-repo-credential.sh
#   BW_ITEM="some other item" bash kubernetes/bootstrap/add-repo-credential.sh
set -euo pipefail

BW_ITEM="${BW_ITEM:-argocd homelab-architecture deploy key}"
REPO_URL=git@github.com:mwimpelberg28/homelab-architecture.git
SECRET_NAME=repo-homelab-architecture

if [[ "$(bw status | jq -r .status)" != "unlocked" ]]; then
  echo "Unlock Vaultwarden first: export BW_SESSION=\"\$(bw unlock --raw)\"" >&2
  exit 1
fi

# The key travels from bw to kubectl through a pipe only; sed makes sure it
# ends with a newline, which OpenSSH requires.
bw get notes "${BW_ITEM}" | sed -e '$a\' |
  kubectl -n argocd create secret generic "${SECRET_NAME}" \
    --from-literal=type=git \
    --from-literal=url="${REPO_URL}" \
    --from-file=sshPrivateKey=/dev/stdin \
    --dry-run=client -o yaml |
  kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml |
  kubectl apply -f -

echo "Repository credential ${SECRET_NAME} is in place for ${REPO_URL}"
