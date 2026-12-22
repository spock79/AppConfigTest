mock_provider "aws" {}

variables {
  allowed_cidr = "203.0.113.10/32"
}

run "release_file_must_match_version_number" {
  command = plan
  override_resource {
    target          = aws_appconfig_hosted_configuration_version.release["001.json"]
    values          = { version_number = 2 }
    override_during = plan
  }
  expect_failures = [aws_appconfig_hosted_configuration_version.release]
}
