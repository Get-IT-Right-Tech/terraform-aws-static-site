output "site_url" {
  description = "Primary address of the site."
  value       = "https://${local.use_domain ? var.domain_names[0] : aws_cloudfront_distribution.site.domain_name}"
}

output "bucket" {
  value = aws_s3_bucket.site.id
}

output "distribution_id" {
  value = aws_cloudfront_distribution.site.id
}

output "distribution_arn" {
  value = aws_cloudfront_distribution.site.arn
}

output "distribution_domain" {
  description = "CNAME target for the site's DNS records."
  value       = aws_cloudfront_distribution.site.domain_name
}

output "web_acl_arn" {
  description = "Web ACL in front of the site, or null without free_plan_waf."
  value       = one(aws_wafv2_web_acl.edge[*].arn)
}

output "certificate_arn" {
  value = local.has_domain ? (local.request_cert ? aws_acm_certificate.site[0].arn : var.acm_certificate_arn) : null
}

output "certificate_validation_records" {
  description = "DNS records that validate the requested certificate. Keep them so it renews."
  value = local.request_cert ? {
    for o in aws_acm_certificate.site[0].domain_validation_options : o.domain_name => {
      name  = o.resource_record_name
      type  = o.resource_record_type
      value = o.resource_record_value
    }
  } : {}
}

output "deploy_role_arn" {
  value = one(aws_iam_role.deploy[*].arn)
}
