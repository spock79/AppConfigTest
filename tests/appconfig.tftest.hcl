mock_provider "aws" {}

variables {
  allowed_cidr = "203.0.113.10/32"
}

run "releases" {
  command = plan
  assert {
    condition     = aws_appconfig_hosted_configuration_version.release["001.json"].version_label == "r-001"
    error_message = "label must come from the file name"
  }
  assert {
    condition     = local.latest_release == "001.json"
    error_message = "latest release must be the highest file name"
  }
}

run "bad_mode" {
  command = plan
  variables {
    config_mode = "newest"
  }
  expect_failures = [var.config_mode]
}

run "rejects_unpadded_release_name" {
  command = plan
  variables {
    releases_dir = "tests/fixtures/bad-name"
  }
  expect_failures = [aws_appconfig_hosted_configuration_version.release]
}

run "rejects_non_object_release" {
  command = plan
  variables {
    releases_dir = "tests/fixtures/bad-json"
  }
  expect_failures = [aws_appconfig_hosted_configuration_version.release]
}
