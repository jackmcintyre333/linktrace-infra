# Node security controls

The node is configured by `ansible/site.yml`. It runs once at boot from
user-data, and then every 30 minutes from a systemd timer. Each run
re-converges the node to the release pinned in SSM
(`/linktrace/prod/ansible_ref`), so manual changes on the box are undone
within half an hour. Every role uses only `ansible.builtin` modules, so the
node needs nothing beyond `ansible-core`.

| Role | Enforces | Why |
|---|---|---|
| `baseline` | `dnf-automatic`, security updates only, applied daily, never reboots. dnf tracks the `latest` AL2023 release. | AL2023 pins repositories to the AMI release, so without `latest` no updates arrive. Reboots aren't needed because the nightly scale-to-zero boots a fresh AMI every morning. |
| `baseline` | sshd stopped and masked | No inbound ports. Shell access is SSM Session Manager only, which is IAM-authenticated and audited in CloudTrail. |
| `baseline` | auditd and chronyd running | Kernel audit trail and accurate time (Amazon Time Sync). |
| `baseline` | sysctls: `kptr_restrict=2`, `dmesg_restrict=1`, `ptrace_scope=1`, protected hard/symlinks, no core dumps of setuid binaries, SYN cookies, no ICMP/source-route redirects, martian logging | Standard kernel and network hardening. IP forwarding and bridge netfilter are left on because pod networking needs them. |
| `baseline` | kubelet-required sysctls (`kernel.panic=10`, `panic_on_oops=1`, `vm.overcommit_memory=1`, `vm.panic_on_oom=0`, keyring limits) | k3s runs with `--protect-kernel-defaults`, which refuses to start if these drift. |
| `baseline` | journald capped at 200 MB | Logs can't fill the 16 GB root disk. |
| `baseline` | 2 GB swapfile labelled `swapfile_t`, swappiness 10 | Memory headroom on a 2 GB instance. Pods still get no swap (kubelet `NoSwap`). |
| `baseline` | SELinux **enforcing** (persisted and applied live), plus `container-selinux` | Confines containers (`container_t`) even if one is compromised. AL2023 ships permissive, so this is a deliberate tightening. |
| `data_volume` | Formats the data EBS volume **only if it has no filesystem**. Mounts it by UUID with `nofail`. `/data/postgres` is owned by uid 70, mode 0700, labelled `container_file_t`. | The database survives node replacement and is never reformatted. The label is the narrowest one that lets the Postgres container write its hostPath under enforcing. |
| `cloudwatch_agent` | Memory and disk metrics (namespace `LinkTrace`, ASG dimension), plus boot, ansible-pull and cloud-init logs shipped to `/linktrace/prod/host` | Alarms and an audit trail of every configuration run. |
| `k3s` | Pinned version, binary verified against the release's SHA-256 file. `k3s-selinux` policy from the signed Rancher RPM. Secrets encrypted at rest in the datastore. `--protect-kernel-defaults`. Kubeconfig mode 0600. Traefik and ServiceLB disabled. | Supply-chain integrity, secrets not stored in plain text, and nothing listening that isn't needed. The only ingress is the outbound Cloudflare tunnel. |
| `argocd_bootstrap` | Pinned Argo CD **core** install (no API server, UI or Dex). The root app tracks `linktrace-gitops@main` with prune and self-heal. | Smallest attack surface. The cluster's contents are whatever the PR-gated gitops repo says, and manual drift is reverted. |
| `ansible_pull_timer` | Re-runs every 30 min (±5 min), serialised with `flock`, logged to `/var/log/ansible-pull.log` (rotated) | Continuous enforcement of everything above. |

## SELinux and hostPath volumes (contract with linktrace-gitops)

With SELinux enforcing, a container (`container_t`) can only write host
directories labelled `container_file_t`, and can't read container logs at all.
Two workloads mount host paths, so the roles prepare them:

| Path | Used by | Label / setting | Set by |
|---|---|---|---|
| `/data/postgres` (uid/gid 70, 0700) | Postgres StatefulSet, hostPath PV | `container_file_t`, persistent rule `semanage fcontext '/data/postgres(/.*)?'` plus `restorecon` | `data_volume` |
| `/var/fluent-bit/state` (root, 0750) | Fluent Bit DaemonSet, tail offsets | `container_file_t`, persistent rule `semanage fcontext '/var/fluent-bit(/.*)?'` plus `restorecon` | `k3s` |
| `/var/log/containers`, `/var/log/pods` (read-only) | Fluent Bit DaemonSet | Left as `container_log_t` (labelled by k3s-selinux). The **pod** must run as `seLinuxOptions.type: container_logreader_t`, the container-selinux domain made for log collectors, which may read `container_log_t` and `var_log_t` and nothing else. | `k3s` checks the type exists (`seinfo`). If it's missing, the run logs a WARNING telling you to use `spc_t` in the DaemonSet instead. |

No SELinux booleans are changed. `spc_t` (unconfined) is only the fallback if
the AL2023 container-selinux build lacks `container_logreader_t`. Check the
first boot's `/var/log/ansible-pull.log` in CloudWatch (`/linktrace/prod/host`)
for that warning.

## Changing a control

1. Edit the role and open a PR. CI runs ansible-lint (production profile) and
   Molecule.
2. Merge to `main` and approve the `prod` deployment. CI tags the release and
   writes the tag to `/linktrace/prod/ansible_ref`.
3. The node picks it up within 30 minutes, or on the next boot. To apply it
   immediately, run this in a Session Manager shell:
   `sudo systemctl start linktrace-ansible-pull`.

## Escape hatch

If SELinux enforcing ever blocks a workload, set
`baseline_selinux_state: permissive` in `ansible/site.yml` (role vars) and
release it. Find the denial first with
`sudo ausearch -m AVC -ts recent`, and fix the label rather than leaving the
node permissive.
