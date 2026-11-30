# The kubernetes provider is configured from the kind_cluster resource's
# attributes, so one `terraform apply` creates the cluster and then the
# workloads in it. This works because kind_cluster is created before any
# kubernetes_* resource is planned against a live API.
provider "kubernetes" {
  host                   = kind_cluster.this.endpoint
  client_certificate     = kind_cluster.this.client_certificate
  client_key             = kind_cluster.this.client_key
  cluster_ca_certificate = kind_cluster.this.cluster_ca_certificate
}
