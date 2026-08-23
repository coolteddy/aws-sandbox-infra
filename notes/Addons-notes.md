# EKS Managed Add-ons — Notes

Reference notes on how EKS managed add-ons actually work, covering everything
discussed while reviewing `main.tf`'s add-on data sources and resources — before
Session 3 (Add-ons) actually happens. See `../EKS-LEARNING-PLAN.md` for the tracker,
`Kubernetes-networking.md` for pod IP mechanics, `OIDC-IRSA-notes.md` for IRSA.

---

## 1. Why the `data "aws_eks_addon_version"` blocks exist

```hcl
data "aws_eks_addon_version" "coredns" {
  addon_name         = "coredns"
  kubernetes_version = var.cluster_version
  most_recent        = false
}
```

Each managed add-on (CoreDNS, kube-proxy, VPC CNI, EBS CSI) has its own version
string, independent of the Kubernetes version — and the EKS API requires an exact
version string when creating an add-on, no "latest" keyword. Hardcoding that string
goes stale fast, and isn't guaranteed compatible with every Kubernetes version. This
data source asks AWS live, at plan/apply time: "what's the version for `coredns`
compatible with `var.cluster_version`?"

`most_recent = false` is deliberate: it means "give me AWS's own recommended/default
version for this Kubernetes version," not "give me the newest release regardless of
how battle-tested it is" (`most_recent = true` would do that instead). The safer,
boring choice for infrastructure.

Used later via:
```hcl
addon_version = lookup(var.addon_version_overrides, "coredns", data.aws_eks_addon_version.coredns.version)
```
`lookup()` = "use my override if I set one in `addon_version_overrides`, otherwise
fall back to what the data source resolved."

**Payoff for the planned Session 7 upgrade practice (1.34→1.35→1.36):** bumping
`cluster_version` automatically re-resolves all four lookups to the correct matching
versions for the new Kubernetes version — no manual hunting for compatible add-on
builds.

**No `count`/conditional on these data blocks** — they run every `plan`/`apply`
regardless of `enable_addons`, harmlessly (no resource created, just a lookup).

---

## 2. What happens if a lookup finds no matching version

Fails fast, safely — **at `plan` time**, before touching any resources. If AWS's API
returns zero results for an `addon_name`/`kubernetes_version` combo, the Terraform
provider errors out immediately, naming exactly which combo failed. Not a silent null
that creates a broken add-on later — the whole plan stops.

Realistic causes: a typo in `addon_name`, or a `kubernetes_version` too new for that
add-on to support yet (most likely right after a brand-new EKS version ships, before
add-on builds catch up). Not expected to bite us — our four add-ons are AWS's
standard core set, kept in lockstep with every EKS release, and `1.34` is an
established, stable version.

---

## 3. `enable_addons = false` doesn't mean "no CoreDNS at all"

Discovered while reviewing the Session 1 `terraform plan` output: `aws_eks_cluster`
carries `bootstrap_self_managed_addons = true` — an AWS API default we never set
ourselves. This means EKS auto-installs its **own** default versions of
CoreDNS/kube-proxy/VPC CNI as "self-managed" add-ons the moment the cluster is
created — because a cluster genuinely can't function without some CNI running, nodes
couldn't even get pod networking otherwise.

So `kubectl get nodes` shows `Ready`, DNS resolves, pods get real IPs — same as if
`enable_addons` were `true`. What `enable_addons = false` actually controls is
narrower: whether Terraform **tracks and version-pins** these via `aws_eks_addon`
resources, or leaves AWS to run whatever it defaults to, untracked. Session 3 is
about **adopting** these into Terraform-managed, version-pinned resources — not
installing something from nothing.

---

## 4. `resolve_conflicts_on_create = "OVERWRITE"` — what it actually does

```hcl
resource "aws_eks_addon" "coredns" {
  ...
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
}
```

**Not** "delete CoreDNS, then create a brand new one" — that would cause a real gap.
It means: *if the existing Deployment's config disagrees with what the addon wants
(different image version, different settings), let the addon's pinned config win* —
applied by updating the **existing** Kubernetes Deployment object in place, the same
way `kubectl apply` on a Deployment you already have updates it rather than deleting
it first.

**Concrete example — Session 3 adopting the self-managed CoreDNS from section 3:**

```
Before:  kube-system/coredns Deployment, 2 replicas, AWS-default version, untracked

Terraform creates aws_eks_addon "coredns" (pinned version, OVERWRITE) →
  EKS updates the EXISTING Deployment's spec in place → triggers a normal
  Kubernetes rolling update:

    Step 1: [old, old]              — both replicas serving DNS
    Step 2: [old, new-starting]     — new pod starts, waits for Ready
    Step 3: [old, new]              — new pod Ready → 1 old pod terminated
    Step 4: [new, new]              — repeat for the second replica
```

At every step, at least one CoreDNS pod is up and answering queries — a smooth
handoff, not an outage. This only risks a gap if CoreDNS ran a single replica with no
redundancy during its own swap — the default is 2 specifically to make this safe.
The "conflict" OVERWRITE resolves is "self-managed defaults vs. our pinned config,"
not "old instance vs. new instance."

(The alternative values, for reference: `NONE` — fail creation if a conflicting
resource already exists; `PRESERVE` — keep existing custom configuration values,
only add what's missing. The module deliberately chooses `OVERWRITE` so
Terraform-managed configuration is always authoritative.)

---

## Where this fits in the EKS learning plan

Conceptual groundwork from reviewing `main.tf`'s add-on blocks during Session 1,
before Session 3 (Add-ons) actually happens. Nothing here is applied yet —
`enable_addons = false` for Session 1's cluster; this file exists so the reasoning
survives until Session 3.
