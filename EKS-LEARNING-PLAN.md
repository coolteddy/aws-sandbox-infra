# EKS Learning Plan

Learn EKS one component at a time in the sandbox account. Teaching format: senior DevOps
explains, user follows, one session at a time — no session starts until the user says go.

**Repo:** this repo (file: `eks.tf`, does not exist yet)
**Module:** `aws-terraform-modules/modules/eks?ref=v1.0.0`
**Master tracker:** `aws-org-infra/MASTER-TEST-PLAN.md` Phase 6 (mirrors this file)

---

## Status

Sessions 1, 2, 4, and 5 done and verified (2026-08-23). Cluster destroyed at end of
session — `eks.tf`, `access_entries.tf`, and the 3 EKS outputs in `outputs.tf` are
commented out (VPC left running). To resume: uncomment all three together, `terraform
init -upgrade` if the module ref changed, `terraform plan` to confirm, then `apply`.
Next up: Session 3 (Add-ons — adopt the self-managed CoreDNS/kube-proxy/VPC-CNI into
Terraform-managed `aws_eks_addon` resources), then Session 6 (version upgrade practice).

Come back here when resuming — this file is the single source of truth for EKS session state.

---

## Design decisions (already settled — do not re-litigate)

### Networking

Sandbox VPC has no NAT Gateway (`enable_nat_gateway = false`). Nodes in private subnets
can't reach ECR/internet without one ($32/month).

**Decision:** nodes go in **public subnets** (`module.vpc.public_subnet_ids`) for the POC.
Control plane ENIs also land in public subnets — they still get private IPs, not exposed
to the internet. Pods still get real private VPC IPs via the VPC CNI regardless of which
subnet the node sits in; the node's kubelet does image pulls on the pod's behalf.

Private subnets + NAT Gateway (or VPC Endpoints) is the production-hardening step — deferred,
not needed to learn the Kubernetes concepts.

### Cluster access (kubectl)

- `cluster_endpoint_public_access = true`, CIDR restricted to actual home public IP —
  **not** `0.0.0.0/0`. Get current IP with `curl ifconfig.me` before writing `eks.tf`.
- `cluster_endpoint_private_access = true` (free) — kept on for a future SSM Session Manager
  private-access demo.
- Apply **locally** via `--profile setnay-sandbox`, not GitHub Actions. Reason: Terraform's
  sandbox provider does a second `assume_role` hop into `OrganizationAccountAccessRole`
  regardless of caller — if GitHub Actions applies first, the assumed-role session becomes
  cluster admin via `bootstrap_cluster_creator_admin_permissions`, not the user's own SSO
  identity. Applying locally means the user's own identity gets Layer-1 admin automatically.
- `admin_arns` left empty for now — not needed since local apply already grants admin via
  Layer 1 (`bootstrap_cluster_creator_admin_permissions = true`).

### Logging / audit trail

Module already sets `enabled_cluster_log_types = ["api","audit","authenticator","controllerManager","scheduler"]`,
shipped to CloudWatch Logs group `/aws/eks/<cluster-name>/cluster`, queryable via CloudWatch
Logs Insights.

- AWS CloudTrail → who called `eks:CreateCluster`, `CreateAccessEntry`, etc. (management plane)
- Kubernetes audit log (above) → who ran `kubectl get/create/delete/exec` inside the cluster.
  `exec` sessions show as `connect` verb on `pods/exec` but do **not** capture the literal
  shell commands typed inside — that needs something like Falco if ever needed.

### Cost — always destroy after each session

| Resource | Rate |
|---|---|
| EKS control plane | $0.10/hr |
| 1× t3.medium node | $0.047/hr |
| **Total** | **~$0.15/hr** |

~10 min to create, ~10 min to destroy. Never leave it running between sessions.

---

## Pre-flight (before writing eks.tf)

- [ ] Get current public IP (`curl ifconfig.me`) for `cluster_endpoint_public_access_cidrs`

---

## Learning sessions

| # | Topic | What you learn | Status |
|---|---|---|---|
| 1 | Cluster + nodes | Control plane vs data plane, the 3 IAM roles (cluster, node, IRSA), how nodes join | [x] |
| 2 | kubectl access | `aws eks update-kubeconfig`, Access Entries (`authentication_mode = "API"`), SSO role as admin | [x] |
| 3 | Add-ons | CoreDNS, VPC CNI, kube-proxy, EBS CSI — what each one actually does | [ ] |
| 4 | Deploy a workload | Deployment, Service, see it running end to end | [x] |
| 5 | New user access | IAM Identity Center groups → EKS Access Entries, namespace-scoped policy, onboarding/offboarding without Terraform (tested against Session 4's workload) | [x] |
| 6 | Version upgrade practice | Control plane upgrades first then node groups, sequential-only rule (1.34→1.35→1.36), add-on versions auto-resolving via data sources, observing rolling node replacement without dropping traffic | [ ] |
| 7 | IRSA | How pods get scoped IAM permissions without node-level credentials | [ ] |
| 8 | Autoscaling | Cluster Autoscaler vs Karpenter, Spot nodes | [ ] |

Design for Session 2 (access) is already agreed above — implementation still pending.

---

## Minimum eks.tf shape (for reference, not yet written)

```hcl
module "eks" {
  source     = "github.com/coolteddy/aws-terraform-modules//modules/eks?ref=v1.0.0"
  name       = "sandbox-eks-learning"
  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.public_subnet_ids   # POC decision — see Networking above

  cluster_endpoint_public_access       = true
  cluster_endpoint_public_access_cidrs = ["<home-ip>/32"]
  cluster_endpoint_private_access      = true

  # admin_arns left empty — local apply gives Layer-1 admin automatically
}
```

---

## Concepts already covered (teaching recap — before any Terraform written)

These were taught/discussed in depth before Session 1 started. Use this to avoid
re-teaching from scratch when resuming — skim it, then only re-explain what's rusty.

Two topics below got a much deeper live walkthrough than the summary here captures —
full deep-dive notes (diagrams, exact capacity math, the OIDC/IRSA passport analogy)
are saved separately: `notes/Kubernetes-networking.md` (pod IP exhaustion, prefix
delegation mechanics, ENI vs slot, all 4 scaling options) and `notes/OIDC-IRSA-notes.md`
(why the OIDC provider blocks exist, EKS-as-its-own-IdP, the GitHub Actions OIDC
parallel, token-issuance vs token-usage). Read those before Sessions 3 and 6
respectively if this summary isn't enough.

**Networking / ENI**
- Control plane (AWS-managed, outside customer VPC) vs data plane (customer EC2 nodes)
- ENI is a general AWS pattern, not EC2-specific — RDS, Lambda-in-VPC, NAT Gateway, EFS,
  EKS control plane, and VPC Endpoints all use ENIs to get a network presence in the VPC
- Control plane ENIs carry traffic both ways: control-plane→kubelet (port 10250) AND
  kubectl/user→API server (port 443) when private endpoint access is enabled
- Public endpoint access is **not** a NAT translation of the same ENI (unlike EC2+EIP 1:1
  NAT) — it's a separate AWS-managed public front door (like a public NLB). Private endpoint
  access is architecturally closer to PrivateLink: that IS the ENI delivered into the VPC
- Pods get real private VPC IPs via the VPC CNI even when nodes sit in public subnets — the
  node's kubelet pulls images on the pod's behalf, the pod itself never touches the internet
  directly
- `aws eks update-kubeconfig` writes only a DNS hostname + cert data + an `exec` block
  calling `aws eks get-token` — no ENI ID/IP/port embedded. DNS resolves differently
  depending on whether the caller is on the public internet or inside the VPC (private
  hosted zone)

**NAT Gateway vs VPC Endpoints (cost)**
- NAT Gateway: ~$32/month flat, covers all internet traffic including DockerHub
- VPC Endpoints needed for EKS specifically: `ecr.api` + `ecr.dkr` (Interface, ~$7.30/mo
  each), `s3` (Gateway, free), `ec2` (Interface), `sts` (Interface) = ~$29/month minimum,
  but does **not** cover DockerHub — only AWS services
- Add `ssm`/`ssmmessages`/`ec2messages` (~$22/month more) if using SSM Session Manager
  instead of a bastion/SSH
- Decision made for the POC: skip both, use public subnets (see Design decisions above)

**Access & identity**
- EKS Access Entries (`authentication_mode = "API"`) is the modern replacement for the
  old aws-auth ConfigMap
- Layer 1: `bootstrap_cluster_creator_admin_permissions = true` auto-grants admin to
  whichever IAM identity calls `eks:CreateCluster`
- Layer 2: `admin_arns` variable adds explicit Access Entries + `AmazonEKSClusterAdminPolicy`
  associations for other principals
- GitHub Actions OIDC double-hop confirmed by reading the actual code: GitHub OIDC →
  `github-actions-aws-sandbox-infra` (management account gateway role) → Terraform
  provider's own second `assume_role` into sandbox's `OrganizationAccountAccessRole`
  (`providers.tf`). This is why "apply via GitHub Actions vs locally" changes who
  becomes Layer-1 admin — the caller identity is different in each path
- Terraform's `eks:CreateCluster` call hits the EKS **management API**
  (`eks.eu-west-2.amazonaws.com`, normal public AWS API, reachable from any GitHub-hosted
  runner) — completely separate from the cluster's own Kubernetes API server, which is
  gated by `cluster_endpoint_public/private_access`. GitHub Actions can always manage
  cluster infra, but can't `kubectl` into a cluster whose endpoint CIDR excludes it

**Logging / audit**
- Two separate audit trails, don't confuse them: AWS CloudTrail (management plane —
  `eks:CreateCluster`, `CreateAccessEntry`) vs Kubernetes audit log (in-cluster —
  `kubectl get/create/delete/exec`)
- Module already ships K8s audit logs to CloudWatch `/aws/eks/<cluster-name>/cluster`,
  queryable via Logs Insights
- `exec` sessions appear as a `connect` verb on `pods/exec` but do **not** capture the
  literal shell commands typed inside the session

**Self-hosted runners & GitOps (future, after EKS sessions)**
- Self-hosted GitHub Actions runners (EC2 in the VPC, or `actions-runner-controller` pods
  inside EKS itself) poll GitHub outbound-only — no inbound exposure needed. Solves the
  "private-endpoint-only cluster, GitHub-hosted runner can't reach it" problem
- GitOps (pull-based): Argo CD or Flux run as pods **inside** the cluster and pull from
  git via outbound-only connections — removes the need for any inbound kubectl access
  entirely, plus gives self-healing drift detection
- Argo CD chosen over Flux for this learning track specifically because it has a built-in
  UI (visual learning value) — Flux is composable/UI-less; both are CNCF graduated
- App-of-Apps pattern: a root Argo CD `Application` whose source is a git path containing
  other `Application` manifests; the root doesn't deploy workloads itself, it creates
  child `Application` CRDs that Argo CD syncs independently
- Contrast with Helm umbrella charts: Helm tracks **one release, one revision history**
  shared across the parent chart and all subcharts — `helm rollback` reverts everything
  in that revision together, even subcharts that never changed. App-of-Apps gives
  independent per-child rollback but loses the umbrella's "tested-together" guarantee —
  apps can drift to incompatible versions independently. That's a trade-off, not a free
  upgrade
- Existing repo `github.com/coolteddy/k8s-gitops` (tested on kubeadm/multipass) is reusable
  for EKS GitOps testing: `apps/sample-app/` + `argocd/apps/sample-app.yaml` reusable as-is;
  `monitoring/`+`logging/` Helm values reusable with a possible `storageClassName` tweak for
  EBS CSI; `cluster-setup/` (multipass/kind) not applicable to EKS; `cilium/`/`istio/`
  deferred as advanced/optional; the root/bootstrap App-of-Apps `Application` manifest is
  **not yet written** in that repo — needs to be added pointing at `argocd/apps/`
- Stated roadmap: finish EKS sessions → GitOps testing on EKS → move to ECS testing next

---

## After EKS learning is complete (not part of this file's scope)

- Restore `DenySecurityMonitoringDisable` SCP in `aws-org-infra` (deferred security work)
- GitOps testing on top of this cluster (Argo CD, App-of-Apps, reusing `coolteddy/k8s-gitops`)
- Move on to ECS testing

These are tracked in `aws-org-infra/CLAUDE.md` and `MASTER-TEST-PLAN.md`, not here.
