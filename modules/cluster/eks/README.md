# EKS (not built)

`modules/cluster/k3s` is what runs today. This folder marks the swap point if
LinkTrace ever outgrows one k3s node. EKS costs at least ~$73/month for the
control plane alone, so it does not fit the $20 budget.

To swap:

1. **Lift the guard rails first.** `bootstrap/roles.tf` denies `eks:Create*`
   in `linktrace-ci-cost-ceiling`. Remove it, apply `bootstrap/` locally, and
   raise the project spend limit.
2. Implement this module with the same inputs and outputs as `k3s`
   (`name`, `region`, `subnet_id`, `security_group_id`, `instance_type`,
   `max_nodes` → `asg_name`, `node_role_arn`). Use a managed node group, and
   EKS Pod Identity for External Secrets, Fluent Bit and the backup job, in
   place of the node-role-over-IMDS shortcut.
3. EKS needs two subnets in two AZs, and private subnets would need a NAT
   gateway (~$33/month). Extend `modules/network`.
4. Bootstrap Argo CD with the same root Application (see
   `ansible/roles/argocd_bootstrap`), for example with a Helm release or a
   one-off Job. Ansible's host hardening does not apply to managed nodes.
5. Postgres: the hostPath PV on `/data` becomes an EBS CSI `gp3` PVC, or move
   to RDS by changing only the `DATABASE_URL` secret.
6. Point `envs/prod/main.tf` `module "cluster"` at `../../modules/cluster/eks`.
   **The gitops repo does not change.**
