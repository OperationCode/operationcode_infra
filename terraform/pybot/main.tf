data "aws_secretsmanager_secret" "ecs" {
  name = "${var.env}/pybot"
}

data "aws_secretsmanager_secret_version" "ecs-secrets" {
  secret_id = data.aws_secretsmanager_secret.ecs.id
}

locals {
  long_env_name = var.env == "prod" ? "production" : var.env

  # CHANGEME once infra scales up
  cpu    = var.env == "prod" ? 256 : 256
  memory = var.env == "prod" ? 256 : 128
  count  = var.env == "prod" ? 1 : 1


  # Takes all of the keys from the secret manager k/v store and turns them into a map suitable for use in the container definition
  # manage at https://us-east-2.console.aws.amazon.com/secretsmanager/listsecrets?region=us-east-2
  secrets     = jsondecode(data.aws_secretsmanager_secret_version.ecs-secrets.secret_string)
  secrets_env = nonsensitive(toset([for i, v in local.secrets : tomap({ "name" = upper(i), "valueFrom" = "${data.aws_secretsmanager_secret.ecs.arn}:${i}::" })]))
}


resource "aws_ecs_task_definition" "pybot" {
  family             = "pybot_${var.env}"
  execution_role_arn = var.task_execution_role
  task_role_arn      = aws_iam_role.task.arn
  network_mode       = "bridge"
  cpu                = local.cpu
  memory             = local.memory

  container_definitions = jsonencode([
    {
      name      = "pybot_${var.env}"
      image     = "633607774026.dkr.ecr.us-east-2.amazonaws.com/pybot:${var.image_tag}"
      essential = true

      portMappings = [
        {
          containerPort = 5000
          hostPort      = 0
          protocol      = "tcp"
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = var.logs_group
          awslogs-region        = "us-east-2"
          awslogs-stream-prefix = "pybot_${var.env}"
        }
      }

      healthCheck = {
        command     = ["CMD-SHELL", "curl -f -s -o /dev/null http://localhost:5000/health"]
        interval    = 30
        timeout     = 5
        retries     = 3
        startPeriod = 60
      }

      secrets = local.secrets_env

      mountPoints = []
      volumesFrom = []
  }])
}

resource "aws_ecs_service" "pybot" {
  name            = "pybot_${var.env}"
  cluster         = var.ecs_cluster_id
  task_definition = aws_ecs_task_definition.pybot.arn

  desired_count = local.count

  enable_execute_command = true

  deployment_maximum_percent         = 200
  deployment_minimum_healthy_percent = 100

  # A new task can fail two load balancer checks before it listens; do not let ECS stop it.
  health_check_grace_period_seconds = 60

  capacity_provider_strategy {
    base              = 20
    capacity_provider = "spot_instances"
    weight            = 60
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  deployment_controller {
    type = "ECS"
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.pybot.arn
    container_name   = "pybot_${var.env}"
    container_port   = 5000
  }
}

# Load balancer Target group
resource "aws_lb_target_group" "pybot" {
  name = "ecs-pybot-${var.env}"

  port        = 5000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  health_check {
    path                = "/health"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }

  deregistration_delay = 10
}
