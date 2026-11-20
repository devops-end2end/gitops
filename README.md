# Kubernetes GitOps Platform

[![License: Unlicense](https://img.shields.io/badge/license-Unlicense-blue.svg)](./UNLICENSE)
[![GitOps: Argo CD](https://img.shields.io/badge/GitOps-Argo%20CD-orange.svg?logo=argo)](https://argo-cd.readthedocs.io/)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-EKS--A%20%7C%20BareMetal-326CE5.svg?logo=kubernetes&logoColor=white)](https://kubernetes.io/)
[![Kustomize](https://img.shields.io/badge/Config-Kustomize-blue.svg?logo=kubernetes)](https://kustomize.io/)
[![External Secrets](https://img.shields.io/badge/Secrets-ESO%20%2B%20AWS%20SSM-yellow.svg)](https://external-secrets.io/)

A declarative, enterprise-grade GitOps monorepo managing Kubernetes platform infrastructure, core cluster services, and multi-environment application delivery. Built on **Argo CD**, **Argo Rollouts**, **Kustomize**, **Kubernetes Gateway API (Envoy Gateway)**, **External Secrets Operator (ESO)**, and **Crossplane**, this repository serves as the single source of truth for desired cluster state.

---

## Table of Contents

- [Architecture & Operating Model](#architecture--operating-model)
  - [Core Principles](#core-principles)
  - [System Flow](#system-flow)
- [Repository Structure](#repository-structure)
- [Platform Components & Services](#platform-components--services)
- [Application Delivery Model](#application-delivery-model)
  - [Standard Application Layout](#standard-application-layout)
  - [Environment Promotion & CI/CD Integration](#environment-promotion--cicd-integration)
- [Networking & Ingress (Gateway API)](#networking--ingress-gateway-api)
- [Secrets Management & Dynamic ECR Rotation](#secrets-management--dynamic-ecr-rotation)
- [Cluster Bootstrap Guide](#cluster-bootstrap-guide)
  - [Prerequisites](#prerequisites)
  - [Step 1: Core Networking & Storage](#step-1-core-networking--storage)
  - [Step 2: External Secrets Operator](#step-2-external-secrets-operator)
  - [Step 3: Argo CD Bootstrap & Self-Management](#step-3-argo-cd-bootstrap--self-management)
  - [Step 4: Platform Infrastructure & Tools](#step-4-platform-infrastructure--tools)
- [Observability & Progressive Delivery](#observability--progressive-delivery)
- [License](#license)

---

## Architecture & Operating Model

### Core Principles

- **Git as Single Source of Truth:** Every resource—from low-level cluster networking and operators to application deployments and cloud infrastructure—is declaratively specified in Git.
- **Automated Reconciliation & Drift Detection:** Argo CD continuously monitors the live cluster against desired Git state, self-healing drift and pruning decommissioned resources.
- **Decoupled CI and CD:** GitHub Actions workflows in application repositories build and test containers, publishing images to Amazon ECR and updating image tags in GitOps overlays via pull requests or automated commits. CI never directly executes privileged `kubectl apply` commands against clusters.
- **Environment Parity via Kustomize:** Base manifests declare standard application topology, while overlays configure environment-specific differences (`test`, `prod`) without code duplication.
- **Zero In-Repo Secrets:** Sensitive material is never committed to Git. External Secrets Operator continuously synchronizes secrets from AWS Systems Manager (SSM) Parameter Store into native Kubernetes secrets.

### System Flow

```mermaid
flowchart TD
    subgraph GitRepositories ["Source Repositories (GitHub)"]
        APP_REPO["App Repos\n(Source Code + CI Workflows)"]
        GITOPS_REPO[("gitops Repo\n(Platform & App Manifests)")]
    end

    subgraph CI ["Continuous Integration (GitHub Actions)"]
        GHA["GHA Runner / gh-arc"]
        ECR[("Amazon ECR\nContainer Registry")]
        APP_REPO -->|push / PR| GHA
        GHA -->|1. Build & Push Image| ECR
        GHA -->|2. Update Tag in Overlay| GITOPS_REPO
    end

    subgraph SecretsControl ["Secrets & Cloud Infrastructure"]
        SSM[("AWS SSM\nParameter Store")]
        ESO["External Secrets Operator\n(ClusterSecretStore)"]
        GEN["ECR Token Generator\n(ClusterGenerator)"]
        SSM -->|syncs credentials| ESO
        ESO -->|generates auth tokens| GEN
    end

    subgraph ArgoCDControlPlane ["GitOps Control Plane (argocd ns)"]
        ARGO["Argo CD Controller"]
        APPSET["ApplicationSets\n(List & Git Generators)"]
        GITOPS_REPO -->|polls & reconciles| ARGO
        ARGO --> APPSET
    end

    subgraph ClusterRuntime ["Kubernetes Cluster (EKS-A / BareMetal)"]
        ENV_TEST["Namespace: test\n(Workloads + HTTPRoutes)"]
        ENV_PROD["Namespace: prod\n(Workloads + HTTPRoutes)"]
        GW["Envoy Gateway\n(Gateway API)"]
        METALLB["MetalLB\n(L2 Load Balancer)"]
        MON["Prometheus & Grafana\n(kube-prometheus-stack)"]
        ROLLOUTS["Argo Rollouts\n(Progressive Delivery)"]
        CP["Crossplane\n(AWS IAM & SSM Providers)"]
    end

    APPSET -->|reconciles| ENV_TEST
    APPSET -->|reconciles| ENV_PROD
    GEN -->|rotates dockerconfigjson| ENV_TEST
    GEN -->|rotates dockerconfigjson| ENV_PROD
    METALLB --> GW
    GW -->|routes traffic| ENV_TEST
    GW -->|routes traffic| ENV_PROD
    ESO --> CP
```

---

## Repository Structure

```text
gitops/
├── apps/                               # Multi-language application microservices
│   ├── go-app7/                        # Go microservice (base, env, release-configs)
│   ├── go-app8/
│   ├── go-app9/
│   ├── java-app4/                      # Java Spring Boot microservice
│   ├── nodejs-app1/                    # Node.js microservices
│   ├── nodejs-app3/
│   ├── nodejs-app4/
│   ├── py-app15/                       # Python microservices
│   ├── py-app16/
│   └── py-app17/
├── components/                         # Core platform and cluster infrastructure
│   ├── argo-rollouts/                  # Progressive delivery controller & dashboard
│   ├── argocd/                         # Argo CD v3 GitOps engine & self-management
│   ├── backstage/                      # Internal Developer Platform portal & catalog
│   ├── crossplane/                     # Cloud resource provisioning via K8s CRDs
│   ├── ecr-pull-secret-generator/      # Automated AWS ECR pull secret rotation (ESO)
│   ├── external-secrets-operator/      # AWS SSM Parameter Store secret synchronization
│   ├── gh-arc/                         # GitHub Actions Runner Controller (ARC)
│   ├── k8s-gw-api-envoy/               # Gateway API implementation with Envoy Gateway
│   ├── metallb/                        # Bare-metal L2 load balancing
│   ├── metrics-server/                 # Resource metrics for HPA & kubectl top
│   ├── monitoring/                     # kube-prometheus-stack, Alertmanager & Grafana
│   └── rancher-local-path-provisioner/ # Dynamic local persistent volume storage
├── demo-app/                           # Sample multi-environment workload
├── nginx-demo/                         # Reference deployment validating Gateway API
└── UNLICENSE                           # Public domain license
```

---

## Platform Components & Services

The `components/` directory provides foundational infrastructure modules deployed via Kustomize and Argo CD:

| Component | Description | Key Tech / Versions | Primary Endpoint / Role |
|---|---|---|---|
| **[argocd](./components/argocd/README.md)** | Continuous delivery engine managing itself and all cluster workloads | Argo CD v3.x (`argo-cd-10.3.0` Helm) | `argocd.local` |
| **[argo-rollouts](./components/argo-rollouts/README.md)** | Advanced progressive delivery (Canary, Blue/Green, Analysis) | Argo Rollouts (`2.43.7` Helm / `v1.10.1`) | `argo-rollouts.local` |
| **[backstage](./components/backstage/)** | Internal developer portal, service catalog, and API docs | Backstage, Node.js, PostgreSQL | `backstage.local` |
| **[crossplane](./components/crossplane/docs/README.md)** | Cloud resource management (AWS IAM, SSM) via Kubernetes CRDs | Crossplane v1.20, Upbound AWS Providers | Cluster-scoped IaC |
| **[external-secrets-operator](./components/external-secrets-operator/README.md)** | Syncs secrets from external parameter stores into K8s Secrets | ESO v0.10+, `ClusterSecretStore` | `external-secrets` ns |
| **[ecr-pull-secret-generator](./components/ecr-pull-secret-generator/README.md)** | Automatically rotates 12-hour AWS ECR Docker credentials | ESO `ClusterGenerator` (`ECRAuthorizationToken`) | Cross-namespace |
| **[k8s-gw-api-envoy](./components/k8s-gw-api-envoy/)** | Kubernetes Gateway API implementation handling ingress | Envoy Gateway (`eg`), HTTPRoute | Ports `80` (HTTP), `443` (HTTPS) |
| **[metallb](./components/metallb/)** | L2 bare-metal network load balancer provisioning VIPs | MetalLB v0.14.8 | Dedicated IP pool |
| **[monitoring](./components/monitoring/)** | Cluster observability, alerting, and metrics visualization | `kube-prometheus-stack` (Prometheus, Grafana, Alertmanager) | `grafana.local`, `prometheus.local` |
| **[gh-arc](./components/gh-arc/)** | Autoscaling self-hosted GitHub Actions runners | Actions Runner Controller (ARC) | CI build runners |
| **[metrics-server](./components/metrics-server/)** | Resource metrics pipeline for Horizontal Pod Autoscalers | Metrics Server | In-cluster metrics API |
| **[rancher-local-path-provisioner](./components/rancher-local-path-provisioner/)** | Dynamic host-path volume provisioner for stateful pods | Rancher Local Path Provisioner | Default `StorageClass` |

---

## Application Delivery Model

### Standard Application Layout

Every workload in `apps/` follows a strict 3-tier Kustomize layout guaranteeing repeatability, consistency, and clean separation between shared application topology and environment configuration:

```text
apps/<app-name>/
├── base/
│   ├── deployment.yaml         # Core workload spec, container ports, probes, securityContext
│   ├── service.yaml            # ClusterIP service exposing the workload
│   ├── httproute.yaml          # Gateway API HTTPRoute binding to Envoy Gateway
│   ├── config.conf             # Baseline configuration template
│   ├── kustomization.yaml      # Aggregates resources and applies configMapGenerators
│   └── monitoring/             # Optional app-level observability
│       ├── servicemonitor.yaml # Prometheus Operator scrape target
│       ├── prometheus-alerts.yaml # App-specific alert definitions
│       └── grafanadashboard.yaml # Pre-packaged Grafana dashboard CRD
├── env/
│   ├── test-home1/             # Test environment overlay (datacenter: home1)
│   │   ├── kustomization.yaml  # Patches image tag, sets env-specific replicas
│   │   ├── config.conf         # Environment-specific application settings
│   │   └── patch-deployment.yaml # Resource limits/requests tuning
│   └── prod-home1/             # Production environment overlay (datacenter: home1)
│       ├── kustomization.yaml  # Pinned production image tag & replica count
│       ├── config.conf
│       └── patch-deployment.yaml
└── release-configs/
    ├── test.yaml               # Argo CD ApplicationSet for test environments
    └── prod.yaml               # Argo CD ApplicationSet for production environments
```

### Environment Promotion & CI/CD Integration

Application delivery leverages Argo CD **ApplicationSets** with list generators. Workloads target environment namespaces (`test`, `prod`) in designated clusters or datacenters:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata:
  name: py-app17-prod
  namespace: argocd
spec:
  generators:
    - list:
        elements:
          - cluster: in-cluster
            url: https://kubernetes.default.svc
            env: prod
            datacenter: home1
  template:
    metadata:
      name: "py-app17-{{env}}-{{datacenter}}"
    spec:
      project: default
      source:
        repoURL: https://github.com/devops-end2end/gitops.git
        targetRevision: HEAD
        path: "apps/py-app17/env/{{env}}-{{datacenter}}"
      destination:
        server: "{{url}}"
        namespace: "{{env}}"
      syncPolicy:
        automated:
          prune: true
          selfHeal: true
```

#### Promotion Sequence

1. **Feature Merge:** Developer merges code into application repo (`main` branch).
2. **Build & Test:** GitHub Actions executes container build, security scans (SonarQube/Snyk), and pushes image to Amazon ECR.
3. **Automated Promotion to Test:** Pipeline checks out `gitops`, updates `newTag` in `apps/<app>/env/test-home1/kustomization.yaml`, and commits with `[skip ci]`.
4. **Automated Reconciliation:** Argo CD detects the commit and immediately synchronizes the `test` environment.
5. **Quality Gate:** Automated integration / health tests run against `test`.
6. **Promotion to Production:** Upon test validation, the pipeline updates `apps/<app>/env/prod-home1/kustomization.yaml`, initiating production reconciliation or triggering an Argo Rollouts canary deployment.

---

## Networking & Ingress (Gateway API)

Ingress routing utilizes the modern Kubernetes [Gateway API](https://gateway-api.sigs.k8s.io/) powered by **Envoy Gateway**:

- **MetalLB**: Provides bare-metal / on-prem LoadBalancer IPs mapped to Envoy Gateway proxy pods.
- **Gateway (`eg`)**: Defined in `envoy-gateway-system`, listening on:
  - Port `80` (HTTP) with cross-namespace routing allowed (`namespaces.from: All`).
  - Port `443` (HTTPS) with wildcard TLS termination (`*.local`) using `wildcard-local-cert`.
- **HTTPRoutes**: Each application deploys an `HTTPRoute` declaring hostname rules (e.g., `py-app17-prod.home1`, `argocd.local`, `argo-rollouts.local`), routing traffic directly to Kubernetes Services without legacy Ingress controllers.

---

## Secrets Management & Dynamic ECR Rotation

```mermaid
flowchart LR
    SSM[("AWS SSM\nParameter Store")] -->|Hourly sync| CSS["ClusterSecretStore\n(aws-parameter-store)"]
    CSS --> ESO["External Secrets Operator"]
    ESO -->|Creates| CREDS["Secret: aws-ecr-creds"]
    CREDS --> GEN["ClusterGenerator\n(global-ecr-gen)"]
    GEN -->|Refreshed every 4 hrs| ES["ExternalSecret\n(ecr-pull-secret)"]
    ES -->|Templated output| SEC["Secret: ecr-docker-secret\n(dockerconfigjson)"]
    SEC -->|imagePullSecrets| PODS["Workload Pods"]
```

### AWS ECR Token Auto-Rotation

Amazon ECR authorization tokens expire every **12 hours**. In on-premise or EKS Anywhere environments without IRSA or instance metadata:

1. IAM credentials in AWS SSM (`/lab1/home1/eks-a-ecr-auth/aws_access_key`) sync to namespace secret `aws-ecr-creds`.
2. A cluster-wide `ClusterGenerator` (`global-ecr-gen`) invokes the AWS ECR API `GetAuthorizationToken`.
3. The consumer `ExternalSecret` (`ecr-pull-secret`) runs every **4 hours**, formatting credentials via Go template into a valid `kubernetes.io/dockerconfigjson` secret (`ecr-docker-secret`) used by all workload pods.

---

## Cluster Bootstrap Guide

Follow these sequential steps to bootstrap a fresh Kubernetes cluster using this repository.

### Prerequisites

- `kubectl` configured with cluster admin rights.
- `kustomize` (v5.0+ with `--enable-helm` support).
- AWS IAM credentials with read access to SSM Parameter Store parameters.
- GitHub fine-grained PAT with read access to `gitops` stored in SSM at `/lab1/home1/argocd/gitops-repo-token`.

### Step 1: Core Networking & Storage

Install the local path storage provisioner, MetalLB load balancer, and Envoy Gateway:

```bash
# 1. Local Path Storage Provisioner
kubectl apply -k components/rancher-local-path-provisioner/

# 2. MetalLB L2 Load Balancer
cd components/metallb && ./install.sh && cd ../..

# 3. Kubernetes Gateway API & Envoy Gateway
cd components/k8s-gw-api-envoy && ./install.sh && cd ../..
```

### Step 2: External Secrets Operator

Install ESO and create the initial bootstrap credential referencing your AWS credentials:

```bash
cd components/external-secrets-operator
./install.sh
cd ../..
```

Verify that the `aws-parameter-store` `ClusterSecretStore` transitions to `Ready`:

```bash
kubectl get clustersecretstore aws-parameter-store
```

### Step 3: Argo CD Bootstrap & Self-Management

Bootstrap Argo CD via Kustomize. Argo CD will automatically discover repo credentials from ESO and begin managing itself:

```bash
# 1. Bootstrap Argo CD into argocd namespace
cd components/argocd
./install.sh

# 2. Deploy the self-managing Argo CD Application (App of Apps)
kubectl apply -n argocd -f release-configs/lab1-app.yaml

# 3. Run post-install to extract admin credentials and generate CI/CD tokens
./post-install.sh
cd ../..
```

### Step 4: Platform Infrastructure & Tools

Deploy remaining platform controllers through Argo CD application manifests:

```bash
# Dynamic ECR Pull Secret Generator
kubectl apply -f components/ecr-pull-secret-generator/global-ecr-gen.yaml

# Crossplane Cloud Provider
kubectl apply -n argocd -f components/crossplane/release-configs/lab1-app.yaml

# Argo Rollouts Progressive Delivery
kubectl apply -k components/argo-rollouts/overlays/eks-a/

# Monitoring Stack (Prometheus & Grafana)
kubectl apply -n argocd -f components/monitoring/release-configs/lab1-app.yaml

# GitHub Actions Runner Controller (ARC)
kubectl apply -n argocd -f components/gh-arc/release-configs/
```

---

## Observability & Progressive Delivery

- **Prometheus & Grafana:** Pre-configured via `components/monitoring`. Applications automatically register scraping targets using `ServiceMonitor` CRDs in their `monitoring/` base layer and declare dashboard definitions via `GrafanaDashboard` manifests.
- **Argo Rollouts:** Enables zero-downtime, blue-green, and canary deployments with automated rollback on metric thresholds. The web dashboard is accessible at `http://argo-rollouts.local` through the Envoy Gateway.
- **Backstage:** Central developer portal aggregating software templates, API documentation, and runtime ownership across the platform.

---

## License

This repository is dedicated to the public domain under the [The Unlicense](./UNLICENSE). You are free to use, copy, modify, distribute, or adapt this software for any purpose.

