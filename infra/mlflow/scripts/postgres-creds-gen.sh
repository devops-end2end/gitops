kubectl create secret generic postgresql-credentials \
  -n mlflow \
  --from-literal=POSTGRES_DB=mlflow \
  --from-literal=POSTGRES_USER=mlflow \
  --from-literal=POSTGRES_PASSWORD="$(openssl rand -hex 32)"
