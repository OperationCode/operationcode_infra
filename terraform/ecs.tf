provider "aws" {
  region = local.region
}

data "aws_caller_identity" "current" {}

locals {
  region     = "us-east-2"
  name       = "operationcode-ecs-us-east-2"
  account_id = data.aws_caller_identity.current.account_id

  user_data = <<-EOT
    #!/bin/bash
    cat <<'EOF' >> /etc/ecs/ecs.config
    ECS_CLUSTER=${local.name}
    ECS_LOGLEVEL=debug
    ECS_ENABLE_AWSLOGS_EXECUTIONROLE_OVERRIDE=true
    EOF
  EOT

  tags = {
    Name       = local.name
    Repository = "https://github.com/terraform-aws-modules/terraform-aws-ecs"
  }
}

################################################################################
# ECS Module
################################################################################

# https://registry.terraform.io/modules/terraform-aws-modules/ecs/aws/latest
module "ecs" {
  source  = "terraform-aws-modules/ecs/aws"
  version = "7.9.0"

  cluster_name = local.name

  # ECS Exec session logs go to the shared ECS log group
  cluster_configuration = {
    execute_command_configuration = {
      logging = "OVERRIDE"
      log_configuration = {
        cloud_watch_log_group_name = aws_cloudwatch_log_group.ecslogs.name
      }
    }
  }

  create_cloudwatch_log_group = false # the shared ECS log group is used

  # disable container insights to save a bit of money
  cluster_setting = [
    {
      name  = "containerInsights"
      value = "disabled"
    }
  ]

  cluster_capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy = {
    spot_instances = {
      weight = 60
      base   = 20
    }
  }

  # Capacity provider - autoscaling groups
  capacity_providers = {
    spot_instances = {
      auto_scaling_group_provider = {
        auto_scaling_group_arn         = module.autoscaling.autoscaling_group_arn
        managed_termination_protection = "DISABLED"

        managed_scaling = {
          maximum_scaling_step_size = 3
          minimum_scaling_step_size = 1
          status                    = "DISABLED"
          target_capacity           = 80
        }
      }
    }
  }

  tags = local.tags
}

moved {
  from = module.ecs.aws_ecs_cluster.this[0]
  to   = module.ecs.module.cluster.aws_ecs_cluster.this[0]
}

moved {
  from = module.ecs.aws_ecs_cluster_capacity_providers.this[0]
  to   = module.ecs.module.cluster.aws_ecs_cluster_capacity_providers.this[0]
}

moved {
  from = module.ecs.aws_ecs_capacity_provider.this["spot_instances"]
  to   = module.ecs.module.cluster.aws_ecs_capacity_provider.this["spot_instances"]
}


################################################################################
# Supporting Resources
################################################################################
