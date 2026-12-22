# Throwaway test: does adding a release file keep the earlier config version?
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

provider "aws" {
  region  = "us-east-1"
  profile = "appconfig-poc"
}

resource "aws_appconfig_application" "spike" {
  name = "appconfig-poc-spike"
}

resource "aws_appconfig_configuration_profile" "spike" {
  application_id = aws_appconfig_application.spike.id
  name           = "spike"
  location_uri   = "hosted"
}

resource "aws_appconfig_hosted_configuration_version" "release" {
  for_each = fileset("${path.module}/releases", "*.json")

  application_id           = aws_appconfig_application.spike.id
  configuration_profile_id = aws_appconfig_configuration_profile.spike.configuration_profile_id
  content                  = file("${path.module}/releases/${each.key}")
  content_type             = "application/json"
}

output "versions" {
  value = { for k, v in aws_appconfig_hosted_configuration_version.release : k => v.version_number }
}
