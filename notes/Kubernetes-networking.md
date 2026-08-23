# Kubernetes Networking on EKS — Reference Notes

Personal reference notes from the EKS Session 1 recap/revision (pre-Terraform).
Captures the full networking discussion, start to finish. See `../EKS-LEARNING-PLAN.md`
for the overall EKS learning tracker — this file is the deep-dive companion for one
topic: how pod IPs actually work on EKS and how to scale past the default limits.

---

## 1. ENIs are a general AWS pattern, not EC2-specific

An ENI (Elastic Network Interface) is how any AWS service gets a network presence
inside a VPC. It's not just "the thing an EC2 instance uses" — RDS, Lambda-in-VPC,
NAT Gateway, EFS, the EKS control plane, and VPC Endpoints all use ENIs the same way.

**EKS control plane vs data plane:**
- **Control plane** — AWS-managed (API server, etcd, scheduler, controller-manager),
  runs *outside* your VPC, across multiple AZs for HA. You never patch or SSH into it.
- **Data plane** — your EC2 worker nodes, living inside your VPC like any other EC2
  instance. You own patching/scaling/capacity here (unless using Fargate).

The control plane reaches into your VPC only through ENIs it creates in the subnets
you hand it via `subnet_ids`. Those ENIs carry traffic both ways: control-plane→kubelet
(port 10250) and kubectl/user→API server (port 443, only when private endpoint access
is enabled).

**Public vs private endpoint access — not symmetric:**
- Public endpoint access is **not** a 1:1 NAT of the control plane ENI (unlike an
  EC2+EIP). It's a separate AWS-managed public front door — architecturally more like
  a public NLB sitting in front.
- Private endpoint access **is** the ENI delivered directly into your VPC — closer to
  a PrivateLink pattern. Traffic over this path is genuinely on your private network,
  never touching the internet.

---

## 2. The core question: whose IP address space do control-plane ENIs use?

**Answer: yours.** Control plane ENIs get real private IP addresses carved out of the
exact subnet CIDR you passed in `subnet_ids` — same pool as your EC2 nodes, same pool
as everything else in that subnet. Nothing about it is "out of band."

This matters because of what comes next: **pods draw from the same pool too.**

---

## 3. The actual problem: VPC CNI pod IP allocation

The default AWS VPC CNI assigns pod IPs **directly from the node's subnet CIDR** —
not from some separate overlay range. So you have three consumers competing for the
same finite address pool per subnet:

1. Control plane ENIs
2. Node primary IPs
3. Pod IPs (one real VPC IP per pod, by default)

A `/24` subnet (251 usable addresses) fills up fast once pod density goes up. This is
a well-known real-world EKS pain point — not a POC-only concern.

---

## 4. Four ways big companies solve this

Ranked roughly from "small AWS-native tweak" to "swap the whole CNI":

### 4.1 Prefix Delegation (AWS-native, most common first fix)
Instead of registering one secondary IP at a time, VPC CNI registers a whole `/28`
block (16 addresses) per ENI slot in a single API call. Still draws from the *same*
subnet CIDR — this doesn't create new address space, it just removes an artificial
per-node pod ceiling. Full mechanism in section 5 below.

### 4.2 Custom Networking + a secondary CIDR
Attach a **secondary VPC CIDR** — often from the RFC 6598 "shared address space"
range `100.64.0.0/10` (non-internet-routable) — dedicated purely to pod IPs. Nodes
and the control plane keep the normal routable `10.x.x.x` CIDR; pods draw from the
big secondary block via an `ENIConfig` custom resource per AZ. This is how orgs with
a limited routable CIDR budget stretch it: real, precious address space stays small;
pod addressing gets a large, disposable range.

### 4.3 IPv6 clusters
EKS supports fully IPv6 clusters. Every pod gets a real IPv6 address, and IPv6
subnets are enormous (`/64` minimum) — exhaustion effectively stops being a concern.
Increasingly where large orgs land long-term, at the cost of a bigger architectural
commitment (dual-stack ALBs, DNS, tooling).

### 4.4 Swap the CNI — Cilium (or Calico) in overlay mode
The only option that fully **decouples pod IPs from the VPC CIDR**. Cilium (eBPF-based)
can run in overlay mode (VXLAN/Geneve encapsulation) with its own independent pod
CIDR — no relationship to the VPC subnet at all. Companies usually adopt this less for
IP exhaustion alone and more for eBPF-based network policy, observability, and
performance — IP conservation is a side benefit.
- Trade-off: lose some AWS-native conveniences (Security Groups for Pods, pod-level
  VPC Flow Logs, ALB `target-type=ip` pointing straight at a real pod IP) unless run in
  Cilium's "ENI-native" mode instead — but note that mode still draws from VPC CIDR, so
  it doesn't solve exhaustion; only overlay mode does.

**For our sandbox POC:** none of this needed yet — 1 node, low pod count, `/24`
subnets are plenty. This is exactly the kind of decision a real production /
multi-tenant cluster would need to make deliberately (most likely reaching for 4.1 or
4.2 first).

---

## 5. Prefix Delegation — full mechanism walkthrough

### 5.1 Terminology: ENI vs "slot"

- **ENI** — the actual AWS object (has an ID like `eni-0123...`, a MAC address,
  attached to your instance). This is what API calls target.
- **Slot** — not a separate AWS object. It's just the name for *one unit of that ENI's
  limited capacity*. A `t3.medium` ENI has 6 slots.

"Register a `/28` against the ENI" and "this uses up one slot" are both true at once —
one answers *which interface owns the address block*, the other answers *how much of
that interface's limited capacity it costs*.

### 5.2 Two independent layers — this is the key mental model

| Layer | What it does | Changed by prefix delegation? |
|---|---|---|
| **Layer 1 — ENI (hypervisor-level)** | AWS's network fabric maps an IP → the ENI's MAC → the physical host to deliver the packet to. Scarce, AWS-metered (3 ENIs max on `t3.medium`, 6 slots each). | **Yes** — this is the only layer prefix delegation touches. It's a bulk-registration trick: reserve 16 IPs in one API call instead of 16 separate calls. |
| **Layer 2 — veth pair + node kernel routing (OS-level)** | Once a packet lands on the node via an ENI, the Linux kernel delivers it the last mile to the correct pod via a `veth` pair (virtual ethernet cable: one end in the pod's network namespace, one end in the node's root namespace) and a routing-table entry. Cheap, effectively unlimited, no AWS API involved. | **No** — every pod IP, whether from an individually-registered secondary IP or from inside a delegated prefix, gets its own veth pair and its own routing rule exactly the same way. |

**Bottom line: prefix delegation is purely a Layer 1 change.** It does not introduce a
new routing mechanism — it just gives Layer 2 more addresses to work with per ENI.

### 5.3 Step 1 — no prefix delegation (1 IP = 1 slot = 1 pod)

Using `t3.medium`: max 3 ENIs, max 6 IP slots per ENI.

```
Node (t3.medium)
│
├── ENI #1  (eni-aaa, physical, MAC AA:AA)        ← AWS object; API calls target THIS
│     │
│     ├─ slot 1 → 10.2.0.10  (node's own primary IP, not a pod)
│     ├─ slot 2 → 10.2.0.11  ──[veth pair]──▶  Pod A's network namespace
│     ├─ slot 3 → 10.2.0.12  ──[veth pair]──▶  Pod B's network namespace
│     ├─ slot 4 → 10.2.0.13  ──[veth pair]──▶  Pod C's network namespace
│     ├─ slot 5 → 10.2.0.14  ──[veth pair]──▶  Pod D's network namespace
│     └─ slot 6 → 10.2.0.15  ──[veth pair]──▶  Pod E's network namespace
│
├── ENI #2  (eni-bbb) → same pattern → ~5 more pods
└── ENI #3  (eni-ccc) → same pattern → ~5 more pods

Total: 3 ENIs × 6 slots = 18 slots → ~17 pods usable
(AWS formula: N ENIs × (M IPs/ENI − 1) + 2 ≈ 17 for t3.medium)
```

Packet delivery for `10.2.0.11`: VPC fabric sees "belongs to `eni-aaa`" → delivered to
the node's physical interface → node kernel routing table says "10.2.0.11 → veth-podA"
→ handed to Pod A.

### 5.4 Step 2 — prefix delegation (1 slot = a /28 = up to 16 pods)

Same ENI object, same 6 slots, same subnet CIDR — only the contents of each slot change.

```
Node (t3.medium)
│
└── ENI #1  (eni-aaa, physical, MAC AA:AA)        ← SAME ENI object as Step 1
      │
      ├─ slot 1 → 10.2.0.10   (node's own primary IP — still unusable by pods)
      │
      ├─ slot 2 → PREFIX 10.2.0.16/28   ← ONE API call registers this whole
      │     │                              16-address block against eni-aaa
      │     ├─ 10.2.0.17 ──[veth pair]──▶  Pod A
      │     ├─ 10.2.0.18 ──[veth pair]──▶  Pod B
      │     ├─ 10.2.0.19 ──[veth pair]──▶  Pod C
      │     ├─ ...
      │     └─ 10.2.0.31 ──[veth pair]──▶  Pod P   (16th pod, all from ONE slot)
      │
      ├─ slot 3 → PREFIX (another /28) → 16 more pod IPs
      ├─ slot 4 → PREFIX (another /28) → 16 more pod IPs
      ├─ slot 5 → PREFIX (another /28) → 16 more pod IPs
      └─ slot 6 → PREFIX (another /28) → 16 more pod IPs

  Fully packed: 5 usable slots × 16 = 80 pod IPs on THIS ONE ENI
```

Packet delivery for `10.2.0.19`: **identical path to Step 1** — VPC fabric sees
"belongs to `eni-aaa`" (the whole `/28` is registered to that one ENI) → delivered to
the node → kernel routing table says "10.2.0.19 → veth-podC" → handed to Pod C.
Nothing about delivery changed; `eni-aaa` just answers to more addresses now.

### 5.5 Full capacity math (corrected)

- Per ENI, fully packed: 5 usable slots × 16 addresses = **80 pod IPs**
- Across all 3 ENIs on the node: theoretically up to **240 pod IPs**
- In practice, EKS's kubelet config caps `max-pods` around **110** for most instance
  types once prefix delegation is on — a deliberate Kubernetes-recommended sane
  ceiling, not an IP-math limit.

**The real shift prefix delegation causes:** before, the *binding constraint* on pods
per node was AWS's IP-registration math (~17). After, the binding constraint becomes
Kubernetes' own `max-pods` recommendation (~110) — a completely different, unrelated
limit that has nothing to do with address availability anymore.

### 5.6 One important caveat

Prefix delegation raises the **per-node pod ceiling** — it does not create new subnet
address space. It's still carving `/28` blocks out of the same subnet CIDR (e.g. our
`10.2.0.0/24`), just in bigger, more efficient chunks. A busy multi-tenant cluster can
still exhaust total subnet capacity; prefix delegation just means you need fewer,
larger nodes to hit a given pod count, not that the subnet itself grew. If the goal is
to stop consuming your "real" routable CIDR entirely, that's what option 4.2 (custom
networking with a dedicated secondary CIDR) or 4.3 (IPv6) are for.

---

## Where this fits in the EKS learning plan

This was pre-Session-1 conceptual recap, triggered while reviewing the module's IAM
role code (`aws-terraform-modules/modules/eks/main.tf`) and asking what happens when
the control plane's ENIs land in our VPC. We are **not** enabling any of the above
(prefix delegation, custom networking, IPv6, alternate CNI) for the sandbox POC — the
default VPC CNI with plain node/pod IPs is fine at our scale (1 node). This file exists
so the reasoning isn't lost by the time it actually matters (a real multi-tenant
cluster, e.g. for Loadberry).
