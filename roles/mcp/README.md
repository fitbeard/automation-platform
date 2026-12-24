# MCP role

Installs and upgrades the Automation Platform MCP server with Docker Compose,
nginx, and TLS. The MCP server is stateless and connects to the Automation
Platform Gateway via `mcp_base_url` (defaults to `gateway_hostname`).
