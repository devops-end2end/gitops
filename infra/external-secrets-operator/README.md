# External Secrets Operator (ESO)

## What is ESO?

[External Secrets Operator](https://external-secrets.io) is a Kubernetes operator that integrates external secret management systems — such as **AWS SSM Parameter Store**, AWS Secrets Manager, HashiCorp Vault, GCP Secret Manager, and others — with Kubernetes. It reads values from an external provider and automatically syncs them into native Kubernetes `Secret` objects.

This removes the need to store sensitive values directly in Git or manage secrets manually in-cluster. Secrets are sourced from a trusted external store and kept in sync on a configurable interval.

---

## Architecture

```mermaid
flowchart TD
    A[("AWS SSM\nParameter Store")] -->|reads secret value| B["ESO Controller\n(external-secrets ns)"]
    B -->|creates/updates| C["Kubernetes Secret\n(target namespace)"]
    D["ClusterSecretStore\naws-parameter-store"] -->|provides auth + config| B
    E["ExternalSecret\n(app namespace)"] -->|references| D
    E -->|defines mapping| B
    C -->|mounted as env / volume| F["Application Pod"]
```

### Key Resources

| Resource | Kind | Description |
|---|---|---|
| [`cluster-secret-store.yaml`](./cluster-secret-store.yaml) | `ClusterSecretStore` | Cluster-wide provider config pointing to AWS SSM Parameter Store |
| `ExternalSecret` | per-app manifest | Declares which SSM parameter maps to which Kubernetes Secret key |
| `aws-ssm-credentials` | `Secret` (manual) | AWS credentials used by ESO to authenticate with SSM |

---

## How It Works

1. An `ExternalSecret` resource is applied to a namespace.
2. ESO reads the `ClusterSecretStore` (`aws-parameter-store`) to determine how to authenticate with AWS SSM.
3. ESO fetches the value from the specified SSM parameter path.
4. ESO creates (or updates) a Kubernetes `Secret` in the target namespace.
5. The secret is refreshed automatically on the configured `refreshInterval`.

---

## Installation

### Prerequisites

- `kubectl` configured against your cluster
- AWS credentials available at `~/.aws/credentials` under the `[default]` profile
- `kustomize` with Helm support (`--enable-helm`)

### Steps

Run the bootstrap script to create the namespace, seed the AWS credential secret, and apply the Helm chart + CRDs via Kustomize:

```bash
cd gitops/infra/external-secrets-operator
kubectl apply -f release-configs/test.yaml -n argocd
```

The script performs the following:

```bash
# 1. Create the namespace
kubectl create -f namespace.yaml

# 2. Create the AWS credential secret from local ~/.aws/credentials
kubectl create secret generic aws-ssm-credentials -n external-secrets \
  --from-literal=aws_access_key_id="<AWS_ACCESS_KEY_ID>" \
  --from-literal=aws_secret_access_key="<AWS_SECRET_ACCESS_KEY>"

# 3. Deploy ESO via ArgoCD
kubectl apply -n argocd -f release-configs/lab1-app.yaml 
```

> [!IMPORTANT]
> The `aws-ssm-credentials` Secret is created **imperatively** and intentionally excluded from GitOps. Never commit AWS credentials to this repository.

---

## ClusterSecretStore

The [`cluster-secret-store.yaml`](./cluster-secret-store.yaml) defines a cluster-scoped store that all namespaces can reference:

```yaml
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata:
  name: aws-parameter-store
spec:
  provider:
    aws:
      service: ParameterStore
      region: us-east-1
      auth:
        secretRef:
          accessKeyIDSecretRef:
            name: aws-ssm-credentials
            namespace: external-secrets
            key: aws_access_key_id
          secretAccessKeySecretRef:
            name: aws-ssm-credentials
            namespace: external-secrets
            key: aws_secret_access_key
```

---

## Usage

### Prerequisites — Create the Parameter in AWS SSM (Manual Step)

> [!IMPORTANT]
> **Creating the key/value in AWS SSM Parameter Store is a manual prerequisite.**
> ESO reads from SSM but does not create parameters. Each secret must be pre-provisioned in SSM before an `ExternalSecret` can reference it.

For example, to store an API key for **Acme Analytics** service:

```bash
aws ssm put-parameter \
  --name "/lab1/home1/acme-analytics/api-key" \
  --type "SecureString" \
  --value "<your-secret-value>" \
  --region us-east-1
```

Use a consistent naming convention for parameter paths, e.g.:

```
/<environment>/<datacenter>/<app>/<secret-name>
```

---

### Defining an ExternalSecret

Once the parameter exists in SSM, create an `ExternalSecret` manifest in your application's namespace to sync it into a Kubernetes `Secret`.

#### Example — Acme Analytics API Key

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: acme-analytics-externalsecret
  namespace: acme-app
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: aws-parameter-store      # References the ClusterSecretStore
    kind: ClusterSecretStore
  target:
    name: acme-analytics-secret    # Name of the Kubernetes Secret to create
    creationPolicy: Owner
    template:
      type: Opaque
      data:
        api_key: "{{ .ACME_API_KEY }}"            # Key in the resulting Secret
  data:
    - secretKey: ACME_API_KEY                     # Internal variable name used in template
      remoteRef:
        key: "/lab1/home1/acme-analytics/api-key" # SSM Parameter path
```

**What this creates:**

A Kubernetes `Secret` named `acme-analytics-secret` in the `acme-app` namespace with the following data:

```
api_key = <value from SSM /lab1/home1/acme-analytics/api-key>
```

The secret is refreshed every **1 hour**.

---

### Field Reference

| Field | Description |
|---|---|
| `refreshInterval` | How often ESO polls SSM for changes (e.g., `1h`, `5m`, `0` = never) |
| `secretStoreRef.name` | Name of the `ClusterSecretStore` or `SecretStore` to use |
| `target.name` | Name of the Kubernetes `Secret` that will be created |
| `target.creationPolicy` | `Owner` — ESO owns and manages the lifecycle of the Secret |
| `target.template` | Optional Go template to reshape the secret data |
| `data[].secretKey` | Variable name used within the template |
| `data[].remoteRef.key` | Full path of the SSM parameter |

---

### Checking Sync Status

After applying an `ExternalSecret`, verify it synced successfully:

```bash
# Check ExternalSecret status
kubectl get externalsecret -n acme-app

# Detailed status and last sync time
kubectl describe externalsecret acme-analytics-externalsecret -n acme-app

# Confirm the Kubernetes Secret was created
kubectl get secret acme-analytics-secret -n acme-app
```

A healthy sync will show `READY: True` and `STATUS: SecretSynced`.

---

## Directory Structure

```
external-secrets-operator/
├── release-configs/           # ArgoCD release configs
├── cluster-secret-store.yaml  # ClusterSecretStore for AWS SSM
├── install.sh                 # Bootstrap script
├── kustomization.yaml         # Kustomize entry point (Helm + resources)
├── namespace.yaml             # external-secrets namespace definition
└── README.md
```

---

## References

- [External Secrets Operator Docs](https://external-secrets.io/latest/)
- [AWS SSM Parameter Store Provider](https://external-secrets.io/latest/provider/aws-parameter-store/)
- [ExternalSecret API Reference](https://external-secrets.io/latest/api/externalsecret/)
- [ClusterSecretStore API Reference](https://external-secrets.io/latest/api/clustersecretstore/)
