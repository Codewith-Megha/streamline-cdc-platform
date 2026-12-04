# tflint config, used by CI (ci-iac.yml) and make lint. Pass it with an absolute
# path: tflint --recursive --config "$PWD/.tflint.hcl" (see ADR 0016).
config {
  call_module_type = "local"
}

# Built-in Terraform language rules (unused declarations, typed variables,
# pinned provider versions, naming, ...).
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# AWS rules for terraform/aws (invalid instance types, deprecated arguments,
# missing tags, ...). Static checks only: no AWS credentials are used.
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
