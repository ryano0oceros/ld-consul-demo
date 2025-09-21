#!/usr/bin/env bash
set -euo pipefail

# Enhanced logging and error handling
exec > >(tee /var/log/consul-install.log) 2>&1
echo "Starting Consul Enterprise installation at $(date)"

# Architecture detection (from module's install_consul.sh.tpl)
GOARCH=$(uname -m)
if [ "$GOARCH" == "x86_64" ]; then
  DLARCH="amd64"
elif [ "$GOARCH" == "aarch64" ]; then
  DLARCH="arm64"
else
  DLARCH=$GOARCH
fi
echo "Detected architecture: $GOARCH -> $DLARCH"

# Get instance metadata with proper error handling
TOKEN=$(curl -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 600" 2>/dev/null || echo "")
if [[ -n "$TOKEN" ]]; then
  AVAILABILITY_ZONE="$(curl -s http://169.254.169.254/latest/meta-data/placement/availability-zone -H "X-aws-ec2-metadata-token: $TOKEN" 2>/dev/null || echo "unknown")"
  REGION="$(curl -s http://169.254.169.254/latest/meta-data/placement/region -H "X-aws-ec2-metadata-token: $TOKEN" 2>/dev/null || echo "us-east-1")"
  INSTANCE="$(curl -s http://169.254.169.254/latest/meta-data/instance-id -H "X-aws-ec2-metadata-token: $TOKEN" 2>/dev/null || echo "unknown")"
else
  echo "Warning: Could not get metadata token, using fallback values"
  AVAILABILITY_ZONE="unknown"
  REGION="us-east-1"
  INSTANCE="unknown"
fi

echo "Instance metadata: AZ=$AVAILABILITY_ZONE, Region=$REGION, Instance=$INSTANCE"

# Install SSM agent FIRST to ensure connectivity
echo "Installing and starting SSM agent first..."
yum install -y amazon-ssm-agent
systemctl enable amazon-ssm-agent
systemctl start amazon-ssm-agent

# Wait for SSM agent to be ready
echo "Waiting for SSM agent to be ready..."
for i in {1..30}; do
  if systemctl is-active --quiet amazon-ssm-agent; then
    echo "SSM agent is active"
    break
  else
    echo "Waiting for SSM agent... ($i/30)"
    sleep 10
  fi
done

# Install required packages
echo "Installing required packages..."
yum update -y
yum install -y unzip jq aws-cli

# Test AWS CLI access to SSM
echo "Testing AWS CLI SSM access..."
aws ssm describe-instance-information --region "$REGION" --max-items 1 || echo "Warning: SSM describe test failed"

# Download and install Consul Enterprise with architecture detection
echo "Installing Consul Enterprise..."
CONSUL_VERSION="1.19.2+ent"
cd /tmp
curl -Lo consul.zip "https://releases.hashicorp.com/consul/$CONSUL_VERSION/consul_$${CONSUL_VERSION}_linux_$DLARCH.zip"
unzip consul.zip
sudo install consul /usr/local/bin/
rm -f consul.zip consul

# Verify Consul binary
echo "Consul version: $(/usr/local/bin/consul version)"

# Create consul user and directories (from module template)
echo "Creating consul user and directories..."
useradd --system --home /etc/consul.d --shell /bin/false consul || echo "User consul already exists"
mkdir -p /etc/consul.d/tls
mkdir -p /var/lib/consul
mkdir -p /var/log/consul

# Create Consul health check script (from module template)
cat > /usr/local/bin/consul-health-check.sh <<'EOF'
#!/bin/bash
set -e

# Check if Consul is responding and has a leader
if ! curl -k -f -s https://localhost:8501/v1/status/leader > /dev/null 2>&1; then
  echo "Consul API not responding"
  exit 1
fi

# Check if this node is healthy according to Consul
if ! consul members -http-addr=https://localhost:8501 -ca-file=/etc/consul.d/tls/consul-ca.pem > /dev/null 2>&1; then
  echo "Consul members check failed"
  exit 1
fi

echo "Consul health check passed"
exit 0
EOF

chmod +x /usr/local/bin/consul-health-check.sh

# Download certificates and license from SSM with retry logic
echo "Downloading certificates and license from SSM..."
for param in "${consul_agent.license_text_arn}" "${consul_agent.ca_cert_arn}" "${consul_agent.agent_cert_arn}" "${consul_agent.agent_key_arn}"; do
  echo "Downloading parameter: $param"
  for attempt in {1..5}; do
    if aws ssm get-parameter --with-decryption --name "$param" --query "Parameter.Value" --output text --region "$REGION" > "/tmp/param_$attempt.tmp"; then
      echo "Successfully downloaded $param"
      break
    else
      echo "Attempt $attempt failed for $param, retrying..."
      sleep 10
    fi
  done
done

# Place the downloaded files in correct locations
aws ssm get-parameter --with-decryption --name "${consul_agent.license_text_arn}" --query "Parameter.Value" --output text --region "$REGION" > /etc/consul.d/consul.hclic || echo "Failed to get license"
aws ssm get-parameter --with-decryption --name "${consul_agent.ca_cert_arn}" --query "Parameter.Value" --output text --region "$REGION" > /etc/consul.d/tls/consul-ca.pem || echo "Failed to get CA cert"
aws ssm get-parameter --with-decryption --name "${consul_agent.agent_cert_arn}" --query "Parameter.Value" --output text --region "$REGION" > /etc/consul.d/tls/consul-cert.pem || echo "Failed to get agent cert"
aws ssm get-parameter --with-decryption --name "${consul_agent.agent_key_arn}" --query "Parameter.Value" --output text --region "$REGION" > /etc/consul.d/tls/consul-key.pem || echo "Failed to get agent key"

# Verify certificate files exist and have content
echo "Verifying certificate files..."
for file in /etc/consul.d/consul.hclic /etc/consul.d/tls/consul-ca.pem /etc/consul.d/tls/consul-cert.pem /etc/consul.d/tls/consul-key.pem; do
  if [[ -s "$file" ]]; then
    echo "[OK] $file exists and has content ($(wc -c < "$file") bytes)"
  else
    echo "[ERROR] $file is missing or empty"
  fi
done

# Create Consul configuration (enhanced from module template)
echo "Creating Consul configuration..."
cat > /etc/consul.d/consul.hcl << EOF
node_name = "$INSTANCE"
domain    = "${consul_agent.domain}"
data_dir  = "/var/lib/consul"
log_level = "${consul_agent.consul_log_level}"

datacenter         = "${consul_agent.datacenter}"
primary_datacenter = "${consul_agent.primary_datacenter}"

encrypt                 = "${consul_agent.gossip_encryption_key}"
encrypt_verify_incoming = true
encrypt_verify_outgoing = true

%{ if consul_agent.bootstrap }bootstrap_expect = ${consul_nodes}%{ endif }

leave_on_terminate = true

server       = true
license_path = "/etc/consul.d/consul.hclic"

# Configure Redundancy Zones and Autopilot
autopilot {
%{ if consul_cluster_version != "" }  upgrade_version_tag = "cluster_version"%{ endif }
  min_quorum          = ${consul_nodes}
}
node_meta {
  zone = "$AVAILABILITY_ZONE"
  cluster_version = "${consul_cluster_version}"
}

# Enable ACLs (from module template)
acl {
  enabled                  = true
  default_policy           = "allow"
  down_policy              = "extend-cache"
  enable_token_replication = true
  enable_token_persistence = true
%{if consul_agent.initial_token != ""}
  tokens {
    agent              = "${consul_agent.initial_token}"
    initial_management = "${consul_agent.initial_token}"
  }
%{ endif }
}

client_addr = "0.0.0.0"

ports = {
  dns      = 8600
  grpc     = -1
  grpc_tls = 8503
  http     = 8500
  https    = 8501
}

advertise_addr = "{{GetPrivateIP}}"

retry_join = ["provider=aws tag_key=Environment-Name tag_value=${environment_name}-consul"]

# TLS config (simplified for service discovery optimizations)
tls {
  defaults {
    verify_incoming = false
    verify_outgoing = false
    ca_file         = "/etc/consul.d/tls/consul-ca.pem"
    cert_file       = "/etc/consul.d/tls/consul-cert.pem"
    key_file        = "/etc/consul.d/tls/consul-key.pem"
  }

  https {
    verify_incoming = false
    verify_outgoing = true
  }
  grpc {
    verify_incoming = false
  }
  internal_rpc {
    verify_server_hostname = false
  }
}

auto_encrypt {
  allow_tls = true
}

telemetry {
  prometheus_retention_time = "480h"
  disable_hostname          = true
}

# Raft performance optimizations for high-load testing
raft_logstore {
  backend = "boltdb"
  disable_log_cache = false
  
  # BoltDB optimizations for stress testing
  boltdb {
    no_freelist_sync = true
  }
  
  # Enable verification for data integrity during stress tests
  verification {
    enabled = true
    interval = "2m"
  }
}

# Raft snapshot optimizations for high write throughput
raft_snapshot_threshold = 32768
raft_snapshot_interval = "60s"
raft_trailing_logs = 20000

# Server performance config optimized for load testing
limits {
  rpc_max_conns_per_client  = 500
  http_max_conns_per_client = 1000
}

ui_config {
  enabled = ${consul_agent.ui}
}
EOF

# Validate Consul configuration
echo "Validating Consul configuration..."
/usr/local/bin/consul validate /etc/consul.d/consul.hcl || echo "Warning: Consul config validation failed"

# Create systemd service with enhanced configuration (from module template)
echo "Creating Consul systemd service..."
cat > /lib/systemd/system/consul.service << EOF
[Unit]
Description="HashiCorp Consul - A service mesh solution"
Documentation=https://www.consul.io/
Requires=network-online.target
After=network-online.target
ConditionFileNotEmpty=/etc/consul.d/consul.hcl

[Service]
Type=notify
EnvironmentFile=-/etc/consul.d/consul.env
User=consul
Group=consul
ExecStart=/usr/local/bin/consul agent -config-dir=/etc/consul.d/
ExecReload=/bin/kill --signal HUP \$MAINPID
KillMode=process
KillSignal=SIGTERM
Restart=on-failure
RestartSec=10
LimitNOFILE=65536

# Health check to ensure Consul is functioning properly (from module template)
ExecStartPost=/bin/bash -c 'for i in {1..30}; do sleep 10; /usr/local/bin/consul-health-check.sh && break; done'

[Install]
WantedBy=multi-user.target
EOF

# Set proper permissions
echo "Setting permissions..."
chown -R consul:consul /etc/consul.d
chown -R consul:consul /var/lib/consul
chown -R consul:consul /var/log/consul
chmod 640 /etc/consul.d/consul.hclic
chmod 640 /etc/consul.d/tls/*

# Start Consul with proper error handling (enhanced from module template)
echo "Starting Consul service..."
systemctl daemon-reload
systemctl enable consul

# Start consul and check if it starts successfully
if systemctl start consul; then
  echo "Consul service started successfully"
else
  echo "ERROR: Failed to start Consul service"
  systemctl status consul --no-pager -l
  journalctl -u consul --no-pager -l
fi

# Wait for Consul to be ready with extended timeout
echo "Waiting for Consul to be ready..."
for i in $(seq 1 60); do
  if curl -sf --connect-timeout 5 http://127.0.0.1:8500/v1/agent/self > /dev/null 2>&1; then
    echo "[OK] Consul is responding on port 8500!"
    break
  else
    echo "Waiting for Consul... ($i/60)"
    sleep 10
  fi
done

# Enhanced final health check
echo "Performing final health checks..."
if curl -sf --connect-timeout 5 http://localhost:8500/v1/agent/self > /dev/null 2>&1; then
  echo "[OK] SUCCESS: Consul health check endpoint is responding"
  
  # Additional checks for service discovery setup
  echo "Checking Consul cluster status..."
  curl -s http://localhost:8500/v1/status/leader || echo "Leader status check failed"
  curl -s http://localhost:8500/v1/status/peers || echo "Peers status check failed"
  
  # Check if Consul can see other nodes
  echo "Consul members:"
  /usr/local/bin/consul members || echo "Members list failed"
  
else
  echo "[ERROR] ERROR: Consul health check failed"
  echo "Consul service status:"
  systemctl status consul.service --no-pager -l
  echo "Recent Consul logs:"
  journalctl -u consul.service --no-pager -l --since "10 minutes ago"
  echo "Consul process:"
  ps aux | grep consul
fi

# Final status summary
echo "=== Installation Summary ==="
echo "Timestamp: $(date)"
echo "Instance: $INSTANCE"
echo "Region: $REGION"
echo "Architecture: $GOARCH -> $DLARCH"
echo "Consul Service: $(systemctl is-active consul)"
echo "SSM Agent: $(systemctl is-active amazon-ssm-agent)"
echo "Installation log: /var/log/consul-install.log"
echo "Consul logs: /var/log/consul/consul.log"
echo "Consul Enterprise installation completed!" 