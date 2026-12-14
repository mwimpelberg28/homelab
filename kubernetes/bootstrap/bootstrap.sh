#!/usr/bin/env bash
# Bootstrap GitOps on a fresh cluster, end to end:
#   1. Install Argo CD at a pinned version (install-argocd.sh)
#   2. Add the read-only repository credential (add-repo-credential.sh),
#      unless SKIP_REPO_CREDENTIAL=1 (not needed once the repo is public)
#   3. Apply the Applications in phases, waiting for each phase to be
#      Synced and Healthy: infrastructure, then collectors, then the demo
#   4. Apply root.yaml, which adopts the Applications from then on
#
# Why phases: with a single etcd member on the control plane node, etcd falls
# behind if every chart syncs at once, and the later apps need MetalLB and
# the nfs StorageClass anyway. Once everything is running, root takes over
# and later changes are small enough to sync together.
#
# Safe to re-run; every step is idempotent.
#
# Usage:
#   bash kubernetes/bootstrap/bootstrap.sh
#   SKIP_ARGOCD_INSTALL=1 bash kubernetes/bootstrap/bootstrap.sh
#   APP_TIMEOUT=1200 bash kubernetes/bootstrap/bootstrap.sh   # seconds per phase
set -euo pipefail

NAMESPACE=argocd
APP_TIMEOUT="${APP_TIMEOUT:-900}"
SKIP_ARGOCD_INSTALL="${SKIP_ARGOCD_INSTALL:-0}"
SKIP_REPO_CREDENTIAL="${SKIP_REPO_CREDENTIAL:-0}"
BOOTSTRAP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APPS_DIR="$(cd "${BOOTSTRAP_DIR}/../apps" && pwd)"

INFRA_APPS=(argocd-ingress metallb csi-driver-nfs)
OTELCOL_APPS=(otelcol-agent otelcol-cluster)
DEMO_APPS=(otel-demo)

log() { printf '\n==> %s\n' "$*"; }

# Wait until every named Application is Synced and Healthy.
wait_for_apps() {
  local deadline=$(( $(date +%s) + APP_TIMEOUT )) last="" status pending app s
  while true; do
    status=""
    pending=0
    for app in "$@"; do
      s=$(kubectl -n "${NAMESPACE}" get application "${app}" \
        -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)
      status+="${app}=${s:-unknown} "
      [[ "${s}" == "Synced/Healthy" ]] || pending=1
    done
    if [[ "${status}" != "${last}" ]]; then
      echo "    ${status}"
      last="${status}"
    fi
    (( pending == 0 )) && return 0
    if (( $(date +%s) >= deadline )); then
      echo "Timed out after ${APP_TIMEOUT}s waiting for: $*" >&2
      echo "Inspect with: kubectl -n ${NAMESPACE} get applications" >&2
      return 1
    fi
    sleep 10
  done
}

apply_phase() {
  local name="$1"; shift
  log "Applying ${name}: $*"
  local app
  for app in "$@"; do
    kubectl apply -f "${APPS_DIR}/${app}.yaml"
  done
  log "Waiting for ${name} to be Synced and Healthy (timeout ${APP_TIMEOUT}s)"
  wait_for_apps "$@"
}

# --- Preflight ---------------------------------------------------------------
command -v kubectl >/dev/null || { echo "kubectl not found" >&2; exit 1; }
log "Using kube context: $(kubectl config current-context)"
kubectl cluster-info >/dev/null

# Every Application must belong to a phase, so a new app is never skipped.
known=" ${INFRA_APPS[*]} ${OTELCOL_APPS[*]} ${DEMO_APPS[*]} "
for f in "${APPS_DIR}"/*.yaml; do
  n="$(basename "${f}" .yaml)"
  if [[ "${known}" != *" ${n} "* ]]; then
    echo "${f} is in no bootstrap phase; add it to bootstrap.sh" >&2
    exit 1
  fi
done

# --- Argo CD -----------------------------------------------------------------
if [[ "${SKIP_ARGOCD_INSTALL}" == "1" ]]; then
  log "Skipping the Argo CD install (SKIP_ARGOCD_INSTALL=1)"
else
  bash "${BOOTSTRAP_DIR}/install-argocd.sh"
fi
kubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=120s >/dev/null

if [[ "${SKIP_REPO_CREDENTIAL}" == "1" ]]; then
  log "Skipping the repository credential (SKIP_REPO_CREDENTIAL=1)"
else
  bash "${BOOTSTRAP_DIR}/add-repo-credential.sh"
fi

# --- Apps --------------------------------------------------------------------
apply_phase infrastructure "${INFRA_APPS[@]}"
apply_phase collectors "${OTELCOL_APPS[@]}"
apply_phase demo "${DEMO_APPS[@]}"

log "Handing the Applications over to root"
kubectl apply -f "${BOOTSTRAP_DIR}/root.yaml"
wait_for_apps root

# --- Summary -----------------------------------------------------------------
kubectl -n "${NAMESPACE}" get applications
lb_ip() {
  kubectl -n "$1" get svc "$2" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true
}
echo
echo "Argo CD UI: http://$(lb_ip "${NAMESPACE}" argocd-server-lb)  (user: admin)"
echo "OTel Demo:  http://$(lb_ip otel-demo otel-demo-frontend-proxy-lb)"
