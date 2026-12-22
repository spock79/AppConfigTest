data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# No SSH or RDP: shell access is through SSM.
resource "aws_security_group" "app" {
  name        = "appconfig-poc-app"
  description = "AppConfig PoC test app"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "test app"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
