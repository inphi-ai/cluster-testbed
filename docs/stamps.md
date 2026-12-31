# Stamps

```
stamps/NAME/
  stamp.env     which cluster, and which tests           (shell variables)
  aicr.yaml     which tools                              (aicr's own configuration format)
  aicr.lock     what that came to, exactly               (written by ./testbed lock, commit it)
  local.env     what only you know: host names, users    (optional, never in git)
  slurm.conf    partitions and limits of the plain Slurm (optional)
  apps/         your own tools, installed after aicr's   (optional)
  tests/        your own tests                           (optional)
```

## stamp.env

| Setting | Default | |
| --- | --- | --- |
| `ABOUT` | | one line for `./testbed list` |
| `KUBERNETES` | `kind` | `kind`: in containers here. `machines`: k3s over ssh. `none` |
| `WORKERS` | `4` | for `kind` |
| `GPUS` | `mock` | `mock`: NVIDIA's stand-in driver and real device plugin, for `kind` only. `count`: the nodes only say they have GPUs. `real`. `none` |
| `GPUS_PER_WORKER` | `8` | |
| `GPU_MODEL` | `h100` | for `mock`: also `a100`, `b200`, `gb200`, `gb300`, `l40s` |
| `DOMAIN_SIZE` | `2` | nodes that share one NVLink domain (Kubernetes) or one switch (Slurm) |
| `SLURM` | `none` | `containers`: a plain Slurm here, next to or instead of Kubernetes |
| `SL_NODES`, `SL_GPUS`, `SL_CPUS` | `4`, `8`, `16` | its size; GPUs and CPUs of each node |
| `HOSTS`, `SSH_USER`, `SSH_OPTS` | | for `machines`; the first host is the control plane |
| `LEASE=slurm`, `LEASE_NODES`, `LEASE_ARGS`, `LEASE_TIME` | | for `machines`: let an ordinary Slurm job hold the nodes. When it is cancelled or its time is up, each node cleans itself |
| `LEASE_WAIT` | `600` | seconds to wait for these nodes |
| `MACHINE_DIR` | `/opt/testbed` | where k3s itself goes |
| `MACHINE_DATA`, `MACHINE_MIN_GB` | `/var/lib/testbed`, `40` | where k3s keeps images and volumes, and the room it must find |
| `TESTS` | | names from `tests/`; the stamp's own tests run as well |
| `TEST_TIMEOUT` | `600` | seconds for one test |

## aicr.yaml

This is aicr's format, so its documentation applies. Two parts matter most:

- `spec.recipe.criteria` picks the recipe. `platform` is what changes most here: `kueue`, `slurm`, `kubeflow`, or leave it out.
- `spec.bundle.deployment.set` switches tools off and changes their Helm values: `kueue:some.value=1`, `kaischeduler:enabled=false`.

After a change, `./testbed lock NAME` shows what is different and writes the lock file. It holds the version and the checksum of every chart. The images inside the
charts are named by the charts, mostly by version and not by checksum.

A change in `stamp.env` that concerns the cluster itself (workers, GPUs, machines) takes effect after `down` and `up`.

## Your own tools: apps/

One folder for each, installed in the order of their names. `apps/10-myscheduler/` is one of:

- **a chart:** `chart.env`, and `values.yaml` if you need one. A chart in the same folder is `CHART=./chart`, without `VERSION`.

  ```bash
  CHART=oci://registry.example.com/charts/myscheduler
  VERSION=1.4.2
  NAMESPACE=myscheduler
  ```
- **manifests:** `*.yaml`, applied with kubectl.
- **a script:** `install.sh` (executable), with `kubectl` and `helm` pointing at the cluster. It must work a second time, too.

An image that you built yourself is not in a registry: with `kind`, load it in an `install.sh` with `kind load docker-image IMAGE --name "$CLUSTER"`.

## Your own tests: tests/

An executable file; its name is the test's name. Exit code 0 is a pass, 77 is "does not apply to a cluster of this shape", everything else is a failure. A run in
which nothing passed is a failure too. The last line it prints is shown
in the table. The helpers in `tests/lib.sh` make jobs and wait for them:

```bash
#!/usr/bin/env bash
# My scheduler does not start a job that is bigger than the cluster.
. "$ROOT/tests/lib.sh"
k8s_test mine                                 # a namespace that goes when the test ends
export SCHEDULER=myscheduler
gpu_job fits 2 8 600                          # 2 pods with 8 GPUs each, for 600 seconds
until_true 60 n_running fits 2 || fail "a job that fits does not run"
gpu_job toobig 5 8 600
none_placed() { [ "$(placed toobig)" = 0 ]; }
stays_true 15 none_placed || fail "$(placed toobig) pods of a job that does not fit were placed"
echo "2 nodes run together; of a job for 5 nodes nothing was placed"
```

With Kubernetes' own scheduler (`default-scheduler`) this test is red: it places the pods that fit, and they wait for the others with their GPUs taken.

## Partitions of the plain Slurm: slurm.conf

Lines that take the place of the two standard partitions (`batch`, and `urgent`, which preempts it). `@@NODES@@` is the list of all nodes.

```
PartitionName=small Nodes=@@NODES@@ Default=YES MaxNodes=2 PriorityTier=1 State=UP
PartitionName=large Nodes=@@NODES@@ MinNodes=3 PriorityTier=10 State=UP
```

## A cluster that you have

There is no setting for this on purpose: `down` would have to guess which of the tools in it are yours. aicr alone does it: `./testbed lock NAME`
leaves the bundle in `.state/tb-NAME/bundle/`, and its `deploy.sh` installs into the cluster that `KUBECONFIG` names. Look first at what is installed there.
