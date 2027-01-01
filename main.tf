data "aws_caller_identity" "current" {}

locals {
  bucket_name        = "${var.name}-site-${data.aws_caller_identity.current.account_id}"
  has_domain         = length(var.domain_names) > 0
  request_cert       = local.has_domain && var.acm_certificate_arn == ""
  certificate_arn    = local.request_cert ? (var.wait_for_certificate ? aws_acm_certificate_validation.site[0].certificate_arn : aws_acm_certificate.site[0].arn) : var.acm_certificate_arn
  use_domain         = local.has_domain && var.attach_domain_names
  has_function       = var.viewer_request_function_code != ""
  has_deploy_role    = var.github_repo != ""
  github_owner       = local.has_deploy_role ? split("/", var.github_repo)[0] : ""
  github_name        = local.has_deploy_role ? split("/", var.github_repo)[1] : ""
  permissions_policy = "camera=(), microphone=(), geolocation=(), payment=()"
  # api_path is the switch, not api_origin_url: the URL of a function created in
  # the same apply isn't known while planning.
  has_api           = var.api_path != ""
  has_immutable_ids = var.github_owner_id != null && var.github_repo_id != null
  github_subjects = concat(
    [for s in var.github_subject_suffixes : "repo:${var.github_repo}:${s}"],
    local.has_immutable_ids ? [for s in var.github_subject_suffixes : "repo:${local.github_owner}@${var.github_owner_id}/${local.github_name}@${var.github_repo_id}:${s}"] : [],
  )
}

# ---- Bucket: private, versioned, HTTPS only, read only by CloudFront ----

resource "aws_s3_bucket" "site" {
  bucket        = local.bucket_name
  force_destroy = var.force_destroy
  tags          = var.tags
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket                  = aws_s3_bucket.site.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "site" {
  bucket = aws_s3_bucket.site.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "site" {
  bucket = aws_s3_bucket.site.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "site" {
  bucket = aws_s3_bucket.site.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "site" {
  bucket = aws_s3_bucket.site.id

  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "CloudFrontRead"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.site.arn}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.site.arn]
    }
  }

  # A role that rewrites some of the pages itself, e.g. a shop's publisher. It
  # can be in another account, and needs the same permissions in its own policy.
  dynamic "statement" {
    for_each = length(var.publisher_role_arns) > 0 ? [1] : []
    content {
      sid       = "PublisherWrite"
      actions   = ["s3:PutObject", "s3:DeleteObject"]
      resources = [for p in var.publisher_paths : "${aws_s3_bucket.site.arn}/${p}"]

      principals {
        type        = "AWS"
        identifiers = var.publisher_role_arns
      }
    }
  }

  dynamic "statement" {
    for_each = length(var.publisher_role_arns) > 0 ? [1] : []
    content {
      sid       = "PublisherList"
      actions   = ["s3:ListBucket"]
      resources = [aws_s3_bucket.site.arn]

      principals {
        type        = "AWS"
        identifiers = var.publisher_role_arns
      }
    }
  }

  statement {
    sid       = "HttpsOnly"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.site.arn, "${aws_s3_bucket.site.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "site" {
  bucket     = aws_s3_bucket.site.id
  policy     = data.aws_iam_policy_document.bucket.json
  depends_on = [aws_s3_bucket_public_access_block.site]
}

# ---- Certificate (us-east-1, DNS validated) ----

resource "aws_acm_certificate" "site" {
  count = local.request_cert ? 1 : 0

  domain_name               = var.domain_names[0]
  subject_alternative_names = slice(var.domain_names, 1, length(var.domain_names))
  validation_method         = "DNS"
  tags                      = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate_validation" "site" {
  count = local.request_cert && var.wait_for_certificate ? 1 : 0

  certificate_arn         = aws_acm_certificate.site[0].arn
  validation_record_fqdns = [for o in aws_acm_certificate.site[0].domain_validation_options : o.resource_record_name]
}

# ---- CloudFront ----

resource "aws_cloudfront_origin_access_control" "site" {
  name                              = "${var.name}-site"
  description                       = "CloudFront reads ${local.bucket_name}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_function" "viewer_request" {
  count = local.has_function ? 1 : 0

  name    = "${var.name}-viewer-request"
  runtime = "cloudfront-js-2.0"
  comment = "${var.name} viewer request"
  publish = true
  code    = var.viewer_request_function_code
}

# Kept but not used with free_plan_waf, so turning that on or off never has to
# delete a policy CloudFront still counts as in use.
resource "aws_cloudfront_response_headers_policy" "site" {
  name = "${var.name}-security-headers"

  security_headers_config {
    dynamic "content_security_policy" {
      for_each = var.content_security_policy == "" ? [] : [1]
      content {
        content_security_policy = var.content_security_policy
        override                = true
      }
    }
    strict_transport_security {
      access_control_max_age_sec = 63072000
      include_subdomains         = true
      preload                    = false
      override                   = true
    }
    content_type_options {
      override = true
    }
    frame_options {
      frame_option = "DENY"
      override     = true
    }
    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = true
    }
  }

  custom_headers_config {
    items {
      header   = "Permissions-Policy"
      value    = local.permissions_policy
      override = true
    }

    dynamic "items" {
      for_each = var.noindex ? [1] : []
      content {
        header   = "X-Robots-Tag"
        value    = "noindex, nofollow"
        override = true
      }
    }
  }
}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_cloudfront_distribution" "site" {
  enabled             = true
  is_ipv6_enabled     = true
  http_version        = "http2and3"
  comment             = var.comment != "" ? var.comment : "${var.name} site"
  default_root_object = "index.html"
  # The Free plan needs every edge location. Its price does not depend on them.
  price_class = var.free_plan_waf ? "PriceClass_All" : var.price_class
  web_acl_id  = one(aws_wafv2_web_acl.edge[*].arn)
  aliases     = local.use_domain ? var.domain_names : []
  tags        = var.tags

  origin {
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_id                = "site-bucket"
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }

  default_cache_behavior {
    target_origin_id           = "site-bucket"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized.id
    response_headers_policy_id = var.free_plan_waf ? data.aws_cloudfront_response_headers_policy.managed_security[0].id : aws_cloudfront_response_headers_policy.site.id

    dynamic "function_association" {
      for_each = local.has_function ? [1] : []
      content {
        event_type   = "viewer-request"
        function_arn = aws_cloudfront_function.viewer_request[0].arn
      }
    }

    dynamic "function_association" {
      for_each = var.free_plan_waf ? [1] : []
      content {
        event_type   = "viewer-response"
        function_arn = aws_cloudfront_function.response_headers[0].arn
      }
    }
  }

  # Optional: a Lambda function URL served under the site's own address, so the
  # web ACL sees every request to it.
  dynamic "origin" {
    for_each = local.has_api ? [1] : []
    content {
      domain_name              = trimsuffix(trimprefix(var.api_origin_url, "https://"), "/")
      origin_id                = "api"
      origin_access_control_id = aws_cloudfront_origin_access_control.api[0].id

      custom_origin_config {
        http_port              = 80
        https_port             = 443
        origin_protocol_policy = "https-only"
        origin_ssl_protocols   = ["TLSv1.2"]
      }
    }
  }

  # No response headers function or policy here: the site's CSP would replace
  # the one the function sends with its own pages.
  dynamic "ordered_cache_behavior" {
    for_each = local.has_api ? [1] : []
    content {
      path_pattern             = "${var.api_path}*"
      target_origin_id         = "api"
      viewer_protocol_policy   = "https-only"
      allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods           = ["GET", "HEAD"]
      compress                 = true
      cache_policy_id          = data.aws_cloudfront_cache_policy.disabled[0].id
      origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_but_host[0].id

      function_association {
        event_type   = "viewer-request"
        function_arn = aws_cloudfront_function.api[0].arn
      }
    }
  }

  # The bucket is private, so S3 answers a missing file with 403.
  dynamic "custom_error_response" {
    for_each = [403, 404]
    content {
      error_code            = custom_error_response.value
      response_code         = 404
      response_page_path    = var.not_found_page
      error_caching_min_ttl = 60
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = local.has_domain ? null : true
    acm_certificate_arn            = local.has_domain ? local.certificate_arn : null
    ssl_support_method             = local.has_domain ? "sni-only" : null
    minimum_protocol_version       = local.has_domain ? "TLSv1.2_2021" : null
  }
}

# ---- Optional: an API route to a Lambda function URL ----

data "aws_cloudfront_cache_policy" "disabled" {
  count = local.has_api ? 1 : 0
  name  = "Managed-CachingDisabled"
}

# The function URL needs its own Host header for the signature to match.
data "aws_cloudfront_origin_request_policy" "all_but_host" {
  count = local.has_api ? 1 : 0
  name  = "Managed-AllViewerExceptHostHeader"
}

resource "aws_cloudfront_origin_access_control" "api" {
  count = local.has_api ? 1 : 0

  name                              = "${var.name}-api"
  description                       = "CloudFront signs requests to the ${var.name} API function"
  origin_access_control_origin_type = "lambda"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"

  lifecycle {
    create_before_destroy = true
  }
}

# The function sees CloudFront's address and its own host name. These two
# headers carry the visitor's, and replace anything the visitor sent.
resource "aws_cloudfront_function" "api" {
  count = local.has_api ? 1 : 0

  name    = "${var.name}-api-request"
  runtime = "cloudfront-js-2.0"
  comment = "${var.name} API visitor headers"
  publish = true
  code    = <<-JS
    function handler(event) {
      var request = event.request;
      request.headers['x-site-viewer-ip'] = { value: event.viewer.ip };
      request.headers['x-site-host'] = { value: request.headers.host.value };
      return request;
    }
  JS

  lifecycle {
    create_before_destroy = true
  }
}

# ---- GitHub Actions deploy role ----

data "aws_iam_policy_document" "github_trust" {
  count = local.has_deploy_role ? 1 : 0

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.github_oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.github_subjects
    }
  }
}

resource "aws_iam_role" "deploy" {
  count = local.has_deploy_role ? 1 : 0

  name                 = "${var.name}-site-deploy"
  assume_role_policy   = data.aws_iam_policy_document.github_trust[0].json
  permissions_boundary = var.permissions_boundary_arn
  max_session_duration = 3600
  tags                 = var.tags

  lifecycle {
    precondition {
      condition     = var.github_oidc_provider_arn != ""
      error_message = "github_oidc_provider_arn is required when github_repo is set."
    }
  }
}

data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "ListSite"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.site.arn]
  }

  statement {
    sid       = "WriteSite"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.site.arn}/*"]
  }

  statement {
    sid       = "ClearCache"
    actions   = ["cloudfront:CreateInvalidation"]
    resources = [aws_cloudfront_distribution.site.arn]
  }
}

resource "aws_iam_role_policy" "deploy" {
  count = local.has_deploy_role ? 1 : 0

  name   = "deploy-site"
  role   = aws_iam_role.deploy[0].id
  policy = data.aws_iam_policy_document.deploy.json
}
