# ---- Optional: web application firewall for CloudFront's flat-rate Free plan ----
#
# The Free plan needs a web ACL used by this distribution alone, and allows at
# most 5 rules, so keep this list to 5 or fewer.

resource "aws_wafv2_web_acl" "edge" {
  count = var.free_plan_waf ? 1 : 0

  name        = "${var.name}-edge"
  description = "Rate limit and AWS managed rules for the ${var.name} site"
  scope       = "CLOUDFRONT"
  tags        = var.tags

  default_action {
    allow {}
  }

  rule {
    name     = "rate-limit-per-ip"
    priority = 0

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit                 = var.waf_rate_limit
        evaluation_window_sec = 300
        aggregate_key_type    = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.name}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  dynamic "rule" {
    for_each = {
      ip-reputation    = { priority = 1, group = "AWSManagedRulesAmazonIpReputationList" }
      common           = { priority = 2, group = "AWSManagedRulesCommonRuleSet" }
      known-bad-inputs = { priority = 3, group = "AWSManagedRulesKnownBadInputsRuleSet" }
    }

    content {
      name     = "aws-${rule.key}"
      priority = rule.value.priority

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.value.group
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.name}-${rule.key}"
        sampled_requests_enabled   = true
      }
    }
  }

  # The fifth and last rule the Free plan allows.
  dynamic "rule" {
    for_each = local.has_api ? [1] : []
    content {
      name     = "rate-limit-api"
      priority = 4

      action {
        block {}
      }

      statement {
        rate_based_statement {
          limit                 = var.api_waf_rate_limit
          evaluation_window_sec = 300
          aggregate_key_type    = "IP"

          scope_down_statement {
            byte_match_statement {
              positional_constraint = "STARTS_WITH"
              search_string         = var.api_path

              field_to_match {
                uri_path {}
              }

              text_transformation {
                priority = 0
                type     = "NORMALIZE_PATH"
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.name}-rate-limit-api"
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.name}-edge"
    sampled_requests_enabled   = true
  }

  # Makes Terraform take this off the distribution before deleting it. AWS
  # refuses to delete it while it is in use.
  lifecycle {
    create_before_destroy = true
  }
}

# The Free plan allows only AWS managed response headers policies. This one
# sends HSTS (1 year), nosniff, X-Frame-Options SAMEORIGIN and a referrer
# policy; the function below adds the headers it lacks.
data "aws_cloudfront_response_headers_policy" "managed_security" {
  count = var.free_plan_waf ? 1 : 0
  name  = "Managed-SecurityHeadersPolicy"
}

locals {
  # Header names must be lowercase in a CloudFront Function.
  function_headers = merge(
    { "permissions-policy" = { value = local.permissions_policy } },
    var.content_security_policy == "" ? {} : { "content-security-policy" = { value = var.content_security_policy } },
    var.noindex ? { "x-robots-tag" = { value = "noindex, nofollow" } } : {},
  )
}

# CloudFront skips viewer-response functions on 4xx and 5xx responses, so the
# not-found page is sent without these headers.
resource "aws_cloudfront_function" "response_headers" {
  count = var.free_plan_waf ? 1 : 0

  name    = "${var.name}-response-headers"
  runtime = "cloudfront-js-2.0"
  comment = "${var.name} security headers"
  publish = true
  code    = <<-JS
    var HEADERS = ${jsonencode(local.function_headers)};

    function handler(event) {
      var response = event.response;
      Object.keys(HEADERS).forEach(function (name) {
        response.headers[name] = HEADERS[name];
      });
      return response;
    }
  JS

  # As above: detach first, then delete.
  lifecycle {
    create_before_destroy = true
  }
}
