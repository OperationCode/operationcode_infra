terraform {
  required_version = ">= 1.7"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

terraform {
  backend "s3" {
    bucket = "operationcode-infra-config"
    key    = "ecs/terraform.tfstate"
    region = "us-east-2"
  }
}

# us-east-1 provider for SES + Lambda
# All SES-related resources (S3, Lambda, SES, CloudWatch) will use this
# Note: Default provider is defined in ecs.tf
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
}
