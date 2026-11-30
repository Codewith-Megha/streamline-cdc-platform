output "argocd_url" {
  value = "http://127.0.0.1:8080"
}

output "argocd_admin_password_command" {
  description = "Prints the generated initial admin password."
  value       = "kubectl --context ${var.kube_context} -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
}

output "gitops_revision" {
  value = var.gitops_revision
}
