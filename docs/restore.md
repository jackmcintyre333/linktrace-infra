# Backups and restore

| Layer | What | Where | Kept |
|---|---|---|---|
| pg_dump | Nightly logical dump (`pg-backup` CronJob, 07:30 ET, just after the node wakes) | `s3://linktrace-backups-831665361266/postgres/` | 14 days |
| Snapshot | Weekly EBS snapshot of the whole data volume (DLM, Sundays 12:00 UTC) | EBS snapshots tagged `SnapshotCreator=dlm` | 4 weeks |
| Volume | Postgres data on `linktrace-data` | survives node replacement and scale-to-zero | `prevent_destroy` |

## Prove it works (monthly)

**Actions → Restore test → Run workflow**, then approve it in `prod`.

The workflow:
1. finds the running node;
2. through SSM, runs `kubectl create job --from=cronjob/pg-restore-test`;
3. that job restores the newest dump into a throwaway Postgres and checks the
   `users` table;
4. the workflow fails if the job does.

The node must be up (07:00–01:00 ET).

## Restore the database from a dump

For a bad migration or deleted data, when the volume itself is fine:

```bash
# On the node (Session Manager)
sudo -i
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
aws s3 ls s3://linktrace-backups-831665361266/postgres/ | tail     # pick a dump
aws s3 cp s3://linktrace-backups-831665361266/postgres/<file>.dump /tmp/restore.dump

kubectl -n linktrace scale deploy/api --replicas=0                 # stop writes (the HPA resumes later)
kubectl -n linktrace cp /tmp/restore.dump postgres-0:/tmp/restore.dump
kubectl -n linktrace exec postgres-0 -- \
  pg_restore -U linktrace -d linktrace --clean --if-exists /tmp/restore.dump
kubectl -n linktrace scale deploy/api --replicas=1
```

## Restore the whole volume from a snapshot

For a lost or corrupted volume:

1. **EC2 → Snapshots**: pick the newest `SnapshotCreator=dlm` snapshot, then
   **Create volume**: gp3, **us-east-2a**, encrypted, with tag
   `Name=linktrace-data-restored`.
2. Point Terraform at it. Either import the new volume in place of the old
   one (`terraform state rm module.storage.aws_ebs_volume.data` and then
   `terraform import module.storage.aws_ebs_volume.data vol-…`, run from
   CloudShell with the backend configured), or tag it `Name=linktrace-data`
   after removing that tag from the broken one. Node permissions follow the
   tag.
3. Replace the node: **EC2 → Auto Scaling groups → linktrace-node → Instance
   refresh**, or terminate the instance. On boot it attaches the volume whose
   ID is in its launch template, so a deploy that updates `DATA_VOLUME_ID` is
   needed if the ID changed.

Snapshots are crash-consistent, which Postgres recovers from like a power loss.
Prefer the pg_dump path when the volume is healthy.
