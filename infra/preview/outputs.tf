output "bucket_name" {
  description = "Dev branch S3 bucket name."
  value       = module.s3.bucket
}

output "domain_name" {
  description = "Domain for this dev branch."
  value       = local.use_domain ? "workout-${local.branch_slug}.dybev.uk" : ""
}

output "cloudfront_distribution_id" {
  description = "CloudFront distribution ID for invalidations."
  value       = module.cloudfront.id
}
