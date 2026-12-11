#!/bin/bash
# Usage : ./scripts/load-test.sh [durée] [utilisateurs simultanés]
set -euo pipefail
hey -z "${1:-4m}" -c "${2:-80}" -host gigs.local "https://$(minikube ip)/"
