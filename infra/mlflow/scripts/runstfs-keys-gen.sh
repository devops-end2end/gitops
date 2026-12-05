kubectl create secret generic rustfs-credentials \
  -n mlflow \
  --from-literal=RUSTFS_ACCESS_KEY="$(openssl rand -hex 16)" \
  --from-literal=RUSTFS_SECRET_KEY="$(openssl rand -hex 32)"
