# linktrace-infra

AWS infrastructure for [LinkTrace](https://github.com/jackmcintyre333/LinkTrace).
It is one k3s node on a $20/month hard budget.

- **Terraform** declares what exists: network, node, storage, secrets, alarms and budgets.
- **Ansible** decides how the node is configured: hardening, k3s and the Argo CD bootstrap.
- **Argo CD** then deploys everything in the cluster from
  [linktrace-gitops](https://github.com/jackmcintyre333/linktrace-gitops).

```
bootstrap/            one-time, applied by hand: state bucket, GitHub OIDC, CI roles, guard rails
envs/prod/            the environment (applied by CI after your approval)
modules/
  network/            VPC, one public subnet, no NAT, security group with zero inbound rules
  cluster/k3s/        node role, launch template, 1-node ASG, overnight schedule, user-data
  cluster/eks/        swap point (README only), see docs/eks-swap.md
  storage/            data EBS volume (Postgres), weekly snapshots, pg_dump bucket
  secrets/            SSM parameters (created empty; values set by hand)
  observability/      log groups, metric filters, alarms → email, dashboard
  budget/             $20 budgets (credits excluded + net bill), cost anomaly alerts
  cloudflare/         Phase 2: tunnels, DNS
ansible/              node configuration, pulled by the node itself (see docs/security-controls.md)
```

**Region us-east-2, account 831665361266** (the "LinkTrace" project of the
AWS simplified sign-up, with a hard $20/month spend limit). Costs are
explained in [docs/cost-model.md](docs/cost-model.md).

## How changes ship

| Event | What runs |
|---|---|
| Pull request | lint (commits, PR title, yamllint, actionlint), terraform-checks (fmt, validate, tflint, checkov), **plan** posted on the PR, plus ansible-lint and molecule when `ansible/` changed |
| Merge to `main` | The same checks, then the plan is saved to the private state bucket. **deploy** then waits for your approval in the `prod` environment. |
| Approve deploy | Applies *exactly* the saved plan, cuts `vX.Y.Z` (Conventional Commits; `feat`→minor, `fix`→patch), and sets SSM `/linktrace/prod/ansible_ref` to that tag. The node's ansible-pull timer applies it within 30 minutes. |

Nothing reaches AWS without your approval. CI never holds AWS keys:

- **Plans** assume `linktrace-ci-plan`, a read-only role, through GitHub OIDC.
- **Applies** assume `linktrace-ci-apply`, which only the `prod` environment can use.

The apply role is capped by explicit denies. It cannot create:

- NAT gateways, load balancers, RDS, EKS or ElastiCache
- Elastic IPs
- instances other than t4g.micro or t4g.small
- volumes over 30 GB
- IAM users

It also cannot touch its own guard rails.

Required status checks for the `main` ruleset: `lint`, `terraform-checks`,
`plan`, `ansible-lint`, `molecule`. The two Ansible checks report "skipped"
when `ansible/` is unchanged, which GitHub counts as passing.

## Bootstrap (once)

Use **AWS CloudShell** in the LinkTrace account, region **us-east-2**. It
already holds short-lived credentials for your `AccountFullAccessRole`, so no
access keys are needed.

```bash
# 1. Tools and code
sudo dnf install -y dnf-plugins-core
sudo dnf config-manager --add-repo https://rpm.releases.hashicorp.com/AmazonLinux/hashicorp.repo
sudo dnf install -y terraform git
git clone https://github.com/jackmcintyre333/linktrace-infra.git && cd linktrace-infra/bootstrap

# 2. First apply on local state (the state bucket doesn't exist yet)
mv backend.tf backend.tf.off
terraform init
terraform apply          # review: state bucket, OIDC provider, 2 CI roles, boundary + cost-ceiling policies

# 3. Move bootstrap's own state into the bucket it just made
mv backend.tf.off backend.tf
terraform init -migrate-state   # answer "yes"
rm -f terraform.tfstate terraform.tfstate.backup
```

The apply refuses to run if the credentials belong to any account other than
`831665361266`.

Later changes to `bootstrap/` (for example lifting a guard rail) are also
applied by hand from CloudShell: `terraform init && terraform apply`. CI only
lints and validates `bootstrap/`.

## GitHub settings (once)

In **Settings → Secrets and variables → Actions**:

| Name | Kind | Value |
|---|---|---|
| `ALERT_EMAIL` | secret | Where alarms and budget alerts go. It's a secret because the repo is public. |
| `CLOUDFLARE_API_TOKEN` | secret | Phase 2 only: Account: Cloudflare Tunnel Edit; Zone: DNS Edit, Zone Read |
| `CLOUDFLARE_ACCOUNT_ID` | variable | Phase 2 only |

Also set up:
- **Environment `prod`:** you as required reviewer, deployment branches limited to `main`.
- **Ruleset on `main`:**
  - PR required (0 approvals)
  - The required checks above
  - No force pushes or deletions
- **Tag ruleset `v*`:** tags can't be updated or deleted.

## First deploy

1. Open a PR. The plan shows about 45 resources to create. Merge it.
2. Approve **deploy**. Terraform creates everything, and the node boots and
   runs ansible-pull from `main`. The first release tag becomes the pinned
   ref from then on.
3. **Set the API keys** when convenient (next section). The Postgres password
   and `SECRET_KEY` are generated by Terraform, so nothing is racing the
   first boot.
4. **Confirm the SNS email subscription** (AWS sends a "Subscription
   Confirmation" email), or alarms go nowhere.

## Set the secrets

`/linktrace/prod/postgres/PASSWORD` and `/linktrace/prod/app/SECRET_KEY` are
generated by Terraform (write-only values, so they never appear in a plan) and
need nothing from you. The third-party keys are created as `CHANGE_ME` and
Terraform never overwrites them. Set them in CloudShell, reading the value
from a hidden prompt so it doesn't land in shell history:

```bash
p=/linktrace/prod
read -s -p "Resend API key: " V; echo
aws ssm put-parameter --overwrite --type SecureString --name $p/app/RESEND_API_KEY --value "$V"; unset V
# Leave RESEND_API_KEY as CHANGE_ME and reminder emails are logged, not sent.
# LINKEDIN_ENRICHMENT_API_KEY: leave CHANGE_ME unless you use the enrichment API.

# Subscriptions: the live secret key and the webhook endpoint's signing secret
# (Stripe Dashboard → Developers). Billing stays off until both are set AND the
# two price ids are in the gitops api-config (see the app README "Billing").
read -s -p "Stripe secret key (sk_live_...): " V; echo
aws ssm put-parameter --overwrite --type SecureString --name $p/app/STRIPE_SECRET_KEY --value "$V"; unset V
read -s -p "Stripe webhook signing secret (whsec_...): " V; echo
aws ssm put-parameter --overwrite --type SecureString --name $p/app/STRIPE_WEBHOOK_SECRET --value "$V"; unset V
```

External Secrets maps `CHANGE_ME` to an empty value and re-reads the
parameters every hour (force it with
`sudo k3s kubectl -n linktrace annotate externalsecret --all force-sync=$(date +%s) --overwrite`).

**Rotating the Postgres password:** Postgres stores the password when it
first initialises `/data/postgres`, so changing the parameter alone breaks the
app. Bump `value_wo_version` in `modules/secrets/main.tf` (and `taint` the
`random_password`), apply, then match the database to the new value:

```bash
sudo k3s kubectl -n linktrace exec -it statefulset/postgres -- \
  psql -U linktrace -d linktrace -c "ALTER USER linktrace PASSWORD '<new password>';"
```

## Day-to-day

**Shell on the node** (no SSH; it's disabled):
- In the console: **EC2 → Instances → linktrace-node → Connect → Session Manager**.
- Or locally: `aws ssm start-session --target <instance-id>` (needs the Session Manager plugin).

Then:

```bash
sudo k3s kubectl get pods -A
sudo k3s kubectl -n argocd get applications
sudo tail -f /var/log/linktrace-boot.log /var/log/ansible-pull.log
```

**Open the app before Phase 2** uses two sessions:

```bash
# session 1 (on the node)
sudo k3s kubectl -n linktrace port-forward --address 127.0.0.1 svc/frontend 8080:80
# session 2 (your machine)
aws ssm start-session --target <instance-id> --document-name AWS-StartPortForwardingSession \
  --parameters '{"portNumber":["8080"],"localPortNumber":["8080"]}'
# then open http://localhost:8080
```

**Common changes** (each is a PR, then deploy):

| Want | Change |
|---|---|
| Keep the node up overnight | `schedule_enabled = false` in `envs/prod/terraform.tfvars` |
| Bigger node | Not possible under the $20 cap. `t4g.micro` / `t4g.small` are the only types the apply role may launch (`bootstrap/variables.tf`). |
| Allow a second node | `max_nodes = 2` (cost doubles at peak) |
| New AMI / user-data change | Happens on its own: the plan shows a launch template change, and approving it rolls the node (3–5 min; data stays on the EBS volume) |

**Alerts** come by email:
- node status check
- memory over 90%
- `/data` over 80%
- health check failing
- api 5xx
- node launch failures or unhealthy replacements
- the budgets
- cost anomalies

**Dashboard:** CloudWatch → Dashboards → **LinkTrace**.

## Phase 2: public domain

1. Buy the domain on Cloudflare (it becomes a zone in your account).
2. Add the `CLOUDFLARE_API_TOKEN` secret and the `CLOUDFLARE_ACCOUNT_ID` variable.
3. Set `domain = "yourdomain.com"` in `envs/prod/terraform.tfvars`. Also set
   `cloudflare_zone_name` if `domain` is a subdomain. Open a PR, then deploy.
   This creates the tunnel, a proxied CNAME, and SSM
   `/linktrace/prod/cloudflare/tunnel_token`.
4. In linktrace-gitops: enable `components/cloudflared` and set
   `APP_BASE_URL` / `CORS_ORIGINS` to `https://yourdomain.com`.

### Demo address for CI previews

`demo_domain` (for example `demo.yourdomain.com`) creates a **second** tunnel,
whose only route is `demo_domain` → `http://localhost:8080`. The app repo's
preview job runs cloudflared with that tunnel's token on the CI runner, in
front of its throwaway k3d stack. Never give CI the prod tunnel's token: the
runner would join the prod tunnel as a replica, and Cloudflare would send real
visitors to it.

After deploying, copy the token into the app repo once:

```sh
aws ssm get-parameter --name /linktrace/prod/cloudflare/demo_tunnel_token \
  --with-decryption --query Parameter.Value --output text \
  | gh secret set CLOUDFLARE_DEMO_TUNNEL_TOKEN --repo jackmcintyre333/LinkTrace
```

`demo_domain` is a subdomain of the prod site and serves pull-request code, so
it sits behind a Cloudflare Access login: only `ALERT_EMAIL` gets in. The CI
API token needs **Access: Apps and Policies: Edit** and **Access: Service
Tokens: Edit** for this. The preview job's health check passes Access with a
service token; copy it into the app repo once as well:

```sh
for name in client_id client_secret; do
  aws ssm get-parameter --name "/linktrace/prod/cloudflare/demo_access_${name}" \
    --with-decryption --query Parameter.Value --output text \
    | gh secret set "CF_DEMO_ACCESS_$(echo "$name" | tr a-z A-Z)" --repo jackmcintyre333/LinkTrace
done
```

## More

- [docs/cost-model.md](docs/cost-model.md): what everything costs, and the guard rails.
- [docs/restore.md](docs/restore.md): the backups, the restore test, and real restores.
- [docs/security-controls.md](docs/security-controls.md): what each Ansible role enforces.
- [docs/eks-swap.md](docs/eks-swap.md): moving to EKS if it's ever worth $73+/month.
