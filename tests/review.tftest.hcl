mock_provider "aws" {
  mock_resource "aws_appconfig_application" {
    defaults = { id = "abc1234" }
  }
  mock_resource "aws_appconfig_environment" {
    defaults = { environment_id = "env1234" }
  }
  mock_resource "aws_appconfig_configuration_profile" {
    defaults = { configuration_profile_id = "prf1234" }
  }
  mock_resource "aws_appconfig_deployment_strategy" {
    defaults = { id = "str1234" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::123456789012:instance-profile/appconfig-poc" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", latest_version = 1 }
  }
}

variables {
  allowed_cidr = "203.0.113.10/32"
}

run "first_deploy" {
  command = apply
  override_data {
    target = data.aws_ssm_parameter.ami
    values = { value = "ami-11111111" }
  }
  override_resource {
    target = aws_appconfig_hosted_configuration_version.release["001.json"]
    values = { version_number = 1 }
  }
}

run "new_ami_does_not_replace_instances" {
  command = plan
  override_data {
    target = data.aws_ssm_parameter.ami
    values = { value = "ami-22222222" }
  }
  assert {
    condition     = nonsensitive(aws_launch_template.app["linux-blue"].image_id) == "ami-11111111"
    error_message = "a newly published AMI must not change the launch template"
  }
}
