# MLOps Platform

**The complete machine learning lifecycle**

The goal is to be able to take raw data, develop and train a model, track experiments, register the model, deploy it, monitor it, and eventually retrain it.

The objective is to build a credible production-style MLOps platform, where each component has a defined responsibility and participates in an operational lifecycle.

### The principles we'll follow

* Lifecycle before tooling. Define the real workflow first; introduce tools to solve specific problems.

* Reproducibility. Code, datasets, features, training configuration, models, and deployments must be traceable to specific versions.

* Separation of concerns. Development, orchestration, experiment tracking, model registry, serving, and monitoring have distinct responsibilities.

* Automation. Manual experimentation should transition into repeatable, automated pipelines.

* Operational readiness. Include security, access control, observability, failure handling, resource management, and recovery.

* Continuous improvement. Production feedback should inform model evaluation, drift detection, retraining, and deployment decisions.

### The lifecycle we're building toward

### Production ML lifecycle

* Data development and management

    Kubeflow Workspaces, JupyterLab, DVC, data validation

* Feature engineering

    Reusable transformations, feature definitions, Feast when justified

* Pipeline orchestration

    Kubeflow Pipelines, reproducible components, artifact lineage

* Model training and experimentation

    Kubeflow Trainer, Katib, MLflow

* Model governance

    MLflow Registry, evaluation, approval and promotion

* Model deployment

    KServe, versioned deployments, canary rollout and rollback

* Production monitoring

    Metrics, inference quality, drift detection and alerting

* Continuous training

    Triggered retraining, evaluation gates and controlled promotion

### How I'll approach future implementation decisions

For each component, we'll establish:

* What production problem does it solve?

* Where does it fit in the lifecycle?

* What are its inputs, outputs, and dependencies?

* How does it integrate with the existing platform?

* How is it operated, secured, monitored, and recovered?

* What would a real engineering team expect to see in production?

We'll also distinguish between a production architecture and a local lab implementation. The lab can use simplified infrastructure, but it shouldn't teach fundamentally incorrect operational patterns.

For DVC, that means we should design the dataset development and promotion workflow first, including how datasets move from exploration to validated, versioned, pipeline-consumable assets. Then we'll decide exactly where DVC runs and how it integrates with Git, RustFS, Workspaces, and KFP.

That's the direction I'll maintain throughout this project.



# **1. The target MLOps architecture**

![alt text](image1.png)


# **2. Components**

## **A. Platform and infrastructure**

| Component               | Technology                | Purpose                              |
| ----------------------- | ------------------------- | ------------------------------------ |
| Container orchestration | EKS Anywhere              | Kubernetes platform                  |
| GitOps                  | Argo CD                   | Declarative deployment               |
| Networking              | Cilium                    | CNI, network policies, observability |
| Service mesh            | Istio                     | Service-to-service communication     |
| Ingress                 | Envoy Gateway             | External access and routing          |
| Secrets                 | External Secrets Operator | Secret management                    |
| Storage                 | Rancher local-path        | Persistent volumes                   |


## **B. Data management**

This is one area worth developing further.

| Component       | Technology         | Purpose                         |
| --------------- | ------------------ | ------------------------------- |
| Data versioning | DVC                | Version datasets alongside code |
| Data validation | Great Expectations | Validate data quality           |
| Feature store   | Feast              | Manage reusable ML features     |
| Object storage  | RustFS / SeaweedFS | Store datasets and artifacts    |

My recommendation:

- Start with DVC.
- Add Great Expectations.
- Explore Feast afterward.

Feast is particularly useful when you want to understand feature consistency between training and production inference.

## **C. Model development and training**

| Component                   | Technology          | Purpose                    |
| --------------------------- | ------------------- | -------------------------- |
| Interactive development     | Kubeflow Workspaces | Developer environments     |
| Notebook environment        | Jupyter             | Model development          |
| Pipeline orchestration      | Kubeflow Pipelines  | Reproducible ML workflows  |
| Distributed training        | Kubeflow Trainer    | Distributed model training |
| Hyperparameter optimization | Katib               | Automated parameter search |

Katib is useful for optimization algorithms, but isn't necessary for every ML workflow.

## **D. Experiment tracking and model management**

| Component           | Technology            | Purpose                        |
| ------------------- | --------------------- | ------------------------------ |
| Experiment tracking | MLflow                | Parameters, metrics, runs      |
| Model registry      | MLflow Model Registry | Model versions and lifecycle   |
| Artifact storage    | RustFS                | Model files and artifacts      |
| Metadata database   | PostgreSQL            | Tracking and registry metadata |

## **E. Model serving**

| Component          | Technology                 | Purpose                    |
| ------------------ | -------------------------- | -------------------------- |
| Model serving      | KServe                     | Deploy inference workloads |
| Inference runtimes | MLflow / XGBoost / PyTorch | Execute model inference    |
| Traffic management | Istio / Envoy Gateway      | Route inference traffic    |
| Autoscaling        | KServe / Knative           | Scale inference workloads  |

## **F. Observability and model monitoring**

| Component        | Technology    | Purpose                          |
| ---------------- | ------------- | -------------------------------- |
| Metrics          | Prometheus    | Infrastructure and model metrics |
| Dashboards       | Grafana       | Visualization                    |
| Tracing          | OpenTelemetry | Request tracing                  |
| Model monitoring | Evidently     | Data and prediction drift        |
| Alerting         | Alertmanager  | Operational alerts               |

There are two distinct monitoring concerns:

**Infrastructure monitoring**

- Pod health.
- CPU and memory.
- GPU utilization.
- Inference latency.
- Request throughput.
- Error rates.

**ML monitoring**

- Feature distribution changes.
- Prediction distribution changes.
- Data drift.
- Model performance degradation.
- Ground-truth feedback.

## **G. CI/CD and model delivery**

| Component           | Technology     | Purpose                             |
| ------------------- | -------------- | ----------------------------------- |
| CI                  | GitHub Actions | Build and test                      |
| Container registry  | Harbor         | Store training and inference images |
| Image security      | Cosign         | Sign container images               |
| Pipeline validation | KFP            | Validate training workflows         |
| Model promotion     | MLflow         | Manage model versions               |

The distinction is important:

- Argo CD deploys the platform and applications.
- Kubeflow Pipelines executes ML workflows.
- MLflow manages model lifecycle metadata.
- KServe deploys models for inference.

# **3. Prioritizaiton Order**

I wouldn't install everything at once. Here's the order I'd follow.

## **Recommended implementation roadmap**

1. **Complete the Kubeflow foundation**
   - Kubeflow Pipelines
   - Trainer
   - Katib
   - KServe
   - MLflow integration
2. **Build the data management layer**
   - DVC
   - Great Expectations
   - Dataset versioning and validation
3. **Build an end-to-end training workflow**
   - Data ingestion
   - Data validation
   - Model training
   - Hyperparameter tuning
   - Experiment tracking
   - Model registration
4. **Implement model deployment**
   - MLflow model registration
   - KServe deployment
   - Inference endpoint
   - Canary rollout
5. **Implement model observability**
   - Prometheus
   - Grafana
   - Evidently
   - Drift detection and alerting
6. **Add advanced capabilities**
   - Feast feature store
   - Distributed GPU training
   - Model performance feedback loops
   - Automated retraining
   - Model promotion policies

# **4. The end-to-end project I'd build**

Ultimately, I'd judge the lab by whether it can execute this workflow:

```mermaid
flowchart TD
    A["Versioned Dataset - DVC"] --> B["Data Validation - Great Expectations"]
    B --> C["Kubeflow Pipeline"]
    C --> D["Katib Hyperparameter Tuning"]
    D --> E["Kubeflow Trainer"]
    E --> F["MLflow Tracking"]
    F --> G["MLflow Model Registry"]
    G --> H["KServe Deployment"]
    H --> I["Inference API"]
    I --> J["Prometheus / Grafana"]
    I --> K["Evidently - Drift Detection"]
    K --> L["Retraining Trigger"]
    L --> C
```

## Learning Path
Learn how to promote a model from an experimental run into a registered model version, with validation before deployment.
- Real-time inference.
- Canary deployments.
- Model version switching.
- Scale-to-zero.
- GPU-backed inference.