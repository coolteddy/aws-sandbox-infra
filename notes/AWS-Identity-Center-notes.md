# AWS IAM Identity Center — Notes

How `setnay-admin`/`setnay-sandbox` actually work, worked out while debugging the
kubectl access issue in Session 1. See `Cluster-Access-notes.md` for how this
connects to the EKS auth failure specifically.

---

## 1. One person, multiple account-scoped credentials

There is exactly **one** IAM Identity Center user: `setnaybalu`, created once in
Identity Center's own built-in directory (confirmed by the `sso_start_url` format
`https://d-XXXXXXXXXX.awsapps.com/start/` — the `d-` prefix is specific to
Identity Center's native directory, not an external IdP).

That one user is assigned the same **permission set** (`AdministratorAccess` — a
reusable template of IAM policies, itself not tied to any account) separately to
multiple **AWS accounts**. Each (user + permission set + account) combination is
its own distinct assignment, invisible as a single named "thing" in the AWS
console — it only shows up as a row under that account's "Assigned users" list.

## 2. `setnay-admin` vs `setnay-sandbox` — the actual difference

Both profile blocks in `~/.aws/config` are identical except for one field:

```ini
[profile setnay-admin]           [profile setnay-sandbox]
sso_session    = setnay          sso_session    = setnay
sso_account_id = <management-account-id>   sso_account_id = <sandbox-account-id>   ← only this differs
sso_role_name  = AdministratorAccess       sso_role_name  = AdministratorAccess
region         = eu-west-2       region         = eu-west-2
```

`sso_account_id` is the entire distinction. Same login, same permission-set name,
different target account → completely different temporary credentials each time.
Proof: `aws sts get-caller-identity --profile <name>` returns a different
`"Account"` field for each, even though both show the same user (`setnaybalu`) and
same role name pattern (`AWSReservedSSO_AdministratorAccess_.../setnaybalu`).

These profile *names* (`setnay-admin`, `setnay-sandbox`) are purely local labels in
a config file on this machine — AWS itself has no concept of them.

## 3. `org-bootstrap` is a genuinely different kind of thing

Unlike the SSO profiles above, `org-bootstrap` has no `sso_session` at all in
`~/.aws/config` — it's a static-key IAM user, not routed through Identity Center.
It's the break-glass credential used for the very first `1-bootstrap/` apply,
before Identity Center existed for `setnaybalu` to even be a user within. Kept
alive only for emergencies (e.g. Identity Center itself becomes unavailable) — not
used for routine work.

## 4. How to verify any of this yourself, not just take it on faith

- `aws sts get-caller-identity --profile <name>` — shows the real account ID and
  ARN for whatever that profile actually resolves to.
- `aws organizations describe-organization --profile setnay-admin` — succeeds only
  when called from the actual management account; fails with AccessDenied from a
  member account. Real functional proof of which account is "management," not
  just a label.
