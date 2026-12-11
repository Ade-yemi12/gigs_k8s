#!/bin/bash
set -e

minikube start --driver=docker --nodes 2 --cpus 4 --memory 4096 --cni calico \
  --extra-config=kubelet.authentication-token-webhook=true \
  --extra-config=kubelet.authorization-mode=Webhook \
  --extra-config=scheduler.bind-address=0.0.0.0 \
  --extra-config=controller-manager.bind-address=0.0.0.0 \
  --extra-config=etcd.listen-metrics-urls=http://0.0.0.0:2381

minikube addons enable ingress
minikube addons enable metrics-server

kubectl get namespace gigs || kubectl create namespace gigs

kubectl get nodes
