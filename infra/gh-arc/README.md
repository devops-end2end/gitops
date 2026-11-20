# GitHub Actions Runner Controller (ARC)

[![GitHub Actions](https://img.shields.io/badge/GitHub%20Actions-Runner%20Scale%20Sets-2088FF.svg?logo=github-actions&logoColor=white)](https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners-with-actions-runner-controller)
[![Helm](https://img.shields.io/badge/Helm%20OCI-0.15.1-0F1689.svg?logo=helm&logoColor=white)](https://github.com/actions/actions-runner-controller)
[![Argo CD](https://img.shields.io/badge/GitOps-Argo%20CD-orange.svg?logo=argo)](https://argo-cd.readthedocs.io/)
[![External Secrets](https://img.shields.io/badge/Secrets-ESO%20%2B%20AWS%20SSM-yellow.svg)](https://external-secrets.io/)
[![Docker in Docker](https://img.shields.io/badge/Container%20Mode-DinD-2496ED.svg?logo=docker&logoColor=white)](https://github.com/actions/actions-runner-controller)

This component deploys and manages **GitHub Actions Runner Controller (ARC)** using the modern **Autoscaling Runner Scale Sets** architecture. It provides dynamically scalable, ephemeral self-hosted GitHub Actions runners inside the Kubernetes cluster for the [`devops-end2end`](https://github.com/devops-end2end) GitHub organization.

---

## Table of Contents

- [Overview & Architecture](#overview--architecture)
  - [Autoscaling Runner Scale Sets](#autoscaling-runner-scale-sets)
  - [Namespace Separation](#namespace-separation)
  - [Architecture Diagram](#architecture-diagram)
- [Directory Structure](#directory-structure)
- [Prerequisites & Authentication](#prerequisites--authentication)
  - [1. GitHub Personal Access Token (PAT)](#1-github-personal-access-token-pat)
  - [2. Store Token in AWS SSM Parameter Store](#2-store-token-in-aws-ssm-parameter-store)
  - [3. External Secrets Operator (ESO) Flow](#3-external-secrets-operator-eso-flow)
- [Deployment Guide](#deployment-guide)
  - [Option A: GitOps Deployment via Argo CD (Recommended)](#option-a-gitops-deployment-via-argo-cd-recommended)
  - [Option B: Manual / Bootstrap via Kustomize](#option-b-manual--bootstrap-via-kustomize)
- [Workload Usage in GitHub Actions](#workload-usage-in-github-actions)
- [Configuration Reference (`values.yaml`)](#configuration-reference-valuesyaml)
- [Argo CD Tuning & GitOps Considerations](#argo-cd-tuning--gitops-considerations)
- [Verification & Troubleshooting](#verification--troubleshooting)
- [References](#references)

---

## Overview & Architecture

### Autoscaling Runner Scale Sets

Rather than managing static virtual machines or long-lived pods, ARC leverages GitHub's Runner Scale Set architecture (`gha-runner-scale-set-controller` and `gha-runner-scale-set`):

- **Ephemeral Execution:** Every job executes inside a clean, isolated Kubernetes pod that terminates immediately after job completion.
- **Dynamic Autoscaling:** Scales on demand from a minimum of **1** standby runner up to **10** concurrent runners based on active GitHub Actions workflow queues.
- **Docker-in-Docker (DinD):** Runners operate in `dind` mode, allowing CI workflows to build, test, and package Docker container images within the pod.
- **Amazon ECR Integration:** Workload pods inherit `ecr-docker-secret` for authenticating against private Amazon ECR registries during CI builds.

### Namespace Separation

The deployment is decoupled into two dedicated namespaces to enforce strict security boundaries and RBAC isolation:

| Namespace | Role | Resources |
|---|---|---|
| **`arc-systems`** | Controller Control Plane | `gha-runner-scale-set-controller` deployment, CRDs, and cluster RBAC (`arc-controller-gha-rs-controller`) |
| **`arc-runners`** | Runner Execution Plane | Scale set listener, ephemeral runner pods, `ExternalSecret`, and runner access secret (`github-token`) |

### Architecture Diagram

```mermaid
flowchart TD
    subgraph GitHub ["GitHub Cloud (devops-end2end)"]
        GHA["GitHub Actions Workflow\nruns-on: devops-end2end-runners"]
        QUEUE[("Job Queue")]
        GHA -->|queues job| QUEUE
    end

    subgraph Secrets ["Secrets Infrastructure"]
        SSM[("AWS SSM Parameter Store\n/lab1/home1/github-arc/github-arc-token")]
        CSS["ClusterSecretStore\n(aws-parameter-store)"]
        ESO["External Secrets Operator"]
        SEC["K8s Secret: github-token\n(namespace: arc-runners)"]

        SSM -->|reconciles| CSS
        CSS --> ESO
        ESO -->|creates/updates| SEC
    end

    subgraph Cluster ["Kubernetes Cluster"]
        subgraph ArcSystems ["Namespace: arc-systems"]
            CTRL["ARC Controller\n(gha-runner-scale-set-controller)"]
        end

        subgraph ArcRunners ["Namespace: arc-runners"]
            LISTENER["Scale Set Listener Pod\n(devops-end2end-runners)"]
            RUNNER["Ephemeral Runner Pod\n(DinD Container)"]
            ARS["AutoscalingRunnerSet CRD"]
            ECR_SEC["Secret: ecr-docker-secret"]
        end

        CTRL -->|manages lifecycle| ARS
        SEC -->|authenticates| LISTENER
        QUEUE <-->|HTTPS long poll / webhooks| LISTENER
        LISTENER -->|requests pod creation| CTRL
        CTRL -->|spawns| RUNNER
        ECR_SEC -->|imagePullSecrets| RUNNER
    end

    RUNNER -->|executes job & reports status| GitHub
```

---

## Directory Structure

```text
infra/gh-arc/
├── base/                                # Base shared definitions (reserved for common manifests)
├── overlays/
│   └── test/                            # Target environment overlay (test/lab1)
│       ├── controller/                  # Controller control plane overlay
│       │   ├── kustomization.yaml       # Pulls gha-runner-scale-set-controller v0.15.1 Helm chart
│       │   └── namespace.yaml           # Namespace: arc-systems
│       └── runner/                      # Runner scale set overlay
│           ├── kustomization.yaml       # Pulls gha-runner-scale-set v0.15.1 Helm chart
│           ├── namespace.yaml           # Namespace: arc-runners
│           ├── values.yaml              # Scale set configuration (org URL, scaling limits, DinD)
│           └── github-arc-externalsecret.yaml # ESO ExternalSecret syncing token from AWS SSM
└── release-configs/                     # Declarative Argo CD Applications
    ├── test-controller-app.yaml         # Argo CD Application for the ARC Controller
    └── test-runner-app.yaml             # Argo CD Application for the Runner Scale Set
```

---

## Prerequisites & Authentication

### 1. GitHub Personal Access Token (PAT)

ARC requires credentials to register runner scale sets with your GitHub organization.

Generate a **fine-grained PAT** or **classic PAT** on GitHub with the following minimum scopes:

- **Organization-level:** `admin:org` (to register organization-wide self-hosted runners under `https://github.com/devops-end2end`).
- If scoping to a specific repository: `repo` administration permissions.

### 2. Store Token in AWS SSM Parameter Store

Store the token securely in AWS SSM Parameter Store as a `SecureString`:

```bash
aws ssm put-parameter \
  --name "/lab1/home1/github-arc/github-arc-token" \
  --type "SecureString" \
  --value "<YOUR_GITHUB_PAT>" \
  --region us-east-1 \
  --overwrite
```

### 3. External Secrets Operator (ESO) Flow

The [`github-arc-externalsecret.yaml`](./overlays/test/runner/github-arc-externalsecret.yaml) manifest continuously synchronizes the token into the `arc-runners` namespace:

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: gh-arc-externalsecret
  namespace: arc-runners
spec:
  refreshInterval: 1h
  secretStoreRef:
    name: aws-parameter-store
    kind: ClusterSecretStore
  target:
    name: github-token
    creationPolicy: Owner
    template:
      type: Opaque
      data:
        github_token: "{{ .GITHUB_ARC_TOKEN }}"
  data:
    - secretKey: GITHUB_ARC_TOKEN
      remoteRef:
        key: "/lab1/home1/github-arc/github-arc-token"
```

> [!IMPORTANT]
> The target Kubernetes Secret name must match `githubConfigSecret` in [`values.yaml`](./overlays/test/runner/values.yaml) (configured as `github-token`).

---

## Deployment Guide

### Option A: GitOps Deployment via Argo CD (Recommended)

Both components have declarative Argo CD `Application` manifests located in `release-configs/`:

#### Step 1: Deploy the ARC Controller

Deploy the controller application first so that Custom Resource Definitions (CRDs) and controllers are ready:

```bash
kubectl apply -n argocd -f release-configs/test-controller-app.yaml
```

Wait for the controller to reach `Healthy` and `Synced` status in Argo CD:

```bash
kubectl wait --for=condition=Available deployment/arc-controller-gha-rs-controller -n arc-systems --timeout=120s
```

#### Step 2: Deploy the Runner Scale Set

Deploy the runner scale set application:

```bash
kubectl apply -n argocd -f release-configs/test-runner-app.yaml
```

Argo CD will automatically sync the `arc-runners` namespace, apply the `ExternalSecret`, render the Helm chart, and connect the listener pod to GitHub.

---

### Option B: Manual / Bootstrap via Kustomize

If bootstrapping outside of Argo CD using Kustomize (with Helm support enabled):

```bash
# 1. Apply the controller overlay with server-side apply
kustomize build --enable-helm overlays/test/controller | kubectl apply --server-side -f -

# 2. Apply the runner scale set overlay
kustomize build --enable-helm overlays/test/runner | kubectl apply --server-side -f -
```

---

## Workload Usage in GitHub Actions

To target this self-hosted autoscaling runner pool in any GitHub Actions workflow across the `devops-end2end` organization, configure `runs-on` to match `runnerScaleSetName`:

```yaml
name: CI Build & Container Package

on:
  push:
    branches: [ main ]
  pull_request:

jobs:
  build-and-test:
    name: Build Workload
    runs-on: devops-end2end-runners # <--- Targets this ARC runner scale set
    
    steps:
      - name: Checkout Source Code
        uses: actions/checkout@v4

      - name: Verify Docker in Docker
        run: |
          docker version
          docker info

      - name: Build Container Image
        run: |
          docker build -t app-service:${{ github.sha }} .
```

---

## Configuration Reference (`values.yaml`)

The runner scale set configuration in [`overlays/test/runner/values.yaml`](./overlays/test/runner/values.yaml):

```yaml
# GitHub Organization URL & Secret reference
githubConfigUrl: "https://github.com/devops-end2end"
githubConfigSecret: github-token

# Listener Autoscaling configuration
listenerConfig:
  scaler:
    burst: 100
    qps: 50

# Autoscaling boundaries
minRunners: 1                  # Keep 1 warm standby pod for fast job pickups
maxRunners: 10                 # Upper limit of concurrent pods

# Name registered with GitHub Actions
runnerScaleSetName: "devops-end2end-runners"

# Controller binding
controllerServiceAccount:
  name: arc-controller-gha-rs-controller
  namespace: arc-systems

# Container runtime mode
containerMode:
  type: "dind"                 # Docker-in-Docker enabled for image builds

# Workload pod template
template:
  spec:
    imagePullSecrets:
      - name: ecr-docker-secret # Pull credentials from ECR secret generator
```

---

## Argo CD Tuning & GitOps Considerations

When deploying ARC through Argo CD, specific configuration options are configured in the `Application` manifests to avoid common GitOps reconciliation issues:

### 1. `ServerSideApply=true`
ARC installs large Custom Resource Definitions (`AutoscalingRunnerSet`, `EphemeralRunner`, etc.) whose schema sizes exceed Kubernetes' client-side `kubectl.kubernetes.io/last-applied-configuration` annotation limit (262,144 bytes). Server-side apply avoids `metadata.annotations: Too long` errors.

### 2. `ignoreDifferences` on CRDs
The controller automatically populates default values into CRD schemas at runtime. Argo CD is configured to ignore differences on CRD `/spec` to prevent permanent `OutOfSync` states:
```yaml
ignoreDifferences:
  - group: apiextensions.k8s.io
    kind: CustomResourceDefinition
    name: autoscalinglisteners.actions.github.com
    jsonPointers:
      - /spec
```

### 3. `ignoreDifferences` on `listenerConfig`
The `AutoscalingRunnerSet` resource modifies internal listener attributes at runtime. The runner application ignores differences on:
```yaml
ignoreDifferences:
  - group: actions.github.com
    kind: AutoscalingRunnerSet
    jsonPointers:
      - /spec/listenerConfig
```

---

## Verification & Troubleshooting

### 1. Verify Secret Synchronization

Confirm that the GitHub token was pulled from AWS SSM:

```bash
kubectl get externalsecret gh-arc-externalsecret -n arc-runners
kubectl get secret github-token -n arc-runners
```
*Expected: `READY: True`, `STATUS: SecretSynced`.*

### 2. Verify Controller Health

Inspect the ARC controller pod running in `arc-systems`:

```bash
kubectl get pods -n arc-systems
kubectl logs -n arc-systems deployment/arc-controller-gha-rs-controller -c manager
```

### 3. Verify Runner Scale Set & Listener

Inspect the listener pod and active runner scale set:

```bash
# Check AutoscalingRunnerSet status
kubectl get autoscalingrunnersets -n arc-runners

# Check scale set listener pod
kubectl get pods -n arc-runners -l app.kubernetes.io/component=autoscaling-runner-set
```

### 4. Check Active Ephemeral Runners

Inspect active or running ephemeral runner pods during a workflow execution:

```bash
kubectl get ephemeralrunnersets,ephemeralrunners -n arc-runners
kubectl get pods -n arc-runners
```

### 5. Check Listener Logs for Connection Issues

If runners are not picking up queued jobs, check the listener pod logs:

```bash
kubectl logs -n arc-runners -l app.kubernetes.io/component=autoscaling-runner-set --tail=100
```

---

## References

- [GitHub Actions Runner Controller Documentation](https://docs.github.com/en/actions/hosting-your-own-runners/managing-self-hosted-runners-with-actions-runner-controller)
- [ARC Helm Charts Repository (ghcr.io)](https://github.com/actions/actions-runner-controller/tree/master/charts)
- [External Secrets Operator Documentation](https://external-secrets.io/)
- [Argo CD Application Reference](https://argo-cd.readthedocs.io/en/stable/operator-manual/declarative-setup/)

