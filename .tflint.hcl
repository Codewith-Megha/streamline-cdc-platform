# tflint config, used by CI (ci-iac.yml) and locally: tflint --recursive
config {
  call_module_type = "local"
}

# Built-in Terraform language rules (unused declarations, typed variables,
# pinned provider versions, naming, ...). The AWS ruleset is added in Phase 7.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
