# GitHub Actions roles that deploy to ECS, one per service.
# Each role trusts only one GitHub environment subject of its repo.
# A deployment moves the image tag and forces a new deployment; it never uses Terraform.

locals {
  # app = key in local.github_ecr_push
  github_deploy = {
    "back-end-staging" = {
      app         = "back-end"
      environment = "staging"
      service     = "python_backend_staging"
    }
    "back-end-production" = {
      app         = "back-end"
      environment = "production"
      service     = "python_backend_prod"
    }
    "pybot-production" = {
      app         = "pybot"
      environment = "production"
      service     = "pybot_prod"
    }
  }

  ecs_arn_prefix = "arn:aws:ecs:${local.region}:${local.account_id}"
}

resource "aws_iam_role" "github_deploy" {
  for_each = local.github_deploy

  name                 = "GitHubActions-Deploy-${each.key}"
  description          = "GitHub Actions ${local.github_ecr_push[each.value.app].github_repo}: deploy ECS service ${each.value.service}"
  max_session_duration = 3600

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:${local.github_ecr_push[each.value.app].github_ref}:environment:${each.value.environment}"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github_deploy" {
  for_each = local.github_deploy

  name = "deploy-${each.key}"
  role = aws_iam_role.github_deploy[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "ecs:UpdateService"
        Resource  = "${local.ecs_arn_prefix}:service/${local.name}/${each.value.service}"
        Condition = { Null = { "ecs:task-definition" = "true" } } # the role cannot select another task definition
      },
      {
        Effect   = "Allow"
        Action   = "ecs:DescribeServices"
        Resource = "${local.ecs_arn_prefix}:service/${local.name}/${each.value.service}"
      },
      {
        Effect   = "Allow"
        Action   = "ecs:DescribeTasks"
        Resource = "${local.ecs_arn_prefix}:task/${local.name}/*"
      },
      {
        Effect    = "Allow"
        Action    = "ecs:ListTasks"
        Resource  = "*" # cannot be limited to a service or cluster ARN
        Condition = { ArnEquals = { "ecs:cluster" = "${local.ecs_arn_prefix}:cluster/${local.name}" } }
      },
      {
        # put a tag on an image that is already in the repository
        Effect   = "Allow"
        Action   = ["ecr:BatchGetImage", "ecr:PutImage"]
        Resource = data.aws_ecr_repository.github_ecr_push[each.value.app].arn
      },
    ]
  })
}

output "github_deploy_role_arns" {
  value = { for k, r in aws_iam_role.github_deploy : k => r.arn }
}
