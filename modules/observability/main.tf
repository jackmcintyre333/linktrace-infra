data "aws_caller_identity" "current" {}

locals {
  containers_log_group = "${var.log_group_prefix}/containers"
  host_log_group       = "${var.log_group_prefix}/host"
  ns                   = "LinkTrace"
}

resource "aws_cloudwatch_log_group" "containers" {
  name              = local.containers_log_group
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "host" {
  name              = local.host_log_group
  retention_in_days = var.log_retention_days
}

############################################################################
# Metric filters (each is one custom metric; the free tier is 10)
############################################################################
# The health-check CronJob prints {"type":"health_check","ok":true|false,...};
# Fluent Bit's Merge_Log lifts those keys to the top of the event. Only lines
# from the CronJob's own pods count: any container's JSON output is merged
# the same way, and a user who got a line into the api log could otherwise
# raise the alarm.
resource "aws_cloudwatch_log_metric_filter" "health_check_failures" {
  name           = "health-check-failures"
  log_group_name = aws_cloudwatch_log_group.containers.name
  pattern        = "{ $.type = \"health_check\" && $.ok IS FALSE && $.kubernetes.namespace_name = \"linktrace\" && $.kubernetes.pod_name = \"health-check-*\" }"

  metric_transformation {
    name          = "HealthCheckFailures"
    namespace     = local.ns
    value         = "1"
    default_value = "0"
    unit          = "Count"
  }
}

# Best effort, VERIFY AFTER THE FIRST DEPLOY: uvicorn access lines are plain
# text, so they stay in the "log" field ('... "GET /x HTTP/1.1" 500 ...').
# CloudWatch regex terms reject quotes and spaces: \S stands in for the
# closing quote, \s for the space, "." for the slash.
resource "aws_cloudwatch_log_metric_filter" "api_5xx" {
  name           = "api-5xx"
  log_group_name = aws_cloudwatch_log_group.containers.name
  pattern        = "{ $.log = %HTTP.1\\.[01]\\S\\s5[0-9][0-9]% }"

  metric_transformation {
    name          = "Api5xx"
    namespace     = local.ns
    value         = "1"
    default_value = "0"
    unit          = "Count"
  }
}

############################################################################
# Alerts: SNS email
############################################################################
resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

data "aws_iam_policy_document" "alerts" {
  statement {
    sid       = "OwnerAccount"
    effect    = "Allow"
    actions   = ["sns:Publish", "sns:Subscribe", "sns:GetTopicAttributes", "sns:SetTopicAttributes"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid       = "AlarmsAndEvents"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com", "events.amazonaws.com", "budgets.amazonaws.com", "costalerts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts.json
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

############################################################################
# Alarms. Missing data = OK except for the status check: the node runs 24/7,
# so no status data for 10 minutes means there is no node at all. The others
# stay quiet through the few-minute gap of a node replacement.
############################################################################
resource "aws_cloudwatch_metric_alarm" "status_check" {
  alarm_name          = "${var.name}-node-status-check"
  alarm_description   = "EC2 status check failing on the LinkTrace node."
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  dimensions          = { AutoScalingGroupName = var.asg_name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "memory" {
  alarm_name          = "${var.name}-node-memory"
  alarm_description   = "Node memory above 90% for 15 minutes. Consider a bigger instance or trimming pods."
  namespace           = local.ns
  metric_name         = "mem_used_percent"
  dimensions          = { AutoScalingGroupName = var.asg_name }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = 90
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# Dimension set must match the CloudWatch agent config in
# ansible/roles/cloudwatch_agent (drop_device: true -> path + fstype + ASG).
resource "aws_cloudwatch_metric_alarm" "data_disk" {
  alarm_name          = "${var.name}-data-disk"
  alarm_description   = "/data (Postgres) is above 80% full."
  namespace           = local.ns
  metric_name         = "disk_used_percent"
  dimensions          = { AutoScalingGroupName = var.asg_name, path = "/data", fstype = "xfs" }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "health_check" {
  alarm_name          = "${var.name}-health-check"
  alarm_description   = "The in-cluster health check failed at least twice in 10 minutes (api /health)."
  namespace           = local.ns
  metric_name         = aws_cloudwatch_log_metric_filter.health_check_failures.metric_transformation[0].name
  statistic           = "Sum"
  period              = 600
  evaluation_periods  = 1
  threshold           = 2
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "api_5xx" {
  alarm_name          = "${var.name}-api-5xx"
  alarm_description   = "5 or more api 5xx responses in 5 minutes."
  namespace           = local.ns
  metric_name         = aws_cloudwatch_log_metric_filter.api_5xx.metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

############################################################################
# ASG events: failed launches, and replacements because the node was
# unhealthy. Scheduled scale-ins are not reported.
############################################################################
resource "aws_cloudwatch_event_rule" "launch_failed" {
  name        = "${var.name}-node-launch-failed"
  description = "The LinkTrace ASG could not launch a node."
  event_pattern = jsonencode({
    source        = ["aws.autoscaling"]
    "detail-type" = ["EC2 Instance Launch Unsuccessful"]
    detail        = { AutoScalingGroupName = [var.asg_name] }
  })
}

resource "aws_cloudwatch_event_target" "launch_failed" {
  rule = aws_cloudwatch_event_rule.launch_failed.name
  arn  = aws_sns_topic.alerts.arn
}

resource "aws_cloudwatch_event_rule" "replaced_unhealthy" {
  name        = "${var.name}-node-replaced"
  description = "The LinkTrace node was terminated because it was unhealthy."
  event_pattern = jsonencode({
    source        = ["aws.autoscaling"]
    "detail-type" = ["EC2 Instance Terminate Successful"]
    detail = {
      AutoScalingGroupName = [var.asg_name]
      Cause                = [{ wildcard = "*unhealthy*" }]
    }
  })
}

resource "aws_cloudwatch_event_target" "replaced_unhealthy" {
  rule = aws_cloudwatch_event_rule.replaced_unhealthy.name
  arn  = aws_sns_topic.alerts.arn
}

############################################################################
# Dashboard
############################################################################
locals {
  logs_source = "SOURCE '${local.containers_log_group}'"

  dashboard = {
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 8, height = 6
        properties = {
          title   = "Node CPU %"
          region  = var.region
          stat    = "Average"
          period  = 300
          metrics = [["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", var.asg_name]]
        }
      },
      {
        type = "metric", x = 8, y = 0, width = 8, height = 6
        properties = {
          title  = "Node memory % / disk %"
          region = var.region
          stat   = "Average"
          period = 300
          metrics = [
            [local.ns, "mem_used_percent", "AutoScalingGroupName", var.asg_name, { label = "memory" }],
            [local.ns, "disk_used_percent", "AutoScalingGroupName", var.asg_name, "path", "/data", "fstype", "xfs", { label = "/data" }],
            [local.ns, "disk_used_percent", "AutoScalingGroupName", var.asg_name, "path", "/", "fstype", "xfs", { label = "/" }],
          ]
          yAxis = { left = { min = 0, max = 100 } }
        }
      },
      {
        type = "metric", x = 16, y = 0, width = 8, height = 6
        properties = {
          title  = "Health-check failures / api 5xx"
          region = var.region
          stat   = "Sum"
          period = 300
          metrics = [
            [local.ns, "HealthCheckFailures", { label = "health-check failures" }],
            [local.ns, "Api5xx", { label = "api 5xx" }],
          ]
        }
      },
      {
        type = "log", x = 0, y = 6, width = 12, height = 6
        properties = {
          title  = "Business events per day"
          region = var.region
          view   = "bar"
          query  = "${local.logs_source} | filter type = \"business_event\" | stats count(*) as events by event, bin(1d)"
        }
      },
      {
        type = "log", x = 12, y = 6, width = 12, height = 6
        properties = {
          title  = "Daily active users (distinct logins)"
          region = var.region
          view   = "timeSeries"
          query  = "${local.logs_source} | filter type = \"business_event\" and event = \"user_logged_in\" | stats count_distinct(user_id) as users by bin(1d)"
        }
      },
      {
        type = "log", x = 0, y = 12, width = 12, height = 6
        properties = {
          title  = "Signups and connections (last 30 days)"
          region = var.region
          view   = "table"
          query  = "${local.logs_source} | filter type = \"business_event\" and event in [\"user_signed_up\", \"connection_added\", \"interaction_logged\", \"spreadsheet_imported\", \"reminder_sent\"] | stats count(*) as total by event"
        }
      },
      {
        type = "log", x = 12, y = 12, width = 12, height = 6
        properties = {
          title  = "Top error lines"
          region = var.region
          view   = "table"
          query  = "${local.logs_source} | filter @message like /(?i)(error|exception|traceback)/ | stats count(*) as n by kubernetes.container_name, log | sort n desc | limit 20"
        }
      },
    ]
  }
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "LinkTrace"
  dashboard_body = jsonencode(local.dashboard)
}
