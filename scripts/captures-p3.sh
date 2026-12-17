#!/usr/bin/env bash
# Partie 3 - Sécurité et métriques
# Vérifie chaque exigence sur le cluster et écrit les preuves dans docs/captures/ :
#   p3-1-https.txt          HTTPS, redirection, certificat, seul l'Ingress est exposé
#   p3-2-secrets.txt        mots de passe dans des Secrets, pas dans les manifestes
#   p3-3-rbac.txt           ServiceAccount dédié, droits restreints, pas de jeton monté
#   p3-4-networkpolicies.txt flux autorisés et flux bloqués
#   p3-5-metriques.txt      metrics-server, cibles Prometheus, requêtes de démo
# Prérequis : cluster-up.sh puis deploy.sh déjà lancés.
# Usage : ./scripts/captures-p3.sh
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=docs/captures
NS=gigs
mkdir -p "$OUT"
IP=$(minikube ip)

titre() { echo; echo "== $*"; }

# Lance une commande depuis un pod jetable (busybox) portant éventuellement une étiquette app=...
depuis() {   # depuis <nom> <étiquette app ou "aucune"> <commande...>
  local nom=$1 label=$2; shift 2
  local opt=()
  [ "$label" != "aucune" ] && opt=(--labels="app=$label")
  kubectl run "$nom" -n "$NS" --rm -i --restart=Never --quiet --image=busybox:1.36 \
    "${opt[@]}" --command -- "$@" 2>&1 | grep -v "deleted\|terminated" || true
}

echo "[1/5] HTTPS"
{
  titre "Redirection HTTP -> HTTPS (attendu : 308 Permanent Redirect vers https://)"
  curl -sI -H "Host: gigs.local" "http://$IP/" | grep -i "^HTTP\|^location"
  titre "Accès HTTPS (attendu : HTTP 200)"
  curl -skI --resolve "gigs.local:443:$IP" https://gigs.local/ | head -1
  titre "Certificat présenté (auto-signé : sujet = émetteur)"
  echo | openssl s_client -connect "$IP:443" -servername gigs.local 2>/dev/null \
    | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
  titre "Ingress et Secret TLS"
  kubectl get ingress -n "$NS"
  kubectl get secret gigs-tls -n "$NS"
  titre "Services : tous en ClusterIP, seul l'Ingress est exposé"
  kubectl get svc -n "$NS"
} > "$OUT/p3-1-https.txt" 2>&1

echo "[2/5] Secrets"
{
  titre "Secrets du namespace"
  kubectl get secrets -n "$NS"
  titre "Contenu du Secret gigs-sql : seules les tailles sont affichées, jamais les valeurs"
  kubectl describe secret gigs-sql -n "$NS" | sed -n '/^Data/,$p'
  titre "SQL Server lit son mot de passe dans le Secret"
  kubectl get statefulset sql-data -n "$NS" \
    -o jsonpath='{range .spec.template.spec.containers[0].env[*]}{.name}{" <- secret "}{.valueFrom.secretKeyRef.name}{"/"}{.valueFrom.secretKeyRef.key}{"\n"}{end}'
  titre "Les API lisent leur chaîne de connexion dans le Secret"
  for d in jobs-api applicants-api; do
    kubectl get deploy "$d" -n "$NS" \
      -o jsonpath="{range .spec.template.spec.containers[0].env[*]}$d : {.name}{\" <- secret \"}{.valueFrom.secretKeyRef.name}{\"/\"}{.valueFrom.secretKeyRef.key}{\"\n\"}{end}"
  done
} > "$OUT/p3-2-secrets.txt" 2>&1

echo "[3/5] RBAC"
SA=system:serviceaccount:$NS:identity-api-sa
{
  titre "identity-api tourne sous son propre ServiceAccount"
  kubectl get pod -n "$NS" -l app=identity-api \
    -o jsonpath='{range .items[*]}{.metadata.name}{" -> "}{.spec.serviceAccountName}{"\n"}{end}'
  titre "Role et RoleBinding"
  kubectl get role,rolebinding -n "$NS"
  kubectl describe role identity-api-read-config -n "$NS" | sed -n '/PolicyRule/,$p'
  titre "Ce que le ServiceAccount a le droit de faire (attendu : yes puis que des no)"
  for t in "get configmap/identity-api-config -n $NS" \
           "get configmap/web-config -n $NS" \
           "list configmaps -n $NS" \
           "get secrets -n $NS" \
           "delete pods -n $NS" \
           "create deployments -n $NS" \
           "list pods -n kube-system"; do
    printf '%-45s %s\n' "$t" "$(kubectl auth can-i $t --as="$SA" 2>/dev/null)"
  done
  titre "Aucun jeton d'API Kubernetes monté dans le pod (attendu : No such file or directory)"
  kubectl exec -n "$NS" deploy/identity-api -- ls /var/run/secrets/kubernetes.io/serviceaccount 2>&1 || true
} > "$OUT/p3-3-rbac.txt" 2>&1

echo "[4/5] NetworkPolicies (une dizaine de secondes par test)"
{
  titre "NetworkPolicies en place"
  kubectl get networkpolicy -n "$NS"
  titre "AUTORISÉ : pod étiqueté web -> identity-api:80 (attendu : open)"
  depuis np-web web nc -zv -w 3 identity-api 80
  titre "AUTORISÉ : pod étiqueté applicants-api -> sql-data:1433 (attendu : open)"
  depuis np-applicants applicants-api nc -zv -w 3 sql-data 1433
  titre "AUTORISÉ : pod étiqueté identity-api -> user-data:6379 (attendu : open)"
  depuis np-identity identity-api nc -zv -w 3 user-data 6379
  titre "BLOQUÉ : pod intrus -> sql-data:1433 (attendu : timed out)"
  depuis np-intrus1 aucune nc -zv -w 3 sql-data 1433
  titre "BLOQUÉ : pod intrus -> identity-api:80 (attendu : timed out)"
  depuis np-intrus2 aucune nc -zv -w 3 identity-api 80
  titre "BLOQUÉ : pod étiqueté web -> sql-data:1433 (web n'a pas à parler à la base)"
  depuis np-web2 web nc -zv -w 3 sql-data 1433
  titre "BLOQUÉ : pod étiqueté jobs-api -> user-data:6379 (seul identity-api parle à Redis)"
  depuis np-jobs jobs-api nc -zv -w 3 user-data 6379
} > "$OUT/p3-4-networkpolicies.txt" 2>&1

echo "[5/5] Métriques et Prometheus"
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090 >/dev/null 2>&1 &
PF=$!
trap 'kill $PF 2>/dev/null' EXIT
sleep 5

requete() {   # requete "<titre>" "<PromQL>"
  titre "$1"
  echo "PromQL : $2"
  curl -s --get --data-urlencode "query=$2" http://localhost:9090/api/v1/query | python3 -c '
import json, sys
for r in json.load(sys.stdin)["data"]["result"]:
    labels = ", ".join(k + "=" + v for k, v in r["metric"].items() if k != "__name__") or "(total)"
    print("  %s : %.4g" % (labels, float(r["value"][1])))'
}

{
  titre "metrics-server (attendu : Available True)"
  kubectl get apiservice v1beta1.metrics.k8s.io
  titre "kubectl top nodes"
  kubectl top nodes
  titre "kubectl top pods -n $NS"
  kubectl top pods -n "$NS"
  titre "Composants de supervision"
  kubectl get pods -n monitoring
  titre "Cibles Prometheus par job (attendu : toutes up)"
  curl -s 'http://localhost:9090/api/v1/targets?state=active' | python3 -c '
import json, sys, collections
c = collections.Counter((t["labels"].get("job", "?"), t["health"]) for t in json.load(sys.stdin)["data"]["activeTargets"])
for (job, health), n in sorted(c.items()):
    print(f"  {job:45s} {health:6s} x{n}")'

  requete "Pods de l application par état (kube-state-metrics)" \
    'sum by (phase) (kube_pod_status_phase{namespace="gigs"})'
  requete "Replicas disponibles par déploiement" \
    'kube_deployment_status_replicas_available{namespace="gigs"}'
  requete "Redémarrages de conteneurs par pod" \
    'sum by (pod) (kube_pod_container_status_restarts_total{namespace="gigs"})'
  requete "CPU consommé par pod, en cœurs (cAdvisor)" \
    'sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="gigs", container!=""}[5m]))'
  requete "Mémoire utilisée par pod, en Mo" \
    'sum by (pod) (container_memory_working_set_bytes{namespace="gigs", container!=""}) / 1024 / 1024'
  requete "CPU utilisé par nœud, en % (node-exporter)" \
    '100 * (1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])))'
  requete "Mémoire disponible par nœud, en Go" \
    'node_memory_MemAvailable_bytes / 1024 / 1024 / 1024'
  requete "API server : requêtes par seconde par code de retour" \
    'sum by (code) (rate(apiserver_request_total[5m]))'
  requete "etcd a un leader (1 = oui)" \
    'max(etcd_server_has_leader)'
  requete "Scheduler : pods en attente de placement" \
    'sum(scheduler_pending_pods)'
  requete "Replicas de jobs-api pilotés par le HPA" \
    'kube_horizontalpodautoscaler_status_current_replicas{namespace="gigs"}'
} > "$OUT/p3-5-metriques.txt" 2>&1

echo
echo "Captures écrites dans $OUT/ :"
ls -1 "$OUT"/p3-*.txt
