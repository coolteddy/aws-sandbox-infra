# EKS Access Entries vs. Native Kubernetes RBAC — Notes

Two separate, parallel mechanisms live on every EKS Access Entry: AWS-managed
"access policies" (what we used for the Session 5 test) and native Kubernetes RBAC
via `kubernetes_groups` (the fully-custom escape hatch). Worked out while asking
"where did the verbs go?" about `AmazonEKSEditPolicy`. See `Cluster-Access-notes.md`
and `../EKS-LEARNING-PLAN.md`.

---

## 1. Native Kubernetes RBAC — the way it's always worked

```yaml
kind: Role                      # or ClusterRole for cluster-wide
metadata:
  name: pod-editor
  namespace: default             # only present on Role, not ClusterRole — this IS the scope
rules:
- apiGroups: [""]
  resources: ["pods", "deployments"]
  verbs: ["get", "list", "watch", "create", "update", "patch", "delete"]   # explicit, hand-written
---
kind: RoleBinding                # or ClusterRoleBinding
metadata:
  name: pod-editor-binding
subjects:
- kind: User                     # or Group
  name: some-identity             # has to come from somewhere — see section 3
roleRef:
  kind: Role
  name: pod-editor
```

Scope = choosing `Role` (namespaced) vs `ClusterRole` (cluster-wide). Verbs are
always something you write yourself, resource by resource, in `rules`.

## 2. What `AmazonEKSEditPolicy` (and friends) actually are

AWS pre-packaged four bundles (`View`, `Edit`, `Admin`, `ClusterAdmin`) that closely
mirror Kubernetes' own **built-in** `view`/`edit`/`admin`/`cluster-admin`
ClusterRoles. Picking `AmazonEKSEditPolicy` means "give me whatever verb set the
standard `edit` ClusterRole already has" — get/list/watch/create/update/patch/delete
on most objects, no RBAC changes, no Secret reads. The verbs still exist, they're
just decided for you inside the AWS-managed policy, invisible and non-editable.
`access_scope` (Cluster vs Namespace) is the only real dial available — same idea
as `Role` vs `ClusterRole` above, without writing the verbs yourself.

**Trade-off:** speed and simplicity for 4 fixed tiers, vs. full flexibility. If you
need something in between — e.g. "can only `get`/`list` pods, nothing else" — access
policies alone can't express that.

## 3. The escape hatch: `kubernetes_groups`

Every `aws_eks_access_entry` supports an optional `kubernetes_groups` field — you
saw this already in the console (the node role is mapped to group `system:nodes`).
Setting this maps the IAM principal to a **native Kubernetes RBAC group name** —
arbitrary text, Kubernetes doesn't validate it against anything, it's purely a
label that a `RoleBinding`/`ClusterRoleBinding`'s `subject` can reference. (Avoid
the `system:` prefix — reserved for built-in uses like `system:nodes`.) This
replaces what the old `aws-auth` ConfigMap used to do for identity mapping; the
actual permissions then come from **native, fully custom** RBAC objects you write
and `kubectl apply` yourself — same syntax as section 1.

An access entry can carry an access-policy-association **and** `kubernetes_groups`
at the same time (they're not mutually exclusive), but picking one primary
strategy per principal keeps things easier to reason about.

### Worked example — custom "pods, read-only, nothing else" role

**Terraform — the access entry, mapped to a group instead of an access policy:**
```hcl
resource "aws_eks_access_entry" "custom_example" {
  cluster_name      = module.eks.cluster_name
  principal_arn     = var.some_role_arn
  kubernetes_groups = ["custom:pod-viewer"]
}
```
No `aws_eks_access_policy_association` needed here — the group-based path bypasses
AWS-managed policies entirely; permissions come purely from native RBAC bound to
this group name.

**Kubernetes side — applied via `kubectl`, not Terraform, since these are native
K8s objects:**
```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: pod-get-list-only
rules:
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: pod-get-list-only-binding
subjects:
- kind: Group
  name: custom:pod-viewer          # must exactly match kubernetes_groups above
  apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole
  name: pod-get-list-only
  apiGroup: rbac.authorization.k8s.io
```
```bash
kubectl apply -f pod-viewer-role.yaml
```

**Result:** whoever assumes that IAM principal now authenticates to the cluster as
a member of group `custom:pod-viewer`, and gets exactly `get`/`list`/`watch` on
pods — nothing else, not even the broader `edit`/`view` tiers' other permissions.
Full verb-level control, at the cost of writing the RBAC YAML by hand.

---

## Where this fits in the EKS learning plan

Came up while reviewing the Session 5 (New user access) Access Entry we actually
applied — `AmazonEKSEditPolicy` scoped to the `default` namespace. This file covers
the alternative path (`kubernetes_groups`) not used in that test, kept here for
whenever finer-grained access than the 4 built-in tiers is actually needed.
