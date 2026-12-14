#!/usr/bin/env bash
# Install Argo CD at a pinned version into the current kubectl context.
#
# Called by bootstrap.sh; can also run on its own.
#
# Usage:
#   bash kubernetes/bootstrap/install-argocd.sh
#   ARGOCD_VERSION=v3.6.6 bash kubernetes/bootstrap/install-argocd.sh
set -euo pipefail

ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.6}"
NAMESPACE=argocd
INSTALL_URL="https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"

kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

echo "Installing Argo CD ${ARGOCD_VERSION} from ${INSTALL_URL}"
# Server-side apply: Argo CD's CRDs are too large for the
# last-applied-configuration annotation that client-side apply writes.
kubectl apply --server-side --force-conflicts -n "${NAMESPACE}" -f "${INSTALL_URL}"

echo "Waiting for Argo CD to be ready"
kubectl -n "${NAMESPACE}" rollout status deploy/argocd-server --timeout=300s
kubectl -n "${NAMESPACE}" rollout status deploy/argocd-repo-server --timeout=300s
kubectl -n "${NAMESPACE}" rollout status statefulset/argocd-application-controller --timeout=300s

cat <<EOF
Argo CD ${ARGOCD_VERSION} is running.
Initial admin password (change it after the first login):
  kubectl -n ${NAMESPACE} get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
EOF
