# Crossplane

## What is Crossplane?

[Crossplane](https://www.crossplane.io) is a Kubernetes-native control plane framework that extends Kubernetes with the ability to **provision and manage cloud infrastructure** using the same declarative, GitOps-driven model used for application workloads. Instead of running `aws` CLI commands or using Terraform separately, Crossplane lets you define AWS resources (IAM roles, SSM parameters, S3 buckets, etc.) as Kubernetes manifests and manage them through ArgoCD like any other cluster resource.

<p align="center">
  <img src="image.png" alt="alt text">
</p>

Crossplane works via **Providers** — plugins that know how to talk to a specific cloud API. This install configures two AWS providers:

| Provider | Package | Purpose |
| --- | --- | --- |
| `provider-aws-iam` | `upbound/provider-aws-iam:v1.3.0` | Manage AWS IAM resources |
| `provider-aws-ssm` | `upbound/provider-aws-ssm:v1.3.0` | Manage AWS SSM Parameter Store resources |

---

## Architecture
<p align="center">
  <img src="image-3.png" alt="alt text">
</p>

```mermaid
flowchart TD
    GIT[("gitops Repo")] -->|ArgoCD sync| ARGO["ArgoCD"]
    ARGO -->|applies| CP["Crossplane\n(crossplane-system ns)"]

    CP -->|installs| IAM["provider-aws-iam"]
    CP -->|installs| SSM["provider-aws-ssm"]

    IAM & SSM -->|authenticate via| CREDS["aws-secret\n(K8s Secret)"]

    subgraph Secrets ["Credential Flow (ESO)"]
        SSMPARAM[("AWS SSM\n/lab1/home1/crossplane/aws-creds")] -->|sync| ESO["External Secrets Operator"]
        ESO -->|creates| CREDS
    end

    IAM -->|reconciles| AWSIAM[("AWS IAM\n(cloud)")]
    SSM -->|reconciles| AWSSSM[("AWS SSM\n(cloud)")]
```

### How It Works

1. ArgoCD syncs `components/crossplane` from the `gitops` repo
2. Crossplane is installed via Helm into `crossplane-system`
3. The two AWS Providers (`provider-aws-iam`, `provider-aws-ssm`) are registered as Crossplane `Provider` resources
4. ESO pulls the AWS credentials from SSM Parameter Store and creates the `aws-secret` Kubernetes Secret
5. The `ProviderConfig` (`aws-creds.yaml`) points both providers at `aws-secret` for authentication
6. Crossplane can now reconcile AWS resources declared as Kubernetes manifests

---

## Directory Structure

```
crossplane/
├── aws-creds.yaml          # ProviderConfig — points providers at the aws-secret
├── aws-iam-provider.yaml   # Provider — installs provider-aws-iam
├── aws-ssm-provider.yaml   # Provider — installs provider-aws-ssm
├── externalsecret.yaml     # ExternalSecret — syncs AWS creds from SSM
├── namespace.yaml          # crossplane-system namespace
├── kustomization.yaml      # Kustomize entry point (Helm + resources)
├── install.sh              # Bootstrap: registers ArgoCD Application
├── charts/                 # Helm chart cache (generated)
└── release-configs/
    └── lab1-app.yaml       # ArgoCD Application manifest

```

---

## Prerequisites — AWS Credentials in SSM (Manual Step)

> [!IMPORTANT]
> **The AWS credentials must be stored in SSM Parameter Store before deploying Crossplane.**
> The credential value must be in the [AWS credentials file format](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-files.html) that Crossplane providers expect.

Store the credentials as a `SecureString` parameter:

```bash
aws ssm put-parameter \
  --name "/lab1/home1/crossplane/aws-creds" \
  --type "SecureString" \
  --value "$(cat <<'EOF'
[default]
aws_access_key_id = <ACCESS_KEY_ID>
aws_secret_access_key = <SECRET_ACCESS_KEY>
EOF
)" \
  --region us-east-1

```

> [!NOTE]
> The value stored in SSM must be the raw INI-format credentials block, not individual key/value pairs. The ESO template injects it verbatim into the `creds` key of `aws-secret`, which is what the Upbound providers expect.

---

## Credential Flow
<p align="center">
  <img src="image-2.png" alt="alt text">
</p>

The [`externalsecret.yaml`](https://www.google.com/search?q=./externalsecret.yaml) ESO manifest syncs the credentials from SSM and creates the `aws-secret` Kubernetes Secret:

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: crossplane-aws-creds
  namespace: crossplane-system
spec:
  refreshInterval: "1h"
  secretStoreRef:
    name: aws-parameter-store
    kind: ClusterSecretStore
  target:
    name: aws-secret          # K8s Secret that Crossplane providers consume
    creationPolicy: Owner
    template:
      type: Opaque
      data:
        creds: "{{ .raw_value }}"   # Raw INI credentials block
  data:
    - secretKey: raw_value
      remoteRef:
        key: /lab1/home1/crossplane/aws-creds

```

The [`aws-creds.yaml`](https://www.google.com/search?q=./aws-creds.yaml) `ProviderConfig` then references that secret:

```yaml
apiVersion: aws.upbound.io/v1beta1
kind: ProviderConfig
metadata:
  name: default
spec:
  credentials:
    source: Secret
    secretRef:
      namespace: crossplane-system
      name: aws-secret
      key: creds

```

This `ProviderConfig` is named `default` and is automatically used by all `provider-aws-iam` and `provider-aws-ssm` managed resources unless overridden.

---

## Installation

### Via ArgoCD (Normal GitOps Flow)

Register the Crossplane ArgoCD `Application`. ArgoCD will then take over and keep Crossplane in sync with Git:

```bash
cd gitops/components/crossplane
./install.sh

```

Which runs:

```bash
kubectl apply -n argocd -f release-configs/lab1-app.yaml

```

The ArgoCD Application is configured with full automation:

```yaml
# release-configs/lab1-app.yaml
spec:
  source:
    repoURL: https://github.com/devops-end2end/gitops.git
    targetRevision: HEAD
    path: components/crossplane
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true

```

> [!IMPORTANT]
> **ESO must be running before Crossplane is deployed.** The `externalsecret.yaml` in this component depends on the `aws-parameter-store` ClusterSecretStore. If ESO is not yet installed, the `aws-secret` will not be created and Crossplane providers will fail to authenticate.

### Verifying the Install

Check that Crossplane and both providers are healthy:

```bash
# Crossplane core pods
kubectl get pods -n crossplane-system

# Installed providers
kubectl get providers

# ProviderConfig status
kubectl get providerconfig

# Confirm aws-secret was created by ESO
kubectl get secret aws-secret -n crossplane-system

```

A healthy provider will show `INSTALLED: True` and `HEALTHY: True`.

---

## Helm Configuration

Crossplane is installed via the [stable Helm chart](https://charts.crossplane.io/stable) (v1.20.0) with the following inline values:

```yaml
helmCharts:
  - name: crossplane
    repo: https://charts.crossplane.io/stable
    version: 1.20.0
    releaseName: crossplane
    namespace: crossplane-system
    valuesInline:
      args:
        - --debug
      resources:
        limits:
          cpu: 100m
          memory: 512Mi
        requests:
          cpu: 100m
          memory: 256Mi

```

---

## References

* [Crossplane Docs](https://docs.crossplane.io)
* [Upbound provider-aws-iam](https://marketplace.upbound.io/providers/upbound/provider-aws-iam)
* [Upbound provider-aws-ssm](https://marketplace.upbound.io/providers/upbound/provider-aws-ssm)
* [Crossplane ProviderConfig](https://docs.crossplane.io/latest/concepts/providers/)
* [External Secrets Operator README](https://www.google.com/search?q=../external-secrets-operator/README.md)
* [ArgoCD README](https://www.google.com/search?q=../argocd/README.md)