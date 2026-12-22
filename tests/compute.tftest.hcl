mock_provider "aws" {}

variables {
  allowed_cidr  = "203.0.113.10/32"
  releases_dir  = "tests/fixtures/two"
  green_version = 2
}

run "launch_templates" {
  command = plan
  assert {
    condition     = length(aws_launch_template.app) == 4 && length(aws_autoscaling_group.app) == 4
    error_message = "expected blue and green for each OS"
  }
  assert {
    condition     = alltrue([for t in aws_launch_template.app : t.metadata_options[0].http_tokens == "required" && t.metadata_options[0].instance_metadata_tags == "enabled"])
    error_message = "IMDSv2 and instance tags must be enabled"
  }
  assert {
    condition     = aws_launch_template.app["linux-blue"].tag_specifications[0].tags["appconfig-version"] == "1" && aws_launch_template.app["linux-green"].tag_specifications[0].tags["appconfig-version"] == "2" && aws_launch_template.app["windows-green"].tag_specifications[0].tags["appconfig-version"] == "2"
    error_message = "version tag must follow the colour"
  }
  assert {
    condition     = aws_launch_template.app["windows-blue"].instance_type == "t3.medium" && aws_launch_template.app["linux-blue"].instance_type == "t3.micro"
    error_message = "instance type per OS"
  }
}

run "version_must_exist" {
  command = plan
  variables {
    releases_dir = "config/releases"
  }
  expect_failures = [aws_launch_template.app]
}
