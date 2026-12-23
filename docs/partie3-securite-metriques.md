# Partie 3 : sécurité et métriques

Responsable : Louiza DAHOUMANE

| Exigence du sujet | Réalisation | Fichiers | Preuve |
| --- | --- | --- | --- |
| Accès extérieur en HTTPS, certificat auto-signé | Certificat `gigs.local` dans le Secret TLS `gigs-tls`, Ingress avec redirection HTTP → HTTPS | `scripts/deploy.sh`, `helm/gigs/templates/ingress.yaml` | `docs/captures/p3-1-https.txt` |
| Mots de passe hors du code | Secret `gigs-sql` (mot de passe SA + chaînes de connexion), fourni à l'installation | `helm/gigs/templates/secrets.yaml` | `docs/captures/p3-2-secrets.txt` |
| ServiceAccount dédié avec droits restreints | `identity-api-sa`, jeton non monté, seul droit : lire la ConfigMap `identity-api-config` | `helm/gigs/templates/rbac.yaml` | `docs/captures/p3-3-rbac.txt` |
| Au moins une NetworkPolicy | Refus par défaut du trafic entrant, puis 6 règles pour les seuls flux utiles | `helm/gigs/templates/networkpolicies.yaml` | `docs/captures/p3-4-networkpolicies.txt` |
| Metrics Server, kube-state-metrics, métriques nœuds/pods et plan de contrôle, Prometheus | Addon metrics-server + chart `kube-prometheus-stack` | `scripts/cluster-up.sh`, `monitoring/` | `docs/captures/p3-5-metriques.txt` |

Toutes les preuves se régénèrent avec une seule commande, une fois le cluster déployé :

```bash
./scripts/captures-p3.sh
```

## 1. HTTPS

Le site n'est joignable de l'extérieur que par l'Ingress, en HTTPS. Tous les autres Services sont en `ClusterIP`, donc invisibles hors du cluster.

- `deploy.sh` génère avec `openssl` une clé privée et un certificat auto-signé pour `gigs.local`, valable 365 jours, rangés dans `~/gigs-tls/` (hors du dépôt : une clé privée ne se pousse jamais).
- Il les range dans le Secret de type TLS `gigs-tls`. `--dry-run=client -o yaml | kubectl apply` rend la commande relançable.
- L'Ingress utilise ce Secret (`tls.secretName`) et redirige le HTTP vers le HTTPS (`ssl-redirect: "true"`, code 308).

Auto-signé veut dire que l'émetteur du certificat est le certificat lui-même : aucune autorité ne le garantit, d'où l'avertissement du navigateur. C'est ce que demande le sujet.

## 2. Secrets

- Le mot de passe SQL n'est écrit ni dans le dépôt, ni dans les images. Il est demandé par `deploy.sh` et passé à Helm (`--set-string sql.saPassword=...`).
- `required` dans `secrets.yaml` : Helm refuse d'installer si le mot de passe manque.
- Le Secret `gigs-sql` contient le mot de passe (`SA_PASSWORD`) et les deux chaînes de connexion complètes. SQL Server et les deux API les lisent avec `secretKeyRef`.
- Le jeton Docker Hub est aussi dans un Secret (`regcred`, type `docker-registry`) pour télécharger les images privées.

À savoir : un Secret est encodé en base64, pas chiffré. Son intérêt est de séparer les mots de passe du code et des images, et d'en limiter l'accès avec RBAC (voir le test `get secrets` → `no`).

## 3. ServiceAccount et RBAC

Par défaut, chaque pod utilise le compte `default` du namespace, et Kubernetes monte dans le conteneur un jeton d'accès à l'API. Si l'application est piratée, l'attaquant peut se servir de ce jeton.

Pour identity-api, `rbac.yaml` crée :

1. le **ServiceAccount** `identity-api-sa`, avec `automountServiceAccountToken: false` : aucun jeton dans le pod ;
2. le **Role** `identity-api-read-config` : un seul droit, `get` sur la seule ConfigMap `identity-api-config` (`resourceNames`) ;
3. le **RoleBinding** qui attache ce Role à ce ServiceAccount.

C'est le principe du moindre privilège. Le Role est limité au namespace `gigs` (Role, pas ClusterRole).

```bash
SA=system:serviceaccount:gigs:identity-api-sa
kubectl auth can-i get configmap/identity-api-config -n gigs --as=$SA   # yes
kubectl auth can-i get configmap/web-config -n gigs --as=$SA            # no
kubectl auth can-i get secrets -n gigs --as=$SA                         # no
kubectl auth can-i delete pods -n gigs --as=$SA                         # no
```

## 4. NetworkPolicies

Par défaut, dans Kubernetes, tous les pods peuvent joindre tous les pods. Une NetworkPolicy joue le rôle de pare-feu entre pods.

- `default-deny-ingress` : `podSelector: {}` vise tous les pods du namespace, et sans règle `ingress`, tout trafic entrant est refusé.
- Les autres règles rouvrent uniquement les flux de l'application :

| Source | Destination | Port |
| --- | --- | --- |
| contrôleur ingress (namespace `ingress-nginx`) | web | 80 |
| web | jobs-api, identity-api | 80 |
| jobs-api, applicants-api | sql-data | 1433 |
| identity-api | user-data (Redis) | 6379 |
| jobs-api, applicants-api, identity-api | rabbitmq | 5672 |

Sauf `allow-web`, ces règles sont générées par une boucle Helm : un `dict` décrit pour chaque service son port et la liste des services autorisés, `range` crée une NetworkPolicy par entrée.

Les NetworkPolicies ne sont appliquées que si le réseau du cluster (CNI) les gère : c'est pourquoi `cluster-up.sh` démarre minikube avec **Calico**. Avec le CNI par défaut, les règles existeraient mais ne bloqueraient rien.

Les sondes du kubelet ne sont pas bloquées : Calico laisse toujours passer le trafic du nœud vers ses propres pods.

## 5. Métriques

| Outil | Ce qu'il mesure | Usage |
| --- | --- | --- |
| metrics-server | CPU et mémoire actuels des pods et nœuds | `kubectl top`, **HPA** |
| kube-state-metrics | État des objets : pods, replicas, redémarrages, HPA | Santé de l'application |
| node-exporter | CPU, mémoire, disque, réseau de chaque nœud | Métriques des nœuds |
| kubelet / cAdvisor | Ressources consommées par conteneur | Métriques des pods |
| ServiceMonitors du plan de contrôle | API server, etcd, scheduler, controller-manager, kube-proxy | Santé du cluster |
| Prometheus | Collecte toutes ces mesures toutes les 30 s et les stocke 2 jours | Requêtes PromQL |
| Grafana | Graphiques, dont le dashboard « Gigs » | Démo visuelle |

metrics-server et Prometheus ne font pas la même chose : metrics-server ne garde que la dernière mesure (pour `kubectl top` et le HPA), Prometheus garde l'historique et permet de l'interroger.

Par défaut, scheduler, controller-manager, etcd et kube-proxy n'écoutent que sur `127.0.0.1` : Prometheus ne pourrait pas les lire. `cluster-up.sh` les fait écouter sur `0.0.0.0` (`--extra-config=...bind-address=0.0.0.0`, `etcd.listen-metrics-urls`, ConfigMap `kube-proxy`).

### Requêtes de démo

```promql
# Pods de l'application par état
sum by (phase) (kube_pod_status_phase{namespace="gigs"})

# Replicas disponibles par déploiement
kube_deployment_status_replicas_available{namespace="gigs"}

# Redémarrages de conteneurs
sum by (pod) (kube_pod_container_status_restarts_total{namespace="gigs"})

# CPU consommé par pod (en cœurs)
sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="gigs", container!=""}[5m]))

# Mémoire utilisée par pod
sum by (pod) (container_memory_working_set_bytes{namespace="gigs", container!=""})

# CPU utilisé par nœud (%)
100 * (1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])))

# API server : requêtes par code de retour
sum by (code) (rate(apiserver_request_total[5m]))

# etcd a un leader (1 = oui)
max(etcd_server_has_leader)

# Replicas de jobs-api pilotés par le HPA (à montrer pendant le test de charge)
kube_horizontalpodautoscaler_status_current_replicas{namespace="gigs"}
```

### Si une cible est « down »

Pour `kube-scheduler` ou `kube-controller-manager`, ajouter dans `monitoring/kube-prometheus-values.yaml` puis relancer le `helm upgrade` de `deploy.sh` :

```yaml
kubeControllerManager:
  service: {port: 10257, targetPort: 10257}
  serviceMonitor: {https: true, insecureSkipVerify: true}
kubeScheduler:
  service: {port: 10259, targetPort: 10259}
  serviceMonitor: {https: true, insecureSkipVerify: true}
```
