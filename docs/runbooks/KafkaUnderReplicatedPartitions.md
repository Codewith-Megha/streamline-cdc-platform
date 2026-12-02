# KafkaUnderReplicatedPartitions

**Meaning:** some partitions have fewer in-sync replicas than the replication
factor (3). With `min.insync.replicas=2`, losing one more broker makes those
partitions reject writes.

## Diagnose
```bash
kubectl --context kind-streamline -n streaming get pods -l strimzi.io/cluster=cdc
```
```bash
kubectl --context kind-streamline -n streaming get kafka cdc -o jsonpath='{.status.conditions}' | jq
```
A broker pod that is restarting (rolling update, OOMKilled) explains a short spike.
Check `kubectl describe pod` for `OOMKilled` and the node's memory.

## Mitigate
Wait for the broker to rejoin (Strimzi restarts it). If it is OOMKilled
repeatedly, raise the node pool's memory limit in `gitops/platform/kafka/base/kafka.yaml`
or give Docker/WSL more memory.
