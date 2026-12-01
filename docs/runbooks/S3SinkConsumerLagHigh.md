# S3SinkConsumerLagHigh

**Meaning:** the S3 sink's consumer (group `connect-orders-s3-sink`) is more than 1000 records
behind the end of `cdc.public.orders` for 10 minutes.

## Diagnose
```bash
kubectl --context kind-streamline -n streaming get kafkaconnector orders-s3-sink -o jsonpath='{.status.connectorStatus.tasks}' | jq
```
- Task FAILED → [KafkaConnectConnectorFailed](KafkaConnectConnectorFailed.md).
- Task RUNNING but slow → S3 is slow or erroring. Look for `S3Exception` / retries:
  ```bash
  kubectl --context kind-streamline -n streaming logs cdc-connect-0 --tail=100 | grep -i -E 's3|exception'
  ```
- Check that SeaweedFS is healthy and its volume is not full:
  ```bash
  kubectl --context kind-streamline -n storage exec deploy/seaweedfs -- df -h /data
  ```

## Mitigate
Restore S3. The sink resumes from its committed offsets; Kafka keeps 3 days of events.
