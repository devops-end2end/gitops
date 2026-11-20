# Dynamic AWS ECR Image Pull Secret Generator with External Secrets Operator (ESO)

This project automates the fetching, formatting, and rotation of AWS ECR authentication tokens into Kubernetes `kubernetes.io/dockerconfigjson` image pull secrets using **External Secrets Operator (ESO)**.

It is designed for environments—such as **EKS Anywhere (EKS-A) running on Docker** or bare metal—where native AWS IAM roles for service accounts (IRSA), Pod Identity, or EC2 Instance Metadata Service (IMDS) are unavailable.

---

## Overview & Architecture

Because AWS ECR authorization tokens expire every **12 hours**, manual token management or static image pull secrets quickly fail. This solution creates an automated pipeline:

1. **Credentials Management:** An `ExternalSecret` reads JSON-formatted AWS IAM access keys stored in AWS Systems Manager (SSM) Parameter Store (`/test/home1/eks-a-ecr-auth/aws_access_key`) and parses them into a local Kubernetes secret (`aws-ecr-creds`).
2. **Token Generation:** A cluster-wide `ClusterGenerator` (`global-ecr-gen`) uses those IAM credentials to regularly call the AWS ECR API and fetch temporary bearer tokens.
3. **Secret Formatting:** A consumer `ExternalSecret` (`ecr-pull-secret`) invokes the `ClusterGenerator` every **4 hours** and uses Go templating to construct a fully compliant `kubernetes.io/dockerconfigjson` image pull secret (`ecr-docker-secret`).

### Architecture Diagram

```
 +-----------------------------------------------------------------------------------+
 | AWS SSM Parameter Store                                                           |
 | Parameter: /test/home1/eks-a-ecr-auth/aws_access_key (JSON: IAM Access Keys)      |
 +-----------------------------------------------------------------------------------+
                                   │
                                   │ (Pulled via ClusterSecretStore)
                                   ▼
 +-----------------------------------------------------------------------------------+
 | Namespace: test                                                                   |
 |                                                                                   |
 |  [ ExternalSecret: aws-ecr-creds-es ] ──(Parses JSON)──> [ Secret: aws-ecr-creds ] |
 |                                                                  │                |
 |                                                                  │ (Static Keys)  |
 |                                                                  ▼                |
 |  [ ExternalSecret: ecr-pull-secret ] <──(Fetches Token)── [ ClusterGenerator ]   |
 |              │                                            (global-ecr-gen)        |
 |              │                                                   │                |
 |              │ (Go Templating)                                   │ (API Call)     |
 |              ▼                                                   ▼                |
 |  [ Secret: ecr-docker-secret ]                         [ AWS ECR API ]            |
 |  (type: kubernetes.io/dockerconfigjson)                (us-east-1)                |
 +-----------------------------------------------------------------------------------+
                                   │
                                   │ (Referenced by workloads)
                                   ▼
 +-----------------------------------------------------------------------------------+
 | Pod / Deployment                                                                  |
 | imagePullSecrets: [{ name: "ecr-docker-secret" }]                                 |
 +-----------------------------------------------------------------------------------+

```

---

## Detailed Component Breakdown

### 1. `global-ecr-gen.yaml` (`ClusterGenerator`)

* **API Version:** `generators.external-secrets.io/v1alpha1`
* **Kind:** `ClusterGenerator` (`spec.kind: ECRAuthorizationToken`)
* **Purpose:** Acts as a cluster-wide generator that calls the AWS ECR `GetAuthorizationToken` endpoint.
* **Authentication:** Uses the `aws-ecr-creds` secret located in the executing `ExternalSecret`'s namespace to authenticate against AWS `us-east-1`.

### 2. `test-ecr-pull-secret-es.yaml` (`ExternalSecret` Resources)

This manifest defines two `ExternalSecret` resources in the target consumer namespace (`test`):

1. **`aws-ecr-creds-es`:**
* Reads `/lab1/home1/eks-a-ecr-auth/aws_access_key` from AWS SSM Parameter Store using the `aws-parameter-store` `ClusterSecretStore`.
* Uses Go templating `{{ (fromJSON .raw_value).aws_access_key_id }}` to extract the raw JSON credentials into a standard `Opaque` Kubernetes secret (`aws-ecr-creds`).
* Refreshes hourly.


2. **`ecr-pull-secret`:**
* References `global-ecr-gen` via `spec.dataFrom[0].sourceRef.generatorRef`.
* Refreshes every **4 hours** (well ahead of the 12-hour AWS token expiration window).
* **Target Templating:** The generator outputs raw attributes (`proxy_endpoint`, `username`, `password`). The Go template sanitizes the registry endpoint (stripping `https://`), constructs the base64-encoded `username:password` auth string, and formats the output into `kubernetes.io/dockerconfigjson`.



---

## Prerequisites

1. **External Secrets Operator (ESO)** installed on the cluster (v0.10.0+ recommended with `generators.external-secrets.io/v1alpha1` support).
2. A `ClusterSecretStore` named `aws-parameter-store` configured with read access to AWS SSM Parameter Store.
3. An SSM Parameter containing valid AWS IAM access key credentials formatted as JSON:
```json
{
  "aws_access_key_id": "AKIAXXXXXXXXXXXXXXXX",
  "aws_secret_access_key": "WJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
}

```




---

## Verification

### 1. Verify Secret Synchronization Status

Check that both `ExternalSecret` resources report `SecretSynced`:

```bash
kubectl get externalsecret -n test

```

### 2. Verify `.dockerconfigjson` Payload

Confirm that `ecr-docker-secret` was created as `type: kubernetes.io/dockerconfigjson` and contains a valid auth payload:

```bash
kubectl get secret ecr-docker-secret -n test -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d

```

**Expected Output Structure:**

```json
{
  "auths": {
    "123456789012.dkr.ecr.us-east-1.amazonaws.com": {
      "username": "AWS",
      "password": "<raw_token_string>",
      "auth": "<base64_encoded_auth>"
    }
  }
}

```

---

## Usage in Kubernetes Workloads

Reference `ecr-docker-secret` inside your Deployment or Pod specs under `imagePullSecrets`:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: sample-app
  namespace: test
spec:
  replicas: 1
  selector:
    matchLabels:
      app: sample-app
  template:
    metadata:
      labels:
        app: sample-app
    spec:
      imagePullSecrets:
        - name: ecr-docker-secret
      containers:
        - name: app
          image: 123456789012.dkr.ecr.us-east-1.amazonaws.com/my-repo:latest

```