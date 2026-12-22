# Credentials come from AWS_PROFILE.
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project = "appconfig-poc"
    }
  }
}
