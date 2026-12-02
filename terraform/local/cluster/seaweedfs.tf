# --- SeaweedFS: single-pod S3-compatible object store --------------------------
# Bootstrapped by Terraform (not Argo CD) because it must exist before any other
# Terraform stack can store its state in it. `weed mini` runs master, volume,
# filer and S3 gateway in one process, which is all a laptop cluster needs.

locals {
  s3_namespace     = "storage"
  s3_access_key_id = "platform-admin"
  s3_labels = {
    "app.kubernetes.io/name"       = "seaweedfs"
    "app.kubernetes.io/component"  = "object-store"
    "app.kubernetes.io/part-of"    = "streamline-cdc-platform"
    "app.kubernetes.io/managed-by" = "terraform"
  }
}

resource "kubernetes_namespace_v1" "storage" {
  metadata {
    name = local.s3_namespace
    labels = {
      "app.kubernetes.io/part-of" = "streamline-cdc-platform"
      # Goldilocks creates recommendation-only VPAs here (Phase 5).
      "goldilocks.fairwinds.com/enabled" = "true"
    }
  }
}

# Secret keys are generated at bootstrap and only ever live in the local
# Terraform state and in Kubernetes Secrets, never in git.
resource "random_password" "s3_secret_key" {
  length  = 40
  special = false
}

resource "random_password" "s3_kafka_connect_secret_key" {
  length  = 40
  special = false
}

resource "random_password" "s3_cdc_prober_secret_key" {
  length  = 40
  special = false
}

resource "random_password" "s3_velero_secret_key" {
  length  = 40
  special = false
}

locals {
  # Least-privilege identity for the Kafka Connect S3 sink: it can only read,
  # write and list its own bucket. SeaweedFS scopes actions as "<Action>:<bucket>".
  s3_kafka_connect_access_key_id = "kafka-connect"
  s3_kafka_connect_bucket        = "cdc-events"
  # Read-only identity for the CDC freshness prober (Phase 4 SLI).
  s3_cdc_prober_access_key_id = "cdc-prober"
  # Velero (Phase 6 DR drill): read/write on its own backup bucket only.
  s3_velero_access_key_id = "velero"
  s3_velero_bucket        = "velero-backups"
}

resource "kubernetes_secret_v1" "s3_config" {
  metadata {
    name      = "seaweedfs-s3-config"
    namespace = kubernetes_namespace_v1.storage.metadata[0].name
    labels    = local.s3_labels
  }

  # SeaweedFS identity file: one admin identity for platform tooling (Terraform
  # state, operators) and one scoped identity per consumer.
  data = {
    "s3.json" = jsonencode({
      identities = [
        {
          name = local.s3_access_key_id
          credentials = [{
            accessKey = local.s3_access_key_id
            secretKey = random_password.s3_secret_key.result
          }]
          actions = ["Admin", "Read", "Write", "List", "Tagging"]
        },
        {
          name = local.s3_kafka_connect_access_key_id
          credentials = [{
            accessKey = local.s3_kafka_connect_access_key_id
            secretKey = random_password.s3_kafka_connect_secret_key.result
          }]
          actions = [for a in ["Read", "Write", "List"] : "${a}:${local.s3_kafka_connect_bucket}"]
        },
        {
          name = local.s3_cdc_prober_access_key_id
          credentials = [{
            accessKey = local.s3_cdc_prober_access_key_id
            secretKey = random_password.s3_cdc_prober_secret_key.result
          }]
          actions = [for a in ["Read", "List"] : "${a}:${local.s3_kafka_connect_bucket}"]
        },
        {
          name = local.s3_velero_access_key_id
          credentials = [{
            accessKey = local.s3_velero_access_key_id
            secretKey = random_password.s3_velero_secret_key.result
          }]
          actions = [for a in ["Read", "Write", "List"] : "${a}:${local.s3_velero_bucket}"]
        },
      ]
    })
  }
}

# Credentials Kafka Connect reads at runtime through Strimzi's
# KubernetesSecretConfigProvider (gitops/workloads/kafka-connect grants it
# read access to this one Secret). Nothing is copied into git or other namespaces.
resource "kubernetes_secret_v1" "s3_kafka_connect" {
  metadata {
    name      = "s3-kafka-connect"
    namespace = kubernetes_namespace_v1.storage.metadata[0].name
    labels    = local.s3_labels
  }
  data = {
    "access-key-id"     = local.s3_kafka_connect_access_key_id
    "secret-access-key" = random_password.s3_kafka_connect_secret_key.result
    "bucket"            = local.s3_kafka_connect_bucket
    "endpoint"          = "http://seaweedfs-s3.${local.s3_namespace}.svc.cluster.local:8333"
  }
}

# Credentials for the CDC freshness prober, which runs in this namespace
# (gitops/workloads/cdc-prober) and mounts them as files.
resource "kubernetes_secret_v1" "s3_cdc_prober" {
  metadata {
    name      = "s3-cdc-prober"
    namespace = kubernetes_namespace_v1.storage.metadata[0].name
    labels    = local.s3_labels
  }
  data = {
    "access-key-id"     = local.s3_cdc_prober_access_key_id
    "secret-access-key" = random_password.s3_cdc_prober_secret_key.result
  }
}

# Velero's namespace is created here rather than by Argo CD, because its S3
# credentials must exist before Argo CD installs Velero (same reason as
# "storage"). Velero's node agent mounts the kubelet's pod directories
# (hostPath) to copy volume data, which Pod Security "baseline" forbids.
resource "kubernetes_namespace_v1" "velero" {
  metadata {
    name = "velero"
    labels = {
      "app.kubernetes.io/part-of"          = "streamline-cdc-platform"
      "pod-security.kubernetes.io/enforce" = "privileged"
      "pod-security.kubernetes.io/warn"    = "baseline"
    }
  }
}

# AWS-style credentials file, the format the Velero AWS plugin reads.
resource "kubernetes_secret_v1" "s3_velero" {
  metadata {
    name      = "velero-s3"
    namespace = kubernetes_namespace_v1.velero.metadata[0].name
    labels    = local.s3_labels
  }
  data = {
    "cloud" = <<-EOT
      [default]
      aws_access_key_id = ${local.s3_velero_access_key_id}
      aws_secret_access_key = ${random_password.s3_velero_secret_key.result}
    EOT
  }
}

resource "kubernetes_persistent_volume_claim_v1" "s3_data" {
  metadata {
    name      = "seaweedfs-data"
    namespace = kubernetes_namespace_v1.storage.metadata[0].name
    labels    = local.s3_labels
  }
  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = "standard" # kind's local-path provisioner
    resources {
      requests = { storage = var.s3_storage_size }
    }
  }
  # local-path binds on first consumer, so don't block the apply waiting for it.
  wait_until_bound = false
}

resource "kubernetes_deployment_v1" "seaweedfs" {
  metadata {
    name      = "seaweedfs"
    namespace = kubernetes_namespace_v1.storage.metadata[0].name
    labels    = local.s3_labels
  }

  spec {
    replicas = 1
    # One writer on a ReadWriteOnce volume: stop the old pod before starting a new one.
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { "app.kubernetes.io/name" = "seaweedfs" }
    }

    template {
      metadata {
        labels = local.s3_labels
        annotations = {
          # Restart the pod when the identity file changes.
          "checksum/s3-config" = sha256(kubernetes_secret_v1.s3_config.data["s3.json"])
        }
      }

      spec {
        security_context {
          run_as_non_root = true
          run_as_user     = 1000 # the image's "seaweed" user
          run_as_group    = 1000
          fs_group        = 1000
          seccomp_profile {
            type = "RuntimeDefault"
          }
        }

        container {
          name  = "seaweedfs"
          image = var.seaweedfs_image
          # Call `weed` directly: the image's entrypoint chowns /data as root,
          # which fsGroup already handles.
          command = ["weed"]
          args = [
            "mini",
            "-dir=/data",
            "-ip.bind=0.0.0.0",
            "-s3.config=/etc/seaweedfs/s3.json",
            "-bucket=${join(",", var.s3_buckets)}",
            "-admin.ui=false",
            "-s3.port.iceberg=0",
            "-s3.port.lance=0",
          ]

          env {
            # Keep the Go heap under the container memory limit.
            name  = "GOMEMLIMIT"
            value = "400MiB"
          }

          port {
            name           = "s3"
            container_port = 8333
          }

          resources {
            # VPA target 23m / 214Mi (docs/decisions/0013-rightsizing-and-lite-profile.md)
            requests = { cpu = "25m", memory = "256Mi" }
            limits   = { cpu = "500m", memory = "512Mi" }
          }

          readiness_probe {
            http_get {
              path = "/healthz"
              port = "s3"
            }
            initial_delay_seconds = 5
            period_seconds        = 5
          }
          liveness_probe {
            http_get {
              path = "/healthz"
              port = "s3"
            }
            initial_delay_seconds = 30
            period_seconds        = 20
            failure_threshold     = 3
          }

          security_context {
            allow_privilege_escalation = false
            read_only_root_filesystem  = true
            capabilities {
              drop = ["ALL"]
            }
          }

          volume_mount {
            name       = "data"
            mount_path = "/data"
          }
          volume_mount {
            name       = "s3-config"
            mount_path = "/etc/seaweedfs"
            read_only  = true
          }
          volume_mount {
            name       = "tmp"
            mount_path = "/tmp"
          }
        }

        volume {
          name = "data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.s3_data.metadata[0].name
          }
        }
        volume {
          name = "s3-config"
          secret {
            secret_name = kubernetes_secret_v1.s3_config.metadata[0].name
          }
        }
        volume {
          name = "tmp"
          empty_dir {}
        }
      }
    }
  }
}

# In-cluster endpoint for pods (Kafka Connect, Velero, ...).
resource "kubernetes_service_v1" "s3" {
  metadata {
    name      = "seaweedfs-s3"
    namespace = kubernetes_namespace_v1.storage.metadata[0].name
    labels    = local.s3_labels
  }
  spec {
    selector = { "app.kubernetes.io/name" = "seaweedfs" }
    port {
      name        = "s3"
      port        = 8333
      target_port = "s3"
    }
  }
}

# Laptop endpoint: NodePort 30333, mapped to 127.0.0.1:<s3_host_port> by kind.
resource "kubernetes_service_v1" "s3_nodeport" {
  metadata {
    name      = "seaweedfs-s3-nodeport"
    namespace = kubernetes_namespace_v1.storage.metadata[0].name
    labels    = local.s3_labels
  }
  spec {
    type     = "NodePort"
    selector = { "app.kubernetes.io/name" = "seaweedfs" }
    port {
      name        = "s3"
      port        = 8333
      target_port = "s3"
      node_port   = 30333
    }
  }
}
