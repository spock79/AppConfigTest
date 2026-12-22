locals {
  instances = {
    "linux-blue"    = { os = "linux", color = "blue" }
    "linux-green"   = { os = "linux", color = "green" }
    "windows-blue"  = { os = "windows", color = "blue" }
    "windows-green" = { os = "windows", color = "green" }
  }
  versions       = { blue = var.blue_version, green = var.green_version }
  instance_types = { linux = "t3.micro", windows = "t3.medium" }
  ami_parameters = {
    linux   = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
    windows = "/aws/service/ami-windows-latest/Windows_Server-2022-English-Full-Base"
  }

  # Linux files must have LF endings even if checked out on Windows.
  linux_files = {
    for k, f in {
      fetch_script = "scripts/fetch-config.sh"
      base_json    = "config/base.json"
      unit_file    = "app/app.service"
    } : k => base64encode(replace(file("${path.module}/${f}"), "\r\n", "\n"))
  }

  user_data = {
    linux = templatefile("${path.module}/templates/userdata-linux.yaml.tftpl", merge(local.linux_files, {
      bucket     = aws_s3_bucket.artifacts.id
      server_key = aws_s3_object.server.key
      region     = var.region
    }))
    windows = templatefile("${path.module}/templates/userdata-windows.ps1.tftpl", {
      fetch_script = filebase64("${path.module}/scripts/Fetch-Config.ps1")
      base_json    = filebase64("${path.module}/config/base.json")
      service_xml  = filebase64("${path.module}/app/app.xml")
      bucket       = aws_s3_bucket.artifacts.id
      server_key   = aws_s3_object.server.key
      region       = var.region
      python_url   = "https://www.python.org/ftp/python/3.12.10/python-3.12.10-amd64.exe"
      winsw_url    = "https://github.com/winsw/winsw/releases/download/v2.12.0/WinSW-x64.exe"
      winsw_sha256 = var.winsw_sha256
    })
  }
}

data "aws_ssm_parameter" "ami" {
  for_each = local.ami_parameters
  name     = each.value
}

resource "aws_launch_template" "app" {
  for_each = local.instances

  name                   = "appconfig-poc-${each.key}"
  image_id               = data.aws_ssm_parameter.ami[each.value.os].value
  instance_type          = local.instance_types[each.value.os]
  vpc_security_group_ids = [aws_security_group.app.id]
  user_data              = base64encode(local.user_data[each.value.os])
  update_default_version = true

  iam_instance_profile {
    arn = aws_iam_instance_profile.app.arn
  }

  metadata_options {
    http_tokens            = "required"
    instance_metadata_tags = "enabled"
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name                = "appconfig-poc-${each.key}"
      "appconfig-enabled" = tostring(var.appconfig_enabled)
      "appconfig-app"     = aws_appconfig_application.poc.id
      "appconfig-env"     = aws_appconfig_environment.poc.environment_id
      "appconfig-profile" = aws_appconfig_configuration_profile.app.configuration_profile_id
      "appconfig-version" = tostring(local.versions[each.value.color])
      "appconfig-mode"    = var.config_mode
    }
  }

  lifecycle {
    # A newly published AMI must not replace instances in the middle of a test.
    # To move to a newer AMI, destroy and deploy again.
    ignore_changes = [image_id]

    precondition {
      condition     = local.versions[each.value.color] <= length(local.release_files)
      error_message = "blue_version and green_version cannot exceed the number of release files."
    }
  }
}

resource "aws_autoscaling_group" "app" {
  for_each = local.instances

  name                = "appconfig-poc-${each.key}"
  min_size            = 1
  desired_capacity    = 1
  max_size            = 2
  vpc_zone_identifier = data.aws_subnets.default.ids

  launch_template {
    id      = aws_launch_template.app[each.key].id
    version = aws_launch_template.app[each.key].latest_version
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 0
    }
  }

  # An instance booting before these exist would fail its fetch.
  depends_on = [
    aws_appconfig_deployment.latest,
    aws_s3_object.server,
    aws_iam_role_policy.app,
    aws_iam_role_policy_attachment.ssm,
  ]
}
