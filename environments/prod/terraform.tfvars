########################################
# prod - highly available, protected, long retention
########################################

project     = "zayment"
environment = "prod"
aws_region  = "ap-south-1"

# Strongly recommended in prod: set this to the prod account ID so a
# misconfigured role can never apply this config into another account.
# allowed_account_ids = ["333333333333"]

owner       = "platform-engineering"
cost_center = "engineering-prod"

# Network - three AZs, one NAT gateway per AZ so a single AZ outage does not
# take egress down for the whole environment.
vpc_cidr                 = "10.30.0.0/16"
az_count                 = 3
single_nat_gateway       = false
enable_ssm_endpoints     = true
flow_logs_retention_days = 90

# Application instance - Ubuntu 24.04 LTS on t3.micro.
# Pin ami_id after the first apply (copy the app_ami_id output) so a new
# Canonical release never becomes an unplanned change here.
instance_type                 = "t3.micro"
ami_id                        = ""
root_volume_size              = 30
enable_termination_protection = true
app_log_retention_days        = 90

app_ingress_rules = []

# Database - multi-AZ, protected, 30 days of backups.
db_instance_class          = "db.t3.micro"
db_engine_version          = "16"
db_parameter_group_family  = "postgres16"
db_name                    = "zayment"
db_allocated_storage       = 20
db_max_allocated_storage   = 200
db_multi_az                = true
db_backup_retention_period = 30
db_deletion_protection     = true
db_skip_final_snapshot     = false
db_monitoring_interval     = 60

# Performance Insights is not supported on db.t3.micro. Turn this on when the
# instance class moves to db.t3.medium or larger.
db_performance_insights_enabled = false
db_apply_immediately            = false

alert_email = ""
