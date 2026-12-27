
# https://docs.aws.amazon.com/AmazonECS/latest/developerguide/ecs-optimized_AMI.html#ecs-optimized-ami-linux
data "aws_ssm_parameter" "ecs_optimized_ami" {
  # name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/recommended"
  name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended"
}

# The provider marks SSM values as sensitive, but public AMI IDs are not secret
locals {
  ecs_ami    = nonsensitive(jsondecode(data.aws_ssm_parameter.ecs_optimized_ami.value))
  ecs_ami_id = local.ecs_ami["image_id"]
}

output "ecs_ami_name" {
  description = "ECS-optimized AMI name used by the autoscaling launch template"
  value       = local.ecs_ami["image_name"]
}

output "admin_ssh_cidr" {
  description = "CIDR allowed to SSH to the ECS instances"
  value       = var.admin_ssh_cidr
}

# https://registry.terraform.io/modules/terraform-aws-modules/autoscaling/aws/latest
module "autoscaling" {
  source  = "terraform-aws-modules/autoscaling/aws"
  version = "9.3.2"

  name             = "${local.name}-spot"
  min_size         = 2
  max_size         = 4
  desired_capacity = 2

  # Enable mixed instances policy
  use_mixed_instances_policy = true

  # Mixed Instances Policy for better availability
  mixed_instances_policy = {
    instances_distribution = {
      on_demand_base_capacity                  = 1
      on_demand_percentage_above_base_capacity = 0
      spot_allocation_strategy                 = "capacity-optimized"
    }

    launch_template = {
      override = [
        {
          instance_type     = "t4g.small"
          weighted_capacity = "1"
        },
        {
          instance_type     = "t4g.micro"
          weighted_capacity = "1"
        }
      ]
    }
  }

  # A new AMI bumps the launch template version; roll instances onto it automatically
  instance_refresh = {
    strategy = "Rolling"
    preferences = {
      min_healthy_percentage = 100
      max_healthy_percentage = 150
      instance_warmup        = 300
      skip_matching          = true
    }
  }

  image_id                        = local.ecs_ami_id
  user_data                       = base64encode(local.user_data)
  ignore_desired_capacity_changes = true
  key_name                        = "oc-ops"

  create_iam_instance_profile = true
  iam_role_name               = local.name
  iam_role_description        = "ECS role for ${local.name}"
  iam_role_policies = {
    AmazonEC2ContainerServiceforEC2Role = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
    AmazonSSMManagedInstanceCore        = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
  }

  vpc_zone_identifier = data.aws_subnets.use2.ids
  health_check_type   = "EC2"
  network_interfaces = [
    {
      delete_on_termination       = true
      device_index                = 0
      associate_public_ip_address = true # set to False to use IPv6 only - still doesn't fully work with SSM and ECS as of Oct 2025
      ipv6_address_count          = 1    # Assign one IPv6 address
      security_groups             = [module.autoscaling_sg.id]
    }
  ]

  block_device_mappings = [
    {
      # Root volume
      device_name = "/dev/xvda"
      no_device   = 0
      ebs = {
        delete_on_termination = true
        encrypted             = false
        volume_size           = 30
        volume_type           = "gp3"
      }
    }
  ]

  # https://github.com/hashicorp/terraform-provider-aws/issues/12582
  autoscaling_group_tags = {
    AmazonECSManaged = true
  }

  # null keeps the present launch template behavior; the module default would change the template
  metadata_options = null

  # Required for  managed_termination_protection = "ENABLED"
  protect_from_scale_in = false

  # reduce cloudwatch costs
  enable_monitoring = false

  # Enable essential autoscaling metrics
  enabled_metrics = [
    "GroupDesiredCapacity",
    "GroupInServiceCapacity",
    "GroupInServiceInstances",
    "GroupMaxSize",
    "GroupMinSize",
    "GroupPendingCapacity",
    "GroupPendingInstances",
    "GroupTerminatingCapacity",
    "GroupTerminatingInstances",
    "GroupTotalCapacity",
    "GroupTotalInstances"
  ]

  tags = local.tags
}

# https://registry.terraform.io/modules/terraform-aws-modules/security-group/aws/latest
module "autoscaling_sg" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "6.0.0"

  name        = local.name
  description = "Autoscaling group security group"
  vpc_id      = data.aws_vpc.use2.id

  # true deletes each rule that is not listed here, also rules made in the console
  enable_exclusive_rules = false

  ingress_rules = {
    admin-ssh = {
      description = "Ingress Rule"
      from_port   = 22
      cidr_ipv4   = var.admin_ssh_cidr
    }

    # All high ports from the ALB
    alb = {
      description                  = "Ingress Rule"
      from_port                    = 1024
      to_port                      = 65535
      referenced_security_group_id = aws_security_group.lb_security_group.id
    }
  }

  egress_rules = {
    all-ipv4 = {
      description = "All protocols"
      ip_protocol = "-1"
      cidr_ipv4   = "0.0.0.0/0"
    }
    all-ipv6 = {
      description = "All protocols"
      ip_protocol = "-1"
      cidr_ipv6   = "::/0"
    }
  }

  tags = local.tags
}

moved {
  from = module.autoscaling_sg.aws_security_group.this_name_prefix[0]
  to   = module.autoscaling_sg.aws_security_group.this[0]
}

data "aws_vpc" "use2" {
  id = "vpc-193af371"
}

data "aws_subnets" "use2" {
  filter {
    name   = "vpc-id"
    values = ["vpc-193af371"]
  }
}
