# Swapping k3s for EKS

The cluster sits behind one Terraform module call (`module "cluster"` in
`envs/prod/main.tf`). Moving to EKS means swapping that module and nothing in
linktrace-gitops. It costs at least $73/month for the control plane, so it
needs a bigger budget first.

The step-by-step is in [modules/cluster/eks/README.md](../modules/cluster/eks/README.md).
The first step is always lifting the `eks:Create*` deny in `bootstrap/roles.tf`.
