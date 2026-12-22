output "releases" {
  description = "Release file to AppConfig version number and label"
  value = {
    for file, v in aws_appconfig_hosted_configuration_version.release :
    file => { version = v.version_number, label = v.version_label }
  }
}

output "document_name" {
  description = "SSM document for a live push"
  value       = aws_ssm_document.apply.name
}

output "asg_names" {
  description = "Auto Scaling groups"
  value       = { for k, g in aws_autoscaling_group.app : k => g.name }
}
