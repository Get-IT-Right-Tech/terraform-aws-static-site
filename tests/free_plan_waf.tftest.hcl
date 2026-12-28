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
    condition     = length(aws_wafv2_web_acl.edge) == 0 && length(aws_cloudfront_function.response_headers) == 0
    error_message = "The web ACL must be opt-in."
  }
  assert {
    condition     = aws_cloudfront_distribution.site.price_class == "PriceClass_100"
    error_message = "The default price class changed."
  }
}

run "meets_free_plan_rules" {
  command = plan
  variables {
    free_plan_waf = true
    noindex       = true
  }

  assert {
    condition     = length(aws_wafv2_web_acl.edge[0].rule) == 4
    error_message = "Expected 4 rules (the Free plan allows 5)."
  }
  assert {
    condition     = aws_cloudfront_distribution.site.price_class == "PriceClass_All"
    error_message = "The Free plan needs PriceClass_All."
  }
  assert {
    condition     = alltrue([for h in ["content-security-policy", "permissions-policy", "x-robots-tag"] : strcontains(aws_cloudfront_function.response_headers[0].code, h)])
    error_message = "The function must send every header the managed policy lacks."
  }
}

run "empty_csp_sends_none" {
  command = plan
  variables {
    free_plan_waf           = true
    content_security_policy = ""
  }

  assert {
    condition     = !strcontains(aws_cloudfront_function.response_headers[0].code, "content-security-policy") && !strcontains(aws_cloudfront_function.response_headers[0].code, "x-robots-tag")
    error_message = "Only the headers asked for should be sent."
  }
}
