# In CI

A CI job is one line, `./testbed run STAMP`. It ends with 0 if everything passed, and takes the cluster away in either case.

| Afterwards | Where |
| --- | --- |
| results for the CI's own display | `.state/tb-STAMP/results/junit.xml` |
| each test's output | `.state/tb-STAMP/results/*.log` |
| after a failure: nodes, pods, events, logs of pods that are not well | `.state/tb-STAMP/logs/` |

The machine needs Docker with privileged containers. Two jobs on one machine need different names: `TESTBED_ID=$CI_JOB_ID ./testbed run kueue`.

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

and put the stamp's name where `inputs.stamp` stands, or a matrix (`strategy: matrix: stamp: [kueue, slinky, slurm]`).

## Without the internet's moods

- Tools are kept in `.tools/`; cache this folder with `versions.env` as the key.
- A chart or image repository that is down stops a run. `aicr bundle --vendor-charts` puts the charts into the bundle, and aicr's documentation has a guide for a
  mirror of the images.
- Docker Hub limits anonymous downloads. Log in, or use a mirror, if several jobs share one address.

## Real machines from CI

Use a runner that can reach them (or a login node of your Slurm), and write `stamps/machines/local.env` from the CI's secrets in a step before. If the job is
killed, the machines keep the cluster: run `./testbed down machines` in a step that always runs. With `LEASE=slurm` the end of the Slurm job is the safety net.
