# OIDC & IRSA — Deep Dive Notes

Personal reference notes from the EKS Session 1 recap, covering the OIDC identity
federation discussion in full — why it exists, how it works, and how it maps to a
pattern you already know (GitHub Actions OIDC). See `../EKS-LEARNING-PLAN.md` for the
overall tracker and `Kubernetes-networking.md` for the networking-side deep dive.
IRSA itself is formally Session 6 — these notes are the conceptual groundwork.

---

## 1. The problem IRSA solves

Every pod on a node inherits that node's IAM role by default (the node role from
Session 1 Part 1 — `AmazonEKSWorkerNodePolicy` + CNI + ECR-read). That's too broad:
if one pod needs S3 access and another needs nothing, both can still reach for the
same node-wide credentials via the instance metadata service. IRSA scopes AWS
permissions down to the individual pod/ServiceAccount level instead.

---

## 2. The core mental model: "Login with Google," but for pods

A website with a "Login with Google" button doesn't know your password. It trusts
**Google** to vouch for you — Google is the **Identity Provider (IdP)**. You log into
Google, Google hands back a signed token ("I'm Google, I vouch this is user X"). The
website checks (1) is this signature genuinely from Google, (2) does the token say
what's expected. If both pass, you're in — the website never touched your password.

`resource "aws_iam_openid_connect_provider"` is the website's admin-panel action of
saying "I'll accept Google as a trusted login provider." Before that exists, AWS IAM
trusts nobody.

**EKS itself is the identity provider.** Every EKS cluster runs its own dedicated
OIDC identity provider, baked into the control plane the moment it's created — unique
per cluster, hence a unique issuer URL each time. It doesn't vouch for human logins;
it vouches for **Kubernetes ServiceAccounts running inside it** ("I am this cluster,
and I vouch this token belongs to ServiceAccount `X` in namespace `Y`").

---

## 3. The three Terraform blocks, mapped to the analogy

```hcl
locals {
  cluster_oidc_issuer = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

data "tls_certificate" "oidc" {
  url = local.cluster_oidc_issuer
}

resource "aws_iam_openid_connect_provider" "this" {
  url             = local.cluster_oidc_issuer
  thumbprint_list = [data.tls_certificate.oidc.certificates[0].sha1_fingerprint]
  client_id_list  = ["sts.amazonaws.com"]
}
```

1. **`local.cluster_oidc_issuer`** — "What's the web address of this cluster's own
   identity provider?" Auto-created by AWS, unique per cluster. (Like looking up
   Google's login URL.)
2. **`data "tls_certificate" "oidc"`** — "Fetch that identity provider's certificate
   so we have something real to check signatures against later." (Like a website
   needing Google's public certificate to verify a token wasn't forged.)
3. **`resource "aws_iam_openid_connect_provider"`** — "Officially tell AWS IAM: trust
   this specific identity provider, verified by this specific certificate, only for
   STS logins (`client_id_list = ["sts.amazonaws.com"]`)." The literal "add trusted
   provider" action.

**Important: this alone grants zero permissions.** It only makes IAM start
*listening* to tokens from this source. Nobody can assume anything yet — that's
step two, below.

---

## 4. Step two — the part that actually grants access

A role with a trust policy naming the registered provider AND a condition narrowing
exactly who's allowed to use it:

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "<the-oidc-provider-arn-from-section-3>" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "<oidc-issuer>:sub": "system:serviceaccount:kube-system:ebs-csi-controller-sa"
    }
  }
}
```

Nobody gets in without matching that `sub` condition, no matter how many things trust
the provider generally. **As of Session 1, only step 1 (section 3) exists in
`main.tf`** — no role trusts the provider yet. That's what Session 6 (IRSA) actually
builds.

---

## 5. This is the exact same pattern as GitHub Actions OIDC

Not similar — literally the same AWS building block, reused:

| | GitHub Actions (already built, `aws-org-infra`) | EKS/IRSA |
|---|---|---|
| Identity Provider | `token.actions.githubusercontent.com` | This cluster's own unique OIDC issuer |
| Trust registration | `aws_iam_openid_connect_provider` for GitHub | `aws_iam_openid_connect_provider` for the cluster |
| What the token identifies | A specific repo/branch (`repo:coolteddy/aws-sandbox-infra:*`) | A specific ServiceAccount (`system:serviceaccount:kube-system:ebs-csi-controller-sa`) |
| Who presents the token | GitHub's runner, automatically, during a workflow | Kubernetes/EKS, automatically, injected into the pod |
| The API call | `sts:AssumeRoleWithWebIdentity` | `sts:AssumeRoleWithWebIdentity` — identical call |

---

## 6. Full end-to-end example: EBS CSI driver getting scoped access

1. Create IAM role `ebs-csi-controller-role` with the trust policy from section 4.
2. Attach `AmazonEBSCSIDriverPolicy` to that role (the actual `CreateVolume` /
   `AttachVolume` / `DeleteVolume` permissions).
3. Create a Kubernetes `ServiceAccount` named `ebs-csi-controller-sa`, annotated with
   that role's ARN (`eks.amazonaws.com/role-arn`).
4. Deploy the EBS CSI driver pod using that ServiceAccount.
5. EKS automatically injects a signed token into the pod (see the two-moment
   breakdown in section 7 — this is Moment 1).
6. The driver's AWS SDK presents that token to STS, which checks it against the
   trusted provider + the `sub` condition, and issues temporary credentials scoped
   to exactly that role (Moment 2).

**The payoff:** an unrelated pod (e.g. plain nginx, using the `default`
ServiceAccount) has no annotation and no matching trust-policy condition — it can
never assume this role, even though it's sitting on the same node with the same node
role underneath it.

---

## 7. Two moments — getting the token vs using the token

These are **two sequential steps of one flow, done by two different actors** —
not alternative scenarios. Every credential fetch goes through both, always in
this order. Analogy: getting a passport, then using it at a border crossing.

**Moment 1 — the "passport office" (Kubernetes machinery: kubelet + API server)**
- A mutating admission webhook (part of the cluster) intercepts any pod using an
  IRSA-annotated ServiceAccount and injects a projected token volume + two env vars
  (`AWS_ROLE_ARN`, `AWS_WEB_IDENTITY_TOKEN_FILE`).
- **`kubelet`** requests the actual signed token by calling the API server's
  `TokenRequest` endpoint, scoped to audience `sts.amazonaws.com` (matches
  `client_id_list` from section 3). Automatic, periodically refreshed (~hourly) —
  the pod's own code never asks for this.

**Moment 2 — the "border checkpoint" (pod's app code + AWS STS, cluster NOT involved)**
- When the app inside the pod wants AWS credentials, it reads the already-mounted
  token file off local disk and calls **AWS STS directly**
  (`sts:AssumeRoleWithWebIdentity`). The EKS API server is not part of this call.
- STS verifies the token's signature itself, independently, using the cluster's
  published public keys (JWKS) — **no live round-trip back to the cluster to ask
  "is this valid?"**
- Can happen many times, reusing the same token file until it expires and Moment 1
  quietly issues a new one.

This applies identically to every ServiceAccount configured this way — the
EBS CSI example in section 6 is just one instance of a fully general mechanism.

---

## Where this fits in the EKS learning plan

Conceptual groundwork done during Session 1 recap, before any Terraform was written.
IRSA itself — actually creating the role, trust policy, and annotated ServiceAccount
from section 6 — is Session 6 in `EKS-LEARNING-PLAN.md`. Not applying any of this yet;
recorded here so the reasoning survives until then.
