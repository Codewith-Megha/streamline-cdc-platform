# --- kind cluster: 1 control plane + N workers --------------------------------
resource "kind_cluster" "this" {
  name       = var.cluster_name
  node_image = var.node_image
  # Merge the cluster's credentials into your normal kubeconfig (context
  # kind-<name>), like `kind create cluster` does, instead of writing a
  # kubeconfig file into this directory.
  kubeconfig_path = pathexpand(var.kubeconfig_path)
  # Block until every node reports Ready, so the kubernetes provider below can
  # talk to the API server straight away.
  wait_for_ready = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    containerd_config_patches = var.extra_containerd_config_patches

    node {
      role                   = "control-plane"
      kubeadm_config_patches = var.extra_kubeadm_config_patches

      # NodePort services are reachable on every node, so mapping the ports on
      # the control-plane container is enough to reach them from the laptop.
      # Bound to 127.0.0.1 only: nothing is exposed to the local network.
      extra_port_mappings {
        container_port = 30080 # Argo CD server (HTTP)
        host_port      = var.argocd_host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }
      extra_port_mappings {
        container_port = 30081 # orders-api (Phase 2)
        host_port      = var.orders_api_host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }
      extra_port_mappings {
        container_port = 30300 # Grafana (Phase 4)
        host_port      = var.grafana_host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }
      extra_port_mappings {
        container_port = 30333 # SeaweedFS S3 API
        host_port      = var.s3_host_port
        listen_address = "127.0.0.1"
        protocol       = "TCP"
      }
    }

    dynamic "node" {
      for_each = range(var.worker_count)
      content {
        role                   = "worker"
        kubeadm_config_patches = var.extra_kubeadm_config_patches
      }
    }
  }
}
