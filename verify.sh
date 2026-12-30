#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
profile=stockroom-ci
if [[ -e "$HOME/.minikube/profiles/$profile" ]] || kubectl config get-contexts -o name | grep -Fxq "$profile"; then
  echo "Use a fresh disposable runner"; exit 1
fi
k() { kubectl --context "$profile" -n stockroom "$@"; }
cleanup() {
  if [[ -n ${pid:-} ]]; then kill "$pid" 2>/dev/null || true; fi
  minikube delete -p "$profile"
}
trap cleanup EXIT
minikube start -p "$profile" --driver=docker --cpus=2 --memory=3072
k wait --for=condition=Ready nodes --all --timeout=120s
kubectl --context "$profile" -n kube-system rollout status deployment/coredns --timeout=120s
kubectl --context "$profile" -n kube-system get pods
minikube -p "$profile" image load stockroom-status:local
kubectl --context "$profile" apply -f k8s/namespace.yaml
k apply -f k8s/service.yaml
k rollout status deploy/status --timeout=150s
check() {
  local endpoints response
  endpoints=$(k get endpointslice -l kubernetes.io/service-name=status -o json | jq '[.items[].endpoints[] | select(.conditions.ready==true)] | length')
  test "$endpoints" = 2
  kubectl --context "$profile" -n stockroom port-forward --address 127.0.0.1 service/status 18080:80 &
  pid=$!
  for attempt in {1..20}; do
    if curl -fsS --max-time 2 http://127.0.0.1:18080/readyz 2>/dev/null | grep -Fxq ready; then break; fi
    sleep 1
  done
  kill -0 "$pid"
  response=$(curl -fsS --max-time 8 -w '%{http_code}' http://127.0.0.1:18080/)
  test "$response" = '{"service":"stockroom","status":"ok"}200'
  kill "$pid"
  wait "$pid" || true
  pid=''
  echo "PASS $1: two ready endpoints, HTTP 200 and expected body"
}
check baseline
k set env deployment/status FAIL_READINESS=true
for i in {1..45}; do
  pod=$(k get pods -l app=status -o json | jq -r '.items[] | select(.spec.containers[0].env[]? | .name=="FAIL_READINESS") | select(.status.phase=="Running" and .status.containerStatuses[0].ready==false) | .metadata.name' | head -1)
  if [[ -n "$pod" ]]; then break; fi
  sleep 2
done
test -n "$pod"
sleep 6
k get pods
k get events --field-selector "involvedObject.name=$pod" -o json | jq -e 'any(.items[]; .reason=="Unhealthy" and (.message | contains("503")))'
k get endpointslice -l kubernetes.io/service-name=status -o json | jq -e --arg bad "$pod" 'all(.items[].endpoints[]; .targetRef.name != $bad or .conditions.ready != true)'
echo "PASS candidate: 503 observed, unready Pod excluded"
check blocked
k rollout undo deployment/status
k rollout status deployment/status --timeout=150s
k get deployment status -o json | jq -e '.status.updatedReplicas==2 and .status.availableReplicas==2 and ((.spec.template.spec.containers[0].env // []) | length==0)'
check restored
