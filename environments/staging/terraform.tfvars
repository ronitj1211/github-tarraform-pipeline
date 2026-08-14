########################################
# staging - production shape, smaller wallet
########################################

project     = "zayment"
environment = "staging"
aws_region  = "ap-south-1"

# allowed_account_ids = ["222222222222"]

owner       = "platform-engineering"
cost_center = "engineering-staging"

# Network - NAT per AZ so staging exercises the same failure modes as prod.
vpc_cidr                 = "10.20.0.0/16"
az_count                 = 2
single_nat_gateway       = false
enable_ssm_endpoints     = false
flow_logs_retention_days = 30

# Application instance - Ubuntu 24.04 LTS on t3.micro.
instance_type                 = "t3.micro"
ami_id                        = ""
root_volume_size              = 20
enable_termination_protection = false
app_log_retention_days        = 30

app_ingress_rules = []

# Database - multi-AZ like prod, so failover behaviour is tested before prod sees it.
db_instance_class               = "db.t3.micro"
db_engine_version               = "16"
db_parameter_group_family       = "postgres16"
db_name                         = "zayment"
db_allocated_storage            = 20
db_max_allocated_storage        = 100
db_multi_az                     = true
db_backup_retention_period      = 7
db_deletion_protection          = true
db_skip_final_snapshot          = false
db_monitoring_interval          = 60
db_performance_insights_enabled = false
db_apply_immediately            = false

alert_email = ""
