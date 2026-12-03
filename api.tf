# ---------------------------------------------------------------------------
# API in front of the function.
#
# Two shapes, because of a hard AWS constraint: a WAFv2 web ACL can be
# associated with an API Gateway v1 REST API stage, but not with an API Gateway
# v2 HTTP API. So `type = "http"` is the default for a plain API, and `waf` is
# only accepted together with `type = "rest"` (enforced in variables.tf).
# ---------------------------------------------------------------------------

locals {
  access_log_format = jsonencode({
    requestId        = "$context.requestId"
    ip               = "$context.identity.sourceIp"
    requestTime      = "$context.requestTime"
    httpMethod       = "$context.httpMethod"
    routeKey         = "$context.routeKey"
    path             = "$context.path"
    status           = "$context.status"
    protocol         = "$context.protocol"
    responseLength   = "$context.responseLength"
    integrationError = "$context.integration.error"
  })
}

resource "aws_cloudwatch_log_group" "api" {
  count = local.api_enabled ? 1 : 0

  name              = local.api_log_group_name
  retention_in_days = var.log_retention_days
  kms_key_id        = local.kms_key_arn

  tags = local.tags
}

# ---------------------------------------------------------------------------
# HTTP API (API Gateway v2)
# ---------------------------------------------------------------------------

resource "aws_apigatewayv2_api" "this" {
  count = local.api_is_http ? 1 : 0

  name          = var.name
  description   = "HTTP API for the ${var.name} Lambda function"
  protocol_type = "HTTP"

  tags = local.tags
}

resource "aws_apigatewayv2_integration" "this" {
  count = local.api_is_http ? 1 : 0

  api_id                 = aws_apigatewayv2_api.this[0].id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.this.invoke_arn
  payload_format_version = "2.0"
  timeout_milliseconds   = min(var.timeout * 1000, 30000)
}

resource "aws_apigatewayv2_route" "default" {
  # checkov:skip=CKV_AWS_309: authorization is NONE by design; see the note on aws_api_gateway_method.proxy.
  count = local.api_is_http ? 1 : 0

  api_id    = aws_apigatewayv2_api.this[0].id
  route_key = "$default"
  target    = "integrations/${aws_apigatewayv2_integration.this[0].id}"
}

resource "aws_apigatewayv2_stage" "this" {
  count = local.api_is_http ? 1 : 0

  api_id      = aws_apigatewayv2_api.this[0].id
  name        = local.api_stage
  auto_deploy = true

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api[0].arn
    format          = local.access_log_format
  }

  dynamic "default_route_settings" {
    for_each = var.api.throttle != null ? [var.api.throttle] : []
    content {
      throttling_burst_limit   = default_route_settings.value.burst_limit
      throttling_rate_limit    = default_route_settings.value.rate_limit
      detailed_metrics_enabled = true
    }
  }

  tags = local.tags
}

resource "aws_apigatewayv2_domain_name" "this" {
  count = local.api_is_http && local.custom_domain ? 1 : 0

  domain_name = var.api.domain

  domain_name_configuration {
    certificate_arn = var.api.certificate_arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }

  tags = local.tags
}

resource "aws_apigatewayv2_api_mapping" "this" {
  count = local.api_is_http && local.custom_domain ? 1 : 0

  api_id      = aws_apigatewayv2_api.this[0].id
  domain_name = aws_apigatewayv2_domain_name.this[0].id
  stage       = aws_apigatewayv2_stage.this[0].id
}

# ---------------------------------------------------------------------------
# REST API (API Gateway v1), the shape a web ACL can be attached to
# ---------------------------------------------------------------------------

resource "aws_api_gateway_rest_api" "this" {
  count = local.api_is_rest ? 1 : 0

  name        = var.name
  description = "REST API for the ${var.name} Lambda function"

  endpoint_configuration {
    types = ["REGIONAL"]
  }

  tags = local.tags

  # Replace the API before the old one goes away, so that a change which forces
  # replacement does not take the endpoint down.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_resource" "proxy" {
  count = local.api_is_rest ? 1 : 0

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_rest_api.this[0].root_resource_id
  path_part   = "{proxy+}"
}

# Authorisation is NONE on purpose: the whole request, headers included, is
# handed to the Rust function, which is where authentication belongs for this
# module. Put an authoriser in front of it with api.waf and your own rules, or
# fork this file if you want an API Gateway authoriser.
resource "aws_api_gateway_method" "proxy" {
  # checkov:skip=CKV_AWS_59: authorization is NONE by design. This module puts the whole request in front of the Rust handler, which is where authentication happens. The module does not create an API Gateway authoriser; see "What it does not do" in the README.
  count = local.api_is_rest ? 1 : 0

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  resource_id   = aws_api_gateway_resource.proxy[0].id
  http_method   = "ANY"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "proxy" {
  count = local.api_is_rest ? 1 : 0

  rest_api_id             = aws_api_gateway_rest_api.this[0].id
  resource_id             = aws_api_gateway_resource.proxy[0].id
  http_method             = aws_api_gateway_method.proxy[0].http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.this.invoke_arn
  timeout_milliseconds    = min(var.timeout * 1000, 29000)
}

resource "aws_api_gateway_method" "root" {
  # checkov:skip=CKV_AWS_59: see the note on aws_api_gateway_method.proxy.
  count = local.api_is_rest ? 1 : 0

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  resource_id   = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method   = "ANY"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "root" {
  count = local.api_is_rest ? 1 : 0

  rest_api_id             = aws_api_gateway_rest_api.this[0].id
  resource_id             = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method             = aws_api_gateway_method.root[0].http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.this.invoke_arn
  timeout_milliseconds    = min(var.timeout * 1000, 29000)
}

resource "aws_api_gateway_deployment" "this" {
  count = local.api_is_rest ? 1 : 0

  rest_api_id = aws_api_gateway_rest_api.this[0].id

  triggers = {
    redeployment = sha1(jsonencode([
      aws_api_gateway_resource.proxy[0].id,
      aws_api_gateway_method.proxy[0].id,
      aws_api_gateway_integration.proxy[0].id,
      aws_api_gateway_method.root[0].id,
      aws_api_gateway_integration.root[0].id,
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_stage" "this" {
  # checkov:skip=CKV_AWS_73: X-Ray tracing on the stage follows var.tracing_enabled and is off by default.
  # checkov:skip=CKV_AWS_120: response caching changes the semantics of a Lambda-backed API and is billed by the hour. Left to the caller.
  count = local.api_is_rest ? 1 : 0

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  deployment_id = aws_api_gateway_deployment.this[0].id
  stage_name    = local.api_stage

  xray_tracing_enabled = var.tracing_enabled

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api[0].arn
    format          = local.access_log_format
  }

  tags = local.tags
}

resource "aws_api_gateway_method_settings" "this" {
  # checkov:skip=CKV_AWS_225: see the caching note on aws_api_gateway_stage above.
  count = local.api_is_rest ? 1 : 0

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  stage_name  = aws_api_gateway_stage.this[0].stage_name
  method_path = "*/*"

  settings {
    metrics_enabled        = true
    logging_level          = "ERROR"
    data_trace_enabled     = false
    throttling_burst_limit = try(var.api.throttle.burst_limit, -1)
    throttling_rate_limit  = try(var.api.throttle.rate_limit, -1)
  }
}

resource "aws_api_gateway_domain_name" "this" {
  count = local.api_is_rest && local.custom_domain ? 1 : 0

  domain_name              = var.api.domain
  regional_certificate_arn = var.api.certificate_arn
  security_policy          = "TLS_1_2"

  endpoint_configuration {
    types = ["REGIONAL"]
  }

  tags = local.tags
}

resource "aws_api_gateway_base_path_mapping" "this" {
  count = local.api_is_rest && local.custom_domain ? 1 : 0

  api_id      = aws_api_gateway_rest_api.this[0].id
  stage_name  = aws_api_gateway_stage.this[0].stage_name
  domain_name = aws_api_gateway_domain_name.this[0].domain_name
}

# ---------------------------------------------------------------------------
# Invoke permission, scoped to this API only
# ---------------------------------------------------------------------------

resource "aws_lambda_permission" "api" {
  count = local.api_enabled ? 1 : 0

  statement_id  = "AllowInvokeFromApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn = local.api_is_http ? (
    "${aws_apigatewayv2_api.this[0].execution_arn}/*/*"
  ) : "${aws_api_gateway_rest_api.this[0].execution_arn}/*/*"
}
