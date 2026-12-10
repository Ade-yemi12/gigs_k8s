# Gigs sur Kubernetes

Projet **Conteneurisation & Orchestration** (Ynov, M2 Cloud) : faire tourner une application web existante, découpée en microservices, sur un cluster **Kubernetes**, en HTTPS, surveillée, avec des logs centralisés, et installable en une seule commande grâce à **Helm**.

> Rendu et soutenance : **11 janvier 2027**. Le dépôt est figé la veille au soir.

## Sommaire

1. [Le projet en quelques mots](#1-le-projet-en-quelques-mots)
2. [Petit lexique](#2-petit-lexique)
3. [Les applications fournies](#3-les-applications-fournies)
4. [L'architecture retenue](#4-larchitecture-retenue)
5. [Organisation du dépôt](#5-organisation-du-dépôt)
6. [Répartition du travail](#6-répartition-du-travail)
7. [Les étapes du projet](#7-les-étapes-du-projet)
8. [Installer les outils (Ubuntu)](#8-installer-les-outils-ubuntu)
9. [Builder et pousser les images](#9-builder-et-pousser-les-images)
10. [Déployer sur un cluster vierge](#10-déployer-sur-un-cluster-vierge)
11. [Accéder aux applications](#11-accéder-aux-applications)
12. [Vérifier l'état du cluster](#12-vérifier-létat-du-cluster)
13. [Règles Git de l'équipe](#13-règles-git-de-léquipe)
14. [Avancement](#14-avancement)
15. [Auteurs](#15-auteurs)

---

## 1. Le projet en quelques mots

On nous donne un site d'offres d'emploi déjà codé (« dotnetgigs »), composé de plusieurs petits programmes. **On ne code pas le site** : on le met en conteneurs, puis on le déploie sur Kubernetes de façon fiable.

Ce qui est demandé :

- une **image de conteneur** par application, rangée dans un **registry privé** ;
- un déploiement sur **Kubernetes**, avec ressources limitées, redémarrage automatique, affinités et **autoscaling** (HPA) ;
- un accès extérieur **uniquement en HTTPS**, et seulement pour le site web ;
- de la **sécurité** : ServiceAccount aux droits limités (RBAC) et NetworkPolicies ;
- de la **surveillance** : sondes de santé, metrics-server, kube-state-metrics, Prometheus ;
- des **logs centralisés** avec une pile EFK (Elasticsearch, Fluent Bit, Kibana) ;
- un **chart Helm** qui installe toute l'application en une commande.

Le sujet complet est dans `projet.md` (fourni par l'enseignant).

## 2. Petit lexique

| Mot | En clair |
| --- | --- |
| Image | Une « boîte » figée qui contient un programme et tout ce qu'il lui faut. On la fabrique avec un `Dockerfile`. |
| Conteneur | Une image en train de tourner. |
| Registry | Un entrepôt en ligne pour les images (ici Docker Hub, en privé). |
| Cluster / nœud | Un groupe de machines (les nœuds) pilotées par Kubernetes. |
| Pod | La plus petite unité de Kubernetes : un ou plusieurs conteneurs qui tournent ensemble. |
| Deployment | « Garde toujours N copies de ce pod en vie. » Les pods qui tombent sont recréés. |
| StatefulSet | Comme un Deployment, pour les programmes qui gardent des données (la base SQL). |
| Service | Une adresse interne stable (nom DNS) pour joindre des pods, par exemple `jobs-api`. |
| Ingress | La porte d'entrée unique depuis l'extérieur (ici en HTTPS, vers `web`). |
| ConfigMap / Secret | De la configuration stockée dans Kubernetes. Le Secret sert aux mots de passe et certificats. |
| Namespace | Un « dossier » dans le cluster : `gigs`, `monitoring`, `logging`. |
| Label | Une étiquette clé=valeur collée sur chaque ressource pour la trier et la retrouver. |
| Requests / limits | Ce qu'un pod réserve (requests) et ce qu'il ne peut pas dépasser (limits) en CPU, mémoire et disque. |
| Sondes | `readiness` : « es-tu prêt à recevoir du trafic ? » ; `liveness` : « es-tu vivant ? » (sinon redémarrage). |
| Affinité | « Place ce pod sur le même nœud que tel autre » pour accélérer les échanges. |
| HPA | Ajoute ou retire des copies d'un pod selon la charge CPU. |
| RBAC / ServiceAccount | L'identité d'un pod et la liste de ce qu'il a le droit de faire. |
| NetworkPolicy | Un pare-feu entre pods. |
| Prometheus | Collecte et stocke des mesures chiffrées (CPU, mémoire, état des pods…). |
| EFK | Elasticsearch (stocke les logs) + Fluent Bit (les ramasse) + Kibana (les affiche). |
| Helm / chart | Helm installe une application complète en une commande ; un chart est son paquet de modèles YAML. |

## 3. Les applications fournies

Le code est dans `src/`. Les liens ci-dessous ont été vérifiés dans le code, pas seulement dans le `docker-compose.yml`.

| Application | Technologie | Rôle | Parle à | Port |
| --- | --- | --- | --- | --- |
| `web` | .NET Core 2.1 MVC | Le site que voient les utilisateurs | identity-api, jobs-api (HTTP) | 80 |
| `jobs-api` | .NET Core 2.1 | API des offres d'emploi | sql-data (base `dotnetgigs.jobs`), rabbitmq (publie un événement quand quelqu'un postule) | 80 |
| `applicants-api` | .NET Core 2.1 | API des candidats | sql-data (base `dotnetgigs.applicants`), rabbitmq (reçoit les événements) | 80 |
| `identity-api` | .NET Core 2.1 | Utilisateurs | user-data (Redis), rabbitmq (reçoit les événements) | 80 |
| `sql-data` | SQL Server 2017 | Base de données | — | 1433 |
| `user-data` | Redis | Cache des utilisateurs | — | 6379 |
| `rabbitmq` | RabbitMQ | Bus de messages entre les API | — | 5672 (15672 admin) |

À savoir :

- **web n'appelle jamais applicants-api** : applicants-api ne reçoit que des messages RabbitMQ.
- Un nom de Service Kubernetes ne peut pas contenir de point : `jobs.api` devient `jobs-api`, `sql.data` devient `sql-data`, etc.
- Les identifiants RabbitMQ `guest`/`guest` sont écrits en dur dans le code : on utilise l'image officielle `rabbitmq:3-management`, qui les accepte.

## 4. L'architecture retenue

```mermaid
flowchart TB
    user([Navigateur]) -- "HTTPS 443<br/>gigs.local" --> ing[Ingress + contrôleur ingress-nginx]

    subgraph gigs [namespace gigs]
        ing --> web[web<br/>seul service exposé]
        web --> id[identity-api]
        web --> jobs[jobs-api<br/>HPA 2 à 5 replicas]
        id -- 6379 --> redis[(user-data<br/>Redis)]
        jobs -- 1433 --> sql[(sql-data<br/>SQL Server)]
        app[applicants-api] -- 1433 --> sql
        jobs -- publie --> mq{{rabbitmq}}
        mq -- consomme --> id
        mq -- consomme --> app
    end

    subgraph monitoring [namespace monitoring]
        prom[Prometheus + kube-state-metrics + Grafana]
    end

    subgraph logging [namespace logging]
        efk[Elasticsearch + Fluent Bit + Kibana]
    end

    prom -. métriques .-> gigs
    efk -. logs .-> gigs
```

Seul `web` est accessible depuis l'extérieur, et uniquement en HTTPS. Tous les autres services sont en `ClusterIP`, donc internes au cluster.

### Choix techniques

| Sujet | Choix | Pourquoi |
| --- | --- | --- |
| Cluster | **minikube** local, 2 nœuds (3 si 32 Go de RAM), CNI **Calico** | Gratuit, accepté par le sujet. Calico est nécessaire pour que les NetworkPolicies soient appliquées. |
| Registry | **Docker Hub** en privé + `imagePullSecret` `regcred` | Le plus simple. |
| Ingress controller | Addon minikube `ingress` (ingress-nginx), **installé hors du chart** | Le sujet interdit de l'embarquer dans le chart. Note : ingress-nginx n'est plus maintenu depuis mars 2026 ; Traefik est l'alternative. |
| Déploiement | **Un chart Helm** `helm/gigs`, templates écrits directement | Le sujet accepte « manifestes ou templates Helm » : on évite d'écrire tout deux fois. |
| Métriques | metrics-server (addon) + chart `kube-prometheus-stack` | Prometheus, kube-state-metrics, node-exporter et Grafana en une installation. |
| Logs | Elasticsearch + Kibana (manifestes simples, 1 nœud) + Fluent Bit (Helm) | Moins de pièges que l'opérateur Elastic. |
| HTTPS | Certificat **auto-signé** pour `gigs.local`, Secret `gigs-tls` | Demandé par le sujet. |
| Autoscaling | **HPA sur jobs-api** (2 à 5 replicas, 60 % CPU) | La request CPU imposée pour web (4m) est trop petite : web monterait au maximum sans charge. Chaque page d'accueil appelle `jobs-api`. |

### Ressources par application

| App | Requests CPU / mémoire | Limits CPU / mémoire | Affinité (même nœud que…) |
| --- | --- | --- | --- |
| web | 4m / 900Mi | 1 / 2000Mi | jobs-api, applicants-api |
| jobs-api | 500m / 500Mi | 1 / 1500Mi | sql-data |
| applicants-api | 500m / 500Mi | 1 / 1500Mi | sql-data |
| identity-api | 500m / 500Mi | 1 / 1500Mi | user-data |
| user-data (Redis) | 4m / 500Mi | 500m / 1Gi (notre choix) | — |
| sql-data | 500m / 2Gi (notre choix) | 2 / 3Gi (notre choix) | — |
| rabbitmq | 100m / 256Mi (notre choix) | 1 / 1Gi (notre choix) | — |

Chaque pod a aussi une limite disque `ephemeral-storage` (request 256Mi, limit 1Gi). Les valeurs « notre choix » ne sont pas données par le sujet ; SQL Server exige au moins 2 Go de mémoire.

## 5. Organisation du dépôt

```
gigs_k8s/
├── README.md              # ce fichier
├── AUTHORS.TXT            # membres puis responsabilités réelles
├── LICENSE
├── src/                   # code appscore fourni + Dockerfiles + docker-compose de test
│   ├── Web/
│   ├── Services/          # Applicants.Api, Jobs.Api, Identity.Api
│   ├── Foundation/
│   └── Database/          # Dockerfile SQL Server + scripts d'initialisation
├── docker/
│   └── README.md          # commandes de build et de push, convention de tags
├── helm/
│   └── gigs/              # LE chart de l'application (sans contrôleur d'ingress)
│       ├── Chart.yaml
│       ├── values.yaml
│       └── templates/
│           ├── data/      # sql-data, user-data, rabbitmq
│           ├── apps/      # web, applicants-api, jobs-api, identity-api
│           ├── ingress.yaml, hpa.yaml, configmap.yaml, secrets.yaml
│           └── networkpolicies.yaml, rbac.yaml
├── security/
│   └── tls/README.md      # commande openssl (aucune clé privée commitée)
├── monitoring/            # values kube-prometheus-stack, dashboard Grafana
├── logging/               # Elasticsearch, Kibana, values Fluent Bit, export Kibana
├── scripts/
│   ├── cluster-up.sh      # crée le cluster de zéro
│   └── load-test.sh       # test de charge pour le HPA
└── docs/
    ├── architecture.png   # schéma exigé
    ├── captures/          # preuves : HPA, Prometheus, Kibana, HTTPS, NetworkPolicy
    └── soutenance/
```

## 6. Répartition du travail

Chaque membre porte une partie de bout en bout et la présente à l'oral. Chaque partie contient au moins 50 % de technique, comme l'exige le sujet. Les noms sont à renseigner dans `AUTHORS.TXT`.

| Partie | Thème | Livre |
| --- | --- | --- |
| P1 | Conteneurs et registry | Dockerfiles corrigés, 5 images privées, `docker/README.md`, valeurs et tests du chart Helm |
| P2 | Kubernetes | `scripts/cluster-up.sh`, templates du chart (Deployments, StatefulSet, Services, Ingress), ressources, sondes, affinités, HPA + test de charge |
| P3 | Sécurité et métriques | Certificat TLS, Secrets, RBAC, NetworkPolicies, metrics-server, Prometheus, requêtes de démo |
| P4 | Logs et documentation | Pile EFK, dashboard et recherche d'erreurs Kibana, schéma, README, AUTHORS.TXT, soutenance |

## 7. Les étapes du projet

Chaque phase se termine par une **porte** : un test simple. Tant qu'elle n'est pas franchie, on ne passe pas à la suite.

| Phase | Dates | Contenu | Porte de sortie |
| --- | --- | --- | --- |
| 1. Fondations | 9 au 13 déc. | Dépôt GitHub, outils installés, machine de démo choisie, images corrigées et poussées, cluster lancé | 5 images privées sur Docker Hub, `kubectl get nodes` OK |
| 2. App sur Kubernetes | 14 au 21 déc. | Chart Helm (données, 3 API, web, Secrets, Ingress HTTPS), Prometheus et EFK installés | https://gigs.local affiche les offres d'emploi |
| 3. Compléments | 22 déc. au 2 janv. | Sondes, affinités, HPA + test de charge, RBAC, NetworkPolicies, Kibana, requêtes Prometheus | Chaque exigence démontrée, captures dans `docs/captures/` |
| 4. Finition | 3 au 8 janv. | README final, schéma, AUTHORS.TXT, test complet sur cluster vierge, répétition de 20 min | Un membre redéploie tout seul en suivant ce README |
| 5. Gel | 9 et 10 janv. | Plus de changement, vidéo de secours, mail de rendu | Mail envoyé |
| Soutenance | 11 janv., 9h30 | 20 minutes, démo, questions | Tous présents |

## 8. Installer les outils (Ubuntu)

```bash
sudo apt update && sudo apt install -y git gh curl openssl
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER && newgrp docker
sudo snap install kubectl --classic
sudo snap install helm --classic
curl -LO https://storage.googleapis.com/minikube/releases/latest/minikube-linux-amd64
sudo install minikube-linux-amd64 /usr/local/bin/minikube && rm minikube-linux-amd64
sudo apt install -y hey            # test de charge
gh auth login && docker login
```

Vérifier : `git --version && docker run --rm hello-world && kubectl version --client && helm version && minikube version`

**Machine de démo :** prévoir au moins 16 Go de RAM et un processeur x86 (SQL Server 2017 et .NET Core 2.1 n'existent pas pour les puces ARM).

## 9. Builder et pousser les images

Tester d'abord l'application en local :

```bash
cd src
docker compose up --build        # puis ouvrir http://localhost:8080
```

Construire et pousser les 5 images (depuis `src/`) :

```bash
export HUB=<compte-docker-hub>
export V=1.0.0
docker build -f Web/Dockerfile                     -t $HUB/gigs-web:$V .
docker build -f Services/Applicants.Api/Dockerfile -t $HUB/gigs-applicants-api:$V .
docker build -f Services/Jobs.Api/Dockerfile       -t $HUB/gigs-jobs-api:$V .
docker build -f Services/Identity.Api/Dockerfile   -t $HUB/gigs-identity-api:$V .
docker build -f Database/Dockerfile Database/      -t $HUB/gigs-sql-data:$V
for app in web applicants-api jobs-api identity-api sql-data; do docker push $HUB/gigs-$app:$V; done
```

Convention de tags : `<compte>/gigs-<app>:<version>`, jamais `latest` seul. Détails dans [`docker/README.md`](docker/README.md).

## 10. Déployer sur un cluster vierge

```bash
# 1. Créer le cluster (minikube + Calico + ingress + metrics-server)
./scripts/cluster-up.sh

# 2. Autoriser le cluster à télécharger les images privées
kubectl create secret docker-registry regcred -n gigs \
  --docker-server=https://index.docker.io/v1/ \
  --docker-username=$HUB --docker-password=<jeton-docker-hub>

# 3. Certificat HTTPS auto-signé
openssl req -x509 -nodes -days 365 -newkey rsa:2048 -keyout tls.key -out tls.crt \
  -subj "/CN=gigs.local" -addext "subjectAltName=DNS:gigs.local"
kubectl create secret tls gigs-tls --cert=tls.crt --key=tls.key -n gigs

# 4. Installer l'application
helm install gigs helm/gigs -n gigs --set sql.saPassword='<mot-de-passe-fort>'

# 5. Installer la surveillance
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm install monitoring prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace -f monitoring/kube-prometheus-values.yaml

# 6. Installer les logs
kubectl create namespace logging
kubectl apply -f logging/elasticsearch.yaml -f logging/kibana.yaml
helm repo add fluent https://fluent.github.io/helm-charts
helm install fluent-bit fluent/fluent-bit -n logging -f logging/fluent-bit-values.yaml
```

> Ces commandes décrivent l'architecture cible. Elles seront vérifiées et complétées au fil des phases.

## 11. Accéder aux applications

| Application | Accès |
| --- | --- |
| Site web | `echo "$(minikube ip) gigs.local" \| sudo tee -a /etc/hosts`, puis https://gigs.local (certificat auto-signé : accepter l'avertissement) |
| Prometheus | `kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090`, puis http://localhost:9090 |
| Grafana | `kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80`, puis http://localhost:3000 |
| Kibana | `kubectl port-forward -n logging svc/kibana 5601`, puis http://localhost:5601 |
| RabbitMQ (admin) | `kubectl port-forward -n gigs svc/rabbitmq 15672`, puis http://localhost:15672 |

## 12. Vérifier l'état du cluster

```bash
kubectl get nodes
kubectl get all -n gigs -o wide          # pods, services, nœud de chaque pod
kubectl describe pod <pod> -n gigs       # détails et événements d'un pod
kubectl logs deploy/jobs-api -n gigs     # logs d'une application
kubectl top nodes && kubectl top pods -n gigs
kubectl get hpa -n gigs -w               # autoscaling en direct
kubectl auth can-i list pods -n gigs --as=system:serviceaccount:gigs:identity-api-sa   # doit répondre no
```

Dans Prometheus, la page **Status > Targets** doit montrer toutes les cibles « UP ». Dans Kibana, la data view `gigs-logs-*` montre les logs de toutes les applications.

## 13. Règles Git de l'équipe

- **Personne ne pousse directement sur `main`.** Une branche par tâche, puis une Pull Request relue par un autre membre.
- Branches : `type/partie-sujet`, par exemple `feat/p2-hpa`, `fix/p1-sql-startup`, `docs/p4-readme`.
- Commits : `type(scope): message à l'impératif`, par exemple `feat(helm): ajoute le HPA de jobs-api`. Types : `feat`, `fix`, `docs`, `chore`. Scopes : `docker`, `helm`, `security`, `monitoring`, `logging`, `docs`.

```bash
git switch main && git pull
git switch -c feat/p2-hpa
# ... travail ...
git add . && git commit -m "feat(helm): ajoute le HPA de jobs-api"
git pull --rebase origin main
git push -u origin feat/p2-hpa
gh pr create --fill --base main
```

**Ne jamais pousser** : `tls.key`, mots de passe, jetons Docker Hub, `kubeconfig`, dossiers `bin/` et `obj/`.

## 14. Avancement

- [x] Dépôt GitHub et arborescence
- [x] Code fourni copié dans `src/`
- [ ] Dockerfiles corrigés (SQL Server : mot de passe et attente au démarrage)
- [ ] 5 images privées sur Docker Hub
- [ ] Cluster minikube + Calico + ingress + metrics-server
- [ ] Chart Helm : données, API, web, Ingress HTTPS
- [ ] Requests, limits, sondes et affinités sur chaque pod
- [ ] HPA + test de charge
- [ ] ServiceAccount + RBAC
- [ ] NetworkPolicies
- [ ] Prometheus, kube-state-metrics, métriques du plan de contrôle
- [ ] EFK, dashboard Kibana et recherche d'erreurs
- [ ] Schéma d'architecture `docs/architecture.png`
- [ ] AUTHORS.TXT
- [ ] Test complet sur cluster vierge

## 15. Auteurs

Voir [`AUTHORS.TXT`](AUTHORS.TXT).
