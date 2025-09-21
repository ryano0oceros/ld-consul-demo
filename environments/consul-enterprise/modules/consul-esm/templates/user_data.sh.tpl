#!/bin/bash
set -e

# Install necessary packages
yum update -y
yum install -y wget unzip jq amazon-ssm-agent

# Start SSM agent
systemctl enable amazon-ssm-agent
systemctl start amazon-ssm-agent

# Install node_exporter for monitoring
wget https://github.com/prometheus/node_exporter/releases/download/v${node_exporter_version}/node_exporter-${node_exporter_version}.linux-amd64.tar.gz
tar xvfz node_exporter-*.tar.gz
mv node_exporter-${node_exporter_version}.linux-amd64/node_exporter /usr/local/bin/
rm -rf node_exporter-*

# Create node_exporter service
cat << EOF > /etc/systemd/system/node_exporter.service
[Unit]
Description=Node Exporter
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/node_exporter

[Install]
WantedBy=multi-user.target
EOF

# Start node_exporter
systemctl enable node_exporter
systemctl start node_exporter

# Install Consul ESM
wget https://releases.hashicorp.com/consul-esm/${esm_version}/consul-esm_${esm_version}_linux_amd64.zip
unzip consul-esm_${esm_version}_linux_amd64.zip
mv consul-esm /usr/local/bin/
rm consul-esm_${esm_version}_linux_amd64.zip

# Create ESM config directory
mkdir -p /etc/consul-esm

# Create proper ESM configuration for version 0.7.1
cat << EOF > /etc/consul-esm/config.hcl
# Consul ESM Configuration for version ${esm_version}
log_level = "INFO"
enable_syslog = false

# Basic ESM settings
node_reconnect_timeout = "72h"
node_probe_interval = "${ping_interval}"
http_addr = "0.0.0.0:8080"
disable_coordinate_updates = false
instance_id = "consul-esm-${environment}"

# Consul connection configuration
consul {
  address = "consul.${consul_domain}:8500"
  token = "${consul_token}"
  datacenter = "${consul_datacenter}"
}

# Service registration
service {
  name = "consul-esm"
  tag = "external-service-monitor"
}

# External node metadata - Standard ESM detection keys
external_node_meta {
  "external-node" = "true"
  "external-probe" = "true"
}

# Telemetry configuration
telemetry {
  disable_hostname = true
  prometheus_retention_time = "60s"
}
EOF

# Create ESM service with enhanced configuration
cat << EOF > /etc/systemd/system/consul-esm.service
[Unit]
Description=Consul ESM (External Service Monitor)
Documentation=https://github.com/hashicorp/consul-esm
Requires=network-online.target
After=network-online.target
ConditionFileNotEmpty=/etc/consul-esm/config.hcl

[Service]
Type=notify
User=root
Group=root
ExecStart=/usr/local/bin/consul-esm -config-file=/etc/consul-esm/config.hcl
ExecReload=/bin/kill -HUP \$MAINPID
KillMode=process
Restart=on-failure
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF

# Create ESM log directory
mkdir -p /var/log/consul-esm
chown root:root /var/log/consul-esm

# Start ESM service
systemctl daemon-reload
systemctl enable consul-esm
systemctl start consul-esm

# Install and configure CloudWatch agent
echo "Installing CloudWatch agent..."
yum install -y amazon-cloudwatch-agent

# Create CloudWatch agent configuration for Consul ESM
cat > /opt/aws/amazon-cloudwatch-agent/bin/config.json << 'CW_EOF'
{
  "metrics": {
    "namespace": "AWS/ConsulESM",
    "metrics_collected": {
      "cpu": {
        "measurement": [
          "cpu_usage_idle",
          "cpu_usage_iowait", 
          "cpu_usage_user",
          "cpu_usage_system"
        ],
        "metrics_collection_interval": 60,
        "totalcpu": false
      },
      "disk": {
        "measurement": [
          "used_percent"
        ],
        "metrics_collection_interval": 60,
        "resources": [
          "*"
        ]
      },
      "diskio": {
        "measurement": [
          "io_time",
          "read_bytes",
          "write_bytes",
          "reads",
          "writes"
        ],
        "metrics_collection_interval": 60,
        "resources": [
          "*"
        ]
      },
      "mem": {
        "measurement": [
          "mem_used_percent"
        ],
        "metrics_collection_interval": 60
      },
      "netstat": {
        "measurement": [
          "tcp_established",
          "tcp_time_wait"
        ],
        "metrics_collection_interval": 60
      }
    }
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/consul-esm/*.log",
            "log_group_name": "/aws/ec2/consul-esm",
            "log_stream_name": "{instance_id}",
            "retention_in_days": 14
          },
          {
            "file_path": "/var/log/messages",
            "log_group_name": "/aws/ec2/consul-esm/system",
            "log_stream_name": "{instance_id}",
            "retention_in_days": 7
          }
        ]
      }
    }
  }
}
CW_EOF

# Start CloudWatch agent
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/bin/config.json

echo "CloudWatch agent installed and started"

echo "Consul ESM setup complete!"
echo "ESM Status: $(systemctl is-active consul-esm)"
echo "ESM is now monitoring external services and performing health checks" 