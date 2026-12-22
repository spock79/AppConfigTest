locals {
  releases_path  = "${path.module}/${var.releases_dir}"
  release_files  = sort(fileset(local.releases_path, "*.json"))
  latest_release = local.release_files[length(local.release_files) - 1]
}

resource "aws_appconfig_application" "poc" {
  name = "appconfig-poc"
}

resource "aws_appconfig_environment" "poc" {
  application_id = aws_appconfig_application.poc.id
  name           = "poc"
}

resource "aws_appconfig_configuration_profile" "app" {
  application_id = aws_appconfig_application.poc.id
  name           = "poc-app"
  location_uri   = "hosted"
}

# One resource per release file, so a new file never deletes an earlier version.
# Never edit or remove a file that has been applied.
resource "aws_appconfig_hosted_configuration_version" "release" {
  for_each = toset(local.release_files)

  application_id           = aws_appconfig_application.poc.id
  configuration_profile_id = aws_appconfig_configuration_profile.app.configuration_profile_id
  content                  = file("${local.releases_path}/${each.key}")
  content_type             = "application/json"
  version_label            = "r-${trimsuffix(each.key, ".json")}"

  lifecycle {
    precondition {
      condition     = can(regex("^[0-9]{3}[.]json$", each.key))
      error_message = "Release files must be named like 001.json so they sort correctly."
    }
    precondition {
      condition     = can(keys(jsondecode(file("${local.releases_path}/${each.key}"))))
      error_message = "A release file must contain a JSON object."
    }
    # AppConfig numbers versions in creation order, and the version tags assume
    # 001.json is version 1. See "Redeploying" in README.md.
    postcondition {
      condition     = self.version_number == tonumber(trimsuffix(each.key, ".json"))
      error_message = "${each.key} did not get the matching version number. Destroy, then deploy adding one release file per apply."
    }
  }
}

resource "aws_appconfig_deployment_strategy" "all_at_once" {
  name                           = "appconfig-poc-all-at-once"
  deployment_duration_in_minutes = 0
  final_bake_time_in_minutes     = 0
  growth_factor                  = 100
  replicate_to                   = "NONE"
}

resource "aws_appconfig_deployment" "latest" {
  application_id           = aws_appconfig_application.poc.id
  environment_id           = aws_appconfig_environment.poc.environment_id
  configuration_profile_id = aws_appconfig_configuration_profile.app.configuration_profile_id
  deployment_strategy_id   = aws_appconfig_deployment_strategy.all_at_once.id
  configuration_version    = tostring(aws_appconfig_hosted_configuration_version.release[local.latest_release].version_number)
}
