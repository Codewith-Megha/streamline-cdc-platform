# CDCProberDown

**Meaning:** the cdc-prober is not running, cannot be scraped, or sent no probe
for 10 minutes. The freshness SLO is **unmeasured**, not necessarily broken.

## Diagnose
```bash
kubectl --context kind-streamline -n storage get pods -l app.kubernetes.io/name=cdc-prober
```
```bash
kubectl --context kind-streamline -n storage logs deploy/cdc-prober --tail=30
```
- `could not create probe order`: orders-api is down. See [OrdersAPIHighErrorRate](OrdersAPIHighErrorRate.md).
- `ImagePullBackOff` / Kyverno denial: the image tag in
  `gitops/workloads/cdc-prober/prober.yaml` must be a CI-signed `sha-…@sha256:…`.
- `CreateContainerConfigError`: Secret `storage/s3-cdc-prober` is missing. Re-run `make up`
  (Terraform recreates it).

## Mitigate
Fix the cause above. The Deployment restarts the prober automatically. There
is only one replica on purpose, so probes are not double-counted.
