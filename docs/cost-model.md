# Cost model

Prices are us-east-2 list prices, checked 2026-12-14. The AWS project has a
**hard $20/month spend limit**. If AWS forecasts a breach, it blocks new
resources about 7 days ahead and can pause the project. The worst case is
therefore a paused site, never a surprise bill.

| Item | 24/7 (current) | With overnight scale-to-zero (01:00–07:00 ET, `schedule_enabled = true`) |
|---|---|---|
| t4g.small on-demand ($0.0168/hr) | $12.26 | $9.20 |
| Public IPv4 ($0.005/hr, only while the node runs) | $3.65 | $2.74 |
| EBS gp3: data 10 GB + root 16 GB ($0.08/GB; root exists only while running) | $2.08 | ~$1.76 |
| Data-volume snapshots (incremental, 4 weekly) | ~$0.30 | ~$0.30 |
| S3 (state, plans, 14 days of dumps) | ~$0.10 | ~$0.10 |
| CloudWatch: 2 log groups at 7 days, ~7 custom metrics, 5 alarms, 1 dashboard | $0 (free tier) | $0 |
| SSM Parameter Store standard, Budgets, Anomaly Detection, OIDC, DLM | $0 | $0 |
| **AWS total** | **~$19.05** | **~$15.10** |
| Domain on Cloudflare (Phase 2), billed by Cloudflare | ~$0.85 | ~$0.85 |

The $100 sign-up credit pays these bills until it runs out or expires 12
months after sign-up. The `linktrace-net` budget emails you when your card
starts being charged.

## What is deliberately not used

| Not used | Would cost | Instead |
|---|---|---|
| EKS control plane | $73/month | k3s on the node |
| NAT gateway | ~$33/month | Public subnet plus the node's own IPv4, with zero inbound rules |
| Load balancer (ALB/NLB) | ~$16/month | Cloudflare Tunnel (outbound only, free) |
| Elastic IP | $3.65/month even when idle | Auto-assigned IP, which is free while the node is off |
| RDS | ~$12–15/month | Postgres on the data volume, with pg_dump and snapshots |
| Customer-managed KMS keys | $1/month each | AWS-managed keys (everything is still encrypted) |
| Container Insights | ~$50/month in AWS's own example | Fluent Bit logs plus CloudWatch agent metrics |
| Spot instances | blocked by the project's guardrails | on-demand |
| T4g "unlimited" credits | surprise surplus-credit charges | `cpu_credits = "standard"` (throttles instead) |

## Guard rails (in `bootstrap/`)

The CI apply role carries `linktrace-ci-cost-ceiling`, whose explicit denies
override everything else:

- NAT gateways, load balancers, RDS, EKS, ElastiCache, Elastic IPs, transit
  gateways, Client VPN, reserved instances, Savings Plans, Global Accelerator
- `ec2:RunInstances` for any type except `t4g.micro` / `t4g.small`
- EBS volumes over 30 GB
- IAM users or access keys, or any change to the CI roles, the boundary or the
  OIDC provider

Lifting one is a deliberate, local `bootstrap/` change.

**Best-effort limit:** IAM conditions cannot inspect the instance type inside
a *launch template*. The Auto Scaling service launches with its own role, so
the instance-type cap is enforced by the Terraform variable validation
(`modules/cluster/k3s`). It also relies on AWS checking the caller's
`ec2:RunInstances` permission when the ASG is created or updated.
