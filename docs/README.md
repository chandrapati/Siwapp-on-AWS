# Siwapp-on-AWS Documentation

| Guide | Markdown | HTML |
|-------|----------|------|
| **Non-agent options (CSW follow-up)** | [NON-AGENT-OPTIONS.md](./NON-AGENT-OPTIONS.md) | [NON-AGENT-OPTIONS.html](./NON-AGENT-OPTIONS.html) |
| **VPC flow logs (S3 / CSW connector)** | [FLOW-LOGS-TROUBLESHOOTING.md](./FLOW-LOGS-TROUBLESHOOTING.md) | |
| **Database troubleshooting** | [DB-Troubleshooting-Guide.md](./DB-Troubleshooting-Guide.md) | [DB-Troubleshooting-Guide.html](./DB-Troubleshooting-Guide.html) |

## Regenerate HTML

```bash
cd docs && ./build.sh
```

Commit both `.md` and `.html` so customers can read the guide directly on GitHub without building locally.
