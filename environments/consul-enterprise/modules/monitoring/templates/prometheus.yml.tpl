global:
  scrape_interval: ${scrape_interval}
  scrape_timeout: 10s
  evaluation_interval: ${evaluation_interval}

scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets:
          - localhost:9090

  - job_name: consul_servers
    metrics_path: /v1/agent/metrics
    scheme: http
    authorization:
      type: Bearer
      credentials: '${consul_token}'
    params:
      format: ["prometheus"]
    static_configs:
      - targets:
          - consul.${consul_domain}:8500

  - job_name: mesh_gateways
    static_configs:
      - targets:
          - mesh-gateway-dc1:9102
          - mesh-gateway-dc2:9102

  - job_name: consul_esm
    static_configs:
      - targets:
          - consul-esm-dc1:8080

alerting:
  alertmanagers:
  - static_configs:
    - targets:
      - 'localhost:9093' 