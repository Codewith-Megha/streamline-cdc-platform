# OrdersAPIHighErrorRate

**Meaning:** more than 5% of orders-api requests returned 5xx for 5 minutes.

## Diagnose
- Was a new version just rolled out? Check the *Traffic by version* and *5xx ratio by
  version* panels on the **orders-api** dashboard, and:
  ```bash
  kubectl --context kind-streamline -n orders get rollout orders-api
  ```
  The canary analysis aborts a bad version on its own. If it still went through,
  abort it:
  ```bash
  kubectl --context kind-streamline -n orders patch rollout orders-api --type merge -p '{"status":{"abort":true}}' --subresource status
  ```
  Then revert the image bump in `gitops/bootstrap/values.yaml`.
- Database problems show up as 5xx on writes. See [PostgresDown](PostgresDown.md).
  ```bash
  kubectl --context kind-streamline -n orders logs -l app.kubernetes.io/name=orders-api --tail=50
  ```

## Mitigate
Roll back (git revert of the image bump; Argo CD syncs it) or fix the database.
