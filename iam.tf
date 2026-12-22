data "aws_caller_identity" "current" {}

locals {
  app_arn     = "arn:aws:appconfig:${var.region}:${data.aws_caller_identity.current.account_id}:application/${aws_appconfig_application.poc.id}"
  profile_arn = "${local.app_arn}/configurationprofile/${aws_appconfig_configuration_profile.app.configuration_profile_id}"
}

resource "aws_iam_role" "app" {
  name = "appconfig-poc-instance"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "app" {
  name = "appconfig-poc-instance"
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "PinnedMode"
        Effect = "Allow"
        Action = "appconfig:GetHostedConfigurationVersion"
        Resource = [
          local.app_arn,
          local.profile_arn,
          "${local.profile_arn}/hostedconfigurationversion/*",
        ]
      },
      {
        Sid      = "LatestMode"
        Effect   = "Allow"
        Action   = ["appconfig:StartConfigurationSession", "appconfig:GetLatestConfiguration"]
        Resource = "${local.app_arn}/environment/${aws_appconfig_environment.poc.environment_id}/configuration/${aws_appconfig_configuration_profile.app.configuration_profile_id}"
      },
      {
        Sid      = "AppFiles"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.artifacts.arn}/app/*"
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "app" {
  name = "appconfig-poc-instance"
  role = aws_iam_role.app.name
}
