#!/bin/bash
# Crée le cluster de zéro : 3 noeuds, Calico, Ingress, metrics-server
set -euo pipefail
sudo sysctl -w fs.inotify.max_user_instances=1024 fs.inotify.max_user_watches=524288

# les options extra-config exposent les métriques du plan de contrôle à Prometheus
minikube start --driver=docker --nodes=3 --cpus=4 --memory=6g \
  --kubernetes-version=v1.35.0 --cni=calico \
  --extra-config=controller-manager.bind-address=0.0.0.0 \
  --extra-config=scheduler.bind-address=0.0.0.0 \
  --extra-config=etcd.listen-metrics-urls=http://0.0.0.0:2381

minikube addons enable ingress
minikube addons enable metrics-server
minikube addons enable storage-provisioner-rancher

kubectl wait --for=condition=Ready nodes --all --timeout=300s
kubectl -n ingress-nginx rollout status deploy/ingress-nginx-controller --timeout=300s
kubectl -n kube-system rollout status deploy/metrics-server --timeout=300s

kubectl create namespace gigs --dry-run=client -o yaml | kubectl apply -f -
