#!/bin/bash
# Installe tout sur le cluster créé par cluster-up.sh
set -euo pipefail
cd "$(dirname "$0")/.."
HUB=${HUB:-lebalo123}
[ -n "${DOCKER_TOKEN:-}" ] || { read -rsp "Jeton Docker Hub : " DOCKER_TOKEN; echo; }
[ -n "${SQL_PASSWORD:-}" ] || { read -rsp "Mot de passe SQL : " SQL_PASSWORD; echo; }

kubectl create secret docker-registry regcred -n gigs \
  --docker-server=https://index.docker.io/v1/ --docker-username="$HUB" \
  --docker-password="$DOCKER_TOKEN" --dry-run=client -o yaml | kubectl apply -f -

if [ ! -f ~/gigs-tls/tls.key ]; then
  mkdir -p ~/gigs-tls
  openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout ~/gigs-tls/tls.key -out ~/gigs-tls/tls.crt \
    -subj "/CN=gigs.local" -addext "subjectAltName=DNS:gigs.local"
fi
kubectl create secret tls gigs-tls -n gigs --cert="$HOME/gigs-tls/tls.crt" \
  --key="$HOME/gigs-tls/tls.key" --dry-run=client -o yaml | kubectl apply -f -

helm upgrade --install gigs helm/gigs -n gigs --set-string sql.saPassword="$SQL_PASSWORD"
kubectl rollout status -n gigs statefulset/sql-data --timeout=900s
kubectl wait -n gigs --for=condition=Available deploy --all --timeout=900s

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add fluent https://fluent.github.io/helm-charts
helm repo update
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace -f monitoring/kube-prometheus-values.yaml
kubectl apply -f monitoring/grafana-dashboard.yaml

kubectl create namespace logging --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f logging/elasticsearch.yaml -f logging/kibana.yaml
kubectl rollout status -n logging statefulset/elasticsearch --timeout=900s
kubectl rollout status -n logging deploy/kibana --timeout=900s
helm upgrade --install fluent-bit fluent/fluent-bit -n logging -f logging/fluent-bit-values.yaml
kubectl exec -i -n logging deploy/kibana -- curl -s -X POST \
  'http://localhost:5601/api/saved_objects/_import?overwrite=true' -H 'kbn-xsrf: true' \
  --form 'file=@-;filename=saved-objects.ndjson' < logging/kibana/saved-objects.ndjson
echo; echo "Déploiement terminé."
