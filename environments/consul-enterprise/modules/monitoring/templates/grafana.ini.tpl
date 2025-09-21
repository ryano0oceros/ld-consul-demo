[server]
domain = grafana.${domain}
root_url = http://grafana.${domain}
http_addr = 0.0.0.0
http_port = 3000

[security]
admin_user = admin
admin_password = ${admin_password}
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
disable_login_form = true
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