variable "name" {
  description = "Short name used in every resource name, e.g. acme. Lowercase letters, numbers and hyphens."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.name))
    error_message = "Use 3-31 lowercase letters, numbers or hyphens, starting with a letter."
  }
}

variable "comment" {
  description = "CloudFront distribution comment."
  type        = string
  default     = ""
}

# ---- Domain ----

variable "domain_names" {
  description = "Custom domain names. The first is the primary. Empty = the *.cloudfront.net address only."
  type        = list(string)
  default     = []
}

variable "attach_domain_names" {
  description = "Put domain_names on the distribution. Set false to build the site and certificate first, e.g. while moving a domain from another distribution."
  type        = bool
  default     = true
}

variable "acm_certificate_arn" {
  description = "Existing us-east-1 certificate for domain_names. Leave empty to have the module request one (validate it with certificate_validation_records)."
  type        = string
  default     = ""
}

variable "wait_for_certificate" {
  description = "Wait for the requested certificate to be issued. Needs the validation records in DNS."
  type        = bool
  default     = true
}

# ---- Behaviour ----

variable "content_security_policy" {
  description = "Content-Security-Policy header. The default allows only the site's own files. Empty = send no CSP."
  type        = string
  default     = "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'self'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'; object-src 'none'"
}

variable "viewer_request_function_code" {
  description = "Optional CloudFront Function (cloudfront-js-2.0) run on every viewer request, e.g. redirects."
  type        = string
  default     = ""
}

variable "noindex" {
  description = "Send X-Robots-Tag: noindex, nofollow on every response. Use for staging and POCs."
  type        = bool
  default     = false
}

variable "not_found_page" {
  description = "Page served for missing files."
  type        = string
  default     = "/404.html"
}

variable "price_class" {
  description = "CloudFront price class. PriceClass_100 = North America and Europe (includes Miami, closest to the Caribbean)."
  type        = string
  default     = "PriceClass_100"
}

variable "free_plan_waf" {
  description = "Put a web ACL in front of the site and meet the other requirements of CloudFront's flat-rate Free plan. Subscribe the distribution in the CloudFront console afterwards: until then the web ACL is billed at pay-as-you-go rates. Overrides price_class."
  type        = bool
  default     = false
}

variable "waf_rate_limit" {
  description = "With free_plan_waf: requests allowed per IP address in 5 minutes. Many phones can share one mobile network address, so leave room."
  type        = number
  default     = 2000

  validation {
    condition     = var.waf_rate_limit >= 10
    error_message = "AWS WAF needs a limit of at least 10."
  }
}

# ---- API route ----

variable "api_path" {
  description = "Serve a Lambda function URL under this path of the site, e.g. /api/form. Covers the path and everything under it. Empty = no API route. The function must use AWS_IAM auth and allow this distribution (distribution_arn)."
  type        = string
  default     = ""

  validation {
    condition     = var.api_path == "" || can(regex("^(/[a-z0-9-]+)+$", var.api_path))
    error_message = "api_path must start with / and have no trailing slash, e.g. /api/form."
  }
}

variable "api_origin_url" {
  description = "The Lambda function URL behind api_path, e.g. https://abc123.lambda-url.us-east-1.on.aws/."
  type        = string
  default     = ""

  validation {
    condition     = var.api_path == "" || can(regex("^https://[a-z0-9]+\\.lambda-url\\.[a-z0-9-]+\\.on\\.aws/?$", var.api_origin_url))
    error_message = "api_origin_url must be a Lambda function URL when api_path is set."
  }
}

variable "api_waf_rate_limit" {
  description = "With free_plan_waf and api_path: requests to the API allowed per IP address in 5 minutes."
  type        = number
  default     = 100

  validation {
    condition     = var.api_waf_rate_limit >= 10
    error_message = "AWS WAF needs a limit of at least 10."
  }
}

# ---- Publisher ----

variable "publisher_role_arns" {
  description = "IAM roles, in this or another account, that may write to publisher_paths in the bucket, e.g. a function that rewrites pages when stock changes. The roles must already exist."
  type        = list(string)
  default     = []
}

variable "publisher_paths" {
  description = "What publisher_role_arns may write and delete, as S3 key patterns, e.g. [\"*.html\", \"data/*\"]."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.publisher_role_arns) == 0 || length(var.publisher_paths) > 0
    error_message = "Say what the publisher may write in publisher_paths."
  }
}

variable "noncurrent_version_days" {
  description = "Days to keep replaced file versions, for rollbacks."
  type        = number
  default     = 30
}

variable "force_destroy" {
  description = "Let terraform destroy delete a bucket that still has files. Use for staging and POCs."
  type        = bool
  default     = false
}

# ---- GitHub Actions deploy role ----

variable "github_repo" {
  description = "owner/repo allowed to deploy with OIDC. Empty = no deploy role."
  type        = string
  default     = ""
}

variable "github_owner_id" {
  description = "Numeric owner ID. With github_repo_id, also accepts GitHub's immutable OIDC subject."
  type        = number
  default     = null
}

variable "github_repo_id" {
  description = "Numeric repository ID."
  type        = number
  default     = null
}

variable "github_subject_suffixes" {
  description = "What may deploy, after repo:OWNER/REPO: in the OIDC subject. E.g. [\"ref:refs/heads/main\"], or [\"pull_request\", \"ref:refs/heads/*\"] for staging."
  type        = list(string)
  default     = ["ref:refs/heads/main"]
}

variable "github_oidc_provider_arn" {
  description = "ARN of the account's GitHub OIDC provider. Required with github_repo."
  type        = string
  default     = ""
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary for the deploy role, if the account requires one."
  type        = string
  default     = null
}

variable "tags" {
  description = "Extra tags for every resource (on top of provider default_tags)."
  type        = map(string)
  default     = {}
}
