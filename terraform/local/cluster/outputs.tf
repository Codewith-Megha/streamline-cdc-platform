output "cluster_name" {
  value = kind_cluster.this.name
}

output "kubeconfig_context" {
  description = "kubectl context written to your default kubeconfig by kind."
  value       = "kind-${kind_cluster.this.name}"
}

output "s3_endpoint" {
  description = "S3 endpoint as seen from the laptop."
  value       = "http://127.0.0.1:${var.s3_host_port}"
}

output "s3_endpoint_in_cluster" {
  description = "S3 endpoint as seen from pods."
  value       = "http://seaweedfs-s3.${kubernetes_namespace_v1.storage.metadata[0].name}.svc.cluster.local:8333"
}

output "s3_access_key_id" {
  value = local.s3_access_key_id
}

output "s3_secret_access_key" {
  value     = random_password.s3_secret_key.result
  sensitive = true
}
