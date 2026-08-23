# Notes Index

One-line index of the deep-dive reference notes in this folder. See
`../EKS-LEARNING-PLAN.md` for the session tracker itself — these are the
"went deeper than the tracker summary" write-ups.

| File | Covers |
|---|---|
| `Kubernetes-networking.md` | Pod IP exhaustion, prefix delegation mechanics (ENI vs slot, the 2-layer model), all 4 scaling options (prefix delegation, custom networking, IPv6, alternate CNI) |
| `Cluster-Access-notes.md` | `bootstrap_cluster_creator_admin_permissions`, why local apply not GitHub Actions, the `setnay-admin` vs `setnay-sandbox` correction |
| `Addons-notes.md` | Add-on version lookup data sources, self-managed vs Terraform-managed add-ons, `resolve_conflicts_on_create = OVERWRITE` mechanism |
| `OIDC-IRSA-notes.md` | OIDC identity federation basics (EKS-as-its-own-IdP), the 3 Terraform blocks, the GitHub Actions OIDC parallel, token issuance vs token usage (2-moment model) |
| `AWS-Identity-Center-notes.md` | How `setnay-admin`/`setnay-sandbox` actually work — one user, multiple account-scoped credentials, the one-line config difference, why `org-bootstrap` is a different kind of credential |
| `EKS-Access-Entries-vs-RBAC-notes.md` | AWS-managed access policies (fixed tiers) vs. native Kubernetes RBAC via `kubernetes_groups` (full custom verbs), with a worked example of hand-writing a `ClusterRole`/`ClusterRoleBinding` |

Add a new row here whenever a new deep-dive note gets added.
