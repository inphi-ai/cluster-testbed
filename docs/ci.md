# In CI

A CI job is one line, `./testbed run STAMP`. It ends with 0 if everything passed, and takes the cluster away in either case. If the job is cancelled it does
that too, if the CI's signal reaches it: write `exec ./testbed run STAMP`, because a shell in between does not pass it on. A CI that kills the job within seconds can
still be faster. So on a machine that stays, run `./testbed down STAMP` in a step that always runs.

| Afterwards | Where |
| --- | --- |
| results for the CI's own display | `.state/tb-STAMP/results/junit.xml` |
| each test's output | `.state/tb-STAMP/results/*.log` |
| after a failure: nodes, pods, events, logs of pods that are not well | `.state/tb-STAMP/logs/` |

With `machines`, the logs hold node names, addresses and the output of your pods: think about who can read the CI's artifacts.

| Stamp | Time | Memory | Images on disk |
| --- | --- | --- | --- |
| `slurm` | 1 min | under 100 MB | 0.5 GB |
| `kueue` | 4 min | 2.5 GB | 6 GB |
| `slinky` | 5 min | 4 GB | 12 GB |
| `full` | 8 min | 6.5 GB | 13 GB |

Measured on one arm64 machine with 20 cores and a fast connection. On GitHub's standard machine `kueue` takes 4 minutes and leaves 11 GB of disk free; `slinky` and
`full` have not been tried there and may need a larger one, or room made first. The machine needs Docker with privileged containers. Two jobs on one machine
need different names: `TESTBED_ID=$CI_JOB_ID ./testbed run kueue`, and the same for `down`. The workflow below sets none, so give each machine one runner only.

## GitHub Actions

[.github/workflows/testbed.yml](../.github/workflows/testbed.yml) runs one stamp and starts **by hand only**, so that nothing uses up your minutes unasked:

```bash
gh workflow run testbed.yml -f stamp=kueue
```

To run it on every pull request, change its beginning; `paths` keeps it from running for a change in the documentation:

```yaml
on:
  pull_request:
    paths: ['stamps/**', 'lib/**', 'tests/**', 'versions.env', 'testbed']
```

It then runs `kueue` on `ubuntu-24.04`; both names are in the file, behind `inputs.stamp ||` and `inputs.runner ||`. For several stamps at once use a matrix
(`strategy: matrix: stamp: [kueue, slinky, slurm]`) and `matrix.stamp` in those places.

## Without the internet's moods

- Tools are kept in `.tools/`; cache this folder with `versions.env` as the key.
- A chart or image repository that is down stops a run. aicr's documentation has a guide for a mirror of the images (air-gap mirror).
- Docker Hub limits anonymous downloads. Log in, or use a mirror, if several jobs share one address.

## Real machines from CI

Use a runner that can reach them (or a login node of your Slurm), and write `stamps/machines/local.env` from the CI's secrets in a step before. Keep the folder
`.state/` until `./testbed down machines` has run: it knows which machines were used. With `LEASE=slurm` the end of the Slurm job is the safety net: each node then
removes the cluster from itself, unless it crashed.
