resource "aws_cloudwatch_log_group" "ecslogs" {
  name_prefix       = "ecs-"
  retention_in_days = 7
}

# Secrets access stuff
################################################################################
data "aws_iam_role" "ecs_task_execution_role" {
  name = "ecsTaskExecutionRole"
}

# attach aws secrets manager policy to ecs task execution role
resource "aws_iam_role_policy_attachment" "ecs_task_execution_role_attach" {
  role       = data.aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/SecretsManagerReadWrite"
}

# Key names (not values) in each app's Secrets Manager secret. Add or remove a name here when you add or remove a key.
locals {
  backend_secret_keys = [
    "db_host",
    "db_name",
    "db_password",
    "db_port",
    "db_user",
    "aws_storage_bucket_name",
    "bucket_region_name",
    "github_jwt",
    "google_oauth_client_id",
    "google_oauth_client_secret",
    "jwt_secret_key",
    "mailchimp_api_key",
    "mailchimp_list_id",
    "mandrill_api_key",
    "pybot_auth_token",
    "pybot_url",
    "recaptcha_private_key",
    "recaptcha_public_key",
    "secret_key",
    "sentry_dsn",
  ]

  pybot_secret_keys = [
    "AIRTABLE_API_KEY",
    "AIRTABLE_BASE_KEY",
    "AIRTABLE_VERIFY",
    "APP_ADMIN_OAUTH_TOKEN",
    "APP_TOKEN",
    "BACKEND_AUTH_TOKEN",
    "BACKEND_PASS",
    "BACKEND_URL",
    "BACKEND_USERNAME",
    "COMMUNITY_CHANNEL",
    "ENVIRONMENT",
    "MENTOR_CHANNEL",
    "MODERATOR_CHANNEL",
    "PYBACK_HOST",
    "PYBACK_PORT",
    "PYBACK_TOKEN",
    "PYBOT_ENV",
    "SENTRY_DSN",
    "SLACK_BOT_ID",
    "SLACK_BOT_SIGNING_SECRET",
    "SLACK_BOT_USER_ID",
    "SLACK_TOKEN",
    "SLACK_VERIFY",
    "TICKET_CHANNEL",
    "YELP_TOKEN",
  ]
}

# The Apps
################################################################################

# Backend Prod
module "python_backend_prod" {
  source = "./python_backend"

  env                 = "prod"
  vpc_id              = data.aws_vpc.use2.id
  logs_group          = aws_cloudwatch_log_group.ecslogs.name
  logs_group_arn      = aws_cloudwatch_log_group.ecslogs.arn
  ecs_cluster_id      = module.ecs.cluster_id
  task_execution_role = data.aws_iam_role.ecs_task_execution_role.arn
  image_tag           = "prod"
  secret_keys         = concat(local.backend_secret_keys, ["aws_s3_access_key_id", "aws_s3_secret_access_key"])
}

resource "aws_lb_listener_rule" "python_backend_prod" {
  listener_arn = aws_lb_listener.default_https.arn

  action {
    type             = "forward"
    target_group_arn = module.python_backend_prod.lb_tg_arn
  }

  condition {
    host_header {
      values = ["backend.operationcode.org", "api.operationcode.org"]
    }
  }
}

# Backend Staging
module "python_backend_staging" {
  source = "./python_backend"

  env                 = "staging"
  vpc_id              = data.aws_vpc.use2.id
  logs_group          = aws_cloudwatch_log_group.ecslogs.name
  logs_group_arn      = aws_cloudwatch_log_group.ecslogs.arn
  ecs_cluster_id      = module.ecs.cluster_id
  task_execution_role = data.aws_iam_role.ecs_task_execution_role.arn
  image_tag           = "staging"
  secret_keys         = concat(local.backend_secret_keys, ["honeycomb_writekey"])
}

resource "aws_lb_listener_rule" "python_backend_staging" {
  listener_arn = aws_lb_listener.default_https.arn

  action {
    type             = "forward"
    target_group_arn = module.python_backend_staging.lb_tg_arn
  }

  condition {
    host_header {
      values = ["backend-staging.operationcode.org", "api.staging.operationcode.org"]
    }
  }
}

# Redirector for shut down sites
resource "aws_lb_listener_rule" "shutdown_sites_redirector" {
  listener_arn = aws_lb_listener.default_https.arn

  action {
    type = "redirect"

    redirect {
      host        = "www.operationcode.org"
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }

  condition {
    host_header {
      values = [
        "resources.operationcode.org",
        "resources-staging.operationcode.org",
      ]
    }
  }
}


# note: pybot moving off to Render.com
# Pybot staging
# module "pybot_staging" {
#   source = "./pybot"

#   env                 = "staging"
#   vpc_id              = data.aws_vpc.use2.id
#   logs_group          = aws_cloudwatch_log_group.ecslogs.name
#   ecs_cluster_id      = module.ecs.cluster_id
#   task_execution_role = data.aws_iam_role.ecs_task_execution_role.arn
#   image_tag           = "staging"
# }

# resource "aws_lb_listener_rule" "pybot_staging" {
#   listener_arn = aws_lb_listener.default_https.arn

#   action {
#     type             = "forward"
#     target_group_arn = module.pybot_staging.lb_tg_arn
#   }

#   condition {
#     host_header {
#       values = ["pybot.staging.operationcode.org"]
#     }
#   }

#   condition {
#     path_pattern {
#       values = ["/slack/*", "/pybot/*", "/airtable/*"]
#     }
#   }
# }

# Pybot Prod
module "pybot_prod" {
  source = "./pybot"

  env                 = "prod"
  vpc_id              = data.aws_vpc.use2.id
  logs_group          = aws_cloudwatch_log_group.ecslogs.name
  logs_group_arn      = aws_cloudwatch_log_group.ecslogs.arn
  ecs_cluster_id      = module.ecs.cluster_id
  task_execution_role = data.aws_iam_role.ecs_task_execution_role.arn
  image_tag           = "prod"
  secret_keys         = local.pybot_secret_keys
}

resource "aws_lb_listener_rule" "pybot_prod" {
  listener_arn = aws_lb_listener.default_https.arn

  action {
    type             = "forward"
    target_group_arn = module.pybot_prod.lb_tg_arn
  }

  condition {
    host_header {
      values = ["pybot.operationcode.org"]
    }
  }

  condition {
    path_pattern {
      values = ["/slack/*", "/pybot/*", "/airtable/*"]
    }
  }
}
