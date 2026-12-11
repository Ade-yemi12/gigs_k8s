# Certificat TLS auto-signé (la clé n'est jamais commitée)

    mkdir -p ~/gigs-tls
    openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
      -keyout ~/gigs-tls/tls.key -out ~/gigs-tls/tls.crt \
      -subj "/CN=gigs.local" -addext "subjectAltName=DNS:gigs.local"
    kubectl create secret tls gigs-tls -n gigs \
      --cert="$HOME/gigs-tls/tls.crt" --key="$HOME/gigs-tls/tls.key"
