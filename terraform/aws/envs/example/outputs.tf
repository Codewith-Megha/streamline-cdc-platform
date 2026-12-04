output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "kubeconfig_command" {
  description = "Command that adds the cluster to your kubeconfig."
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}

output "buckets" {
  description = "Bucket names (cdc-events replaces SeaweedFS's cdc-events, velero the velero-backups bucket)."
  value = {
    cdc_events  = module.cdc_events_bucket.id
    velero      = module.velero_bucket.id
    access_logs = module.access_logs_bucket.id
  }
}

output "irsa_role_arns" {
  description = "Role ARNs for the eks.amazonaws.com/role-arn annotation on each ServiceAccount."
  value = {
    "streaming/cdc-connect" = module.kafka_connect_irsa.role_arn
    "storage/cdc-prober"    = module.cdc_prober_irsa.role_arn
    "velero/velero-server"  = module.velero_irsa.role_arn
  }
}
