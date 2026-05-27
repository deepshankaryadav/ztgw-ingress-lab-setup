terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = ">= 2.0"
    }
  }
}

locals {
  key_name = "${var.project_name}-${var.environment}-key-${var.suffix}"
}

resource "tls_private_key" "this" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "this" {
  key_name   = local.key_name
  public_key = tls_private_key.this.public_key_openssh

  tags = merge(
    var.tags,
    {
      Name        = local.key_name
      Project     = var.project_name
      Environment = var.environment
    },
  )
}

resource "local_sensitive_file" "private_key" {
  content         = tls_private_key.this.private_key_pem
  filename        = var.private_key_path
  file_permission = "0400"
}

resource "local_file" "public_key" {
  content         = tls_private_key.this.public_key_openssh
  filename        = "${var.private_key_path}.pub"
  file_permission = "0644"
}
