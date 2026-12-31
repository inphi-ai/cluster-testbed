.PHONY: check smoke
check: ## what needs no cluster: under a minute
	./dev/check.sh
smoke: ## every stamp that needs nothing but Docker, one after the other: about 20 minutes
	for s in slurm kueue slinky full; do ./testbed run $$s || exit 1; done
