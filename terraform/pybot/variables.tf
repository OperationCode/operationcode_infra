variable "env" {
  type        = string
  description = "The name of the environment"
  default     = "prod"
}

variable "vpc_id" {
  type        = string
  description = "The ID of the VPC"
}

variable "logs_group" {
  type        = string
  description = "The name of the log group"
}

variable "ecs_cluster_id" {
  type        = string
  description = "The ID of the ECS cluster"
}

variable "task_execution_role" {
  type        = string
  description = "The name of the ECS task execution role"
}

variable "image_tag" {
  type        = string
  description = "The tag of the image to deploy"
  default     = "latest"
}

variable "logs_group_arn" {
  type        = string
  description = "The ARN of the log group (ECS Exec session logs)"
}

variable "secret_keys" {
  type        = set(string)
  description = "Key names in the app's Secrets Manager secret to pass to the container (case-sensitive)"
}
