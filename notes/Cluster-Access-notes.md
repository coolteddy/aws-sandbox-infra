# Cluster Access — bootstrap_cluster_creator_admin_permissions Notes

Reference notes on why Session 1 applied locally instead of via GitHub Actions, and
what that decision actually controls. Ties into Session 2 (kubectl access). See
`../EKS-LEARNING-PLAN.md` for the tracker.

---

## 1. What the setting does

```hcl
access_config {
  authentication_mode                         = "API"
  bootstrap_cluster_creator_admin_permissions = true
}
```

Grants Layer-1 cluster-admin to *whichever identity's session actually calls*
`eks:CreateCluster` — automatically, no extra config, at the moment the cluster is
created. Whoever's credentials are active during `terraform apply` becomes admin.

---

## 2. Why local apply, not GitHub Actions

If this had been applied via CI instead, the caller would have been the GitHub
Actions gateway role (`github-actions-aws-sandbox-infra`) → assumed into
`OrganizationAccountAccessRole`. *That role* would have become Layer-1 admin — not
the human working on this. `kubectl` access would then require a separate,
explicit `admin_arns` entry (Layer 2) added afterward just to grant the human
account back in.

Applying locally, under your own SSO login, means the assumed-role session at
`CreateCluster` time is tied to you — admin automatically, `admin_arns` stays
empty. One less thing to configure for a learning session.

---

## 3. Correction: it doesn't matter which local profile

Learned the hard way, mid-session, via a DynamoDB lock error: it does **not**
matter whether the base local profile is `setnay-admin` or `setnay-sandbox` — both
ultimately produce the exact same final identity (`OrganizationAccountAccessRole`
in the sandbox account), because the *provider block's own separate `assume_role`*
always hops there regardless of which local profile you started from. The real
distinction that matters is **local terminal (you) vs. CI pipeline (a service
identity)** — not which specific local profile.

(Separately: the Terraform *backend*, unlike the provider, has no `assume_role` of
its own — it needs the base credentials to directly be the management account,
since that's where the state bucket + DynamoDB lock table live. That's an
unrelated reason `setnay-admin` is the right base profile — nothing to do with
cluster admin.)

---

## 4. Why this is fine here, but not the real production answer

Works cleanly because this is a personal learning account — "whoever can run
`terraform apply` locally" is just one person. In a real multi-engineer setup (or
Loadberry's real production cluster later), you'd want explicit `admin_arns`
entries or IAM Identity Center group mappings (see the "User Access Management"
section added to the eks module's README) instead of relying on transient
CI/local-apply identity — production applies typically run through CI, and
cluster-admin access shouldn't hinge on who happened to run the very first apply.

---

## 5. Correction — same account isn't the same identity (learned via a real kubectl failure)

Section 3 above described choosing between `setnay-admin`/`setnay-sandbox` for
*Terraform* — true, and unaffected by this. But a second, separate identity
mismatch appeared when configuring `kubectl` directly:

- Terraform's `apply` used base profile `setnay-admin`, and `providers.tf` has its
  own explicit `assume_role` hop into `arn:aws:iam::<sandbox-account-id>:role/OrganizationAccountAccessRole`.
  **That exact role** called `eks:CreateCluster`, so EKS granted it Layer-1 admin.
- `setnay-sandbox` does **not** go through that hop — it's IAM Identity Center's own
  auto-provisioned role, a completely different ARN
  (`assumed-role/AWSReservedSSO_AdministratorAccess_.../setnaybalu`), even though
  it's scoped to the same sandbox account.
- EKS Access Entries check the **exact principal ARN**, not "any admin identity in
  this account." So `aws eks update-kubeconfig --profile setnay-sandbox` correctly
  *found* the cluster (right account), but `kubectl get nodes` still failed with
  "the server has asked for the client to provide credentials" — AWS-level auth
  succeeded, but this specific identity had zero Kubernetes RBAC mapping.

**Fix:** add a role-assuming profile that replicates Terraform's exact hop:
```ini
[profile sandbox-cluster-admin]
role_arn       = arn:aws:iam::<sandbox-account-id>:role/OrganizationAccountAccessRole
source_profile = setnay-admin
region         = eu-west-2
```
`source_profile = setnay-admin` specifically, not `setnay-sandbox` —
`OrganizationAccountAccessRole`'s trust policy only trusts the management account.

**The general lesson:** "same account" and "same identity" are not the same
question. Two profiles can both resolve to valid admin credentials in the correct
account and still be completely different principals as far as anything that does
its own fine-grained identity mapping (like EKS Access Entries) is concerned.

---

## Where this fits in the EKS learning plan

Captured during Session 1, directly relevant heading into Session 2 (kubectl
access) — this is why `admin_arns` stays empty and why your own SSO identity will
already have admin once `update-kubeconfig` is run.
