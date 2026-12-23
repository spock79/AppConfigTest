mock_provider "aws" {}

# Some zones (us-east-1e) do not offer every instance type.
run "subnets_only_in_zones_offering_all_instance_types" {
  command = plan

  variables {
    allowed_cidr = "203.0.113.10/32"
  }

  override_data {
    target = data.aws_ec2_instance_type_offerings.app["linux"]
    values = { locations = ["us-east-1a", "us-east-1b"] }
  }

  override_data {
    target = data.aws_ec2_instance_type_offerings.app["windows"]
    values = { locations = ["us-east-1b", "us-east-1c"] }
  }

  assert {
    condition = one([
      for f in data.aws_subnets.default.filter : join(",", f.values) if f.name == "availability-zone"
    ]) == "us-east-1b"
    error_message = "subnets must be limited to zones that offer every instance type"
  }
}
