# EKS change review and incident guide

No live AWS actions run in this repository. The [illustrative workflow](deployment.yml.example) sits outside the workflow directory and has a false job condition. The following prerequisites require a separately authorized, funded environment.

## Provisioning prerequisites

- Use a DNS-enabled VPC in us-east-1. Provide two or more distinct supported zones, unused IPv4 CIDRs, and existing **private** route table IDs from that VPC. The module creates subnets and associations. It cannot establish that the supplied routes are private, free of overlaps or adequately sized for surge capacity.
- Verify private DNS, control-plane security group access from the management network, and appropriate egress or endpoints for the selected services. Review ECR API and registry, S3 image layers, EC2, logs and any STS dependencies. See [AWS private cluster guidance](https://docs.aws.amazon.com/eks/latest/userguide/private-clusters.html).
- Select a currently supported Kubernetes minor and compatible managed add-on builds in the target region. Test fixture versions, IDs and account numbers are synthetic. Never copy them into a real deployment. Review the effects of OVERWRITE on bootstrap add-on settings before adoption.
- Keep the platform role separately controlled and audited. It can bootstrap the stockroom namespace and recover access. The application operator has namespace admin rights only. The Terraform creator receives no automatic cluster admin grant. Review [EKS access policies](https://docs.aws.amazon.com/eks/latest/userguide/access-policy-permissions.html).
- The worker role includes CNI permissions for bootstrap simplicity. Before sharing nodes with untrusted workloads, separate the CNI identity, review metadata access, network policies and node hardening. Namespace Pod Security admission does not isolate networks.
- Supply inputs for vpc_id, subnets, operator_role_arn, platform_role_arn, kubernetes_version and addons. Review the compute size, IP capacity, quotas, costs, log retention and availability requirements. The managed group defaults to two nodes with bounds of two to four. The bounds alone do not enable autoscaling.

## Protected change process

1. Provision a private versioned, encrypted S3 state bucket and state locking separately. For this pinned Terraform 1.9.8 example use an existing DynamoDB lock table with string key LockID. For a new environment, review a Terraform upgrade and native S3 locking before adoption. Never store state or raw plans in this public repository.
2. Use a dedicated OIDC trust for the intended repository and environment. Restrict audience to sts.amazonaws.com and subject to repo:Umairkhan603/eks-release-guardrails:environment:eks-production. Require protected main, independent reviewers, short sessions and least privilege. Fork PR jobs receive no deployment identity.
3. A trusted plan process must run on the same OS, Terraform version, checkout path and provider lock as the apply runner. Store the saved plan, commit ID and checksum in an access-controlled location. Review replacements and deletes. Require the reviewer to verify the checksum against a trusted record. Discard stale plans.
4. The sample assumes an ephemeral isolated runner, Terraform preinstalled, and a protected /review directory containing backend.tf with a partial S3 backend, state.s3.tfbackend, revision and approved.tfplan. It intentionally omits provisioning the runner and transporting plans. The production environment and manual job must remain disabled for this exercise.

## Live acceptance checks for an approved operator

Confirm the AWS account and role before accessing any cluster. From a host with private endpoint connectivity, inspect ACTIVE cluster status, managed group health, Ready nodes and system Pods. Verify actual distribution across zones. Use the platform role to bootstrap the namespace. Publish a reviewed and scanned Linux AMD64 image to a private registry and replace the local tag with an immutable digest. The sample image is local to Minikube.

```bash
aws sts get-caller-identity
aws eks describe-cluster --name "$CLUSTER" --region us-east-1 --query cluster.status
aws eks update-kubeconfig --name "$CLUSTER" --region us-east-1 --alias reviewed-eks
kubectl --context reviewed-eks get nodes -o wide
kubectl --context reviewed-eks -n kube-system get pods
kubectl --context reviewed-eks -n stockroom get deploy,pods,svc,pdb
```

| Symptom | Investigate first |
| --- | --- |
| Timeout before authentication | Private DNS, VPN, network path and cluster security group |
| Unauthorized or forbidden | Assumed role, access entry, namespace and permitted operation |
| Node not Ready | Node role, image access, CNI and free subnet addresses |
| Pod Pending | CPU and memory requests, taints, spare IPs and surge capacity |
| Rollout stalled | Pod events, readiness path, endpoint count and rollout history |

## Recovery and cleanup

Pause promotion on a readiness failure. Inspect events and the previous revision. Use a reviewed rollback, verify the endpoint count and body, then reconcile source control with the intended version. A Deployment does not undo a bad release just because its progress deadline expires.

For approved teardown, remove workloads and any load balancers or persistent storage first. Review a separate destroy plan, then verify node groups, network interfaces, log retention and residual charges. Preserve shared routes, state, locks and audit records. The local script deletes its own disposable profile.
