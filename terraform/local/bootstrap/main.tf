# --- Argo CD -------------------------------------------------------------------
resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true

  # OCI copy of the argo-helm chart, like every other chart in this platform
  # (avoids GitHub release-asset downloads).
  repository = "oci://ghcr.io/argoproj/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version

  values = concat([file("${path.module}/values/argocd.yaml")], var.argocd_extra_values)

  # Wait for every Deployment/StatefulSet to be ready before declaring success,
  # so the root Application below is only created once Argo CD can act on it.
  wait    = true
  timeout = 600
}

# --- App-of-apps root ----------------------------------------------------------
# A separate release, so the Application CRD installed by the chart above is
# registered before we create an Application object. The tiny local chart in
# ./charts/root-app holds only the root Application; everything else Argo CD
# runs is defined in gitops/ and reconciled from git.
resource "helm_release" "root_app" {
  name      = "root-app"
  namespace = "argocd"
  chart     = "${path.module}/charts/root-app"

  set = [
    { name = "repoURL", value = var.gitops_repo_url },
    { name = "revision", value = var.gitops_revision },
    { name = "profile", value = var.profile },
  ]

  depends_on = [helm_release.argocd]
}
