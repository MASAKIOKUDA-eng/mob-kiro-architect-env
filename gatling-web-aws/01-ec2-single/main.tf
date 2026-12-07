terraform {
  required_version = ">= 1.0, <= 1.17.3"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 5.100.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# VPC
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "gatling-vpc-single"
  }
}

# Internet Gateway
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "gatling-igw-single"
  }
}

# Public Subnet
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "gatling-subnet-public-single"
  }
}

# Route Table
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "gatling-rt-public-single"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# Security Group
resource "aws_security_group" "web" {
  name        = "gatling-sg-web-single"
  description = "Allow HTTP traffic"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "gatling-sg-web-single"
  }
}

# IAM Role for EC2 (CloudWatch Logs)
resource "aws_iam_role" "ec2_cloudwatch" {
  name = "gatling-ec2-single-cloudwatch-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = {
    Name = "gatling-ec2-single-cloudwatch-role"
  }
}

resource "aws_iam_role_policy_attachment" "ec2_cloudwatch" {
  role       = aws_iam_role.ec2_cloudwatch.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "ec2_cloudwatch" {
  name = "gatling-ec2-single-cloudwatch-profile"
  role = aws_iam_role.ec2_cloudwatch.name
}

# EC2 Instance
resource "aws_instance" "web" {
  ami                    = data.aws_ami.amazon_linux_2023.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.web.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2_cloudwatch.name

  monitoring = true

  user_data = base64encode(templatefile("${path.module}/../scripts/user-data.sh", {
    server_name = "EC2-Single"
  }))

  tags = {
    Name = "gatling-web-single"
  }
}

# Data Sources
data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Clo
udTrail
module "cloudtrail" {
  source = "../modules/cloudtrail"

  project_name        = "gatling-single"
  environment         = "prod"
  log_retention_days  = 90
  is_multi_region_trail = false
}

# Monitoring
module "monitoring" {
  source = "../modules/monitoring"

  project_name       = "gatling-single"
  environment        = "prod"
  aws_region         = var.aws_region
  log_retention_days = 7
  enable_ec2_alarms  = true
  enable_alb_alarms  = false
  instance_ids       = [aws_instance.web.id]
  cpu_threshold      = 80
  create_sns_topic   = var.enable_alarm_notifications
  alarm_email        = var.alarm_email
}

# VPC Flow Logs
module "vpc_flow_logs" {
  source = "../modules/vpc-flow-logs"

  project_name       = "gatling-single"
  environment        = "prod"
  vpc_id             = aws_vpc.main.id
  traffic_type       = "ALL"
  log_retention_days = 7
}
