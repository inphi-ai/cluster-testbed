# cluster-testbed

Stand up a throwaway Kubernetes or Slurm cluster, install its tools with [NVIDIA aicr](https://github.com/NVIDIA/aicr), test that
jobs are scheduled as they should be, and take it all away. One command, the same on a laptop and in CI, no GPU needed.

```bash
./testbed list          # what there is
./testbed run kueue     # cluster, tools, tests, clean up; the exit code is the verdict
```

You need Linux (x86-64 or arm64), Docker, and the usual `curl`, `tar`, `flock` and `pkill`. Everything else is downloaded in pinned versions into this folder, not
into your system.

## The stamps

A stamp is a folder that describes one environment: which cluster, which tools, which tests.

| Stamp | Cluster | Tools |
| --- | --- | --- |
| `kueue` | Kubernetes in containers, 4 workers with 8 simulated GPUs each | Kueue with topology-aware scheduling |
| `slinky` | the same | Slurm on Kubernetes (Slinky), with accounting |
| `slurm` | a plain Slurm in containers, 4 nodes | none, no Kubernetes |
| `full` | Kubernetes and a plain Slurm next to each other | Kueue, KAI scheduler, Prometheus and more |
| `machines` | Kubernetes (k3s) on **your own machines** over ssh, or on nodes that a job of **your Slurm** holds | Kueue |

## Test your own thing

```bash
./testbed new mine --from kueue     # your stamp, a copy
$EDITOR stamps/mine/aicr.yaml       # which tools aicr installs
                                    # your charts go to stamps/mine/apps/, your tests to stamps/mine/tests/
./testbed lock mine                 # write down the exact versions; commit this file

./testbed up mine                   # once
./testbed install mine              # after every change
./testbed test mine                 # after every change
./testbed down mine
```

Work on the cluster by hand with `eval "$(./testbed env mine)"`, then `kubectl` and `helm` as usual. On a plain Slurm:
`./testbed slurm slurm sinfo`.

[docs/stamps.md](docs/stamps.md) has every setting and an example of an app and a test.

## In CI

`./testbed run STAMP` is the whole job. Results are in `.state/tb-STAMP/results/junit.xml`, and after a failure the clusters' last words are
in `.state/tb-STAMP/logs/`. A workflow for GitHub Actions is included and starts by hand only: [docs/ci.md](docs/ci.md).

## Your own machines

```bash
cp stamps/machines/local.env.example stamps/machines/local.env    # name the machines, or ask Slurm for some
./testbed run machines
```

The machines need systemd, ssh with a key, and sudo without a password. A machine that already has a Kubernetes, or a container network of another kind, is refused.
On the way out everything is removed again, the kernel settings that k3s changed go back, and a machine on which something stays, or that cannot be reached, is named. Kernel modules that were
loaded stay loaded until the next reboot.

## What a green run does not tell you

- **Simulated GPUs compute nothing.** Scheduling, quotas, placement and installs are tested; drivers, CUDA, NVLink, InfiniBand and speed are not.
- aicr's parts that need a real driver (GPU operator, DRA driver, network operator, NVSentinel) are switched off in the stamps.
- The plain Slurm in containers has no accounting and enforces no memory or CPU limits. `slinky` has accounting.

[docs/how-we-test.md](docs/how-we-test.md) explains the method behind this. [docs/status.md](docs/status.md) says what was tried, and on what.

## Origin and license

The simulated GPUs follow the way aicr tests itself in kind (`tests/uat/kind` in its repository). The k3s and Slurm parts come from our own cluster bootstrap scripts.
Copyright 2026 Infra Intelligence AI Labs, Inc. Apache License 2.0, see [LICENSE](LICENSE).
