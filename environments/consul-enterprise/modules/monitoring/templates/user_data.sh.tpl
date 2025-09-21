#!/bin/bash
set -ex  # Exit on error, print commands

# Log everything
exec > >(tee /var/log/user-data.log)
exec 2>&1

echo "=== Starting monitoring setup at $(date) ==="

# Install necessary packages
yum update -y
yum install -y wget unzip jq amazon-ssm-agent curl

# Start SSM agent
systemctl enable amazon-ssm-agent
systemctl start amazon-ssm-agent

echo "=== Installing Prometheus ==="

# Create prometheus user and directories
useradd --no-create-home --shell /bin/false prometheus
mkdir -p /etc/prometheus /var/lib/prometheus
chown prometheus:prometheus /etc/prometheus /var/lib/prometheus

# Install Prometheus
cd /tmp
wget -O prometheus.tar.gz https://github.com/prometheus/prometheus/releases/download/v${prometheus_version}/prometheus-${prometheus_version}.linux-amd64.tar.gz
tar xzf prometheus.tar.gz
cd prometheus-${prometheus_version}.linux-amd64
cp prometheus promtool /usr/local/bin/
cp -r consoles console_libraries /etc/prometheus/
chown -R prometheus:prometheus /etc/prometheus

# Create basic Prometheus config
cat > /etc/prometheus/prometheus.yml << EOF
global:
  scrape_interval: 15s
  scrape_timeout: 10s
  evaluation_interval: 15s

scrape_configs:
  - job_name: 'prometheus'
    static_configs:
      - targets: ['localhost:9090']
  
  - job_name: 'consul_servers'
    metrics_path: '/v1/agent/metrics'
    scheme: http
    authorization:
      type: Bearer
      credentials: '${consul_token}'
    params:
      format: ["prometheus"]
    static_configs:
      - targets: ['consul.${consul_domain}:8500']
    scrape_interval: 15s
    scrape_timeout: 10s
    
  - job_name: 'consul_ui_metrics'
    metrics_path: '/v1/agent/metrics'
    scheme: http
    authorization:
      type: Bearer
      credentials: '${consul_token}'
    params:
      format: ["prometheus"]
    static_configs:
      - targets: ['consul.${consul_domain}:8500']
    scrape_interval: 30s
EOF

chown prometheus:prometheus /etc/prometheus/prometheus.yml

# Create Prometheus systemd service
cat > /etc/systemd/system/prometheus.service << 'EOF'
[Unit]
Description=Prometheus
Wants=network-online.target
After=network-online.target

[Service]
User=prometheus
Group=prometheus
Type=simple
ExecStart=/usr/local/bin/prometheus \
    --config.file=/etc/prometheus/prometheus.yml \
    --storage.tsdb.path=/var/lib/prometheus/ \
    --web.console.templates=/etc/prometheus/consoles \
    --web.console.libraries=/etc/prometheus/console_libraries \
    --web.listen-address=0.0.0.0:9090 \
    --storage.tsdb.retention.time=${retention_days}d

[Install]
WantedBy=multi-user.target
EOF

# Start Prometheus service
systemctl daemon-reload
systemctl enable prometheus
systemctl start prometheus

echo "=== Installing Grafana ==="

# Create grafana user and directories  
useradd --no-create-home --shell /bin/false grafana
mkdir -p /etc/grafana /var/lib/grafana /var/log/grafana /usr/share/grafana /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards
chown -R grafana:grafana /etc/grafana /var/lib/grafana /var/log/grafana

# Install Grafana
cd /tmp
wget -O grafana.tar.gz https://dl.grafana.com/oss/release/grafana-${grafana_version}.linux-amd64.tar.gz
tar xzf grafana.tar.gz
cd grafana-v${grafana_version}
cp -r . /usr/share/grafana/
cd /
chown -R grafana:grafana /usr/share/grafana

# Create Grafana config with anonymous authentication enabled
cat > /etc/grafana/grafana.ini << EOF
[server]
domain = grafana.${consul_domain}
root_url = http://grafana.${consul_domain}
http_addr = 0.0.0.0
http_port = 3000

[security]
admin_user = admin
admin_password = ${grafana_admin_password}
disable_initial_admin_creation = false

[database]
type = sqlite3
path = /var/lib/grafana/grafana.db

[auth.anonymous]
enabled = true
org_name = Main Org.
org_role = Editor
hide_version = false

[analytics]
reporting_enabled = false
check_for_updates = false

[dashboards]
versions_to_keep = 20

[users]
allow_sign_up = false
allow_org_create = false
auto_assign_org = true
auto_assign_org_role = Editor

[auth]
disable_login_form = false
oauth_auto_login = false

[paths]
data = /var/lib/grafana
logs = /var/log/grafana
plugins = /usr/share/grafana/plugins
provisioning = /etc/grafana/provisioning

[log]
mode = console file
level = info
filters = ldap.ldap:debug

[metrics]
enabled = true
EOF

chown grafana:grafana /etc/grafana/grafana.ini

# Configure Prometheus datasource
cat > /etc/grafana/provisioning/datasources/prometheus.yaml << EOF
apiVersion: 1

datasources:
  - name: Prometheus
    type: prometheus
    url: http://localhost:9090
    isDefault: true
    access: proxy
    editable: true
EOF

chown grafana:grafana /etc/grafana/provisioning/datasources/prometheus.yaml

# Create Grafana systemd service with better health checks
cat > /etc/systemd/system/grafana.service << EOF
[Unit]
Description=Grafana instance
Documentation=http://docs.grafana.org
Wants=network-online.target
After=network-online.target

[Service]
EnvironmentFile=-/etc/default/grafana
User=grafana
Group=grafana
Type=notify
Restart=always
RestartSec=10
TimeoutStartSec=120
WorkingDirectory=/usr/share/grafana
ExecStart=/usr/share/grafana/bin/grafana server \\
    --config=/etc/grafana/grafana.ini \\
    --pidfile=/var/run/grafana/grafana.pid \\
    --packaging=tar
ExecStartPost=/bin/bash -c 'for i in {1..30}; do curl -s http://localhost:3000/api/health && exit 0; sleep 2; done; exit 1'
LimitNOFILE=10000
TimeoutStopSec=20

[Install]
WantedBy=multi-user.target
EOF

# Create required directories with proper permissions
mkdir -p /var/run/grafana
chown -R grafana:grafana /var/run/grafana

# Start services
systemctl daemon-reload
systemctl enable grafana
systemctl start grafana

# Wait for services to start and verify health
echo "=== Waiting for Grafana to start ==="
for i in {1..30}; do
  if curl -s http://localhost:3000/api/health > /dev/null; then
    echo "Grafana is healthy"
    break
  fi
  echo "Waiting for Grafana to become healthy... ($i/30)"
  sleep 2
done

# Verify admin login works
echo "=== Verifying Grafana admin login ==="
curl -s -f -u admin:${grafana_admin_password} http://localhost:3000/api/org > /dev/null || {
  echo "Failed to verify Grafana admin login"
  exit 1
}

echo "=== Grafana setup completed successfully ==="

# Install and configure CloudWatch agent
echo "=== Installing CloudWatch agent ==="
yum install -y amazon-cloudwatch-agent

# Create CloudWatch agent configuration for monitoring instance
cat > /opt/aws/amazon-cloudwatch-agent/bin/config.json << 'CW_EOF'
{
  "metrics": {
    "namespace": "AWS/ConsulMonitoring",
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
      },
      "processes": {
        "measurement": [
          "running",
          "sleeping",
          "dead"
        ]
      }
    }
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/var/log/grafana/grafana.log",
            "log_group_name": "/aws/ec2/monitoring/grafana",
            "log_stream_name": "{instance_id}",
            "retention_in_days": 14
          },
          {
            "file_path": "/var/log/messages",
            "log_group_name": "/aws/ec2/monitoring/system",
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

echo "=== CloudWatch agent installed and started ==="

echo "=== Setup completed at $(date) ===" 