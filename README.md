# EKS Release Guardrails

[![Platform verification](https://github.com/Umairkhan603/eks-release-guardrails/actions/workflows/verify.yml/badge.svg?branch=main)](https://github.com/Umairkhan603/eks-release-guardrails/actions/workflows/verify.yml)

A process can be alive and still be unable to serve customers. I built a small Go service that can return 200 on its liveness probe and 503 on readiness. That makes it possible to test how Kubernetes handles a broken release without crashing the process.

[Terraform](main.tf) · [Go service](app/main.go) · [Rollout script](verify.sh) · [Operations guide](docs/operations.md)

## Observed results

[Run 52759716402](https://github.com/Umairkhan603/eks-release-guardrails/actions/runs/52759716402) passed all three Terraform tests and the Kubernetes rollout job.

| Phase | Ready endpoints | Service port-forward |
| --- | ---: | --- |
| Before rollout | 2 | HTTP 200 |
| Candidate readiness returns 503 | 2 | HTTP 200 |
| After explicit undo | 2 | HTTP 200 |

The [first attempt](https://github.com/Umairkhan603/eks-release-guardrails/actions/runs/52759097605) caught a bug in the test itself. Stopping a background shell function left kubectl holding port 18080. The fixed script tracks kubectl directly and waits for it to exit before opening another tunnel.

## Two independent checks

```mermaid
flowchart TD
  Commit[GitHub commit] --> Infra[Terraform validation and mock plans]
  Commit --> Build[Go tests and static Linux binary]
  Infra --> Private[Private API and access policies]
  Infra --> Compute[Subnet and capacity checks]
  Build --> K8s[Disposable Minikube cluster]
  K8s --> Good[Two ready endpoints]
  Good --> Bad[New Pod fails readiness]
  Bad --> Undo[Explicit rollback and HTTP checks]
```

The infrastructure job has no AWS credentials. It validates the EKS design against the provider schema and a mocked plan. The workload job runs real containers on a single Minikube node. This separates cluster configuration checks from Kubernetes behavior. Neither job creates an EKS cluster.

## Reproduce the checks

Use Terraform 1.9.8 with registry access to install the locked AWS provider. The sample test inputs are synthetic. Run these commands from the repository root:

```bash
git clone https://github.com/Umairkhan603/eks-release-guardrails.git
cd eks-release-guardrails
terraform fmt -check -recursive
terraform init -backend=false -input=false -lockfile=readonly
terraform validate
terraform test -no-color
```

For the rollout, use a disposable Ubuntu x86-64 host with Go 1.23+, Docker, Bash, Minikube, kubectl, curl and jq. Reserve two CPUs, 3 GiB of cluster memory and local port 18080. Use the default Minikube home and a fresh kubeconfig. Minikube may change your current context.

```bash
(
  set -e
  cd app
  go test ./...
  go vet ./...
  CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o status .
  docker build -t stockroom-status:local .
)
bash verify.sh
```

The script refuses an existing stockroom-ci profile or context. It creates a temporary cluster, verifies CoreDNS, loads the image, applies the namespace and workload, and deletes the profile on exit. A local Docker image and build output can remain. Alternatively, run **Platform verification** in GitHub Actions.

## Why the rollout stalls

- The Deployment allows one extra Pod and zero unavailable replicas during the update. The candidate starts with FAIL_READINESS=true.
- The kubelet sees a 503 at /readyz. The old Pods remain available while the new one stays out of the ready endpoint set.
- The script checks the event, counts ready EndpointSlice addresses, opens a fresh port-forward and verifies the exact status and JSON body. It explicitly runs rollout undo and waits for convergence.
- The disruption budget covers voluntary eviction. The rolling update strategy controls the release. A single-node demonstration cannot establish zone resilience or continuous uptime between samples.

## AWS design

[The network module](modules/network/main.tf) adds dedicated subnets to an existing VPC and associates supplied route tables. [The platform configuration](main.tf) defines a private EKS endpoint, managed worker group, three add-ons and control-plane logging. [IAM roles](iam.tf) separate control-plane and worker responsibilities. The operator access policy is scoped to stockroom. A separate platform role handles privileged bootstrap.

The application uses a scratch image, numeric non-root UID, no mounted API token, a read-only filesystem, dropped Linux capabilities and resource limits. A ClusterIP Service keeps the demo internal. The [runbook](docs/operations.md) covers network prerequisites, state locking, protected OIDC access, image promotion, recovery and cost review.

**Deployment boundary:** No live AWS endpoint, node join, EKS access policy or cloud bill was tested. A normal apply could incur charges. The deployment example is outside the workflow directory and guarded by a false condition.
