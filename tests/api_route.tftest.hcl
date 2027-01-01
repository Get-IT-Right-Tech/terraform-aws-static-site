# Run: terraform init && terraform test   (mocked, needs no AWS account)
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}

variables {
  name = "example"
}

run "off_by_default" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_distribution.site.ordered_cache_behavior) == 0 && length(aws_cloudfront_distribution.site.origin) == 1
    error_message = "The API route must be opt-in."
  }
  assert {
    condition     = length(aws_cloudfront_function.api) == 0 && length(aws_cloudfront_origin_access_control.api) == 0
    error_message = "Nothing for the API should exist without api_path."
  }
  assert {
    condition     = length(data.aws_iam_policy_document.bucket.statement) == 2
    error_message = "Only CloudFront may use the bucket by default."
  }
}

run "signed_route_without_the_sites_headers" {
  command = plan
  variables {
    free_plan_waf  = true
    api_path       = "/api/shop"
    api_origin_url = "https://abc123.lambda-url.us-east-1.on.aws/"
  }

  assert {
    condition     = one([for o in aws_cloudfront_distribution.site.origin : o.domain_name if o.origin_id == "api"]) == "abc123.lambda-url.us-east-1.on.aws"
    error_message = "The origin must be the function's host name alone."
  }
  assert {
    condition     = aws_cloudfront_origin_access_control.api[0].origin_access_control_origin_type == "lambda" && aws_cloudfront_origin_access_control.api[0].signing_behavior == "always"
    error_message = "Requests to the function must always be signed."
  }
  assert {
    condition     = aws_cloudfront_distribution.site.ordered_cache_behavior[0].path_pattern == "/api/shop*" && length(aws_cloudfront_distribution.site.ordered_cache_behavior[0].function_association) == 1
    error_message = "The route runs only the visitor header function."
  }
  assert {
    condition     = length(aws_wafv2_web_acl.edge[0].rule) == 5
    error_message = "Expected 5 rules, the most the Free plan allows."
  }
}

run "url_must_be_a_function_url" {
  command = plan
  variables {
    api_path       = "/api/shop"
    api_origin_url = "https://example.com/"
  }
  expect_failures = [var.api_origin_url]
}

run "publisher_writes_only_its_paths" {
  command = plan
  variables {
    publisher_role_arns = ["arn:aws:iam::123456789012:role/example-publish"]
    publisher_paths     = ["*.html", "data/*"]
  }

  assert {
    condition     = length(data.aws_iam_policy_document.bucket.statement) == 4
    error_message = "Expected the two publisher statements (write, list)."
  }
}

run "publisher_needs_paths" {
  command = plan
  variables {
    publisher_role_arns = ["arn:aws:iam::123456789012:role/example-publish"]
  }
  expect_failures = [var.publisher_paths]
}
