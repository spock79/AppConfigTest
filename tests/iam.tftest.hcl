mock_provider "aws" {}

variables {
  allowed_cidr = "203.0.113.10/32"
}

run "only_port_8080_from_allowed_cidr" {
  command = plan
  assert {
    condition     = length(aws_security_group.app.ingress) == 1 && one(aws_security_group.app.ingress).from_port == 8080 && one(aws_security_group.app.ingress).to_port == 8080
    error_message = "the only ingress rule must be port 8080"
  }
  assert {
    condition     = one(aws_security_group.app.ingress).cidr_blocks == tolist(["203.0.113.10/32"])
    error_message = "port 8080 must be open to allowed_cidr only"
  }
}
