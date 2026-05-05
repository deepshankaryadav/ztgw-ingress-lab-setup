# ─────────────────────────────────────────────────────────────────────────────
# Availability Zones — resolved at plan time from the configured region
# ─────────────────────────────────────────────────────────────────────────────
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  # Use the first N available AZs in the region, where N = number of public
  # subnet CIDRs supplied. This keeps AZ count in sync with the subnet lists.
  azs = slice(data.aws_availability_zones.available.names, 0, length(var.public_subnet_cidrs))
}

# ─────────────────────────────────────────────────────────────────────────────
# EC2 Key Pair — uploads the local public key to AWS
# ─────────────────────────────────────────────────────────────────────────────
resource "aws_key_pair" "main" {
  key_name   = "${var.project_name}-${var.environment}-key"
  public_key = file(pathexpand(var.public_key_path))

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-key"
  })
}

# ─────────────────────────────────────────────────────────────────────────────
# VPC + Internet Gateway
# ─────────────────────────────────────────────────────────────────────────────
module "vpc" {
  source = "./modules/vpc"

  project_name     = var.project_name
  environment      = var.environment
  vpc_cidr         = var.vpc_cidr
  enable_flow_logs = true
  tags             = var.tags
}

# ─────────────────────────────────────────────────────────────────────────────
# Subnets — 2 public + 4 private (2 per AZ)
# ─────────────────────────────────────────────────────────────────────────────
module "subnets" {
  source = "./modules/subnets"

  project_name         = var.project_name
  environment          = var.environment
  vpc_id               = module.vpc.vpc_id
  availability_zones   = local.azs
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
  tags                 = var.tags
}

# ─────────────────────────────────────────────────────────────────────────────
# Security Groups — ALB + EC2
# ─────────────────────────────────────────────────────────────────────────────
module "security_groups" {
  source = "./modules/security_groups"

  project_name      = var.project_name
  environment       = var.environment
  vpc_id            = module.vpc.vpc_id
  ssh_allowed_cidrs = var.ssh_allowed_cidrs
  tags              = var.tags
}

# ─────────────────────────────────────────────────────────────────────────────
# Application Load Balancer
# ─────────────────────────────────────────────────────────────────────────────
module "alb" {
  source = "./modules/alb"

  project_name               = var.project_name
  environment                = var.environment
  vpc_id                     = module.vpc.vpc_id
  public_subnet_ids          = module.subnets.public_subnet_ids
  alb_sg_id                  = module.security_groups.alb_sg_id
  enable_deletion_protection = var.enable_alb_deletion_protection
  tags                       = var.tags
}

# ─────────────────────────────────────────────────────────────────────────────
# GWLB Endpoints — one per private-gwlb subnet (one per AZ)
# Connects to an endpoint service running in a remote AWS account.
# IMPORTANT: Routes that target these endpoints (igw_to_gwlb, private_to_gwlb)
# require the remote service owner to ACCEPT the endpoints before apply
# succeeds. Apply in two phases if the service does not have auto-accept:
#   Phase 1: apply with create_routes = false (or comment out aws_route resources)
#   Phase 2: after acceptance, apply again to create the routes.
# ─────────────────────────────────────────────────────────────────────────────
module "gwlb_endpoints" {
  source = "./modules/gwlb_endpoints"

  project_name          = var.project_name
  environment           = var.environment
  vpc_id                = module.vpc.vpc_id
  subnet_az_map         = zipmap(local.azs, module.subnets.private_gwlb_subnet_ids)
  endpoint_service_name = var.gwlb_endpoint_service_name
  tags                  = var.tags
}

# ─────────────────────────────────────────────────────────────────────────────
# Routing — IGW RT, Public RT, App RTs, GWLB RT
# Declared after gwlb_endpoints because routes depend on endpoint IDs.
# ─────────────────────────────────────────────────────────────────────────────
module "routing" {
  source = "./modules/routing"

  project_name            = var.project_name
  environment             = var.environment
  vpc_id                  = module.vpc.vpc_id
  igw_id                  = module.vpc.igw_id
  public_subnet_ids       = module.subnets.public_subnet_ids
  public_subnet_cidrs     = module.subnets.public_subnet_cidrs
  private_app_subnet_ids  = module.subnets.private_app_subnet_ids
  private_gwlb_subnet_ids = module.subnets.private_gwlb_subnet_ids
  gwlb_endpoint_ids       = [for az in local.azs : module.gwlb_endpoints.endpoint_ids[az]]
  tags                    = var.tags
}

# ─────────────────────────────────────────────────────────────────────────────
# EC2 — 2 NGINX instances in private-app subnets (one per AZ)
# private_subnet_ids[0..1] are the app-tier subnets; [2..3] are for ZTG GWLB endpoints
# ─────────────────────────────────────────────────────────────────────────────
module "ec2" {
  source = "./modules/ec2"

  project_name       = var.project_name
  environment        = var.environment
  subnet_az_map      = zipmap(local.azs, module.subnets.private_app_subnet_ids)
  ec2_sg_id          = module.security_groups.ec2_sg_id
  target_group_arn   = module.alb.target_group_arn
  instance_type      = var.instance_type
  key_name           = aws_key_pair.main.key_name
  tags               = var.tags
}
