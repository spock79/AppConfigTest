mock_provider "aws" {}

variables {
  allowed_cidr = "203.0.113.10/32"
}

run "apply_document" {
  command = plan
  assert {
    condition     = jsondecode(aws_ssm_document.apply.content).schemaVersion == "2.2"
    error_message = "schema 2.2"
  }
  assert {
    condition     = [for s in jsondecode(aws_ssm_document.apply.content).mainSteps : s.precondition.StringEquals[1]] == ["Linux", "Windows"]
    error_message = "one step per platform"
  }
  assert {
    condition     = jsondecode(aws_ssm_document.apply.content).parameters.version.allowedPattern == "^[0-9]*$"
    error_message = "version must be digits only"
  }
  assert {
    condition     = jsondecode(aws_ssm_document.apply.content).mainSteps[1].inputs.runCommand[0] == "$ErrorActionPreference = 'Stop'"
    error_message = "a failed Windows step must not report success"
  }
}
