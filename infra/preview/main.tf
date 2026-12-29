terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket       = "dybev.uk-projects"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  description = "AWS region for the resources."
  type        = string
  default     = "eu-west-2"
}

variable "project_name" {
  description = "Project prefix for naming."
  type        = string
  default     = "workout-tracker"
}

variable "environment" {
  description = "Environment name."
  type        = string
  default     = "dev"
}

variable "branch_name" {
  description = "Branch name, e.g. feature/login-page"
  type        = string
}

variable "tags" {
  description = "Extra tags"
  type        = map(string)
  default     = {}
}

variable "route53_zone_id" {
  type = string
  default = ""
}

variable "domain_certificate_arn" {
  type = string
  default = ""
}

variable "cognito_user_pool_id" {
  type = string
  default = ""
}

import {
  to = module.cognito.aws_cognito_user_pool.this
  id = var.cognito_user_pool_id
}

variable "cognito_user_pool_app_id" {
  type = string
  default = ""
}

import {
  to = module.cognito.aws_cognito_user_pool_client.workout_tracker
  id = var.cognito_user_pool_app_id
}

data "aws_caller_identity" "current" {}

locals {
  branch_slug = replace(lower(var.branch_name), "/[^a-z0-9-]/", "-")

  bucket_name = "${var.project_name}-preview-${var.environment}-${local.branch_slug}"
  table_name = local.bucket_name

  common_tags = merge(
    {
      Project     = var.project_name
      Environment = var.environment
      Branch      = var.branch_name
      ManagedBy   = "OpenTofu"
    },
    var.tags
  )

  use_domain = (
    var.route53_zone_id != null &&
    var.route53_zone_id != "" &&
    var.domain_certificate_arn != null &&
    var.domain_certificate_arn != ""
  )
}

module "resource_group" {
  source = "../modules/resource-group"
  name = local.table_name
  project_name = var.project_name
  environment = var.environment
  branch_name = var.branch_name
}

module "cognito" {
  source = "../modules/cognito"
}

module "dynamo" {
  source = "../modules/dynamodb"
  tags = local.common_tags
  table_name = local.table_name
}

module "lambda" {
  source = "../modules/lambda"
  source_path_relative = "../.."
  tags = local.common_tags
  table_name = local.table_name
  environment = var.environment
  project_name = var.project_name
  branch_slug = local.branch_slug
  aws_dynamodb_table_arn = module.dynamo.arn
}

module "gateway" {
  source = "../modules/api-gateway"
  aws_region = var.aws_region
  branch_name = var.branch_name
  environment = var.environment
  project_name = var.project_name
  tags = local.common_tags
  lambda_functions = module.lambda.aws_lambdas
  functions_list = module.lambda.lambdas
  cognito_module_user_pool_endpoint = module.cognito.user_pool_endpoint
  cognito_module_workout_tracker_client_id = module.cognito.workout_tracker_client_id
}

module "cloudfront" {
  source = "../modules/cloudfront"
  bucket_name = local.bucket_name
  branch_name = var.branch_name
  branch_slug = local.branch_slug
  tags = local.common_tags
  environment = var.environment
  project_name = var.project_name
  gateway_api_endpoint = module.gateway.api_endpoint
  s3_id = module.s3.id
  s3_bucket_regional_domain_name = module.s3.bucket_regional_domain_name
  aliases = [
    "workout-${local.branch_slug}.dybev.uk"
  ]
  use_domain = local.use_domain
  domain_certificate_arn = var.domain_certificate_arn
}

module "s3" {
  source = "../modules/s3"
  bucket_name = local.bucket_name
  tags = local.common_tags
  aws_cloudfront_distribution_arn = module.cloudfront.arn
}

module "dns" {
  source = "../modules/dns"
  count = local.use_domain ? 1 : 0
  cloudfront_zone_id = module.cloudfront.hosted_zone_id
  cloudfront_domain_name = module.cloudfront.domain_name
  zone_id = var.route53_zone_id
  record_name = "workout-${local.branch_slug}.dybev.uk"
}
