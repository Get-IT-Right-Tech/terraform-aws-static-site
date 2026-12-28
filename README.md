# terraform-aws-static-site

Terraform module for a static website on AWS. It builds a private S3 bucket, CloudFront with Origin Access Control, security headers, an optional ACM certificate, and an optional GitHub Actions deploy role that uses OIDC.

Maintained by [Get IT Right Tech](https://getitright.tech).

## Usage

```hcl
module "site" {
  source = "git::https://github.com/Get-IT-Right-Tech/terraform-aws-static-site.git?ref=v1.2.0"

  name         = "example"
  domain_names = ["example.com", "www.example.com"]

  github_repo              = "my-org/example-website"
  github_oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
}
```

Use a provider in `us-east-1`. CloudFront only reads certificates from that Region.

## What it creates

| Resource | Notes |
|---|---|
| S3 bucket | Private, versioned, encrypted, HTTPS only. Old versions expire after `noncurrent_version_days`. |
| CloudFront distribution | OAC origin, HTTP/2 and 3, `redirect-to-https`, missing files served as `not_found_page` with a 404 status |
| Response headers policy | CSP, HSTS, nosniff, frame DENY, referrer and permissions policies. `noindex = true` adds `X-Robots-Tag`. |
| CloudFront Function | Only if `viewer_request_function_code` is set |
| WAF web ACL and headers function | Only if `free_plan_waf = true` |
| ACM certificate | Only if `domain_names` is set without `acm_certificate_arn`. Create the records from `certificate_validation_records` in your DNS. |
| IAM deploy role | Only if `github_repo` is set. Can sync the bucket and invalidate the cache, nothing else. |

## Common settings

| Variable | Use |
|---|---|
| `noindex`, `force_destroy` | Staging and proof-of-concept sites |
| `content_security_policy = ""` | Send no CSP, e.g. for pages with inline scripts that haven't been tightened yet |
| `attach_domain_names = false` | Build the site and certificate before moving a domain over from another distribution |
| `github_subject_suffixes` | What can deploy. The default is `["ref:refs/heads/main"]`. For staging, use `["pull_request", "ref:refs/heads/*"]`. |
| `github_owner_id`, `github_repo_id` | Also accept GitHub's immutable OIDC subject (`repo:owner@id/repo@id:...`) |
| `permissions_boundary_arn` | Accounts that require a boundary on new roles |

## Web application firewall on the CloudFront Free plan

`free_plan_waf = true` adds a web ACL with a rate limit per IP address (`waf_rate_limit`) and three AWS managed rule groups: IP reputation, common rules and known bad inputs. It also sets the distribution up for CloudFront's [flat-rate Free plan](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/flat-rate-pricing-plan.html), which covers the web ACL and has no overage charges.

1. Apply with `free_plan_waf = true`.
2. Subscribe the distribution to the Free plan in the CloudFront console. Until you do, the web ACL is billed at pay-as-you-go rates.

Before you turn it on:

- An account can have 3 Free plans.
- The Free plan doesn't allow custom response headers policies. AWS's managed one is used instead, so HSTS is 1 year without subdomains and `X-Frame-Options` is `SAMEORIGIN`. A CloudFront Function sends the CSP, permissions policy and `noindex` header.
- CloudFront doesn't run that function on error responses, so the not-found page has no CSP.
- Blocked requests get the not-found page with a 404 status.
- To turn it off, cancel the plan in the console first.

All inputs are in [variables.tf](variables.tf) and outputs in [outputs.tf](outputs.tf).

## Deploying content

```bash
aws s3 sync site/ "s3://$(terraform output -raw bucket)" --delete
aws cloudfront create-invalidation --distribution-id "$(terraform output -raw distribution_id)" --paths "/*"
```

## License

MIT
