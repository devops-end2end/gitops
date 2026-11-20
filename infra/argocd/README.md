# GitOps with ArgoCD

## What is GitOps?

GitOps is an operational model where **Git is the single source of truth** for the desired state of infrastructure and applications. All changes are made via pull requests to a Git repository. An automated operator continuously reconciles the live cluster state with what is declared in Git — if the cluster drifts, the operator corrects it.

Key principles:
- **Declarative** — desired state is described in YAML, not imperative commands
- **Versioned** — every change is traceable via Git history
- **Automated** — an operator continuously reconciles live state to match Git
- **Self-healing** — drift or manual changes to the cluster are automatically reverted

---

## What is ArgoCD?

[ArgoCD](https://argo-cd.readthedocs.io) is a declarative, GitOps continuous delivery operator for Kubernetes. It watches a Git repository and ensures the cluster state matches the declared manifests.

### How ArgoCD Works

```mermaid
flowchart TD
    DEV["Developer\n(PR Merge)"] -->|push to| GIT[("gitops\nGit Repo")]
    GIT -->|polls / webhook| ARGO["ArgoCD Controller\n(argocd ns)"]
    ARGO -->|compares desired vs live| K8S["Kubernetes Cluster"]
    ARGO -->|applies diff| K8S
    K8S -->|drift detected| ARGO
    ARGO -->|self-heal / prune| K8S

    subgraph CI ["GitHub Actions Pipeline (App Repo)"]
        PIPE["Deployment Workflow"] -->|creates ArgoCD Application| ARGO
        PIPE -->|watches sync status| ARGO
        ARGO -->|sync result| PIPE
    end

    subgraph Secrets ["Secrets Integration (ESO)"]
        SSM[("AWS SSM\nParameter Store")] -->|sync| ESO["External Secrets Operator"]
        ESO -->|creates| REGCRED["argocd repo secret\n(gitops-repo-secret)"]
        REGCRED -->|auto-registered| ARGO
    end
```

### Key Concepts

| Concept | Description |
|---|---|
| **Application** | An ArgoCD CRD that maps a Git path to a cluster namespace |
| **Project** | Logical grouping of Applications with access policies |
| **Sync** | The act of applying Git state to the cluster |
| **Self-Heal** | Automatically corrects cluster drift back to Git state |
| **Prune** | Removes resources from the cluster that were deleted from Git |

---

## The GitOps Monorepo

The `gitops` repo is the single Kustomize monorepo for all services and components across all environments and datacenters. All cluster resources — ArgoCD itself, ESO, Crossplane, application workloads — are declared here.

```
gitops/
├── components/
│   ├── argocd/           # ArgoCD install + config
│   ├── external-secrets-operator/
│   ├── crossplane/
│   └── <service>/               
└── applications/         # Per-service manifests 
```

ArgoCD manages itself from this repo. Once bootstrapped, all subsequent changes flow through Git.

---

## Repository Structure

```
argocd/
├── base/                        # Shared base Kustomize layer
├── overlays/
│   └── eks-a/                   # Environment/cluster-specific overlay
│       ├── kustomization.yaml   # Helm chart + resources
│       ├── values.yaml          # ArgoCD Helm values
│       ├── gateway.yaml         # Gateway API HTTPRoute for UI access
│       ├── gitops-repo-externalsecret.yaml  # Repo credentials via ESO
│       └── namespace.yaml
├── release-configs/
│   └── lab1-app.yaml            # ArgoCD Application pointing to this overlay
├── install.sh                   # Bootstrap: initial Kustomize install
└── post-install.sh              # Post-bootstrap: CLI login + token generation
```

---

## Prerequisites — GitHub PAT Tokens

Two GitHub Personal Access Tokens (PATs) are required. Both are **fine-grained PATs** created under:

> **GitHub → Personal Settings → Developer Settings → Personal Access Tokens → Fine-grained tokens**

---

### Token 1 — GitOps Repo Token

This token allows ArgoCD to clone and watch the `gitops` repository.

**Setup:**

1. Generate a fine-grained PAT scoped to the **`gitops`** repo with **Contents: Read** permission
2. Store the token in AWS SSM Parameter Store:
   ```bash
   aws ssm put-parameter \
     --name "/lab1/home1/argocd/gitops-repo-token" \
     --type "SecureString" \
     --value "<token>" \
     --region us-east-1
   ```
3. The [`gitops-repo-externalsecret.yaml`](./overlays/eks-a/gitops-repo-externalsecret.yaml) ESO manifest syncs the token from SSM and creates a Kubernetes Secret annotated so ArgoCD automatically registers the repo:

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: gitops-repo-externalsecret
  namespace: argocd
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: aws-parameter-store
    kind: ClusterSecretStore
  target:
    name: gitops-repo-secret
    creationPolicy: Owner
    template:
      metadata:
        labels:
          argocd.argoproj.io/secret-type: repository  # ArgoCD auto-registers this repo
      type: Opaque
      data:
        type: "git"
        url: "https://github.com/devops-end2end/gitops.git"
        name: gitops
        username: "git"
        password: "{{ .GITOPS_REPO_TOKEN }}"
  data:
    - secretKey: GITOPS_REPO_TOKEN
      remoteRef:
        key: "/lab1/home1/argocd/gitops-repo-token"
```

> [!IMPORTANT]
> No manual repo registration in the ArgoCD UI is needed. The `argocd.argoproj.io/secret-type: repository` label on the generated Secret tells the ArgoCD controller to automatically pick it up as a repository credential.

---

### Token 2 — Deployment Pipeline Token

This token allows GitHub Actions workflows in **application repos** to interact with the ArgoCD API — creating `Application` resources, watching sync status, and surfacing real-time deployment feedback in the pipeline.

> [!NOTE]
> For **paid GitHub accounts**, this variable can be set at the **org level** (`Settings → Secrets and variables → Actions`) so every repo inherits it automatically.
> For **personal accounts**, the variable must be added to each repo that runs the deployment workflow.

**Variable name:** `ARGOCD_AUTH_TOKEN`

**Setup:** See [Post-Installation](#post-installation) below — the token is generated via the ArgoCD CLI after the `github-actions` service account is created.

---

## Installation

### Step 1 — Bootstrap ArgoCD

ArgoCD is bootstrapped once via Kustomize directly. This installs the Helm chart and applies the initial cluster resources (namespace, gateway, repo ExternalSecret).

```bash
cd gitops/components/argocd
./install.sh
```

Which runs:

```bash
kustomize build --enable-helm overlays/eks-a | kubectl apply --server-side -f -
```

The overlay installs:
- ArgoCD via the `argo-cd` Helm chart (v10.3.0 → ArgoCD v3.x)
- The `argocd` namespace
- The Gateway API `HTTPRoute` for UI access at `argocd.local`
- The `gitops-repo-externalsecret` — ESO syncs the repo token and registers the repo with ArgoCD

### Step 2 — Bootstrap the App of Apps

Once ArgoCD is running and the gitops repo is registered, deploy the self-managing ArgoCD Application:

```bash
kubectl apply -n argocd -f release-configs/lab1-app.yaml
```

This creates an ArgoCD `Application` pointing at `components/argocd/overlays/eks-a` in the gitops repo. From this point, **ArgoCD manages itself** — any change to the overlay merged to Git is automatically applied.

```yaml
# release-configs/lab1-app.yaml
spec:
  source:
    repoURL: https://github.com/devops-end2end/gitops.git
    targetRevision: HEAD
    path: components/argocd/overlays/eks-a
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
```

---

## Post-Installation

Run [`post-install.sh`](./post-install.sh) to log in via the ArgoCD CLI and generate the `github-actions` service account token:

```bash
./post-install.sh
```

```bash
# Retrieves the initial admin password
PW=$(kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d)

# CLI login via port-forward
argocd login --port-forward --port-forward-namespace argocd \
  --username admin --password "$PW" --plaintext --grpc-web

# Generate CI/CD token for the github-actions account
argocd --port-forward --port-forward-namespace argocd \
  account generate-token --account github-actions
```

Copy the printed token and add it as `ARGOCD_AUTH_TOKEN` to your application repos (or at the GitHub org level for paid accounts).

> [!NOTE]
> The `github-actions` account and its RBAC role are defined in [`values.yaml`](./overlays/eks-a/values.yaml). It has permissions to manage `Applications` and `ApplicationSets` in all projects.

### Access the ArgoCD UI

```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Then open [https://localhost:8080](https://localhost:8080). Username: `admin`. Retrieve the initial password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d; echo
```

---

## How the GitOps Deployment Flow Works

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant AppRepo as App Repo (GitHub)
    participant GitOps as gitops Repo (GitHub)
    participant GHA as GitHub Actions
    participant Argo as ArgoCD
    participant K8s as Kubernetes

    Dev->>AppRepo: Merge PR to main
    AppRepo->>GHA: Trigger deployment workflow
    GHA->>GHA: Build & push container image
    GHA->>GitOps: Update image tag in manifests\n(using GITOPS_PAT)
    GHA->>Argo: kubectl apply Application\n(using ARGOCD_AUTH_TOKEN)
    Argo->>GitOps: Poll for changes
    Argo->>K8s: Apply diff (sync)
    K8s-->>Argo: Sync status
    Argo-->>GHA: Sync result / health status
    GHA-->>AppRepo: Report deployment success/failure
```

### Token Usage Summary

| Token | Variable | Used By | Purpose |
|---|---|---|---|
| GitOps Repo PAT | Stored in SSM → ESO | ArgoCD controller | Clone & watch the `gitops` repo |
| Deployment Pipeline PAT | `GITOPS_PAT` (repo/org var) | GitHub Actions | Write image tags to `gitops` repo |
| ArgoCD API Token | `ARGOCD_AUTH_TOKEN` (repo/org var) | GitHub Actions | Create Applications, watch sync |

---

## References

- [ArgoCD Docs](https://argo-cd.readthedocs.io/en/stable/)
- [ArgoCD Helm Chart](https://artifacthub.io/packages/helm/argo/argo-cd)
- [ArgoCD Repository Credentials](https://argo-cd.readthedocs.io/en/stable/operator-manual/declarative-setup/#repositories)
- [App of Apps Pattern](https://argo-cd.readthedocs.io/en/stable/operator-manual/cluster-bootstrapping/)
- [External Secrets Operator README](../external-secrets-operator/README.md)

## Retrieve Initial admin Password
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d; echo

## Access the Argo CD UI Locally
kubectl port-forward svc/argocd-server -n argocd 8080:443

## Generate token for CI/CD integration
argocd --port-forward --port-forward-namespace argocd account generate-token --account github-actions

## Post Install Step Generate token for CI/CD integration
PW=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d; echo)
ACMD="argocd --port-forward --port-forward-namespace argocd "
 
argocd login --port-forward --port-forward-namespace argocd \
  --username admin \
  --password "$PW" \
  --plaintext \
  --grpc-web

echo "Token for CI/CD integrations.  Update repository variable ARGOCD_AUTH_TOKEN"
$ACMD account generate-token --account github-actions

 
